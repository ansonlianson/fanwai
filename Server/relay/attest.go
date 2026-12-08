package main

// App Attest (0.5.68). Only the official 番外 build can make a key whose attestation names
// anson's App ID, so only it gets a session token that spends the relay's DeepSeek key.
// Follows https://developer.apple.com/documentation/devicecheck/validating-apps-that-connect-to-your-server
// with the standard library only: a small CBOR reader, crypto/x509 for the chain, ecdsa for assertions.

import (
	"bytes"
	"crypto/ecdh"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/sha256"
	"crypto/x509"
	_ "embed"
	"encoding/asn1"
	"encoding/binary"
	"errors"
	"math"
	"math/big"
	"strconv"
	"time"
)

//go:embed apple_app_attest_root.pem
var appleAppAttestRootPEM []byte

func appleAttestRoots() *x509.CertPool {
	pool := x509.NewCertPool()
	if !pool.AppendCertsFromPEM(appleAppAttestRootPEM) {
		panic("apple_app_attest_root.pem holds no certificate")
	}
	return pool
}

const (
	defaultAppID      = "TEAMID.xyz.fanwai.app" // set "appID" in config.json to <your team ID>.<bundle ID>
	aaguidProduction  = "appattest\x00\x00\x00\x00\x00\x00\x00"
	aaguidDevelopment = "appattestdevelop"
)

var oidAppAttestNonce = asn1.ObjectIdentifier{1, 2, 840, 113635, 100, 8, 2}

// The reason goes back to the app in the error message: short, and never a secret.
type attestError string

func (e attestError) Error() string { return string(e) }

// ---------- CBOR (RFC 8949), only what App Attest uses ----------

// Values decode to uint64, int64, []byte, string, []any, map[any]any (keys uint64, int64 or
// string), bool or nil. Definite lengths only; Apple does not send indefinite ones.
var errCBOR = errors.New("cbor")

type cborReader struct {
	data  []byte
	pos   int
	depth int
}

// Returns the first value in data and how many bytes it took.
func cborDecode(data []byte) (any, int, error) {
	d := &cborReader{data: data}
	v, err := d.value()
	return v, d.pos, err
}

func (d *cborReader) head() (major byte, arg uint64, err error) {
	if d.pos >= len(d.data) {
		return 0, 0, errCBOR
	}
	b := d.data[d.pos]
	d.pos++
	major, info := b>>5, b&0x1f
	switch {
	case info < 24:
		arg = uint64(info)
	case info <= 27:
		n := 1 << (info - 24)
		if len(d.data)-d.pos < n {
			return 0, 0, errCBOR
		}
		for _, c := range d.data[d.pos : d.pos+n] {
			arg = arg<<8 | uint64(c)
		}
		d.pos += n
	default:
		return 0, 0, errCBOR
	}
	return major, arg, nil
}

func (d *cborReader) value() (any, error) {
	d.depth++
	defer func() { d.depth-- }()
	if d.depth > 16 {
		return nil, errCBOR
	}
	major, arg, err := d.head()
	if err != nil {
		return nil, err
	}
	left := uint64(len(d.data) - d.pos)
	switch major {
	case 0:
		return arg, nil
	case 1:
		if arg > math.MaxInt64 {
			return nil, errCBOR
		}
		return -1 - int64(arg), nil
	case 2, 3:
		if arg > left {
			return nil, errCBOR
		}
		b := d.data[d.pos : d.pos+int(arg)]
		d.pos += int(arg)
		if major == 3 {
			return string(b), nil
		}
		return b, nil
	case 4:
		if arg > left { // every item takes at least one byte
			return nil, errCBOR
		}
		list := make([]any, 0, int(arg))
		for i := uint64(0); i < arg; i++ {
			v, err := d.value()
			if err != nil {
				return nil, err
			}
			list = append(list, v)
		}
		return list, nil
	case 5:
		if arg > left/2 {
			return nil, errCBOR
		}
		m := make(map[any]any, int(arg))
		for i := uint64(0); i < arg; i++ {
			k, err := d.value()
			if err != nil {
				return nil, err
			}
			switch k.(type) {
			case uint64, int64, string:
			default:
				return nil, errCBOR
			}
			if _, dup := m[k]; dup {
				return nil, errCBOR
			}
			v, err := d.value()
			if err != nil {
				return nil, err
			}
			m[k] = v
		}
		return m, nil
	case 6: // a tag: the tagged value is what matters here
		return d.value()
	default: // 7: simple values; floats are not part of App Attest
		switch arg {
		case 20:
			return false, nil
		case 21:
			return true, nil
		case 22, 23:
			return nil, nil
		}
		return nil, errCBOR
	}
}

// ---------- authenticator data ----------

type authenticatorData struct {
	rpIDHash     []byte
	flags        byte
	counter      uint32
	aaguid       []byte
	credentialID []byte
	coseKey      map[any]any
	extensions   map[any]any
}

func parseAuthData(b []byte, attested bool) (*authenticatorData, error) {
	if len(b) < 37 {
		return nil, errCBOR
	}
	a := &authenticatorData{rpIDHash: b[:32], flags: b[32], counter: binary.BigEndian.Uint32(b[33:37])}
	rest := b[37:]
	if attested {
		if len(rest) < 18 {
			return nil, errCBOR
		}
		a.aaguid = rest[:16]
		n := int(binary.BigEndian.Uint16(rest[16:18]))
		rest = rest[18:]
		if len(rest) < n {
			return nil, errCBOR
		}
		a.credentialID, rest = rest[:n], rest[n:]
		v, used, err := cborDecode(rest)
		key, ok := v.(map[any]any)
		if err != nil || !ok {
			return nil, errCBOR
		}
		a.coseKey, rest = key, rest[used:]
	}
	// Apple appends the extensions map without always setting the ED flag, so read what is there.
	if len(rest) > 0 {
		v, used, err := cborDecode(rest)
		ext, ok := v.(map[any]any)
		if err != nil || !ok || used != len(rest) {
			return nil, errCBOR
		}
		a.extensions = ext
	}
	return a, nil
}

// apple_validation_category_01 arrives as four little-endian bytes (Apple's sample), or a number.
func extensionText(v any, number bool) string {
	switch x := v.(type) {
	case uint64:
		return strconv.FormatUint(x, 10)
	case []byte:
		if number && len(x) == 4 {
			return strconv.FormatUint(uint64(binary.LittleEndian.Uint32(x)), 10)
		}
		if !number && len(x) <= 40 {
			return string(x)
		}
	case string:
		if len(x) <= 40 {
			return x
		}
	}
	return ""
}

// ---------- attestation ----------

type attestResult struct {
	PublicKey     []byte // X9.62 uncompressed P-256 point
	Environment   string // production | development
	Category      string // apple_validation_category_01, stored, never a gate
	BundleVersion string // apple_bundle_version_01
	Receipt       []byte
}

// keyID is the base64-decoded key identifier from the app; clientDataHash is what the app passed
// to attestKey (SHA256 of the challenge for 番外).
func verifyAttestation(object, keyID, clientDataHash []byte, appID string, roots *x509.CertPool, now time.Time) (*attestResult, error) {
	v, used, err := cborDecode(object)
	top, _ := v.(map[any]any)
	if err != nil || used != len(object) || top == nil {
		return nil, attestError("format")
	}
	format, _ := top["fmt"].(string)
	stmt, _ := top["attStmt"].(map[any]any)
	rawAuth, _ := top["authData"].([]byte)
	if format != "apple-appattest" || stmt == nil || rawAuth == nil {
		return nil, attestError("format")
	}
	x5c, _ := stmt["x5c"].([]any)
	receipt, _ := stmt["receipt"].([]byte)
	if len(x5c) < 2 || len(x5c) > 4 {
		return nil, attestError("format")
	}
	// 1. credCert → intermediate → Apple App Attestation Root CA.
	certs := make([]*x509.Certificate, 0, len(x5c))
	for _, item := range x5c {
		der, _ := item.([]byte)
		c, err := x509.ParseCertificate(der)
		if err != nil {
			return nil, attestError("certificate")
		}
		certs = append(certs, c)
	}
	intermediates := x509.NewCertPool()
	for _, c := range certs[1:] {
		intermediates.AddCert(c)
	}
	if _, err := certs[0].Verify(x509.VerifyOptions{Roots: roots, Intermediates: intermediates, CurrentTime: now,
		KeyUsages: []x509.ExtKeyUsage{x509.ExtKeyUsageAny}}); err != nil {
		return nil, attestError("certificate")
	}
	// 2–3. nonce = SHA256(authData ‖ clientDataHash), the octet string in the credCert extension.
	nonce := sha256.Sum256(append(append([]byte{}, rawAuth...), clientDataHash...))
	var inCert []byte
	for _, e := range certs[0].Extensions {
		if e.Id.Equal(oidAppAttestNonce) {
			var seq struct {
				Nonce []byte `asn1:"tag:1,explicit"`
			}
			if rest, err := asn1.Unmarshal(e.Value, &seq); err == nil && len(rest) == 0 {
				inCert = seq.Nonce
			}
		}
	}
	if !bytes.Equal(inCert, nonce[:]) {
		return nil, attestError("nonce")
	}
	// 4. SHA256(public key) == keyId == credentialId.
	pub, ok := certs[0].PublicKey.(*ecdsa.PublicKey)
	if !ok || pub.Curve != elliptic.P256() {
		return nil, attestError("key id")
	}
	ecdhKey, err := pub.ECDH()
	if err != nil {
		return nil, attestError("key id")
	}
	point := ecdhKey.Bytes()
	sum := sha256.Sum256(point)
	auth, err := parseAuthData(rawAuth, true)
	if err != nil {
		return nil, attestError("format")
	}
	if !bytes.Equal(sum[:], keyID) || !bytes.Equal(auth.credentialID, keyID) {
		return nil, attestError("key id")
	}
	if x, ok := auth.coseKey[int64(-2)].([]byte); ok && !bytes.Equal(x, point[1:33]) {
		return nil, attestError("key id")
	}
	if y, ok := auth.coseKey[int64(-3)].([]byte); ok && !bytes.Equal(y, point[33:]) {
		return nil, attestError("key id")
	}
	// 5. The App ID is the gate.
	app := sha256.Sum256([]byte(appID))
	if !bytes.Equal(auth.rpIDHash, app[:]) {
		return nil, attestError("app id")
	}
	// 6.
	if auth.counter != 0 {
		return nil, attestError("counter")
	}
	res := &attestResult{PublicKey: point, Receipt: receipt}
	switch string(auth.aaguid) {
	case aaguidProduction:
		res.Environment = "production"
	case aaguidDevelopment:
		res.Environment = "development"
	default:
		return nil, attestError("environment")
	}
	// 7. Stored, never a reason to refuse.
	res.Category = extensionText(auth.extensions["apple_validation_category_01"], true)
	res.BundleVersion = extensionText(auth.extensions["apple_bundle_version_01"], false)
	return res, nil
}

// ---------- assertion ----------

func publicKeyFromPoint(point []byte) (*ecdsa.PublicKey, error) {
	if _, err := ecdh.P256().NewPublicKey(point); err != nil { // checks the point is on the curve
		return nil, err
	}
	return &ecdsa.PublicKey{Curve: elliptic.P256(), X: new(big.Int).SetBytes(point[1:33]), Y: new(big.Int).SetBytes(point[33:])}, nil
}

// Returns the assertion's counter, which must be above the stored one.
func verifyAssertion(object, clientData []byte, appID string, point []byte, stored uint32) (uint32, error) {
	v, used, err := cborDecode(object)
	m, _ := v.(map[any]any)
	if err != nil || used != len(object) || m == nil {
		return 0, attestError("format")
	}
	sig, _ := m["signature"].([]byte)
	rawAuth, _ := m["authenticatorData"].([]byte)
	if len(sig) == 0 || len(sig) > 80 {
		return 0, attestError("format")
	}
	auth, err := parseAuthData(rawAuth, false)
	if err != nil {
		return 0, attestError("format")
	}
	app := sha256.Sum256([]byte(appID))
	if !bytes.Equal(auth.rpIDHash, app[:]) {
		return 0, attestError("app id")
	}
	pub, err := publicKeyFromPoint(point)
	if err != nil {
		return 0, attestError("key")
	}
	// nonce = SHA256(authenticatorData ‖ SHA256(clientData)); Apple signs it with ES256,
	// so the signed digest is SHA256(nonce).
	cd := sha256.Sum256(clientData)
	nonce := sha256.Sum256(append(append([]byte{}, rawAuth...), cd[:]...))
	digest := sha256.Sum256(nonce[:])
	if !ecdsa.VerifyASN1(pub, digest[:], sig) {
		return 0, attestError("signature")
	}
	if auth.counter <= stored {
		return 0, attestError("counter")
	}
	return auth.counter, nil
}

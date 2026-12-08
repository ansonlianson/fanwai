package main

import (
	"bytes"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/asn1"
	"encoding/base64"
	"encoding/binary"
	"errors"
	"math/big"
	"testing"
	"time"
)

// Apple's own example, from "Attestation Object Validation Guide" (DeviceCheck documentation,
// fetched 2026-12-08). Its App ID is not ours, its clientDataHash is the raw challenge bytes, and
// its leaf certificate is valid 2026-04-20 18:13 to 2026-04-23 18:13 UTC.
const (
	appleSampleAppID     = "1234567890.com.example.myapp"
	appleSampleKeyID     = "zgSY9YSD+7TaDXssY6WlOPVS1K3Lmk+pFhlcSWE+ZV0="
	appleSampleChallenge = "example_server_challenge"
	appleSampleObject    = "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"
)

var appleSampleTime = time.Date(2026, 4, 21, 18, 13, 12, 0, time.UTC)

func mustB64(t *testing.T, s string) []byte {
	t.Helper()
	b, err := base64.StdEncoding.DecodeString(s)
	if err != nil {
		t.Fatal(err)
	}
	return b
}

func reason(err error) string {
	var r attestError
	if errors.As(err, &r) {
		return string(r)
	}
	if err == nil {
		return ""
	}
	return err.Error()
}

func TestAppleSampleAttestationPassesWithItsOwnAppID(t *testing.T) {
	object, keyID := mustB64(t, appleSampleObject), mustB64(t, appleSampleKeyID)
	cdh := []byte(appleSampleChallenge)
	res, err := verifyAttestation(object, keyID, cdh, appleSampleAppID, appleAttestRoots(), appleSampleTime)
	if err != nil {
		t.Fatalf("Apple's sample rejected: %v", err)
	}
	if res.Environment != "production" || res.Category != "1" || res.BundleVersion != "1" || len(res.PublicKey) != 65 || len(res.Receipt) == 0 {
		t.Fatalf("read %+v", res)
	}
	sum := sha256.Sum256(res.PublicKey)
	if !bytes.Equal(sum[:], keyID) {
		t.Fatal("public key is not the key id")
	}
	cases := []struct {
		name, want string
		appID      string
		cdh        []byte
		keyID      []byte
		now        time.Time
		roots      *x509.CertPool
	}{
		{"番外's App ID is not the sample's", "app id", defaultAppID, cdh, keyID, appleSampleTime, appleAttestRoots()},
		{"another challenge", "nonce", appleSampleAppID, []byte("another_challenge"), keyID, appleSampleTime, appleAttestRoots()},
		{"another key id", "key id", appleSampleAppID, cdh, make([]byte, 32), appleSampleTime, appleAttestRoots()},
		{"leaf expired", "certificate", appleSampleAppID, cdh, keyID, appleSampleTime.AddDate(0, 0, 5), appleAttestRoots()},
		{"not Apple's root", "certificate", appleSampleAppID, cdh, keyID, appleSampleTime, x509.NewCertPool()},
	}
	for _, c := range cases {
		_, err := verifyAttestation(object, c.keyID, c.cdh, c.appID, c.roots, c.now)
		if reason(err) != c.want {
			t.Errorf("%s: got %q, want %q", c.name, reason(err), c.want)
		}
	}
	// A truncated or padded object is not an attestation.
	if _, err := verifyAttestation(object[:len(object)-1], keyID, cdh, appleSampleAppID, appleAttestRoots(), appleSampleTime); reason(err) != "format" {
		t.Errorf("truncated: %v", err)
	}
	if _, err := verifyAttestation(append(append([]byte{}, object...), 0), keyID, cdh, appleSampleAppID, appleAttestRoots(), appleSampleTime); reason(err) != "format" {
		t.Errorf("trailing byte: %v", err)
	}
}

func TestCBORReader(t *testing.T) {
	v, n, err := cborDecode(cborEncode(cborMap{{"a", 1}, {int64(-2), []byte{1, 2}}, {uint64(3), []any{"x", true, nil, -300, 70000, int64(1) << 40}}}))
	m, _ := v.(map[any]any)
	if err != nil || m == nil || n == 0 || m["a"] != uint64(1) || !bytes.Equal(m[int64(-2)].([]byte), []byte{1, 2}) {
		t.Fatalf("decoded %#v %v", v, err)
	}
	list := m[uint64(3)].([]any)
	if list[0] != "x" || list[1] != true || list[2] != nil || list[3] != int64(-300) || list[4] != uint64(70000) || list[5] != uint64(1<<40) {
		t.Fatalf("list %#v", list)
	}
	bad := map[string][]byte{
		"empty":            {},
		"truncated bytes":  {0x45, 1, 2},
		"truncated head":   {0x19, 1},
		"indefinite":       {0x5f, 0x41, 1, 0xff},
		"duplicate key":    {0xa2, 0x61, 'a', 1, 0x61, 'a', 2},
		"byte-string key":  {0xa1, 0x41, 1, 1},
		"huge array":       {0x9b, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff},
		"huge map":         {0xbb, 0, 0, 0, 0, 0xff, 0xff, 0xff, 0xff},
		"float":            {0xfa, 0, 0, 0, 0},
		"too deep":         bytes.Repeat([]byte{0x81}, 40),
		"negative too big": {0x3b, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff},
	}
	for name, data := range bad {
		if _, _, err := cborDecode(data); err == nil {
			t.Errorf("%s accepted", name)
		}
	}
	// A tag is read through to its value.
	if v, _, err := cborDecode([]byte{0xc1, 0x1a, 0, 0, 0, 5}); err != nil || v != uint64(5) {
		t.Errorf("tag: %v %v", v, err)
	}
}

// ---------- a synthetic App Attest CA, for every rule and for the endpoints ----------

type attestKit struct {
	roots     *x509.CertPool
	interCert *x509.Certificate
	interKey  *ecdsa.PrivateKey
}

type attestOptions struct {
	appID       string
	counter     uint32
	aaguid      string
	nonce       []byte // overrides the correct nonce in the certificate
	credID      []byte // overrides the credential id in authData
	notAfter    time.Time
	extensions  cborMap
	skipCOSEKey bool
	reuse       *ecdsa.PrivateKey // attest an existing key again
}

func newAttestKit(t *testing.T) *attestKit {
	t.Helper()
	rootKey, _ := ecdsa.GenerateKey(elliptic.P384(), rand.Reader)
	interKey, _ := ecdsa.GenerateKey(elliptic.P384(), rand.Reader)
	now := time.Now()
	rootTmpl := &x509.Certificate{SerialNumber: big.NewInt(1), Subject: pkix.Name{CommonName: "Test App Attestation Root CA"},
		NotBefore: now.Add(-time.Hour), NotAfter: now.AddDate(10, 0, 0), IsCA: true, BasicConstraintsValid: true, KeyUsage: x509.KeyUsageCertSign}
	rootDER, err := x509.CreateCertificate(rand.Reader, rootTmpl, rootTmpl, &rootKey.PublicKey, rootKey)
	if err != nil {
		t.Fatal(err)
	}
	root, _ := x509.ParseCertificate(rootDER)
	interTmpl := &x509.Certificate{SerialNumber: big.NewInt(2), Subject: pkix.Name{CommonName: "Test App Attestation CA 1"},
		NotBefore: now.Add(-time.Hour), NotAfter: now.AddDate(5, 0, 0), IsCA: true, BasicConstraintsValid: true, MaxPathLenZero: true, KeyUsage: x509.KeyUsageCertSign}
	interDER, err := x509.CreateCertificate(rand.Reader, interTmpl, root, &interKey.PublicKey, rootKey)
	if err != nil {
		t.Fatal(err)
	}
	inter, _ := x509.ParseCertificate(interDER)
	pool := x509.NewCertPool()
	pool.AddCert(root)
	return &attestKit{roots: pool, interCert: inter, interKey: interKey}
}

func p256Point(pub *ecdsa.PublicKey) []byte {
	k, _ := pub.ECDH()
	return k.Bytes()
}

// What DCAppAttestService.attestKey hands the app: a key id and an attestation object.
func (k *attestKit) attest(t *testing.T, clientDataHash []byte, o attestOptions) (keyID []byte, object []byte, key *ecdsa.PrivateKey) {
	t.Helper()
	if o.appID == "" {
		o.appID = defaultAppID
	}
	if o.aaguid == "" {
		o.aaguid = aaguidProduction
	}
	key, _ = ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if o.reuse != nil {
		key = o.reuse
	}
	point := p256Point(&key.PublicKey)
	sum := sha256.Sum256(point)
	keyID = sum[:]
	credID := keyID
	if o.credID != nil {
		credID = o.credID
	}
	rp := sha256.Sum256([]byte(o.appID))
	auth := append([]byte{}, rp[:]...)
	auth = append(auth, 0x40)
	auth = binary.BigEndian.AppendUint32(auth, o.counter)
	auth = append(auth, o.aaguid...)
	auth = binary.BigEndian.AppendUint16(auth, uint16(len(credID)))
	auth = append(auth, credID...)
	if !o.skipCOSEKey {
		auth = append(auth, cborEncode(cborMap{{1, 2}, {3, -7}, {-1, 1}, {-2, point[1:33]}, {-3, point[33:]}})...)
	}
	if o.extensions != nil {
		auth = append(auth, cborEncode(o.extensions)...)
	}
	nonce := sha256.Sum256(append(append([]byte{}, auth...), clientDataHash...))
	value := nonce[:]
	if o.nonce != nil {
		value = o.nonce
	}
	ext, _ := asn1.Marshal(struct {
		Nonce []byte `asn1:"tag:1,explicit"`
	}{value})
	notAfter := o.notAfter
	if notAfter.IsZero() {
		notAfter = time.Now().AddDate(0, 0, 3)
	}
	leafTmpl := &x509.Certificate{SerialNumber: big.NewInt(time.Now().UnixNano()), Subject: pkix.Name{CommonName: "leaf"},
		NotBefore: time.Now().Add(-time.Hour), NotAfter: notAfter, KeyUsage: x509.KeyUsageDigitalSignature,
		ExtraExtensions: []pkix.Extension{{Id: oidAppAttestNonce, Value: ext}}}
	leafDER, err := x509.CreateCertificate(rand.Reader, leafTmpl, k.interCert, &key.PublicKey, k.interKey)
	if err != nil {
		t.Fatal(err)
	}
	object = cborEncode(cborMap{{"fmt", "apple-appattest"},
		{"attStmt", cborMap{{"x5c", []any{leafDER, k.interCert.Raw}}, {"receipt", []byte("test receipt")}}},
		{"authData", auth}})
	return keyID, object, key
}

// What generateAssertion hands the app.
func assertion(t *testing.T, key *ecdsa.PrivateKey, appID string, counter uint32, clientData []byte) []byte {
	t.Helper()
	rp := sha256.Sum256([]byte(appID))
	auth := append(append([]byte{}, rp[:]...), 0x00)
	auth = binary.BigEndian.AppendUint32(auth, counter)
	cd := sha256.Sum256(clientData)
	nonce := sha256.Sum256(append(append([]byte{}, auth...), cd[:]...))
	digest := sha256.Sum256(nonce[:])
	sig, err := ecdsa.SignASN1(rand.Reader, key, digest[:])
	if err != nil {
		t.Fatal(err)
	}
	return cborEncode(cborMap{{"signature", sig}, {"authenticatorData", auth}})
}

func TestEveryAttestationRule(t *testing.T) {
	kit := newAttestKit(t)
	cdh := sha256.Sum256([]byte("challenge"))
	now := time.Now()
	keyID, object, _ := kit.attest(t, cdh[:], attestOptions{extensions: cborMap{{"apple_validation_category_01", []byte{2, 0, 0, 0}}, {"apple_bundle_version_01", "89"}}})
	res, err := verifyAttestation(object, keyID, cdh[:], defaultAppID, kit.roots, now)
	if err != nil || res.Environment != "production" || res.Category != "2" || res.BundleVersion != "89" || string(res.Receipt) != "test receipt" {
		t.Fatalf("good attestation: %+v %v", res, err)
	}
	if _, err := verifyAttestation(object, keyID, cdh[:], defaultAppID, appleAttestRoots(), now); reason(err) != "certificate" {
		t.Errorf("a chain not ending at Apple's root: %v", err)
	}
	keyID, object, _ = kit.attest(t, cdh[:], attestOptions{aaguid: aaguidDevelopment, extensions: cborMap{{"apple_validation_category_01", 3}}})
	if res, err := verifyAttestation(object, keyID, cdh[:], defaultAppID, kit.roots, now); err != nil || res.Environment != "development" || res.Category != "3" {
		t.Errorf("development: %+v %v", res, err)
	}
	keyID, object, _ = kit.attest(t, cdh[:], attestOptions{skipCOSEKey: false})
	other := sha256.Sum256([]byte("another challenge"))
	if _, err := verifyAttestation(object, keyID, other[:], defaultAppID, kit.roots, now); reason(err) != "nonce" {
		t.Errorf("other challenge: %v", err)
	}
	for name, c := range map[string]struct {
		o    attestOptions
		want string
	}{
		"GitHub build, another App ID": {attestOptions{appID: "ABCDE12345.com.someone.fanwai"}, "app id"},
		"used counter":                 {attestOptions{counter: 1}, "counter"},
		"unknown aaguid":               {attestOptions{aaguid: "something-else16"}, "environment"},
		"nonce in certificate":         {attestOptions{nonce: make([]byte, 32)}, "nonce"},
		"credential id":                {attestOptions{credID: make([]byte, 32)}, "key id"},
		"expired leaf":                 {attestOptions{notAfter: now.Add(-time.Minute)}, "certificate"},
	} {
		keyID, object, _ := kit.attest(t, cdh[:], c.o)
		if _, err := verifyAttestation(object, keyID, cdh[:], defaultAppID, kit.roots, now); reason(err) != c.want {
			t.Errorf("%s: got %q, want %q", name, reason(err), c.want)
		}
	}
	// The key id the app sends must be the certificate's key.
	_, object, _ = kit.attest(t, cdh[:], attestOptions{})
	wrong := sha256.Sum256([]byte("not this key"))
	if _, err := verifyAttestation(object, wrong[:], cdh[:], defaultAppID, kit.roots, now); reason(err) != "key id" {
		t.Errorf("key id: %v", err)
	}
	// Wrong fmt.
	bad := cborEncode(cborMap{{"fmt", "packed"}, {"attStmt", cborMap{}}, {"authData", []byte{1}}})
	if _, err := verifyAttestation(bad, keyID, cdh[:], defaultAppID, kit.roots, now); reason(err) != "format" {
		t.Errorf("fmt: %v", err)
	}
}

func TestAssertionSignatureAppIDAndCounter(t *testing.T) {
	key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	point := p256Point(&key.PublicKey)
	clientData := []byte(`{"challenge":"c","keyId":"k"}`)
	got, err := verifyAssertion(assertion(t, key, defaultAppID, 5, clientData), clientData, defaultAppID, point, 4)
	if err != nil || got != 5 {
		t.Fatalf("good assertion: %d %v", got, err)
	}
	if _, err := verifyAssertion(assertion(t, key, defaultAppID, 5, clientData), clientData, defaultAppID, point, 5); reason(err) != "counter" {
		t.Errorf("replayed counter: %v", err)
	}
	if _, err := verifyAssertion(assertion(t, key, defaultAppID, 6, clientData), []byte(`{"challenge":"other"}`), defaultAppID, point, 0); reason(err) != "signature" {
		t.Errorf("other client data: %v", err)
	}
	if _, err := verifyAssertion(assertion(t, key, "ABCDE12345.com.someone.fanwai", 6, clientData), clientData, defaultAppID, point, 0); reason(err) != "app id" {
		t.Errorf("other app: %v", err)
	}
	stranger, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if _, err := verifyAssertion(assertion(t, stranger, defaultAppID, 6, clientData), clientData, defaultAppID, point, 0); reason(err) != "signature" {
		t.Errorf("another key: %v", err)
	}
	if _, err := verifyAssertion([]byte{0xa0}, clientData, defaultAppID, point, 0); reason(err) != "format" {
		t.Errorf("empty map: %v", err)
	}
}

// ---------- a CBOR writer, for tests only ----------

type cborKV struct {
	k, v any
}
type cborMap []cborKV

func cborEncode(v any) []byte {
	var b bytes.Buffer
	head := func(major byte, n uint64) {
		switch {
		case n < 24:
			b.WriteByte(major<<5 | byte(n))
		case n < 1<<8:
			b.WriteByte(major<<5 | 24)
			b.WriteByte(byte(n))
		case n < 1<<16:
			b.WriteByte(major<<5 | 25)
			b.Write(binary.BigEndian.AppendUint16(nil, uint16(n)))
		case n < 1<<32:
			b.WriteByte(major<<5 | 26)
			b.Write(binary.BigEndian.AppendUint32(nil, uint32(n)))
		default:
			b.WriteByte(major<<5 | 27)
			b.Write(binary.BigEndian.AppendUint64(nil, n))
		}
	}
	var enc func(v any)
	enc = func(v any) {
		switch x := v.(type) {
		case int:
			enc(int64(x))
		case int64:
			if x >= 0 {
				head(0, uint64(x))
			} else {
				head(1, uint64(-1-x))
			}
		case uint64:
			head(0, x)
		case bool:
			if x {
				b.WriteByte(0xf5)
			} else {
				b.WriteByte(0xf4)
			}
		case nil:
			b.WriteByte(0xf6)
		case []byte:
			head(2, uint64(len(x)))
			b.Write(x)
		case string:
			head(3, uint64(len(x)))
			b.WriteString(x)
		case []any:
			head(4, uint64(len(x)))
			for _, item := range x {
				enc(item)
			}
		case cborMap:
			head(5, uint64(len(x)))
			for _, kv := range x {
				enc(kv.k)
				enc(kv.v)
			}
		default:
			panic("cbor: unsupported test value")
		}
	}
	enc(v)
	return b.Bytes()
}

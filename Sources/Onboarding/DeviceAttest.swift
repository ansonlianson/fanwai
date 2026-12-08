import CryptoKit
import DeviceCheck
import Foundation
import Security

/// Which lookup services this build offers (0.5.68, Design/review/GitHub-20261208/claude/CONTRACT.md 「App rules」).
/// 番外's own service needs an App Attest key for anson's App ID, so only the official build on a device
/// offers it; a DEBUG simulator build offers it with a developer pass in `FANWAI_DEV_PASS`. Every build
/// offers the reader's own DeepSeek / OpenAI / Responses service.
enum OfficialService {
    nonisolated static let bundleID = "xyz.fanwai.app"
    nonisolated static var offered: Bool {
        offered(bundleID: Bundle.main.bundleIdentifier, simulator: isSimulator, developerPass: developerPass, reviewing: reviewing)
    }
    nonisolated static func offered(bundleID: String?, simulator: Bool, developerPass: String?, reviewing: Bool = false) -> Bool {
        guard bundleID == Self.bundleID else { return false }
        return !simulator || developerPass != nil || reviewing
    }
    nonisolated static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }
    /// DEBUG simulator only: the developer pass (`fwd_…`), sent as it is instead of an attested session.
    nonisolated static var developerPass: String? {
        #if DEBUG && targetEnvironment(simulator)
        let value = ProcessInfo.processInfo.environment["FANWAI_DEV_PASS"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.hasPrefix(TrialAccess.developerPrefix) ? value : nil
        #else
        return nil
        #endif
    }
    /// DEBUG simulator review launches that stand in for the official build (a pass held in memory, the live relay check).
    nonisolated private static var reviewing: Bool {
        #if DEBUG && targetEnvironment(simulator)
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("--ui-official-service") || arguments.contains("--ui-trial-live")
            || arguments.contains { $0.hasPrefix("--ui-trial-pass=") }
        #else
        return false
        #endif
    }
}

/// DCAppAttestService, behind a protocol so tests can stand in for the Secure Enclave and Apple.
protocol AppAttesting: Sendable {
    var isSupported: Bool { get }
    func generateKey() async throws -> String
    func attestKey(_ keyID: String, clientDataHash: Data) async throws -> Data
    func generateAssertion(_ keyID: String, clientDataHash: Data) async throws -> Data
}

struct SystemAppAttest: AppAttesting {
    var isSupported: Bool { DCAppAttestService.shared.isSupported }
    func generateKey() async throws -> String { try await Self.mapped { try await DCAppAttestService.shared.generateKey() } }
    func attestKey(_ keyID: String, clientDataHash: Data) async throws -> Data {
        try await Self.mapped { try await DCAppAttestService.shared.attestKey(keyID, clientDataHash: clientDataHash) }
    }
    func generateAssertion(_ keyID: String, clientDataHash: Data) async throws -> Data {
        try await Self.mapped { try await DCAppAttestService.shared.generateAssertion(keyID, clientDataHash: clientDataHash) }
    }
    private static func mapped<T: Sendable>(_ body: () async throws -> T) async throws -> T {
        do { return try await body() }
        catch let error as DCError where error.code == .invalidKey { throw DeviceAttest.Failure.invalidKey }
        catch let error as DCError where error.code == .serverUnavailable { throw DeviceAttest.Failure.appleUnavailable }
    }
}

/// The relay's answer to register and refresh.
struct DeviceAttestSession: Codable, Equatable, Sendable {
    let token: String
    let expiresAt: Date
    let usageID: String?
    let exempt: Bool
    /// The App Attest key this session was issued to (the key is registered once a session exists for it).
    let keyID: String
}

protocol DeviceAttestStore: Sendable {
    func keyID() -> String?
    func setKeyID(_ value: String?)
    func session() -> DeviceAttestSession?
    func setSession(_ value: DeviceAttestSession?)
}

/// Keychain, next to the open-access credential: service of TrialAccess, account `attest-key.v1` (CONTRACT),
/// the session JSON in `attest-session.v1`. This device only, readable after the first unlock.
struct KeychainAttestStore: DeviceAttestStore {
    var service = TrialAccess.keychainService
    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: false]
    }
    private func read(_ account: String) -> Data? {
        var q = query(account); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }
    private func write(_ data: Data?, account: String) {
        SecItemDelete(query(account) as CFDictionary)
        guard let data else { return }
        var q = query(account)
        q[kSecValueData as String] = data; q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
    func keyID() -> String? { read("attest-key.v1").flatMap { String(data: $0, encoding: .utf8) } }
    func setKeyID(_ value: String?) { write(value.map { Data($0.utf8) }, account: "attest-key.v1") }
    func session() -> DeviceAttestSession? { read("attest-session.v1").flatMap { try? JSONDecoder().decode(DeviceAttestSession.self, from: $0) } }
    func setSession(_ value: DeviceAttestSession?) { write(value.flatMap { try? JSONEncoder().encode($0) }, account: "attest-session.v1") }
}

final class MemoryAttestStore: DeviceAttestStore, @unchecked Sendable {
    private let lock = NSLock()
    private var key: String?
    private var stored: DeviceAttestSession?
    init(keyID: String? = nil, session: DeviceAttestSession? = nil) { key = keyID; stored = session }
    func keyID() -> String? { lock.withLock { key } }
    func setKeyID(_ value: String?) { lock.withLock { key = value } }
    func session() -> DeviceAttestSession? { lock.withLock { stored } }
    func setSession(_ value: DeviceAttestSession?) { lock.withLock { stored = value } }
}

/// The official build's credential for the relay (CONTRACT 0.5.68): an App Attest key registered once
/// (`/v1/device/challenge` → `attestKey` → `/v1/device/register`, carrying the old `fwt_` credential so
/// the usage number stays), then a 24-hour `fws_` session renewed with `generateAssertion`
/// (`/v1/device/refresh`) when less than an hour is left or the relay says it has expired. Callers that
/// arrive while a registration or renewal is under way wait for that one.
actor DeviceAttest {
    enum Failure: Error, Equatable { case invalidKey, appleUnavailable }
    enum Outcome: Equatable, Sendable {
        case granted(DeviceAttestSession)
        /// No App Attest on this device (simulator, old hardware): use the open-access credential.
        case unsupported
        /// Apple or the relay refused (two keys at most): use the open-access credential while the relay still takes it.
        case failed
        /// No answer from Apple or the relay; try again later with the same key.
        case offline
    }
    typealias Loader = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    static let shared = DeviceAttest()
    /// A session is renewed when less than this is left.
    static let renewalMargin: TimeInterval = 3600

    private let attest: any AppAttesting
    private let store: any DeviceAttestStore
    private let load: Loader
    private let now: @Sendable () -> Date
    private let relay: String
    private let build: String
    private var current: DeviceAttestSession?
    private var loaded = false
    private var legacy: String?
    private var inFlight: Task<Outcome, Never>?
    private var observer: (@Sendable (DeviceAttestSession) async -> Void)?

    init(attest: any AppAttesting = SystemAppAttest(), store: any DeviceAttestStore = KeychainAttestStore(),
         relay: String = TrialAccess.relay, build: String = DeviceAttest.currentBuild,
         now: @escaping @Sendable () -> Date = { Date() }, load: @escaping Loader = DeviceAttest.network) {
        self.attest = attest; self.store = store; self.relay = relay; self.build = build; self.now = now; self.load = load
    }

    nonisolated static var currentBuild: String {
        let info = Bundle.main.infoDictionary
        return (info?["CFBundleShortVersionString"] as? String ?? "") + "(" + (info?["CFBundleVersion"] as? String ?? "") + ")"
    }
    nonisolated static let network: Loader = { request in
        let (data, response) = try await TrialAccess.plainSession.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }

    /// Told about every new session (TrialAccess keeps a copy for its synchronous readers).
    func observe(_ handler: @escaping @Sendable (DeviceAttestSession) async -> Void) { observer = handler }

    /// The cached session while it has more than an hour left; otherwise a renewed or newly registered one.
    func obtain(legacy credential: String?) async -> Outcome {
        if let credential, credential.hasPrefix(TrialAccess.tokenPrefix) { legacy = credential }
        if let session = cached(), remaining(session) > Self.renewalMargin { return .granted(session) }
        let outcome = await joined(force: false)
        if case .granted = outcome { return outcome }
        // A renewal that did not go through leaves the session it had, while it lasts.
        if let session = cached(), remaining(session) > 60 { return .granted(session) }
        return outcome
    }

    /// The token to send now. Nil when there is no session (the request keeps what it carries).
    func currentToken() async -> String? {
        guard let session = cached() else { return nil }
        if remaining(session) > Self.renewalMargin { return session.token }
        if case .granted(let fresh) = await joined(force: false) { return fresh.token }
        return remaining(session) > 0 ? session.token : nil
    }

    /// The relay answered 401 `token_expired` for `expired`: a new session, unless another request already got one.
    func renew(expired: String) async -> String? {
        if let session = cached(), session.token != expired, remaining(session) > 0 { return session.token }
        var outcome = await joined(force: true)
        if case .granted(let session) = outcome, session.token == expired { outcome = await joined(force: true) }
        if case .granted(let session) = outcome, session.token != expired { return session.token }
        return nil
    }

    // MARK: One registration or renewal at a time

    private func joined(force: Bool) async -> Outcome {
        if let inFlight { return await inFlight.value }
        let task = Task { await self.establish(force: force) }
        inFlight = task
        let outcome = await task.value
        inFlight = nil
        return outcome
    }

    private func cached() -> DeviceAttestSession? {
        if !loaded { current = store.session(); loaded = true }
        return current
    }
    private func remaining(_ session: DeviceAttestSession) -> TimeInterval { session.expiresAt.timeIntervalSince(now()) }

    private func establish(force: Bool) async -> Outcome {
        if !force, let session = cached(), remaining(session) > Self.renewalMargin { return .granted(session) }
        guard attest.isSupported else { return .unsupported }
        if let key = store.keyID(), cached()?.keyID == key {
            switch await refresh(key: key) {
            case .granted(let session): return .granted(session)
            case .offline: return .offline
            case .failed: return .failed
            case .unknownKey:
                // DCError.invalidKey, or the relay no longer knows the key: a new key, registered again.
                store.setKeyID(nil); store.setSession(nil); current = nil
            }
        }
        return await register()
    }

    private enum Step { case granted(DeviceAttestSession), unknownKey, offline, failed }

    private func refresh(key: String) async -> Step {
        let challenge: String
        switch await fetchChallenge() {
        case .challenge(let value): challenge = value
        case .offline: return .offline
        case .failed: return .failed
        }
        guard let clientData = try? JSONSerialization.data(withJSONObject: ["challenge": challenge, "keyId": key],
                                                           options: [.sortedKeys, .withoutEscapingSlashes]) else { return .failed }
        let assertion: Data
        do { assertion = try await attest.generateAssertion(key, clientDataHash: Data(SHA256.hash(data: clientData))) }
        catch Failure.invalidKey { return .unknownKey }
        catch Failure.appleUnavailable { return .offline }
        catch { return .failed }
        switch await post("/v1/device/refresh", ["keyId": key, "challenge": challenge,
                                                 "clientData": clientData.base64EncodedString(), "assertion": assertion.base64EncodedString()]) {
        case .reply(200, let data):
            guard let session = Self.session(data, keyID: key) else { return .failed }
            await issue(session)
            return .granted(session)
        case .reply(404, _): return .unknownKey
        case .reply: return .failed
        case .offline: return .offline
        }
    }

    /// At most two keys per attempt: a key Apple calls invalid, or one the relay says is taken, is replaced once.
    private func register() async -> Outcome {
        var key = store.keyID()
        for _ in 0..<2 {
            if key == nil {
                do { key = try await attest.generateKey(); store.setKeyID(key) }
                catch { return .failed }
            }
            guard let keyID = key else { return .failed }
            let challenge: String
            switch await fetchChallenge() {
            case .challenge(let value): challenge = value
            case .offline: return .offline
            case .failed: return .failed
            }
            let attestation: Data
            do { attestation = try await attest.attestKey(keyID, clientDataHash: Data(SHA256.hash(data: Data(challenge.utf8)))) }
            catch Failure.invalidKey { store.setKeyID(nil); key = nil; continue }
            // Apple asks to try again later with the same key.
            catch Failure.appleUnavailable { return .offline }
            catch { store.setKeyID(nil); return .failed }
            var body: [String: Any] = ["keyId": keyID, "attestation": attestation.base64EncodedString(), "challenge": challenge, "build": build]
            if let legacy { body["legacyToken"] = legacy }
            switch await post("/v1/device/register", body) {
            case .reply(200, let data):
                guard let session = Self.session(data, keyID: keyID) else { return .failed }
                await issue(session)
                return .granted(session)
            case .reply(409, _): store.setKeyID(nil); key = nil; continue
            case .reply(403, _): store.setKeyID(nil); return .failed
            case .reply: return .failed
            case .offline: return .offline
            }
        }
        return .failed
    }

    private func issue(_ session: DeviceAttestSession) async {
        current = session; loaded = true
        store.setSession(session)
        await observer?(session)
    }

    // MARK: HTTP

    private enum Reply { case reply(Int, Data), offline }
    private enum Fetched { case challenge(String), offline, failed }

    private func fetchChallenge() async -> Fetched {
        switch await post("/v1/device/challenge", [:]) {
        case .reply(200, let data):
            struct Challenge: Decodable { let challenge: String }
            guard let value = try? JSONDecoder().decode(Challenge.self, from: data).challenge, !value.isEmpty, value.count <= 128 else { return .failed }
            return .challenge(value)
        case .reply: return .failed
        case .offline: return .offline
        }
    }

    private func post(_ path: String, _ body: [String: Any]) async -> Reply {
        guard let url = URL(string: relay + path), let payload = try? JSONSerialization.data(withJSONObject: body) else { return .offline }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "POST"; request.httpBody = payload
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        guard let (data, response) = try? await load(request) else { return .offline }
        return .reply(response.statusCode, data)
    }

    private static func session(_ data: Data, keyID: String) -> DeviceAttestSession? {
        struct Grant: Decodable { let token: String; let expiresAt: String; let usageID: String?; let exempt: Bool? }
        guard let grant = try? JSONDecoder().decode(Grant.self, from: data), grant.token.hasPrefix(TrialAccess.sessionPrefix),
              let expires = ISO8601DateFormatter().date(from: grant.expiresAt) else { return nil }
        return .init(token: grant.token, expiresAt: expires, usageID: grant.usageID, exempt: grant.exempt == true, keyID: keyID)
    }
}

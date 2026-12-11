import Foundation
import Observation
import Security

/// Official access is provisioned automatically. 0.5.68: the official build registers an App Attest key
/// (DeviceAttest) and sends a 24-hour `fws_` session; a DEBUG simulator sends the developer pass
/// (`fwd_`); the 0.5.67 open-access credential (`fwt_`, random, in the Keychain) is the fallback while the
/// relay still accepts it. Its public support number is independent from authentication and U26/U30 identities.
/// Old code APIs remain for older releases; there is no song quota in the open path.
@MainActor @Observable final class TrialAccess {
    static let shared = TrialAccess()
    /// No pass at all: what a settings object made for a test or a tool sees, whatever is in the keychain.
    static let none = TrialAccess(token: nil, total: 0, used: 0, defaults: UserDefaults(suiteName: "Pianwai.Trial.None") ?? .standard)
    nonisolated static let relay = "https://api.fanwai.xyz"
    nonisolated static let relayHost = "api.fanwai.xyz"
    /// The 0.5.67 open-access credential (and the old 体验码 pass).
    nonisolated static let tokenPrefix = "fwt_"
    /// An attested installation's session (CONTRACT 0.5.68), and a developer pass.
    nonisolated static let sessionPrefix = "fws_"
    nonisolated static let developerPrefix = "fwd_"
    /// Every credential the relay takes: requests carrying one go to the relay, never to DeepSeek.
    nonisolated static let passPrefixes = [sessionPrefix, developerPrefix, tokenPrefix]
    nonisolated static let keychainService = "com.anson.pianwai.trial.v1"

    enum Redeemed: Equatable { case ok, notFound, tooManyDevices, disabled, tooManyAttempts, unreachable }

    private(set) var token: String?
    private(set) var total: Int
    private(set) var used: Int
    private(set) var unlimited = false
    private(set) var publicUsageID: String?
    private(set) var connecting = false
    /// The relay answered 426: this build is past the transition and has to be updated from TestFlight.
    private(set) var updateRequired = false
    @ObservationIgnored private var connection: Task<Bool, Never>?
    @ObservationIgnored private var pendingCredential: String?
    @ObservationIgnored private let automatic: Bool
    /// This build may use 番外's own service (OfficialService.offered, fixed for the launch).
    @ObservationIgnored private let official: Bool
    /// A credential the relay accepted in this launch.
    @ObservationIgnored private var settled = false
    @ObservationIgnored private let attest: DeviceAttest
    /// The relay's own switch, and this pass's.
    private(set) var enabled = true
    private(set) var dailyCapReached = false
    /// What the relay last said about codes being accepted at all (nil: not asked yet, or unreachable).
    private(set) var serviceOpen: Bool?
    /// The default model per service, when the relay names one (a service renames its models now and then).
    private(set) var defaultModels: [String: String] = [:]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let load: StoryModelHTTP.Loader
    @ObservationIgnored private let keychain: Bool
    nonisolated private static let service = keychainService
    nonisolated private static let account = "pass"

    var hasPass: Bool { token != nil }
    var remaining: Int { max(0, total - used) }
    /// A new lookup may start on the pass.
    var usable: Bool { hasPass && (unlimited || remaining > 0) && enabled && (unlimited || !dailyCapReached) }
    /// The code entry is shown: the relay has not said it is closed.
    var offered: Bool { serviceOpen != false }

    init(defaults: UserDefaults = .standard, session: URLSession = TrialAccess.plainSession, arguments: [String] = ProcessInfo.processInfo.arguments,
         attest: DeviceAttest = .shared) {
        self.defaults = defaults; self.load = Self.loader(session); self.attest = attest
        var stored: String? = nil, usesKeychain = true
        #if DEBUG && targetEnvironment(simulator)
        // Review: a pass that exists only in this launch, 「--ui-trial-pass=<remaining>/<total>」; nothing is sent.
        if let raw = arguments.first(where: { $0.hasPrefix("--ui-trial-pass=") }) {
            let parts = raw.dropFirst("--ui-trial-pass=".count).split(separator: "/").compactMap { Int($0) }
            if parts.count == 2 {
                defaults.set(parts[1], forKey: "trial.total.v2"); defaults.set(parts[1] - parts[0], forKey: "trial.used.v2")
                stored = Self.tokenPrefix + "review"
            }
            usesKeychain = false
        } else if arguments.contains("--ui-isolate-data") && !arguments.contains("--ui-trial-live") {
            if arguments.contains("--ui-reset") { defaults.removeObject(forKey: "trial.total.v2"); defaults.removeObject(forKey: "trial.used.v2") }
            usesKeychain = false
        } else if arguments.contains("--ui-reset") { Self.store(nil) }
        #endif
        keychain = usesKeychain
        automatic = usesKeychain
        official = OfficialService.offered
        // A build without 番外's service (GitHub, a simulator without a developer pass) starts with no credential.
        let live = usesKeychain && official
        token = stored ?? (live ? Self.savedCredential(defaults: defaults) : nil)
        total = defaults.integer(forKey: "trial.total.v2")
        used = defaults.integer(forKey: "trial.used.v2")
        unlimited = token != nil && usesKeychain
        publicUsageID = live ? Self.safePublicID(defaults.string(forKey: "access.usageID.v1")) : nil
        #if DEBUG && targetEnvironment(simulator)
        // Review: the 使用编号 row of 设置, 「--ui-usage-id=FWU-…」.
        if let raw = arguments.first(where: { $0.hasPrefix("--ui-usage-id=") }) {
            publicUsageID = Self.safePublicID(String(raw.dropFirst("--ui-usage-id=".count)))
        }
        #endif
        if live { observeSessions() }
    }

    /// A pass held in memory only, for tests and review: nothing is read from or written to the keychain.
    init(token: String?, total: Int, used: Int, defaults: UserDefaults, session: URLSession = TrialAccess.plainSession, automatic: Bool = false,
         official: Bool = OfficialService.offered, attest: DeviceAttest = .shared, load: StoryModelHTTP.Loader? = nil) {
        self.defaults = defaults; self.load = load ?? Self.loader(session); keychain = false
        self.automatic = automatic; self.official = official; self.attest = attest
        self.token = token; self.total = total; self.used = used
        if automatic && official { observeSessions() }
    }

    /// What to send before this launch has asked the relay: the developer pass, a session that has not
    /// expired, then the open-access credential.
    private static func savedCredential(defaults: UserDefaults) -> String? {
        if let pass = OfficialService.developerPass { return pass }
        if let session = KeychainAttestStore().session(), session.expiresAt > Date() { return session.token }
        return defaults.bool(forKey: "access.connected.v1") ? openCredential(createIfMissing: false) : nil
    }
    private func observeSessions() {
        let attest = self.attest
        let handler: @Sendable (DeviceAttestSession) async -> Void = { [weak self] session in await self?.adopt(session) }
        Task { await attest.observe(handler) }
    }
    /// A session from DeviceAttest: registration, or a renewal made by any relay request.
    func adopt(_ session: DeviceAttestSession) {
        token = session.token; unlimited = true; updateRequired = false; settled = true
        defaults.set(true, forKey: "access.connected.v1")
        if let id = Self.safePublicID(session.usageID) { publicUsageID = id; defaults.set(id, forKey: "access.usageID.v1") }
    }
    func noteUpdateRequired() { updateRequired = true }

    // MARK: Talking to the relay

    nonisolated static let plainSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15; configuration.httpCookieStorage = nil; configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()
    nonisolated private static func loader(_ session: URLSession) -> StoryModelHTTP.Loader {
        { request in
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            return (data, http)
        }
    }
    private struct Status: Decodable {
        let total: Int; let used: Int; let enabled: Bool; let dailyCapReached: Bool; let token: String?
        var unlimited: Bool? = nil
        var usageID: String? = nil
    }
    private func request(_ path: String, body: [String: Any]? = nil, authorized: Bool = true) -> URLRequest {
        var request = URLRequest(url: URL(string: Self.relay + path)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        if authorized, let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"; request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return request
    }
    private var live: Bool { automatic }
    private func apply(_ status: Status) {
        total = status.total; used = status.used; enabled = status.enabled; dailyCapReached = status.dailyCapReached
        unlimited = status.unlimited == true
        publicUsageID = Self.safePublicID(status.usageID)
        defaults.set(total, forKey: "trial.total.v2"); defaults.set(used, forKey: "trial.used.v2")
        if unlimited {
            defaults.set(true, forKey: "access.connected.v1")
            defaults.set(publicUsageID, forKey: "access.usageID.v1")
        }
    }

    /// One connection is shared by launch, foreground refresh and system entry. It runs in the
    /// background after the first frame (DomesticEntry's task) and never holds up the first screen.
    @discardableResult func ensureOpenAccess(force: Bool = false) async -> Bool {
        guard automatic else { return usable }
        guard official else { return false }
        if let connection { return await connection.value }
        if !force, settled, usable { return true }
        connecting = true
        let operation = Task { @MainActor [self] in await connect() }
        connection = operation
        let result = await operation.value
        connection = nil; connecting = false
        if result { settled = true }
        return result
    }

    private func connect() async -> Bool {
        // DEBUG simulator: the developer pass is the credential (no attestation in the simulator).
        if let pass = OfficialService.developerPass {
            token = pass; unlimited = true
            return await loadStatus()
        }
        let legacy = keychain ? Self.openCredential(createIfMissing: false) : (token?.hasPrefix(Self.tokenPrefix) == true ? token : pendingCredential)
        switch await attest.obtain(legacy: legacy) {
        case .granted(let session):
            adopt(session)
            // Enabled and the day's cap; the session alone is enough to look up.
            await loadStatus()
            return true
        case .offline:
            return false
        case .unsupported:
            return await openAccess(canAttest: false)
        case .failed:
            // An installation upgraded from 0.5.67 still has its registered credential, and it keeps working while
            // attestation is failing; a new one has none (the relay no longer registers them).
            return await openAccess(canAttest: true)
        }
    }

    /// The 0.5.67 path: the secret reaches Keychain before the first network request, so a lost
    /// reply or reinstall restores the same identity instead of creating a new one.
    /// `canAttest`: this device can register with App Attest and only failed to just now. Then a refusal of the old
    /// path means "try again", never "update" (0.5.70: this build is the update).
    private func openAccess(canAttest: Bool = false) async -> Bool {
        let credential = keychain ? Self.openCredential(createIfMissing: true)
            : (token?.hasPrefix(Self.tokenPrefix) == true ? token : (pendingCredential ?? Self.newCredential()))
        guard let credential else { return false }
        pendingCredential = credential
        var prepared = request("/v1/trial/device", body: [:], authorized: false)
        prepared.setValue("Bearer " + credential, forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await load(prepared) else { return false }
        if response.statusCode == 426 { updateRequired = !canAttest; return false }
        guard response.statusCode == 200,
              let status = try? JSONDecoder().decode(Status.self, from: data), status.unlimited == true,
              Self.safePublicID(status.usageID) != nil else { return false }
        token = credential; updateRequired = false; apply(status)
        return true
    }

    /// `/v1/trial/pass` for the credential in hand: enabled, the day's cap, the usage number.
    @discardableResult private func loadStatus() async -> Bool {
        guard token != nil else { return false }
        let attest = self.attest, load = self.load
        do {
            let (data, response) = try await TrialRelay.exchange(request("/v1/trial/pass"), authority: attest) { try await load($0) }
            if response.statusCode == 401, token?.hasPrefix(Self.developerPrefix) == true { token = nil; return false }
            guard response.statusCode == 200, let status = try? JSONDecoder().decode(Status.self, from: data) else { return false }
            apply(status); updateRequired = false
            return true
        } catch StoryModelError.updateRequired {
            updateRequired = true; return false
        } catch { return false }
    }

    nonisolated static func safePublicID(_ value: String?) -> String? {
        guard let value, value.hasPrefix("FWU-"), value.count == 16,
              value.dropFirst(4).allSatisfy({ "0123456789ABCDEF".contains($0) }) else { return nil }
        return value
    }

    /// The code a friend was given. Spaces, lower case and a missing dash are the relay's to forgive.
    func redeem(_ code: String) async -> Redeemed {
        #if DEBUG && targetEnvironment(simulator)
        // Review: 「--ui-trial-codes」 answers without the network: FW-GOOD-CODE works, anything else does not.
        if ProcessInfo.processInfo.arguments.contains("--ui-trial-codes") {
            try? await Task.sleep(for: .milliseconds(500))
            guard code.uppercased().filter({ $0.isLetter || $0.isNumber }) == "FWGOODCODE" else { return .notFound }
            token = Self.tokenPrefix + "review"; apply(.init(total: 10, used: 0, enabled: true, dailyCapReached: false, token: nil))
            return .ok
        }
        #endif
        guard let (data, response) = try? await load(request("/v1/trial/redeem", body: ["code": code], authorized: false)) else { return .unreachable }
        switch response.statusCode {
        case 200:
            guard let status = try? JSONDecoder().decode(Status.self, from: data), let fresh = status.token else { return .unreachable }
            token = fresh; if keychain { Self.store(fresh) }
            apply(status)
            return .ok
        case 404: return .notFound
        case 429: return .tooManyAttempts
        case 403: return Self.errorType(data) == "code_devices" ? .tooManyDevices : .disabled
        default: return .unreachable
        }
    }

    /// What is left on the pass, from the relay. Called on coming forward and after each lookup.
    func refresh() async {
        if automatic { await ensureOpenAccess(force: true); return }
        guard hasPass, live else { return }
        guard let (data, response) = try? await load(request("/v1/trial/pass")) else { return }
        if response.statusCode == 401 { forget(); return }
        if let status = try? JSONDecoder().decode(Status.self, from: data) { apply(status) }
    }

    /// 默认模型名 and whether codes are accepted, for every reader; carries nothing about this one.
    func loadConfiguration() async {
        guard live else { return }
        struct Reply: Decodable {
            struct Trial: Decodable { let enabled: Bool }
            let trial: Trial?; let defaultModels: [String: String]?
        }
        guard let (data, _) = try? await load(request("/v1/config", authorized: false)),
              let reply = try? JSONDecoder().decode(Reply.self, from: data) else { return }
        serviceOpen = reply.trial?.enabled; defaultModels = reply.defaultModels ?? [:]
    }

    /// From a relay answer's 「X-Fanwai-Remaining」.
    func note(remaining: Int) {
        guard hasPass, !unlimited, remaining >= 0, remaining <= total else { return }
        used = total - remaining; defaults.set(used, forKey: "trial.used.v2")
    }
    func forget() {
        token = nil; total = 0; used = 0
        unlimited = false; publicUsageID = nil
        defaults.removeObject(forKey: "access.connected.v1"); defaults.removeObject(forKey: "access.usageID.v1")
        if keychain { Self.store(nil) }
        defaults.removeObject(forKey: "trial.total.v2"); defaults.removeObject(forKey: "trial.used.v2")
    }

    /// What the lookup found, so the developer can see what a free lookup bought (the relay sees the
    /// calls, not the outcome). Song title and artist only; see the privacy page.
    func report(song: String, title: String, cards: Int, story: Bool, failed: String?, seconds: Double) {
        guard hasPass, live else { return }
        let build = DeviceAttest.currentBuild
        let prepared = request("/v1/trial/outcome", body: ["song": song, "title": title, "cards": cards, "story": story,
                                                          "failed": failed ?? "", "seconds": (seconds * 10).rounded() / 10, "build": build])
        let attest = self.attest, load = self.load
        Task {
            _ = try? await TrialRelay.exchange(prepared, authority: attest) { try await load($0) }
            await refresh()
        }
    }

    nonisolated static func errorType(_ data: Data) -> String {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]).flatMap { $0["error"] as? [String: Any] }?["type"] as? String ?? ""
    }

    // MARK: Keychain (the pass survives a reinstall, like the reader's own key)

    nonisolated private static func query() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: false]
    }
    nonisolated private static func read() -> String? {
        var q = query(); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    nonisolated private static func store(_ value: String?) {
        SecItemDelete(query() as CFDictionary)
        guard let value else { return }
        var q = query()
        q[kSecValueData as String] = Data(value.utf8); q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
    nonisolated private static func openQuery() -> [String: Any] {
        var q = query(); q[kSecAttrAccount as String] = "open-access.v1"; return q
    }
    // A locked or temporarily unavailable Keychain must never rotate an existing identity.
    nonisolated private static func openCredential(createIfMissing: Bool) -> String? {
        var lookup = openQuery()
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &item)
        if status == errSecSuccess {
            guard let data = item as? Data, let value = String(data: data, encoding: .utf8),
                  value.hasPrefix(tokenPrefix), value.count == 68 else { return nil }
            return value
        }
        guard status == errSecItemNotFound, createIfMissing, let value = newCredential() else { return nil }
        var entry = openQuery()
        entry[kSecValueData as String] = Data(value.utf8)
        entry[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        switch SecItemAdd(entry as CFDictionary, nil) {
        case errSecSuccess: return value
        case errSecDuplicateItem: return openCredential(createIfMissing: false)
        default: return nil
        }
    }
    nonisolated private static func newCredential() -> String? {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return nil }
        return tokenPrefix + bytes.map { String(format: "%02x", $0) }.joined()
    }
}

/// The requests one lookup sends through the relay. Nothing here is tied to the main actor: the
/// research pipeline runs its searches and model calls off it.
enum TrialRelay {
    /// One lookup of one song: every request it makes carries the same pair, so the relay charges once
    /// (and a 重查 soon after rides on the same charge).
    struct Lookup: Sendable {
        let song: String
        let run: String
        let title: String
        var header: String { song + "." + run }
        init(subjectID: String, title: String, creator: String, run: String? = nil) {
            song = TrialRelay.songKey(subjectID)
            self.run = run ?? TrialRelay.newRun()
            self.title = String((title + " — " + creator).prefix(120))
        }
    }
    static func newRun() -> String { String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(10)).lowercased() }
    @TaskLocal static var lookup: Lookup?
    static func songKey(_ subjectID: String) -> String { String(DiscoveryCore.digest([subjectID]).prefix(20)) }
    static func checkBudget(_ data: Data, status: Int, url: URL?) throws {
        guard url?.host == TrialAccess.relayHost else { return }
        if status == 429, TrialAccess.errorType(data) == "personal_daily_budget" { throw StoryModelError.personalDailyBudget }
        if status == 503, TrialAccess.errorType(data) == "service_budget" {
            throw StoryModelError.serviceBudget
        }
    }
    /// A session, a developer pass or the open-access credential: all three go to the relay.
    static func isPass(_ credential: String) -> Bool { TrialAccess.passPrefixes.contains { credential.hasPrefix($0) } }
    /// Adds the lookup's marks to a request bound for the relay; any other request is left alone.
    static func mark(_ request: inout URLRequest) {
        guard request.url?.host == TrialAccess.relayHost, let lookup else { return }
        request.setValue(lookup.header, forHTTPHeaderField: "X-Fanwai-Song")
        request.setValue(lookup.title.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "", forHTTPHeaderField: "X-Fanwai-Title")
    }
    /// DeepSeek's search and page tools, or the relay's copies of them for a pass.
    static func toolURL(_ tool: String, credential: String) -> URL {
        URL(string: (isPass(credential) ? TrialAccess.relay + "/ds" : "https://api.deepseek.com") + "/v1/tools/" + tool)!
    }
    private static func bearer(_ request: URLRequest) -> String? {
        guard let value = request.value(forHTTPHeaderField: "Authorization"), value.hasPrefix("Bearer ") else { return nil }
        return String(value.dropFirst("Bearer ".count))
    }
    /// Every request to the relay goes through here. A session token is swapped for the current one
    /// (renewed when less than an hour is left); a 401 `token_expired` renews it and sends the request
    /// once more; a 426 means this build must be updated (CONTRACT 0.5.68). Other hosts pass straight through.
    static func exchange(_ request: URLRequest, authority: DeviceAttest = .shared,
                         send: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)) async throws -> (Data, HTTPURLResponse) {
        guard request.url?.host == TrialAccess.relayHost else { return try await send(request) }
        var request = request
        mark(&request)
        if let sent = bearer(request), sent.hasPrefix(TrialAccess.sessionPrefix),
           let current = await authority.currentToken(), current != sent {
            request.setValue("Bearer " + current, forHTTPHeaderField: "Authorization")
        }
        var (data, response) = try await send(request)
        if response.statusCode == 401, TrialAccess.errorType(data) == "token_expired",
           let sent = bearer(request), sent.hasPrefix(TrialAccess.sessionPrefix),
           let fresh = await authority.renew(expired: sent) {
            request.setValue("Bearer " + fresh, forHTTPHeaderField: "Authorization")
            (data, response) = try await send(request)
        }
        if response.statusCode == 426 {
            await MainActor.run { TrialAccess.shared.noteUpdateRequired() }
            throw StoryModelError.updateRequired
        }
        return (data, response)
    }
    /// The model client's transport for a pass: marks each request, reads what is left from each answer.
    static func transport(over base: StoryModelHTTP, authority: DeviceAttest = .shared) -> StoryModelHTTP {
        .init { request in
            let (data, response) = try await exchange(request, authority: authority) { try await base.load($0) }
            try checkBudget(data, status: response.statusCode, url: response.url)
            if let left = response.value(forHTTPHeaderField: "X-Fanwai-Remaining").flatMap({ Int($0) }) {
                await MainActor.run { TrialAccess.shared.note(remaining: left) }
            } else if [401, 402, 429, 503].contains(response.statusCode) {
                await TrialAccess.shared.refresh()
            }
            return (data, response)
        }
    }
}

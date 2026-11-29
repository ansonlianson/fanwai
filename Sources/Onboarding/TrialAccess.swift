import Foundation
import Observation
import Security

/// Official access is provisioned automatically with a random Keychain credential.
/// Its public support number is independent from authentication and U26/U30 identities.
/// Old code APIs remain for older releases; there is no song quota in the open path.
@MainActor @Observable final class TrialAccess {
    static let shared = TrialAccess()
    /// No pass at all: what a settings object made for a test or a tool sees, whatever is in the keychain.
    static let none = TrialAccess(token: nil, total: 0, used: 0, defaults: UserDefaults(suiteName: "Pianwai.Trial.None") ?? .standard)
    nonisolated static let relay = "https://api.fanwai.xyz"
    nonisolated static let relayHost = "api.fanwai.xyz"
    /// A pass token, as opposed to a service's own key: requests carrying one go to the relay.
    nonisolated static let tokenPrefix = "fwt_"

    enum Redeemed: Equatable { case ok, notFound, tooManyDevices, disabled, tooManyAttempts, unreachable }

    private(set) var token: String?
    private(set) var total: Int
    private(set) var used: Int
    private(set) var unlimited = false
    private(set) var publicUsageID: String?
    private(set) var connecting = false
    @ObservationIgnored private var connection: Task<Bool, Never>?
    @ObservationIgnored private var pendingCredential: String?
    @ObservationIgnored private let automatic: Bool
    /// The relay's own switch, and this pass's.
    private(set) var enabled = true
    private(set) var dailyCapReached = false
    /// What the relay last said about codes being accepted at all (nil: not asked yet, or unreachable).
    private(set) var serviceOpen: Bool?
    /// The default model per service, when the relay names one (a service renames its models now and then).
    private(set) var defaultModels: [String: String] = [:]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let keychain: Bool
    nonisolated private static let service = "com.anson.pianwai.trial.v1"
    nonisolated private static let account = "pass"

    var hasPass: Bool { token != nil }
    var remaining: Int { max(0, total - used) }
    /// A new lookup may start on the pass.
    var usable: Bool { hasPass && (unlimited || remaining > 0) && enabled && (unlimited || !dailyCapReached) }
    /// The code entry is shown: the relay has not said it is closed.
    var offered: Bool { serviceOpen != false }

    init(defaults: UserDefaults = .standard, session: URLSession = TrialAccess.plainSession, arguments: [String] = ProcessInfo.processInfo.arguments) {
        self.defaults = defaults; self.session = session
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
        token = stored ?? (usesKeychain && defaults.bool(forKey: "access.connected.v1") ? Self.readOpen() : nil)
        total = defaults.integer(forKey: "trial.total.v2")
        used = defaults.integer(forKey: "trial.used.v2")
        unlimited = token != nil && usesKeychain
        publicUsageID = usesKeychain ? Self.safePublicID(defaults.string(forKey: "access.usageID.v1")) : nil
    }

    /// A pass held in memory only, for tests and review: nothing is read from or written to the keychain.
    init(token: String?, total: Int, used: Int, defaults: UserDefaults, session: URLSession = TrialAccess.plainSession, automatic: Bool = false) {
        self.defaults = defaults; self.session = session; keychain = false
        self.automatic = automatic
        self.token = token; self.total = total; self.used = used
    }

    // MARK: Talking to the relay

    nonisolated static let plainSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15; configuration.httpCookieStorage = nil; configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()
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

    /// One registration is shared by launch, foreground refresh and system entry.
    /// The secret reaches Keychain before the first network request, so a lost
    /// reply or reinstall restores the same identity instead of creating a new one.
    @discardableResult func ensureOpenAccess(force: Bool = false) async -> Bool {
        guard automatic else { return usable }
        if let connection { return await connection.value }
        if !force, unlimited, usable { return true }
        connecting = true
        let operation = Task { @MainActor [self] in
            guard let credential = token ?? pendingCredential ?? (keychain ? Self.readOpen() : nil) ?? Self.newCredential() else { return false }
            pendingCredential = credential
            if keychain, !Self.storeOpen(credential) { return false }
            var prepared = request("/v1/trial/device", body: [:], authorized: false)
            prepared.setValue("Bearer " + credential, forHTTPHeaderField: "Authorization")
            guard let (data, response) = try? await session.data(for: prepared),
                  let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let status = try? JSONDecoder().decode(Status.self, from: data), status.unlimited == true,
                  Self.safePublicID(status.usageID) != nil else { return false }
            token = credential; apply(status)
            return true
        }
        connection = operation
        let result = await operation.value
        connection = nil; connecting = false
        return result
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
        guard let (data, response) = try? await session.data(for: request("/v1/trial/redeem", body: ["code": code], authorized: false)),
              let http = response as? HTTPURLResponse else { return .unreachable }
        switch http.statusCode {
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
        guard let (data, response) = try? await session.data(for: request("/v1/trial/pass")), let http = response as? HTTPURLResponse else { return }
        if http.statusCode == 401 { forget(); return }
        if let status = try? JSONDecoder().decode(Status.self, from: data) { apply(status) }
    }

    /// 默认模型名 and whether codes are accepted, for every reader; carries nothing about this one.
    func loadConfiguration() async {
        guard live else { return }
        struct Reply: Decodable {
            struct Trial: Decodable { let enabled: Bool }
            let trial: Trial?; let defaultModels: [String: String]?
        }
        guard let (data, _) = try? await session.data(for: request("/v1/config", authorized: false)),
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
        let build = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") + "(" + (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") + ")"
        let prepared = request("/v1/trial/outcome", body: ["song": song, "title": title, "cards": cards, "story": story,
                                                          "failed": failed ?? "", "seconds": (seconds * 10).rounded() / 10, "build": build])
        Task { _ = try? await session.data(for: prepared); await refresh() }
    }

    nonisolated fileprivate static func errorType(_ data: Data) -> String {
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
    nonisolated private static func readOpen() -> String? {
        var q = openQuery(); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let value = String(data: data, encoding: .utf8), value.hasPrefix(tokenPrefix), value.count == 68 else { return nil }
        return value
    }
    nonisolated private static func storeOpen(_ value: String) -> Bool {
        let fields: [String: Any] = [kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let updated = SecItemUpdate(openQuery() as CFDictionary, fields as CFDictionary)
        if updated == errSecSuccess { return true }
        guard updated == errSecItemNotFound else { return false }
        return SecItemAdd(openQuery().merging(fields) { _, new in new } as CFDictionary, nil) == errSecSuccess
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
        init(subjectID: String, title: String, creator: String) {
            song = TrialRelay.songKey(subjectID)
            run = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(10)).lowercased()
            self.title = String((title + " — " + creator).prefix(120))
        }
    }
    @TaskLocal static var lookup: Lookup?
    static func songKey(_ subjectID: String) -> String { String(DiscoveryCore.digest([subjectID]).prefix(20)) }
    static func isPass(_ credential: String) -> Bool { credential.hasPrefix(TrialAccess.tokenPrefix) }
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
    /// The model client's transport for a pass: marks each request, reads what is left from each answer.
    static func transport(over base: StoryModelHTTP) -> StoryModelHTTP {
        .init { request in
            var request = request
            mark(&request)
            let (data, response) = try await base.load(request)
            if let left = response.value(forHTTPHeaderField: "X-Fanwai-Remaining").flatMap({ Int($0) }) {
                await MainActor.run { TrialAccess.shared.note(remaining: left) }
            } else if [401, 402, 429, 503].contains(response.statusCode) {
                await TrialAccess.shared.refresh()
            }
            return (data, response)
        }
    }
}

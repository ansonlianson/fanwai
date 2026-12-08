import XCTest
@testable import Pianwai

@MainActor final class U40OpenAccessTests: XCTestCase {
    private func harness(_ failures: Int = 0, usageID: String = "FWU-012345ABCDEF") throws -> (TrialAccess, OpenAccessStub, UserDefaults, URLSession) {
        let name = "Pianwai.U40." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let stub = OpenAccessStub(failures: failures, usageID: usageID)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OpenAccessProtocol.self]
        configuration.httpAdditionalHeaders = ["X-U40-Test": OpenAccessProtocol.registry.insert(stub)]
        let session = URLSession(configuration: configuration)
        // 0.5.68: the open-access path is the fallback of an official build without App Attest.
        let access = TrialAccess(token: nil, total: 0, used: 0, defaults: defaults, session: session, automatic: true,
                                 official: true, attest: DeviceAttest(attest: NoAppAttest(), store: MemoryAttestStore()))
        return (access, stub, defaults, session)
    }

    func testLaunchAndLookupShareRegistrationAndNeverCountDown() async throws {
        let (access, stub, _, session) = try harness(); defer { session.invalidateAndCancel() }
        let results = await withTaskGroup(of: Bool.self, returning: [Bool].self) { group in
            for _ in 0..<8 { group.addTask { await access.ensureOpenAccess() } }
            var results: [Bool] = []; for await result in group { results.append(result) }; return results
        }
        XCTAssertTrue(results.allSatisfy { $0 })
        XCTAssertEqual(stub.requests.count, 1)
        XCTAssertTrue(access.unlimited); XCTAssertTrue(access.usable)
        XCTAssertEqual(access.publicUsageID, "FWU-012345ABCDEF")
        access.note(remaining: 0)
        XCTAssertTrue(access.usable, "an old remaining header cannot exhaust open access")
        let ready = await access.ensureOpenAccess()
        XCTAssertTrue(ready); XCTAssertEqual(stub.requests.count, 1, "a ready lookup does not wait for another registration")
    }

    func testLostReplyRetriesTheSameCredentialAndRefreshRetainsIt() async throws {
        let (access, stub, _, session) = try harness(1); defer { session.invalidateAndCancel() }
        let first = await access.ensureOpenAccess()
        XCTAssertFalse(first); XCTAssertFalse(access.hasPass); XCTAssertFalse(access.connecting)
        let retry = await access.ensureOpenAccess()
        XCTAssertTrue(retry)
        await access.refresh()
        let requests = stub.requests
        XCTAssertEqual(requests.count, 3)
        XCTAssertEqual(Set(requests.compactMap { $0.value(forHTTPHeaderField: "Authorization") }).count, 1)
        XCTAssertEqual(requests.first?.url?.path, "/v1/trial/device")
        XCTAssertEqual(requests.first?.httpMethod, "POST")
        XCTAssertNil(requests.first?.value(forHTTPHeaderField: "X-Fanwai-Title"))
        XCTAssertNotEqual(access.token, access.publicUsageID)
    }

    func testInvalidPublicNumberDoesNotBecomeUsableOrEnterContact() async throws {
        let (access, _, _, session) = try harness(usageID: "fwt_not-a-public-number"); defer { session.invalidateAndCancel() }
        let result = await access.ensureOpenAccess()
        XCTAssertFalse(result); XCTAssertFalse(access.usable); XCTAssertNil(access.publicUsageID)
        XCTAssertNil(TrialAccess.safePublicID("FWU-012345abcdef"))
    }

    func testOwnKeyStartsDirectlyWithoutRegisteringOfficialAccess() async throws {
        let (access, stub, defaults, session) = try harness(); defer { session.invalidateAndCancel() }
        let service = "Pianwai.U40.Own." + UUID().uuidString
        let keychain = StoryModelKeychain(service: service)
        let settings = StoryModelSettings(defaults: defaults, keychain: keychain, pass: access,
            http: .init { _ in throw URLError(.notConnectedToInternet) })
        settings.selectProvider("deepseek"); settings.saveKey("sk-own-u40-tests-only")
        defer { settings.removeKey(); try? keychain.remove("deepseek") }
        await settings.prepareAccess()
        XCTAssertEqual(stub.requests.count, 0)
        let configuration = try XCTUnwrap(settings.configuration())
        XCTAssertFalse(configuration.isTrial)
        XCTAssertEqual(configuration.endpoint.baseURL, "https://api.deepseek.com")
    }
}

private struct NoAppAttest: AppAttesting {
    var isSupported: Bool { false }
    func generateKey() async throws -> String { throw URLError(.unsupportedURL) }
    func attestKey(_ keyID: String, clientDataHash: Data) async throws -> Data { throw URLError(.unsupportedURL) }
    func generateAssertion(_ keyID: String, clientDataHash: Data) async throws -> Data { throw URLError(.unsupportedURL) }
}
private final class OpenAccessStub: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    private var failures: Int
    private let usageID: String
    init(failures: Int, usageID: String) { self.failures = failures; self.usageID = usageID }
    var requests: [URLRequest] { lock.withLock { recorded } }
    func reply(_ request: URLRequest) throws -> Data {
        try lock.withLock {
            recorded.append(request)
            if failures > 0 { failures -= 1; throw URLError(.notConnectedToInternet) }
            return try JSONSerialization.data(withJSONObject: ["total": 0, "used": 9000, "enabled": true,
                "dailyCapReached": false, "unlimited": true, "usageID": usageID])
        }
    }
}
private final class OpenAccessRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var stubs: [String: OpenAccessStub] = [:]
    func insert(_ stub: OpenAccessStub) -> String {
        lock.withLock { let id = UUID().uuidString; stubs[id] = stub; return id }
    }
    func find(_ request: URLRequest) -> OpenAccessStub? {
        lock.withLock { request.value(forHTTPHeaderField: "X-U40-Test").flatMap { stubs[$0] } }
    }
}
private final class OpenAccessProtocol: URLProtocol, @unchecked Sendable {
    static let registry = OpenAccessRegistry()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            guard let stub = Self.registry.find(request), let url = request.url else { throw URLError(.unsupportedURL) }
            let data = try stub.reply(request)
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data); client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

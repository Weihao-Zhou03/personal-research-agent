import Foundation
import XCTest
@testable import WatchCore

private final class AskProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (Int, [String: String], Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (status, headers, data) = try Self.handler!(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data); client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

final class AskTests: XCTestCase {
    private let jobID = "job_01234567-89ab-4cde-8fab-0123456789ab"
    private func fixture() throws -> [String: Any] {
        var root = URL(fileURLWithPath: #filePath); for _ in 0..<5 { root.deleteLastPathComponent() }
        return try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("test/fixtures/watch-ask-contract.json"))) as! [String: Any]
    }
    private func data(_ value: Any) throws -> Data { try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) }
    private func identity() throws -> BackendIdentity { try .init(backendOrigin: "https://agent.example.invalid", deploymentID: "d", ownerID: "o") }
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }; return url
    }
    private func client() throws -> APIClient {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [AskProtocol.self]
        addTeardownBlock { AskProtocol.handler = nil }
        return try APIClient(origin: "https://agent.example.invalid", session: URLSession(configuration: config))
    }
    func testAskRestartAndReceiptPreserveQuestionBytesAndOriginalWorkspace() async throws {
        let values = try fixture(), dir = try directory(), owner = try identity()
        let body = try JSONDecoder().decode(AskPayload.self, from: data(values["ask_body"]!))
        let store = try Outbox(directory: dir)
        let item = try await store.enqueue(text: body.question, workspace: .init(id: body.workspaceID, name: "原空间"), identity: owner, operation: "ask")
        _ = try await store.beginAttempt(id: item.id, identity: owner)
        let restarted = try Outbox(directory: dir)
        let retry = try await restarted.beginAttempt(id: item.id, identity: owner)
        XCTAssertEqual(retry.requestBody, item.requestBody); XCTAssertEqual(retry.id, item.id)
        let actual = try JSONDecoder().decode(AskPayload.self, from: retry.requestBody)
        XCTAssertEqual(actual.question, body.question)
        let receipt = try JSONDecoder().decode(AskReceipt.self, from: data(values["ask_receipt"]!))
        try await restarted.acknowledgeAsk(id: item.id, identity: owner, receipt: receipt)
        let confirmed = await restarted.allItems()
        XCTAssertEqual(confirmed.first?.serverResourceID, jobID); XCTAssertEqual(confirmed.first?.state, .acknowledged)
    }
    func testCaptureAndAskShareCapacityAndAskUses1000UnicodeScalarLimit() async throws {
        let store = try Outbox(directory: directory()), owner = try identity(), ws = Workspace(id: "ws", name: "资料")
        for _ in 0..<99 { _ = try await store.enqueue(text: "笔记", workspace: ws, identity: owner) }
        _ = try await store.enqueue(text: String(repeating: "😀", count: 1000), workspace: ws, identity: owner, operation: "ask")
        do { _ = try await store.enqueue(text: "第101条", workspace: ws, identity: owner, operation: "ask"); XCTFail() }
        catch { XCTAssertEqual(error as? WatchCoreError, .capacityReached) }
        let separate = try Outbox(directory: directory())
        do { _ = try await separate.enqueue(text: String(repeating: "中", count: 1001), workspace: ws, identity: owner, operation: "ask"); XCTFail() }
        catch { XCTAssertEqual(error as? WatchCoreError, .textTooLong) }
    }
    func testJobReadsUseGETAndBriefIsStructuredWithoutStartingGeneration() async throws {
        let values = try fixture(), api = try client(), expected = jobID
        AskProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "GET"); XCTAssertNil(request.httpBody)
            if request.url?.path == "/api/v1/watch/jobs/\(expected)/brief" { return (200, [:], try self.data(values["brief"]!)) }
            XCTAssertEqual(request.url?.path, "/api/v1/watch/jobs/\(expected)")
            return (200, [:], try self.data(values["job_status"]!))
        }
        let status = try await api.jobStatus(id: jobID, secret: "test-secret")
        XCTAssertTrue(status.terminal)
        if case .ready(let brief) = try await api.jobBrief(id: jobID, secret: "test-secret") {
            XCTAssertEqual(brief.watchBrief.bullets.count, 1); XCTAssertEqual(brief.sourceCount, 1)
        } else { XCTFail() }
    }
    func testNotReadyBriefAndInvalidJobIDAreNotRenderedAsCompletedResults() async throws {
        let api = try client()
        AskProtocol.handler = { _ in (202, [:], Data("{\"status\":\"not_ready\"}".utf8)) }
        if case .notReady = try await api.jobBrief(id: jobID, secret: "test-secret") {} else { XCTFail() }
        do { _ = try await api.jobStatus(id: "job_../owner", secret: "test-secret"); XCTFail() }
        catch let error as APIError { XCTAssertEqual(error.code, "INVALID_JOB_ID") }
    }
    func testFeedUsesTwentyItemCursorPageAndPreservesMixedTypes() async throws {
        let api = try client()
        AskProtocol.handler = { request in
            let parts = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
            XCTAssertEqual(request.httpMethod, "GET"); XCTAssertEqual(parts.path, "/api/v1/watch/feed")
            XCTAssertEqual(parts.queryItems?.first(where: { $0.name == "limit" })?.value, "20")
            XCTAssertEqual(parts.queryItems?.first(where: { $0.name == "cursor" })?.value, "opaque+/=&cursor")
            XCTAssertTrue(parts.percentEncodedQuery?.contains("opaque%2B") == true)
            return (200, [:], Data("{\"schema_version\":\"1\",\"items\":[],\"next_cursor\":null}".utf8))
        }
        let page = try await api.feed(secret: "test-secret", cursor: "opaque+/=&cursor")
        XCTAssertNil(page.nextCursor)
        XCTAssertEqual(ForegroundPolling.delays.reduce(0, +), 55)
    }

    private func meBody(owner: String = "o") -> Data {
        Data("""
        {"schema_version":"1","owner_id":"\(owner)","deployment_id":"d","device_id":"device_1","default_workspace":null,"allowed_workspaces":[],"device_expires_at":"2027-01-01T00:00:00Z","capabilities":{"capture":true,"ask":true,"feed":true}}
        """.utf8)
    }

    @MainActor
    func testResultsRefreshOnlyReadsMeAndTwentyItemFeedEvenWhenAskIsEnabled() async throws {
        let api = try client(), owner = try identity()
        var paths: [String] = []
        AskProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "GET"); XCTAssertNil(request.httpBody)
            XCTAssertNil(request.value(forHTTPHeaderField: "Idempotency-Key"))
            paths.append(request.url!.path)
            if request.url!.path == "/api/v1/watch/me" { return (200, [:], self.meBody()) }
            XCTAssertEqual(request.url!.path, "/api/v1/watch/feed")
            XCTAssertEqual(URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first?.value, "20")
            return (200, [:], Data("{\"schema_version\":\"1\",\"items\":[],\"next_cursor\":null}".utf8))
        }
        _ = try await ReadOnlyWatchReader.feed(client: api, identity: owner, secret: "test-secret", isCurrent: { true })
        XCTAssertEqual(paths, ["/api/v1/watch/me", "/api/v1/watch/feed"])
    }

    @MainActor
    func testChangedIdentityOrContentClearBetweenReadsPreventsFeedRequest() async throws {
        let api = try client(), owner = try identity()
        var requests = 0, checks = 0
        AskProtocol.handler = { request in
            requests += 1
            XCTAssertEqual(request.url!.path, "/api/v1/watch/me")
            return (200, [:], self.meBody())
        }
        do {
            _ = try await ReadOnlyWatchReader.feed(client: api, identity: owner, secret: "test-secret") {
                checks += 1; return checks == 1
            }
            XCTFail("A local deletion/identity change must fence the next read")
        } catch { XCTAssertEqual(error as? WatchCoreError, .identityChanged) }
        XCTAssertEqual(requests, 1)
        AskProtocol.handler = { _ in requests += 1; return (200, [:], self.meBody(owner: "another-owner")) }
        do {
            _ = try await ReadOnlyWatchReader.feed(client: api, identity: owner, secret: "test-secret", isCurrent: { true })
            XCTFail()
        } catch { XCTAssertEqual(error as? WatchCoreError, .identityChanged) }
        XCTAssertEqual(requests, 2)
    }

    @MainActor
    func testLateFeedResponseAfterContentClearIsRejected() async throws {
        let api = try client(), owner = try identity()
        var checks = 0
        AskProtocol.handler = { request in
            if request.url!.path == "/api/v1/watch/me" { return (200, [:], self.meBody()) }
            return (200, [:], Data("{\"schema_version\":\"1\",\"items\":[],\"next_cursor\":null}".utf8))
        }
        do {
            _ = try await ReadOnlyWatchReader.feed(client: api, identity: owner, secret: "test-secret") {
                checks += 1; return checks < 3
            }
            XCTFail("A response arriving after local clear must not repopulate a cache")
        } catch { XCTAssertEqual(error as? WatchCoreError, .identityChanged) }
        XCTAssertEqual(checks, 3)
    }

    func testFeedPollingOnlyContinuesForPendingAskAndHasBoundedWaits() throws {
        func item(type: String, status: String) throws -> FeedItem {
            try JSONDecoder().decode(FeedItem.self, from: Data("""
            {"id":"item","type":"\(type)","workspace_id":"ws","title":"资料","status":"\(status)","accepted_at":"2026-10-21T09:00:00Z"}
            """.utf8))
        }
        XCTAssertFalse(ForegroundPolling.hasPendingAsk([]))
        XCTAssertFalse(ForegroundPolling.hasPendingAsk([try item(type: "capture", status: "saved")]))
        for status in ["completed", "failed", "cancelled", "needs_attention"] {
            XCTAssertFalse(ForegroundPolling.hasPendingAsk([try item(type: "ask", status: status)]))
        }
        for status in ["queued", "running", "waiting_retry"] {
            XCTAssertTrue(ForegroundPolling.hasPendingAsk([try item(type: "ask", status: status)]))
        }
        XCTAssertEqual(ForegroundPolling.delays, [5, 10, 20, 20])
        XCTAssertLessThanOrEqual(ForegroundPolling.delays.reduce(0, +), 60)
    }
    func testHTTP429PropagatesRetryAfterDeadlineWithoutBodyLeak() async throws {
        let api = try client(), before = Date()
        AskProtocol.handler = { _ in (429, ["Retry-After":"120"], Data("{\"error\":{\"code\":\"RATE_LIMITED\",\"retryable\":true,\"message\":\"private\"}}".utf8)) }
        do { _ = try await api.me(secret: "test-secret"); XCTFail() }
        catch let error as APIError {
            XCTAssertEqual(error.status, 429)
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(error.retryAfterUntil).timeIntervalSince(before), 119)
            XCTAssertFalse(String(describing: error).contains("private"))
        }
    }
}

extension AskTests {
    private func phoneFixture(_ key: String) throws -> [String: Any] {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let data = try Data(contentsOf: root.appending(path: "test/fixtures/watch-phone-evidence-contract.json"))
        return (try JSONSerialization.jsonObject(with: data) as! [String: Any])[key] as! [String: Any]
    }

    private func phoneBrief() throws -> BriefResult {
        var value = try phoneFixture("report")
        value["source_count"] = 1
        value["updated_at"] = "2026-10-21T09:00:02Z"
        return try JSONDecoder().decode(BriefResult.self, from: data(value))
    }

    func testPhoneSearchAndReportUseReadOnlyEndpointsWithExactUnicodeQuotes() async throws {
        let api = try client(), brief = try phoneBrief()
        var paths = [String]()
        AskProtocol.handler = { request in
            let path = request.url!.path
            paths.append(path)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer local-test")
            XCTAssertNil(request.value(forHTTPHeaderField: "Idempotency-Key"))
            XCTAssertNil(request.url?.query)
            if path == "/api/v1/watch/search" {
                XCTAssertEqual(request.httpMethod, "POST")
                return (200, [:], try self.data(self.phoneFixture("search")))
            }
            XCTAssertEqual(request.httpMethod, "GET")
            return (200, [:], try self.data(self.phoneFixture("report")))
        }
        let result = try await api.search(workspace: "ws_test", query: "中文模型", secret: "local-test")
        let report = try await api.report(workspace: "ws_test", brief: brief, secret: "local-test")
        XCTAssertEqual(paths, ["/api/v1/watch/search", "/api/v1/watch/jobs/\(jobID)/report"])
        XCTAssertEqual(result.excerpts.first?.quote, "  中文模型研究资料：模型使用中文资料检索。🙂\n仅限单用户串行的合成测试。  ")
        XCTAssertEqual(report.excerpts.first?.quote, result.excerpts.first?.quote)
        XCTAssertEqual(report.sections.first?.statements.first?.kind, .fact)
        XCTAssertEqual(report.sections.first?.statements.first?.citationIDs, ["E1"])
    }

    func testPhoneReportRejectsChangedRevisionMismatchedQuotesOrDanglingCitations() throws {
        let brief = try phoneBrief()
        func validate(_ object: [String: Any]) throws {
            let value = try JSONDecoder().decode(EvidenceReport.self, from: data(object))
            try value.validate(workspace: "ws_test", brief: brief)
        }
        let original = try phoneFixture("report")
        try validate(original)
        for (field, value) in ["workspace_id":"another", "result_revision":2, "job_id":"another", "excerpts":[]] as [String: Any] {
            var object = original
            object[field] = value
            XCTAssertThrowsError(try validate(object))
        }
        for (field, value) in ["quote":"替换的正文", "chunk_sha256":String(repeating: "0", count: 64),
                               "end":5, "start":Int.min, "id":"E7"] as [String: Any] {
            var object = original, rows = object["excerpts"] as! [[String: Any]]
            rows[0][field] = value
            object["excerpts"] = rows
            XCTAssertThrowsError(try validate(object))
        }
        var dangling = original
        dangling["sections"] = [["heading":"结论","statements":[["kind":"fact","text":"测试","citation_ids":["E2"]]]]]
        XCTAssertThrowsError(try validate(dangling))
    }

    @MainActor
    func testPhoneEvidenceRechecksDeviceWorkspaceAndLateReplies() async throws {
        let api = try client(), identity = try identity()
        var canRead = false, current = true, reads = 0
        AskProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/v1/watch/me")
            var me = try JSONSerialization.jsonObject(with: self.meBody()) as! [String: Any]
            me["allowed_workspaces"] = [["id":"ws_test","name":"测试"]]
            me["capabilities"] = ["capture":true,"feed":true,"ask":false,"evidence":canRead]
            return (200, [:], try self.data(me))
        }
        func read(_ device: String, _ space: String) async throws -> Bool {
            try await PhoneEvidenceReader.read(client: api, identity: identity, deviceID: device,
                workspace: space, secret: "local-test", isCurrent: { current }) {
                reads += 1
                current = false
                return true
            }
        }
        do { _ = try await read("device_1", "ws_test"); XCTFail() }
        catch let error as APIError { XCTAssertEqual(error.status, 403) }
        canRead = true
        do { _ = try await read("device_1", "private"); XCTFail() }
        catch let error as APIError { XCTAssertEqual(error.status, 403) }
        do { _ = try await read("device_2", "ws_test"); XCTFail() }
        catch let error as WatchCoreError { XCTAssertEqual(error, .identityChanged) }
        XCTAssertEqual(reads, 0)
        do { _ = try await read("device_1", "ws_test"); XCTFail() }
        catch let error as WatchCoreError { XCTAssertEqual(error, .identityChanged) }
        XCTAssertEqual(reads, 1)
    }
}

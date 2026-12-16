import Foundation
import XCTest
@testable import WatchCore

final class PhoneLibraryTests: XCTestCase {
    private let space = Workspace(id: "ws_1", name: "课题组")
    private let text = "  中文研究\n仅限单用户串行测试，p95 为 80 ms。🌿 e\u{301}  "
    private func makeStore() throws -> (URL, Outbox, BackendIdentity) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let identity = try BackendIdentity(backendOrigin: "https://mac.local:4443", deploymentID: "d", ownerID: "o")
        return (url, try Outbox(directory: url), identity)
    }

    func testLocalOnlySurvivesRestartCacheCleanupAndDoesNotJoinTheQueue() async throws {
        let (url, box, _) = try makeStore()
        let note = try await box.saveLocal(text: text)
        try await box.clearAcknowledged()
        let reopened = try Outbox(directory: url)
        let snapshot = await reopened.snapshot()
        XCTAssertEqual(snapshot.localNotes, [note])
        XCTAssertEqual(snapshot.localNotes.first?.text.data(using: .utf8), text.data(using: .utf8))
        XCTAssertTrue(snapshot.items.isEmpty)
        let count = await reopened.pendingCount()
        XCTAssertEqual(count, 0)
        try await reopened.deleteAllLocalContentAfterConfirmation()
        let cleared = try await Outbox(directory: url).snapshot()
        XCTAssertTrue(cleared.localNotes.isEmpty)
    }

    func testReviewedMoveIsAtomicPreservesOriginalAndRejectsStaleEditors() async throws {
        let (url, box, identity) = try makeStore()
        let initial = try await box.saveLocal(text: "第一版", createdAt: Date(timeIntervalSince1970: 1_792_512_000))
        let revised = try await box.saveLocal(text: text, replacing: initial)
        do { try await box.queueReviewedNote(initial, workspace: space, identity: identity); XCTFail() }
        catch { XCTAssertEqual(error as? WatchCoreError, .invalidState) }
        do { try await box.removeLocal(initial); XCTFail() }
        catch { XCTAssertEqual(error as? WatchCoreError, .invalidState) }
        let queued = try await box.queueReviewedNote(revised, workspace: space, identity: identity)
        XCTAssertEqual(queued.id, initial.id)
        XCTAssertEqual(queued.payload.text.utf8.map { $0 }, text.utf8.map { $0 })
        XCTAssertEqual(ISO8601DateFormatter().date(from: queued.payload.createdAtClient), initial.createdAt)
        let restored = try Outbox(directory: url)
        let state = await restored.snapshot()
        XCTAssertEqual(state.items, [queued])
        XCTAssertTrue(state.localNotes.isEmpty)
        do { try await restored.queueReviewedNote(revised, workspace: space, identity: identity); XCTFail() }
        catch { XCTAssertEqual(error as? WatchCoreError, .invalidState) }
        try await restored.keepOnDevice(id: queued.id)
        let returned = await restored.snapshot()
        XCTAssertEqual(returned.localNotes, [revised])
        XCTAssertTrue(returned.items.isEmpty)
        try await restored.queueReviewedNote(revised, workspace: space, identity: identity)
        _ = try await restored.beginAttempt(id: queued.id, identity: identity)
        do { try await restored.keepOnDevice(id: queued.id); XCTFail() }
        catch { XCTAssertEqual(error as? WatchCoreError, .invalidState) }
    }

    func testFailureWhileMovingLeavesLocalNoteInPlace() async throws {
        let (url, box, identity) = try makeStore()
        let note = try await box.saveLocal(text: text)
        try FileManager.default.removeItem(at: url)
        do { try await box.queueReviewedNote(note, workspace: space, identity: identity); XCTFail() }
        catch { XCTAssertNotNil(error) }
        let state = await box.snapshot()
        XCTAssertEqual(state.localNotes, [note])
        XCTAssertTrue(state.items.isEmpty)
    }

    func testUpgradeReadsOldJournalAndEnforcesLocalTextLimit() async throws {
        let (url, box, identity) = try makeStore()
        let item = try await box.enqueue(text: "旧记录", workspace: space, identity: identity)
        let file = url.appendingPathComponent("outbox-v1.json")
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        old.removeValue(forKey: "localNotes")
        try JSONSerialization.data(withJSONObject: old).write(to: file)
        let updated = try Outbox(directory: url)
        for invalid in [" \n ", String(repeating: "🌿", count: 4001)] {
            do { try await updated.saveLocal(text: invalid); XCTFail() }
            catch { XCTAssertTrue(error is WatchCoreError) }
        }
        let kept = try await updated.saveLocal(text: String(repeating: "笔", count: 4000))
        let state = await updated.snapshot()
        XCTAssertEqual(state.items, [item])
        XCTAssertEqual(state.localNotes, [kept])
    }

    func testHistorySeparatesSpacesAndOwnersAndMergesReceiptsWithFeed() async throws {
        let (_, box, identity) = try makeStore()
        let item = try await box.enqueue(text: text, workspace: space, identity: identity)
        _ = try await box.beginAttempt(id: item.id, identity: identity)
        try await box.acknowledge(id: item.id, identity: identity, receipt: .init(captureID: "cap_1", workspaceID: space.id, acceptedAt: "2026-12-11T16:00:00Z"))
        let other = try BackendIdentity(backendOrigin: identity.backendOrigin, deploymentID: "different", ownerID: "o")
        try await box.enqueue(text: "其他资料", workspace: space, identity: other)
        try await box.enqueue(text: "不在当前空间", workspace: Workspace(id: "ws_2", name: "私密"), identity: identity)
        let row = FeedItem(id: "cap_1", type: "capture", workspaceID: space.id, title: "中文研究",
                           status: "saved", indexStatus: "indexed", acceptedAt: "2026-12-11T16:00:00.000Z")
        let items = await box.allItems()
        let result = PhoneRecord.records(local: [], submissions: items, feed: [row, row], identity: identity, workspaceID: space.id)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.text, text)
        XCTAssertEqual(result.first?.id, item.id.uuidString)
        XCTAssertNotEqual(result.first?.date, .distantPast)
        XCTAssertTrue(PhoneRecord.records(local: [], submissions: items, feed: [row], identity: nil, workspaceID: nil).isEmpty)
    }

    func testSearchQuotesOnlySavedOriginalsAndPreservesConditions() async throws {
        let (_, box, identity) = try makeStore()
        let local = try await box.saveLocal(text: text)
        let question = try await box.enqueue(text: "单用户串行 p95 是多少？", workspace: space, identity: identity, operation: "ask")
        let preview = FeedItem(id: "cap_2", type: "capture", workspaceID: space.id, title: "单用户串行 p95",
                               status: "saved", indexStatus: nil, acceptedAt: "2026-12-11T16:00:00.000Z")
        let records: [PhoneRecord] = [.preview(preview), .submitted(question, nil), .local(local)]
        for query in ["单用户串行", "P95", "单用户串行 p95 是多少？"] {
            let matches = NoteMatch.search(query, in: records)
            XCTAssertEqual(matches.map(\.id), [local.id.uuidString])
            XCTAssertEqual(matches.first?.excerpt, text)
        }
        XCTAssertTrue(NoteMatch.search("消失的火星样本", in: records).isEmpty)
        XCTAssertTrue(NoteMatch.search("    ", in: records).isEmpty)
        XCTAssertTrue(NoteMatch.search("单用户", in: [.preview(preview)]).isEmpty)
    }
}

extension PhoneLibraryTests {
    func testPhoneFileImportPreservesMarkdownAndUTF8AtTheBoundary() async throws {
        let (directory, box, _) = try makeStore()
        let file = directory.appending(path: "中文测试.md")
        for sample in ["# 记录\r\n" + text, String(repeating: "🌿", count: 4000)] {
            try Data(sample.utf8).write(to: file)
            let value = try await PhoneTextFile.read(file)
            XCTAssertTrue(value.utf8.elementsEqual(sample.utf8))
        }
        let snapshot = await box.snapshot()
        XCTAssertTrue(snapshot.localNotes.isEmpty && snapshot.items.isEmpty, "Import must wait for review")
    }

    func testPhoneFileImportRejectsPartialBinaryExternalAndOverlongContent() async throws {
        let (directory, _, _) = try makeStore()
        let file = directory.appending(path: "note.txt")
        for bytes in [Data(), Data([0xff, 0xfe]), Data([65, 0, 66]), Data("  \n".utf8),
                      Data(String(repeating: "张", count: 4001).utf8), Data(repeating: 65, count: 16001)] {
            try bytes.write(to: file)
            do { _ = try await PhoneTextFile.read(file); XCTFail("Invalid file accepted") }
            catch { XCTAssertTrue(error is WatchCoreError) }
        }
        try Data(text.utf8).write(to: file)
        for url in [file, directory, URL(string: "https://example.invalid/import.md")!] {
            do { _ = try await PhoneTextFile.read(url, fromOpenURL: true); XCTFail("External path accepted") }
            catch { XCTAssertEqual(error as? WatchCoreError, .invalidText) }
        }
    }
}

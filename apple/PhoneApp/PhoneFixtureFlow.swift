#if DEBUG && PHONE_DEVICE_CHECKS && PHONE_FIXTURE_FLOW
import Foundation
import WatchCore

/// Real-device acceptance only. Requires a new, single-space grant for this
/// particular run. The test owner must use a loopback replay provider.
/// No application account, real notebook or caller-supplied note is accepted.
enum PhoneFixtureFlow {
    enum Stage: String {
        case pair, accept, offline, submit, recover, search, ask, report, verify, finish
    }
    static let text = "智能助手隔离测试：松针样本 837，离线记录。\n恢复后保留中文原文与标点。🙂"
    static let questions = ["300 份合成资料的检索中位延迟和 P95 是多少？",
                            "实验 A 在 2027 年真实用户长期研究中的准确率是多少？"]

    static func run(_ value: String, token: UUID, directory: URL) async -> String {
        guard let stage = Stage(rawValue: value) else { return "无效步骤" }
        let receipt = directory.appending(path: stage.rawValue + ".json")
        var result = [String: String]()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            result["outcome"] = try await perform(stage, token: token, directory: directory)
        } catch {
            let safe = ["HOST_UNREACHABLE", "CONNECTION_TIMEOUT", "HOST_NOT_FOUND", "NETWORK_UNAVAILABLE",
                        "TLS_CHECK_FAILED", "DEVICE_AUTH_REQUIRED", "SCOPE_DENIED", "INVALID_EVIDENCE",
                        "INVALID_RESPONSE", "REVISION_CONFLICT", "MODEL_NOT_CONFIGURED", "REPORT_NOT_READY"]
            let code = (error as? APIError)?.code ?? ""
            result["failure"] = safe.contains(code) ? code : "CHECK_FAILED"
        }
        do { try JSONEncoder().encode(result).write(to: receipt, options: [.atomic, .completeFileProtection]) }
        catch { return "无法写入回执" }
        return "隔离测试 · \(stage.rawValue)\n\(result["outcome"] ?? result["failure"] ?? "")"
    }

    static func perform(_ stage: Stage, token: UUID, directory: URL) async throws -> String {
        let key = "check-" + token.uuidString
        let codeFile = directory.appending(path: "pending.json")
        if stage == .finish {
            try DeviceVault.remove(account: key)
            try DeviceVault.remove(account: key + "-pending")
            if FileManager.default.fileExists(atPath: codeFile.path) { try FileManager.default.removeItem(at: codeFile) }
            return "test-credentials-removed"
        }
        guard let origin = Bundle.main.object(forInfoDictionaryKey: "APIBaseURL") as? String,
              URL(string: origin)?.host?.hasSuffix(".local") == true,
              let pin = Bundle.main.object(forInfoDictionaryKey: "PhoneLANAnchor") as? String, !pin.isEmpty else {
            throw WatchCoreError.invalidOrigin
        }
        let client = try APIClient(origin: origin)
        defer { client.cancelRequests() }
        let workspaceName = "隔离回放 " + token.uuidString
        if stage == .pair {
            _ = try await client.diagnostics()
            var pending = try DeviceVault.load(PendingPairing.self, account: key + "-pending") ?? PendingPairing.create(origin: origin)
            guard pending.origin == origin else { throw WatchCoreError.identityChanged }
            try DeviceVault.save(pending, account: key + "-pending")
            let response = try await client.pair(pending.request)
            guard response.status == "pending", let code = response.userCode else { throw WatchCoreError.invalidState }
            pending.pairingID = response.pairingID
            try DeviceVault.save(pending, account: key + "-pending")
            // One-time display code for a local, protected test runner, never the device secret.
            try JSONEncoder().encode(["id":response.pairingID, "code":code])
                .write(to: codeFile, options: [.atomic, .completeFileProtection])
            return "pending"
        }
        if stage == .accept {
            guard let pending = try DeviceVault.load(PendingPairing.self, account: key + "-pending"),
                  let id = pending.pairingID, pending.origin == origin else { throw WatchCoreError.invalidState }
            let response = try await client.pairingStatus(id: id, secret: pending.secret)
            guard response.status == "approved", let device = response.deviceID,
                  let owner = response.ownerID, let deployment = response.deploymentID,
                  let space = response.defaultWorkspace, space.name == workspaceName,
                  response.allowedWorkspaces == [space], response.capabilities?.evidence == true,
                  let expires = response.deviceExpiresAt else { throw WatchCoreError.identityChanged }
            let identity = try BackendIdentity(backendOrigin: origin, deploymentID: deployment, ownerID: owner)
            let connection = ActiveConnection(secret: pending.secret, identity: identity, deviceID: device,
                defaultWorkspace: space, allowedWorkspaces: [space], askAvailable: response.capabilities?.ask,
                evidenceAvailable: true, expiresAt: expires)
            try DeviceVault.save(connection, account: key)
            try DeviceVault.remove(account: key + "-pending")
            try FileManager.default.removeItem(at: codeFile)
            return "approved-keychain"
        }
        guard let active = try DeviceVault.load(ActiveConnection.self, account: key),
              active.identity.backendOrigin == client.origin, let space = active.defaultWorkspace,
              space.name == workspaceName else { throw WatchCoreError.identityChanged }
        let store = try Outbox(directory: directory.appending(path: "queue"))
        if stage == .offline {
            do { _ = try await client.diagnostics(); throw WatchCoreError.invalidState }
            catch let failure as APIError where ["HOST_UNREACHABLE","CONNECTION_TIMEOUT","NETWORK_UNAVAILABLE"].contains(failure.code) {
                let note = try await store.saveLocal(text: text)
                let item = try await store.queueReviewedNote(note, workspace: space, identity: active.identity)
                guard item.state == .pending, item.attemptCount == 0 else { throw WatchCoreError.invalidState }
                return "saved-offline-" + failure.code
            }
        }
        let me = try await client.me(secret: active.secret)
        guard try me.identity(origin: origin) == active.identity, me.deviceID == active.deviceID,
              me.allowedWorkspaces == [space], me.capabilities.evidence == true else { throw WatchCoreError.identityChanged }
        let items = await store.allItems()
        switch stage {
        case .submit, .recover:
            let first = stage == .submit
            guard items.count == 1, let item = items.first, item.payload.text.utf8.elementsEqual(text.utf8),
                  item.state == (first ? .pending : .submissionUnknown), item.attemptCount == (first ? 0 : 1) else {
                throw WatchCoreError.invalidState
            }
            let attempt = try await store.beginAttempt(id: item.id, identity: active.identity)
            let receipt = try await client.capture(attempt, secret: active.secret)
            let reference = directory.appending(path: "capture-hash")
            let digest = Data(CredentialHash.sha256(receipt.captureID).utf8)
            if first {
                try digest.write(to: reference, options: [.atomic, .completeFileProtection])
                // Intentionally interrupt before acknowledgment. Restart will reuse the original request bytes.
                return "acknowledgment-withheld"
            }
            guard try Data(contentsOf: reference) == digest else { throw WatchCoreError.invalidAcknowledgement }
            try await store.acknowledge(id: item.id, identity: active.identity, receipt: receipt)
            let feed = try await client.feed(secret: active.secret)
            let history = PhoneRecord.records(local: [], submissions: await store.allItems(), feed: feed.items,
                                               identity: active.identity, workspaceID: space.id)
            guard await store.pendingCount() == 0, feed.items.count == 1, history.count == 1,
                  history.first?.text == text else { throw WatchCoreError.invalidState }
            return "same-receipt-one-record"
        case .search:
            let result = try await client.search(workspace: space.id, query: "松针样本", secret: active.secret)
            guard result.excerpts.contains(where: { $0.quote.utf8.elementsEqual(text.utf8) }) else {
                throw WatchCoreError.invalidText
            }
            return "exact-chinese-quote"
        case .ask:
            guard me.capabilities.ask, items.count == 1, items.first?.state == .acknowledged else {
                throw WatchCoreError.invalidState
            }
            for question in questions {
                let item = try await store.enqueue(text: question, workspace: space, identity: active.identity, operation: "ask")
                let attempt = try await store.beginAttempt(id: item.id, identity: active.identity)
                let answer = try await client.ask(attempt, secret: active.secret)
                try await store.acknowledgeAsk(id: item.id, identity: active.identity, receipt: answer)
            }
            return "two-questions-accepted"
        case .report, .verify:
            guard let first = items.first(where: { $0.payload.text == questions[0] })?.serverResourceID,
                  let second = items.first(where: { $0.payload.text == questions[1] })?.serverResourceID,
                  case .ready(let brief) = try await client.jobBrief(id: first, secret: active.secret) else {
                throw APIError(code: "REPORT_NOT_READY")
            }
            let report = try await client.report(workspace: space.id, brief: brief, secret: active.secret)
            guard report.excerpts.contains(where: { $0.quote.contains("单用户串行") }),
                  report.sections.flatMap(\.statements).contains(where: { $0.text.contains("单用户串行") }) else {
                throw WatchCoreError.invalidText
            }
            let headline = brief.watchBrief.headline.contains("单用户串行")
            let bullet = brief.watchBrief.bullets.first?.text.contains("单用户串行") == true
            if stage == .report, !headline, !bullet, brief.resultRevision == 1 { return "condition-missing-in-brief" }
            let status = try await client.jobStatus(id: second, secret: active.secret)
            guard stage == .verify, headline, bullet, brief.resultRevision == 2, status.status == "needs_attention",
                  status.error?.code == "MODEL_REQUEST_UNKNOWN", !status.briefReady else { throw WatchCoreError.invalidState }
            return "condition-restored-timeout-unknown"
        default: throw WatchCoreError.invalidState
        }
    }
}
#endif

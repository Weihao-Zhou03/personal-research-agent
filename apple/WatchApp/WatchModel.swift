import Foundation
import SwiftUI
import WatchCore

@MainActor
final class WatchModel: ObservableObject {
    @Published private(set) var active: ActiveConnection?
    @Published private(set) var pending: PendingPairing?
    @Published private(set) var items: [OutboxItem] = []
    @Published private(set) var localNotes: [LocalNote] = []
    @Published private(set) var connectionIssue: String?
    @Published private(set) var lastContact: Date?
    @Published private(set) var diagnosing = false
    private var syncRequested = false
    @Published private(set) var feed: [FeedItem] = []
    @Published private(set) var feedDate: Date?
    @Published private(set) var nextFeedCursor: String?
    @Published private(set) var jobStatuses: [String: JobStatus] = [:]
    @Published private(set) var briefs: [String: BriefResult] = [:]
    @Published private(set) var jobReadDates: [String: Date] = [:]
    @Published private(set) var message = ""
    @Published private(set) var diagnostic = "尚未连接真实服务"
    @Published private(set) var busy = false
    @Published private(set) var deletingLocalContent = false
    @Published private(set) var foreground = false
    @Published var selectedWorkspaceID = ""

    let origin: String
    private var outbox: Outbox?
    private let support: URL
    @Published private(set) var contentGeneration = UUID()
    private var requests: [ObjectIdentifier: APIClient] = [:]

    var workspace: Workspace? {
        active?.allowedWorkspaces.first { $0.id == selectedWorkspaceID } ?? active?.defaultWorkspace ?? active?.allowedWorkspaces.first
    }
    var pendingCount: Int { items.filter { $0.state != .acknowledged }.count }
    var askAvailable: Bool { active?.askAvailable == true }

    init() {
        origin = Bundle.main.object(forInfoDictionaryKey: "APIBaseURL") as? String ?? ""
        support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ResearchAgent", isDirectory: true)
        do {
            outbox = try Outbox(directory: support)
            active = try DeviceVault.load(ActiveConnection.self, account: "active")
            pending = try DeviceVault.load(PendingPairing.self, account: "pending")
            let configuredOrigin = try? BackendIdentity.normalizedOrigin(origin)
            if let connection = active, connection.identity.backendOrigin != configuredOrigin {
                // Keep the old Keychain record, but do not activate it against a new configured backend.
                active = nil
                message = "服务地址改变，请重新连接。旧原文已冻结。"
            }
            selectedWorkspaceID = workspace?.id ?? ""
            if pending?.origin != configuredOrigin { pending = nil }
            loadFeed(); loadJobs()
        } catch { message = "本地保存不可用。请保留应用数据，暂勿卸载。" }
    }

    func setForeground(_ value: Bool) async {
        foreground = value
        await refreshItems()
        if value { await sync() }
    }
    func refreshItems() async {
        let generation = contentGeneration
        guard let latest = await outbox?.snapshot() else { return }
        guard contentGeneration == generation else { return }
        items = latest.items
        localNotes = latest.localNotes
    }

    func diagnose() async {
        guard !diagnosing else { return }
        diagnosing = true; defer { diagnosing = false }
        do {
            let client = try trackedClient(origin: origin); defer { untrack(client) }
            let result = try await client.diagnostics()
            diagnostic = "服务 \(result.version)\n请求 \(result.requestID)"
        } catch { diagnostic = "服务不可达：\(problem(error))" }
    }

    func startPairing() async {
        guard foreground, !busy, !deletingLocalContent else { return }; busy = true; defer { endOperation() }
        let generation = contentGeneration
        do {
            let client = try trackedClient(origin: origin); defer { untrack(client) }
            // Retry an existing request after a lost response with identical secret, ID and name.
            var value: PendingPairing
            if let existing = pending { value = existing }
            else { value = try PendingPairing.create(origin: client.origin) }
            guard value.origin == client.origin else { throw WatchCoreError.identityChanged }
            try DeviceVault.save(value, account: "pending")
            pending = value
            let response = try await client.pair(value.request)
            guard contentGeneration == generation, pending?.requestID == value.requestID, pending?.secret == value.secret else {
                throw APIError(code: "CONNECTION_CHANGED")
            }
            guard response.schemaVersion == "1" else { throw WatchCoreError.unsupportedSchema }
            value.pairingID = response.pairingID; value.userCode = response.userCode
            value.expiresAt = response.expiresAt
            if response.approvalURL == client.origin + "/owner#pair" { value.approvalURL = response.approvalURL }
            try DeviceVault.save(value, account: "pending"); pending = value
            message = "请在已登录的网页核对并批准。"
            try await applyPairing(response, pending: value)
        } catch {
            guard contentGeneration == generation else { return }
            message = "连接未完成：\(problem(error))。可安全重试。"
        }
    }

    func checkPairing() async {
        guard foreground, !busy, !deletingLocalContent, let value = pending, let id = value.pairingID else { return }
        busy = true; defer { endOperation() }
        let generation = contentGeneration
        do {
            let client = try trackedClient(origin: value.origin); defer { untrack(client) }
            let response = try await client.pairingStatus(id: id, secret: value.secret)
            guard contentGeneration == generation else { return }
            try await applyPairing(response, pending: value)
        } catch {
            guard contentGeneration == generation else { return }
            message = "配对状态未确认：\(problem(error))"
        }
    }

    private func applyPairing(_ response: PairingResponse, pending value: PendingPairing) async throws {
        guard self.pending?.requestID == value.requestID, self.pending?.secret == value.secret else {
            throw APIError(code: "CONNECTION_CHANGED")
        }
        guard response.schemaVersion == "1", value.pairingID == nil || value.pairingID == response.pairingID else {
            throw APIError(code: "INVALID_RESPONSE")
        }
        switch response.status {
        case "approved":
            guard let owner = response.ownerID, let deployment = response.deploymentID,
                  let device = response.deviceID, let expires = response.deviceExpiresAt,
                  let allowed = response.allowedWorkspaces else { throw APIError(code: "INVALID_RESPONSE") }
            let identity = try BackendIdentity(backendOrigin: value.origin, deploymentID: deployment, ownerID: owner)
            let next = ActiveConnection(secret: value.secret, identity: identity, deviceID: device,
                defaultWorkspace: response.defaultWorkspace, allowedWorkspaces: allowed, askAvailable: response.capabilities?.ask,
                evidenceAvailable: response.capabilities?.evidence, expiresAt: expires)
            try DeviceVault.save(next, account: "active") // Commit identity and secret in a single Keychain update.
            active = next; selectedWorkspaceID = next.defaultWorkspace?.id ?? allowed.first?.id ?? ""
            connectionIssue = nil; lastContact = Date()
            contentGeneration = UUID()
            feed = []; feedDate = nil; nextFeedCursor = nil; jobStatuses = [:]; briefs = [:]; jobReadDates = [:]
            loadFeed(); loadJobs()
            try DeviceVault.remove(account: "pending"); pending = nil
            message = "已连接资料库。"
            syncRequested = true
        case "expired", "denied", "cancelled", "revoked":
            try DeviceVault.remove(account: "pending"); pending = nil
            message = "本次配对已失效，可重新申请；原连接和待发送内容仍保留。"
        case "pending": message = "等待网页批准。"
        default: throw APIError(code: "INVALID_PAIRING_STATUS")
        }
    }

    func saveCapture(_ text: String, operation: String = "capture", workspace: Workspace,
                     confirmedIdentity: BackendIdentity) async -> Bool {
        guard !deletingLocalContent else { message = "正在清理本机内容，请稍后保存。"; return false }
        guard let active, let outbox else { message = "请先连接并选择空间。"; return false }
        guard active.identity == confirmedIdentity,
              active.allowedWorkspaces.contains(where: { $0.id == workspace.id }) else {
            message = "连接或空间已变化，请返回重新核对；原文尚未保存。"; return false
        }
        let generation = contentGeneration
        guard operation != "ask" || askAvailable else { message = "资料问答暂未就绪，现有待发送问题仍保留。"; return false }
        do {
            _ = try await outbox.enqueue(text: text, workspace: workspace, identity: active.identity, operation: operation)
            guard isCurrent(active, generation: generation) else { return false }
            await refreshItems()
            message = "已保存在\(ResearchDevice.name)，待上传。"
            return true
        } catch { message = "未能保存：\(code(error))"; return false }
    }

    /// Foreground/manual only. Each item is attempted once per invocation; no background promise.
    func sync() async {
        guard foreground, !deletingLocalContent, let active, let outbox else { return }
        if busy { syncRequested = true; return }
        syncRequested = false
        let generation = contentGeneration
        busy = true; defer { endOperation() }
        do {
            let configuredOrigin = try BackendIdentity.normalizedOrigin(origin)
            guard configuredOrigin == active.identity.backendOrigin else { throw WatchCoreError.identityChanged }
            let client = try trackedClient(origin: active.identity.backendOrigin); defer { untrack(client) }
            let me = try await client.me(secret: active.secret)
            guard isCurrent(active, generation: generation) else { return }
            guard try me.identity(origin: client.origin) == active.identity, me.deviceID == active.deviceID else { throw WatchCoreError.identityChanged }
            guard me.capabilities.capture else { throw APIError(code: "SCOPE_DENIED", status: 403) }
            var refreshed = active
            refreshed.defaultWorkspace = me.defaultWorkspace; refreshed.allowedWorkspaces = me.allowedWorkspaces
            refreshed.askAvailable = me.capabilities.ask
            refreshed.evidenceAvailable = me.capabilities.evidence
            try DeviceVault.save(refreshed, account: "active"); self.active = refreshed
            selectedWorkspaceID = workspace?.id ?? ""
            if connectionIssue != nil { message = "已恢复连接。" }
            connectionIssue = nil; lastContact = Date()
            for item in await outbox.allItems() where item.state != .acknowledged && item.identity == active.identity {
                guard foreground, isCurrent(active, generation: generation) else { break }
                if item.operation == "ask" && !me.capabilities.ask { continue }
                if let until = await outbox.pauseUntil(identity: active.identity, operation: item.operation) {
                    message = "服务暂时限流，\(until.formatted(date: .omitted, time: .shortened)) 后可重试。"
                    continue
                }
                guard me.allowedWorkspaces.contains(where: { $0.id == item.payload.workspaceID }) else {
                    try await outbox.recordFailure(id: item.id, code: "WORKSPACE_UNAVAILABLE", blocked: true)
                    continue
                }
                do {
                    let attempt = try await outbox.beginAttempt(id: item.id, identity: active.identity)
                    guard foreground, isCurrent(active, generation: generation) else { return }
                    if item.operation == "ask" {
                        let receipt = try await client.ask(attempt, secret: active.secret)
                        guard isCurrent(active, generation: generation) else { return }
                        try await outbox.acknowledgeAsk(id: item.id, identity: active.identity, receipt: receipt)
                        message = "问题已提交，稍后查看简报。"
                    } else {
                        let receipt = try await client.capture(attempt, secret: active.secret)
                        guard isCurrent(active, generation: generation) else { return }
                        try await outbox.acknowledge(id: item.id, identity: active.identity, receipt: receipt)
                        message = "已保存到资料库。"
                    }
                } catch {
                    guard isCurrent(active, generation: generation) else { return }
                    let api = error as? APIError
                    if api?.status == 429 {
                        try await outbox.recordRateLimit(identity: active.identity, operation: item.operation,
                            until: api?.retryAfterUntil ?? RetryAfter.deadline(nil))
                    }
                    let blocked = api.map { (400..<500).contains($0.status) && $0.status != 429 } ?? false
                    try await outbox.recordFailure(id: item.id, code: code(error), blocked: blocked)
                    message = "提交结果待确认，原文仍在\(ResearchDevice.name)。"
                    if api?.status == 401 || api?.retryable == true { break }
                }
            }
            guard foreground, isCurrent(active, generation: generation) else { await refreshItems(); return }
            let result = try await client.feed(secret: active.secret)
            guard foreground, isCurrent(active, generation: generation) else { return }
            guard result.schemaVersion == "1" else { throw WatchCoreError.unsupportedSchema }
            feed = result.items; nextFeedCursor = result.nextCursor; feedDate = Date(); try saveFeed(identity: active.identity)
        } catch {
            guard isCurrent(active, generation: generation) else { return }
            if (error as? APIError)?.status == 401 {
                self.active?.evidenceAvailable = false
                self.active?.askAvailable = false
            }
            connectionIssue = problem(error)
            message = "尚未同步：\(problem(error))。未确认内容继续保留。"
        }
        await refreshItems()
    }

    private func endOperation() {
        busy = false
        guard syncRequested else { return }
        syncRequested = false
        Task { await sync() }
    }

    /// A results-list refresh never flushes the outbox or starts generation.
    func refreshFeed() async { await readFeed(cursor: nil) }

    func loadMoreFeed() async {
        guard let cursor = nextFeedCursor else { return }
        await readFeed(cursor: cursor)
    }

    private func readFeed(cursor: String?) async {
        guard foreground, !busy, !deletingLocalContent, let active else { return }
        let generation = contentGeneration
        busy = true; defer { endOperation() }
        do {
            let client = try trackedClient(origin: active.identity.backendOrigin); defer { untrack(client) }
            let page = try await ReadOnlyWatchReader.feed(client: client, identity: active.identity, secret: active.secret, cursor: cursor) {
                self.foreground && self.isCurrent(active, generation: generation)
            }
            if cursor == nil { feed = page.items }
            else {
                var seen = Set(feed.map(\.id))
                feed.append(contentsOf: page.items.filter { seen.insert($0.id).inserted })
            }
            nextFeedCursor = page.nextCursor; feedDate = Date(); try saveFeed(identity: active.identity)
        } catch {
            guard isCurrent(active, generation: generation) else { return }
            message = "未能读取列表：\(code(error))。上次缓存仍保留。"
        }
    }

    func pollFeed() async {
        guard foreground, !Task.isCancelled else { return }
        let generation = contentGeneration
        let deadline = Date().addingTimeInterval(60)
        await refreshFeed()
        for seconds in ForegroundPolling.delays {
            guard contentGeneration == generation, foreground, !Task.isCancelled, Date() < deadline, ForegroundPolling.hasPendingAsk(feed) else { return }
            do { try await Task.sleep(nanoseconds: seconds * 1_000_000_000) } catch { return }
            guard contentGeneration == generation, foreground, !Task.isCancelled, Date() < deadline else { return }
            await refreshFeed()
        }
    }

    func refreshJob(_ jobID: String) async {
        guard foreground, !deletingLocalContent, let active else { return }
        let generation = contentGeneration
        do {
            let client = try trackedClient(origin: active.identity.backendOrigin); defer { untrack(client) }
            let me = try await client.me(secret: active.secret)
            guard foreground, isCurrent(active, generation: generation), me.deviceID == active.deviceID, try me.identity(origin: client.origin) == active.identity else { throw WatchCoreError.identityChanged }
            let status = try await client.jobStatus(id: jobID, secret: active.secret)
            guard foreground, isCurrent(active, generation: generation) else { return }
            var brief: BriefResult?
            if status.briefReady, case .ready(let value) = try await client.jobBrief(id: jobID, secret: active.secret) { brief = value }
            guard foreground, isCurrent(active, generation: generation) else { return }
            jobStatuses[jobID] = status
            briefs[jobID] = brief
            jobReadDates[jobID] = Date(); try saveJobs(identity: active.identity)
        } catch {
            guard isCurrent(active, generation: generation) else { return }
            if let status = (error as? APIError)?.status, [401, 403, 404].contains(status) {
                jobStatuses[jobID] = nil
                briefs[jobID] = nil
                jobReadDates[jobID] = nil
                try? saveJobs(identity: active.identity)
            }
            message = "任务状态未更新：\(code(error))，可稍后手动刷新。"
        }
    }

    func pollJob(_ jobID: String) async {
        guard foreground, !Task.isCancelled else { return }
        let generation = contentGeneration
        let deadline = Date().addingTimeInterval(60)
        await refreshJob(jobID)
        for seconds in ForegroundPolling.delays {
            guard contentGeneration == generation, foreground, !Task.isCancelled, Date() < deadline, jobStatuses[jobID]?.terminal != true else { return }
            do { try await Task.sleep(nanoseconds: seconds * 1_000_000_000) } catch { return }
            guard contentGeneration == generation, foreground, !Task.isCancelled, Date() < deadline else { return }
            await refreshJob(jobID)
        }
    }

    func cancel(_ item: OutboxItem) async {
        do { try await outbox?.cancelNeverAttempted(id: item.id); await refreshItems() }
        catch { message = "该项目已经尝试提交，请同步核对。" }
    }
    #if os(iOS)
    var evidenceAvailable: Bool { active?.evidenceAvailable == true && workspace != nil }

    func searchEvidence(_ query: String, workspace: String) async throws -> EvidenceSearch {
        try await readEvidence(workspace: workspace) { client, secret in
            try await client.search(workspace: workspace, query: query, secret: secret)
        }
    }

    func loadReport(_ brief: BriefResult, workspace: String) async throws -> EvidenceReport {
        let report = try await readEvidence(workspace: workspace) { client, secret in
            try await client.report(workspace: workspace, brief: brief, secret: secret)
        }
        guard briefs[brief.jobID]?.resultRevision == report.resultRevision else {
            throw APIError(code: "REVISION_CONFLICT", status: 409)
        }
        return report
    }

    private func readEvidence<T: Sendable>(workspace id: String,
        fetch: (APIClient, String) async throws -> T) async throws -> T {
        guard let active, foreground, evidenceAvailable, !deletingLocalContent, workspace?.id == id else {
            throw WatchCoreError.identityChanged
        }
        let generation = contentGeneration
        let client = try trackedClient(origin: active.identity.backendOrigin)
        defer { untrack(client) }
        return try await PhoneEvidenceReader.read(client: client, identity: active.identity, deviceID: active.deviceID,
            workspace: id, secret: active.secret, isCurrent: {
                self.foreground && self.evidenceAvailable && self.workspace?.id == id && self.isCurrent(active, generation: generation)
            }) { try await fetch(client, active.secret) }
    }

    func evidenceProblem(_ error: Error) -> String {
        switch (error as? APIError)?.code {
        case "SCOPE_DENIED", "WORKSPACE_FORBIDDEN": return "请在 Mac 的「设备记录」核对原文和问答权限，然后在手机同步。"
        case "INVALID_RESULT", "INVALID_EVIDENCE", "INVALID_RESPONSE": return "原文或报告未通过校验。请在 Mac 查看原始资料。"
        case "REVISION_CONFLICT": return "报告已更新，请先刷新简报，再核对引用。"
        case "REPORT_NOT_READY": return "报告还没准备好，稍后再刷新。"
        case "RATE_LIMITED": return "请求较多，请稍后再查。"
        default: return problem(error)
        }
    }

    var records: [PhoneRecord] {
        PhoneRecord.records(local: localNotes, submissions: items, feed: feed,
                            identity: active?.identity, workspaceID: workspace?.id)
    }

    func saveLocal(_ text: String, replacing original: LocalNote? = nil) async -> Bool {
        await changeNotes("已保存在这台 iPhone。") { box in
            try await box.saveLocal(text: text, replacing: original)
        }
    }

    func removeLocal(_ note: LocalNote) async -> Bool {
        await changeNotes("已删除这条本机随记。") { box in try await box.removeLocal(note) }
    }

    func keepOnDevice(_ item: OutboxItem) async -> Bool {
        await changeNotes("已改为仅保留在本机。") { box in try await box.keepOnDevice(id: item.id) }
    }

    func queueReviewedNote(_ note: LocalNote, workspace: Workspace, identity: BackendIdentity) async -> Bool {
        guard active?.identity == identity, active?.allowedWorkspaces.contains(workspace) == true else {
            message = "连接或空间有变化，请重新核对。原文仍在本机。"
            return false
        }
        return await changeNotes("随记已加入待发送。") { box in
            try await box.queueReviewedNote(note, workspace: workspace, identity: identity)
        }
    }

    private func changeNotes(_ success: String, perform: (Outbox) async throws -> Void) async -> Bool {
        guard let outbox, !deletingLocalContent else { message = "暂时无法写入，请保留原文后重试。"; return false }
        let generation = contentGeneration
        do {
            try await perform(outbox)
            await refreshItems()
            guard generation == contentGeneration else { return false }
            message = success
            return true
        } catch {
            message = "未能保存更改：\(problem(error))"
            return false
        }
    }
    #endif

    func disconnect() {
        do {
            stopContentRequests()
            try DeviceVault.remove(account: "pending"); pending = nil
            try DeviceVault.remove(account: "active"); active = nil; feed = []; feedDate = nil
            lastContact = nil; connectionIssue = nil; selectedWorkspaceID = ""
            nextFeedCursor = nil; jobStatuses = [:]; briefs = [:]; jobReadDates = [:]
            message = "已解除本机连接，待发送原文仍保留。服务端撤销请在网页操作。"
        } catch { message = "无法更改连接，请稍后重试。" }
    }
    func cancelPendingPairing() {
        do {
            try DeviceVault.remove(account: "pending"); pending = nil
            message = "已放弃本次配对，原连接和待发送原文仍保留。"
        } catch { message = "配对请求未能清理，请稍后重试。" }
    }
    func clearCache() async {
        guard !deletingLocalContent else { return }
        deletingLocalContent = true; stopContentRequests(); defer { deletingLocalContent = false }
        do {
            try await outbox?.clearAcknowledged()
            feed = []; feedDate = nil; nextFeedCursor = nil; jobStatuses = [:]; briefs = [:]; jobReadDates = [:]
            if let active {
                let url = cacheURL(identity: active.identity)
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
                let jobs = jobsURL(identity: active.identity)
                if FileManager.default.fileExists(atPath: jobs.path) { try FileManager.default.removeItem(at: jobs) }
            }
            await refreshItems(); message = "已清理已同步缓存；未确认原文已保留。"
        } catch { message = "缓存未能清理；原文仍保留。" }
    }

    /// Invoked only by the separate destructive confirmation in Settings, never by disconnect.
    func deleteLocalContentAfterConfirmation() async {
        guard !deletingLocalContent, let outbox else { return }
        deletingLocalContent = true; stopContentRequests(); defer { deletingLocalContent = false }
        do {
            try await outbox.deleteAllLocalContentAfterConfirmation()
            feed = []; feedDate = nil; nextFeedCursor = nil; jobStatuses = [:]; briefs = [:]; jobReadDates = [:]
            // Only app-owned partition cache names, never credentials or arbitrary support files.
            for url in try FileManager.default.contentsOfDirectory(at: support, includingPropertiesForKeys: nil) {
                if url.lastPathComponent.range(of: "^(jobs-)?feed-v1-[a-f0-9]{64}\\.json$", options: .regularExpression) != nil {
                    try FileManager.default.removeItem(at: url)
                }
            }
            await refreshItems()
            message = "本机原文与缓存已删除，连接仍保留。已接收的服务端内容和任务未删除或取消。"
        } catch {
            await refreshItems()
            message = "本机清理未全部完成，请核对待发送列表后重试；服务器内容不受影响。"
        }
    }

    private struct FeedCache: Codable { let identity: BackendIdentity; let date: Date; let items: [FeedItem]; let nextCursor: String? }
    private struct JobsCache: Codable {
        let identity: BackendIdentity; let date: Date
        let statuses: [String: JobStatus]; let briefs: [String: BriefResult]
        let readDates: [String: Date]?
    }
    private func jobsURL(identity: BackendIdentity) -> URL {
        cacheURL(identity: identity).deletingLastPathComponent().appendingPathComponent("jobs-" + cacheURL(identity: identity).lastPathComponent)
    }
    private func loadJobs() {
        guard let active, let data = try? Data(contentsOf: jobsURL(identity: active.identity)),
              let cache = try? JSONDecoder().decode(JobsCache.self, from: data), cache.identity == active.identity else { return }
        jobStatuses = cache.statuses; briefs = cache.briefs; jobReadDates = cache.readDates ?? [:]
    }
    private func saveJobs(identity: BackendIdentity) throws {
        let cache = JobsCache(identity: identity, date: Date(), statuses: jobStatuses, briefs: briefs, readDates: jobReadDates)
        try JSONEncoder().encode(cache).write(to: jobsURL(identity: identity), options: [.atomic, .completeFileProtection])
    }
    private func isCurrent(_ connection: ActiveConnection, generation: UUID) -> Bool {
        !deletingLocalContent && contentGeneration == generation && active?.identity == connection.identity &&
            active?.secret == connection.secret && active?.deviceID == connection.deviceID
    }
    private func trackedClient(origin: String) throws -> APIClient {
        let client = try APIClient(origin: origin)
        requests[ObjectIdentifier(client)] = client
        return client
    }
    private func untrack(_ client: APIClient) {
        requests.removeValue(forKey: ObjectIdentifier(client))
        client.cancelRequests()
    }
    private func stopContentRequests() {
        syncRequested = false
        contentGeneration = UUID()
        for client in requests.values { client.cancelRequests() }
        requests.removeAll()
    }
    private func cacheURL(identity: BackendIdentity) -> URL {
        let partition = [identity.backendOrigin, identity.deploymentID, identity.ownerID].joined(separator: "\n")
        return support.appendingPathComponent("feed-v1-\(CredentialHash.sha256(partition)).json")
    }
    private func loadFeed() {
        guard let active, let data = try? Data(contentsOf: cacheURL(identity: active.identity)),
              let cache = try? JSONDecoder().decode(FeedCache.self, from: data),
              cache.identity == active.identity else { return }
        feed = cache.items; feedDate = cache.date; nextFeedCursor = cache.nextCursor
    }
    private func saveFeed(identity: BackendIdentity) throws {
        let cache = FeedCache(identity: identity, date: feedDate ?? Date(), items: feed, nextCursor: nextFeedCursor)
        try JSONEncoder().encode(cache).write(to: cacheURL(identity: identity), options: [.atomic, .completeFileProtection])
    }
    private func problem(_ error: Error) -> String {
        switch code(error) {
        case "HOST_NOT_FOUND": return "找不到 Mac，请核对 Wi-Fi 和电脑名称"
        case "NETWORK_UNAVAILABLE": return "请检查网络和「设置 → 隐私与安全性 → 本地网络」权限"
        case "HOST_UNREACHABLE", "CONNECTION_TIMEOUT": return "无法连接，请确认 Mac 已唤醒、服务已启动且连接同一局域网"
        case "TLS_CHECK_FAILED", "INVALID_LAN_CONFIGURATION": return "无法验证服务证书，请在 Mac 核对证书和开发包"
        case "DEVICE_AUTH_REQUIRED": return "设备授权失效，请重新配对"
        case "LOCAL_STATE_UNAVAILABLE": return "记录状态已变化，请重新打开核对"
        case "LOCAL_STORAGE_UNAVAILABLE": return "本机存储不可用，请检查剩余空间"
        default: return code(error)
        }
    }
    private func code(_ error: Error) -> String {
        if let api = error as? APIError { return api.code }
        if let core = error as? WatchCoreError {
            switch core {
            case .capacityReached: return "待发送已满（最多100条 / 1 MiB），请先同步"
            case .invalidText: return "文字不能为空"
            case .textTooLong: return "文字超过本次输入上限，请返回缩短后保存"
            case .identityChanged: return "后端或拥有者改变，旧内容已冻结"
            case .invalidOrigin: return "需要配置有效的 HTTPS 服务地址"
            default: return "LOCAL_STATE_UNAVAILABLE"
            }
        }
        return "LOCAL_STORAGE_UNAVAILABLE"
    }
}

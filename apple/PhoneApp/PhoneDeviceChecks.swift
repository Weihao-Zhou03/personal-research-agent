#if DEBUG && PHONE_DEVICE_CHECKS
import SwiftUI
import WatchCore

/// A separately compiled device test. Never loads the user's vault, notebook
/// or outbox. Standard smoke tests only request GET /diagnostics. The separate
/// PHONE_FIXTURE_FLOW build additionally requires a dedicated test pairing.
struct PhoneDeviceChecks: View {
    @State private var status = "正在验证…"
    @State private var started = false
    @Environment(\.scenePhase) private var phase
    private let sample = "合成测试：仅限单用户串行，检索延迟为 80 毫秒。\n下一步核对中文原文与引用。"

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Label("智能助手", systemImage: "checklist").font(.largeTitle.bold())
            Text("真机自检 · 隔离测试").font(.headline)
            Text(status).monospacedDigit()
        }
        .padding()
        .onChange(of: phase, initial: true) { _, value in
            guard value == .active, !started else { return }
            started = true
            Task { await run() }
        }
    }

    @MainActor private func run() async {
        let args = ProcessInfo.processInfo.arguments
        guard let token = args.last.flatMap(UUID.init(uuidString:)) else {
            status = "请使用独立的测试编号启动。"
            return
        }
        let directory = URL.cachesDirectory.appending(path: "PhoneChecks-\(token.uuidString)", directoryHint: .isDirectory)
        #if PHONE_FIXTURE_FLOW
        if let index = args.firstIndex(of: "--fixture-stage"), index + 1 < args.count {
            status = await PhoneFixtureFlow.run(args[index + 1], token: token, directory: directory)
            return
        }
        #endif
        let receipt = directory.appending(path: args.contains("--reopen-check") ? "reopen.json" : "save.json")
        var results = ["build": Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""]
        do {
            let store = try Outbox(directory: directory)
            if args.contains("--reopen-check") {
                let restored = await store.snapshot()
                guard restored.items.isEmpty, restored.localNotes.count == 1,
                      let note = restored.localNotes.first, note.text.utf8.elementsEqual(sample.utf8) else {
                    throw WatchCoreError.invalidState
                }
                let records = PhoneRecord.records(local: restored.localNotes, submissions: [], feed: [], identity: nil, workspaceID: nil)
                let hits = NoteMatch.search("检索延迟", in: records)
                guard hits.count == 1, hits.first?.excerpt == sample else { throw WatchCoreError.invalidText }
                results["local"] = "reopened-and-found"
                status = "中文原文已恢复，检索命中 1 条。"
            } else {
                guard (await store.snapshot()).localNotes.isEmpty else { throw WatchCoreError.duplicateRequest }
                let draft = try await store.saveLocal(text: "合成测试")
                _ = try await store.saveLocal(text: sample, replacing: draft)
                results["local"] = "saved-and-edited"
                status = "已保存并编辑中文测试随记。"
            }
        } catch {
            results["local"] = "failed"
            status = "本地自检未通过。"
        }
        do {
            let origin = Bundle.main.object(forInfoDictionaryKey: "APIBaseURL") as? String ?? ""
            let client = try APIClient(origin: origin)
            defer { client.cancelRequests() }
            let response = try await client.diagnostics()
            guard response.requestID.hasPrefix("req_"), UUID(uuidString: String(response.requestID.dropFirst(4))) != nil,
                  response.version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil else {
                throw APIError(code: "INVALID_RESPONSE")
            }
            results["version"] = response.version
            results["requestID"] = response.requestID
            status += "\nHTTPS 通过 · \(response.version)\n\(response.requestID)"
        } catch {
            let reason = (error as? APIError)?.code ?? "INVALID_CONFIG"
            let safe = ["CONNECTION_TIMEOUT", "HOST_NOT_FOUND", "HOST_UNREACHABLE", "TLS_CHECK_FAILED",
                        "NETWORK_UNAVAILABLE", "INVALID_RESPONSE", "INVALID_CONFIG", "INVALID_LAN_CONFIGURATION"]
            results["failure"] = safe.contains(reason) ? reason : "HTTP_ERROR"
            status += "\nHTTPS 未通过 · \(results["failure"] ?? "")"
        }
        do {
            try JSONEncoder().encode(results).write(to: receipt, options: [.atomic, .completeFileProtection])
        } catch { status += "\n未能保存测试结果。" }
    }
}
#endif

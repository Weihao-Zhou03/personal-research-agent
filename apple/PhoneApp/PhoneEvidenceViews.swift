import SwiftUI
import WatchCore

struct PhoneExcerptView: View {
    let excerpt: EvidenceExcerpt
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(excerpt.id).font(.caption.bold()).foregroundStyle(Color.agentTeal)
                    .padding(.horizontal, 8).padding(.vertical, 4).background(Color.agentTeal.opacity(0.1), in: Capsule())
                Text(verbatim: excerpt.title).font(.headline)
            }
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 2).fill(Color.agentTeal.opacity(0.5)).frame(width: 3)
                Text(verbatim: excerpt.quote).textSelection(.enabled)
                    .lineLimit(expanded ? nil : 8).lineSpacing(4).frame(maxWidth: .infinity, alignment: .leading)
            }.fixedSize(horizontal: false, vertical: true)
            DisclosureGroup("核对原文与位置", isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("字符区间 [\(excerpt.start), \(excerpt.end)) · 从 0 开始，不含末位")
                    Text("读取时间 \(excerpt.readAt)")
                    Text("来源版本 \(excerpt.sourceVersionID)")
                    Text("原文 SHA-256\n\(excerpt.sha256)").monospaced()
                    Label("片段 SHA-256 已核对", systemImage: "checkmark.shield")
                        .foregroundStyle(Color.agentTeal)
                }.foregroundStyle(.secondary).font(.caption).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
            }.font(.subheadline)
        }
    }
}

struct PhoneJobView: View {
    let jobID: String
    let record: PhoneRecord
    @EnvironmentObject private var model: WatchModel
    @State private var openRevision: Int?
    @State private var report: EvidenceReport?
    @State private var problem = ""
    @State private var loading = false

    private var brief: BriefResult? { model.briefs[jobID] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    if case .preview = record {
                        Label("问题预览", systemImage: "text.bubble").font(.subheadline)
                    } else {
                        Label("我的问题", systemImage: "text.bubble").font(.subheadline)
                    }
                    Text(verbatim: record.text).font(.headline).textSelection(.enabled)
                }.phoneSurface()
                if let brief {
                    briefView(brief)
                    if model.evidenceAvailable {
                        if let report, report.resultRevision == brief.resultRevision, report.workspaceID == model.workspace?.id {
                            PhoneReportView(report: report)
                        } else {
                            Button {
                                problem = ""
                                openRevision = brief.resultRevision
                            } label: {
                                Label(loading ? "读取中…" : "查看完整报告与引用", systemImage: "text.book.closed")
                                    .font(.headline).frame(maxWidth: .infinity)
                            }.buttonStyle(.borderedProminent).controlSize(.large).disabled(loading)
                            if !problem.isEmpty { Text(problem).font(.subheadline).foregroundStyle(.secondary) }
                        }
                    } else {
                        Text("在 Mac 的「设备记录」中允许检索原文并同步，即可查看报告与引用。")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                } else {
                    statusView
                }
                HStack {
                    if let date = model.jobReadDates[jobID] {
                        Text("上次获取 \(date.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("刷新简报") { Task { await model.refreshJob(jobID) } }
                }
            }.padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("资料问答").navigationBarTitleDisplayMode(.inline)
        .task(id: model.foreground) { await model.pollJob(jobID) }
        .task(id: openRevision) { await readReport() }
        .onChange(of: brief?.resultRevision) { _, _ in closeReport() }
        .onChange(of: model.selectedWorkspaceID) { _, _ in closeReport() }
        .onChange(of: model.contentGeneration) { _, _ in closeReport() }
        .onChange(of: model.evidenceAvailable) { _, _ in closeReport() }
        .onChange(of: model.foreground) { _, active in if !active { closeReport() } }
        .onDisappear { closeReport() }
    }

    private func briefView(_ brief: BriefResult) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("简报 · 修订 \(brief.resultRevision)", systemImage: "doc.text")
                Spacer()
                Text("\(brief.sourceCount) 个来源")
            }.font(.subheadline).foregroundStyle(Color.agentTeal)
            if brief.answerStatus != "answered" {
                Text(brief.answerStatus == "insufficient_evidence" ? "证据不足" : "需要澄清")
                    .font(.headline).foregroundStyle(.orange)
            }
            Text(verbatim: brief.watchBrief.headline).font(.title3.bold())
            ForEach(Array(brief.watchBrief.bullets.enumerated()), id: \.offset) { _, bullet in
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: bullet.text).lineSpacing(4)
                    if !bullet.citationIDs.isEmpty {
                        Text("引用 " + bullet.citationIDs.joined(separator: "、"))
                            .font(.caption.bold()).foregroundStyle(Color.agentTeal)
                    }
                }
            }
            Text("简报可能省略条件。使用结论前，请核对完整报告和引文的适用范围。")
                .font(.footnote).foregroundStyle(.secondary)
        }.textSelection(.enabled).phoneSurface()
    }

    private var statusView: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let status = model.jobStatuses[jobID] {
                if status.status == "needs_attention" {
                    Label("结果未知，待人工核对", systemImage: "exclamationmark.triangle").font(.headline)
                    Text("模型请求可能已经产生用量。系统不会自动重新提交，请先到 Mac 查看任务记录。")
                } else {
                    Text(jobStateText(status.status)).font(.headline)
                    if let error = status.error { Text(verbatim: error.message) }
                    if !status.terminal { Text("可以离开此页，稍后在「记录」中查看结果。") }
                }
            } else {
                Text("尚未读到任务状态").font(.headline)
                Text(model.connectionIssue ?? "请确认 Mac 服务可达，稍后刷新简报。").font(.subheadline)
            }
        }.phoneSurface()
    }

    private func closeReport() {
        openRevision = nil
        report = nil
        loading = false
        problem = ""
    }

    @MainActor private func readReport() async {
        guard let brief, let id = model.workspace?.id, openRevision == brief.resultRevision else { return }
        loading = true
        defer { if !Task.isCancelled { loading = false; openRevision = nil } }
        do {
            let loaded = try await model.loadReport(brief, workspace: id)
            guard !Task.isCancelled, openRevision == loaded.resultRevision else { return }
            report = loaded
        } catch {
            guard !Task.isCancelled else { return }
            problem = model.evidenceProblem(error)
        }
    }
}

private struct PhoneReportView: View {
    let report: EvidenceReport

    var body: some View {
        if !report.limitations.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Label("适用范围与限制", systemImage: "info.circle").foregroundStyle(Color.agentTeal).font(.headline)
                ForEach(Array(report.limitations.enumerated()), id: \.offset) { _, text in
                    Text(verbatim: text).textSelection(.enabled)
                }
            }.phoneSurface()
        }
        ForEach(Array(report.sections.enumerated()), id: \.offset) { _, section in
            VStack(alignment: .leading, spacing: 14) {
                Text(verbatim: section.heading).font(.headline)
                ForEach(Array(section.statements.enumerated()), id: \.offset) { _, statement in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(([label(statement.kind)] + statement.citationIDs).joined(separator: " · "))
                            .font(.caption.bold()).foregroundStyle(Color.agentTeal)
                        Text(verbatim: statement.text).lineSpacing(4).textSelection(.enabled)
                    }
                }
            }.phoneSurface()
        }
        if !report.excerpts.isEmpty {
            Text("引用原文 · \(report.excerpts.count)").font(.headline)
            ForEach(report.excerpts) { excerpt in
                PhoneExcerptView(excerpt: excerpt).phoneSurface()
            }
        }
    }

    private func label(_ kind: EvidenceReport.Statement.Kind) -> String {
        switch kind {
        case .fact: return "事实"
        case .inference: return "推断"
        case .suggestion: return "建议"
        }
    }
}

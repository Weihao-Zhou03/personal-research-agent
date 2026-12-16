import SwiftUI
import WatchCore

struct PhoneResearchView: View {
    enum Mode: String, CaseIterable { case phone = "本机原文", ask = "AI 问答" }
    @EnvironmentObject private var model: WatchModel
    let showHistory: () -> Void
    @State private var mode: Mode = .phone
    @State private var query = ""
    @State private var submitted = ""
    @State private var review: PhoneReview?
    @FocusState private var focused: Bool

    private var canAsk: Bool { model.askAvailable && model.workspace != nil }
    private var invalid: Bool {
        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || query.unicodeScalars.count > 1000
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("查询方式", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                VStack(alignment: .leading, spacing: 14) {
                    if mode != .phone, let active = model.active, !active.allowedWorkspaces.isEmpty {
                        Picker("研究空间", selection: $model.selectedWorkspaceID) {
                            ForEach(active.allowedWorkspaces) { Text($0.name).tag($0.id) }
                        }.pickerStyle(.menu)
                    }
                    TextField(mode == .phone ? "输入随记中的关键词…" : "想从资料中了解什么？",
                              text: $query, axis: .vertical)
                        .lineLimit(3...8).focused($focused).accessibilityLabel("检索词或问题")
                    if query.unicodeScalars.count > 1000 { Text("请将问题缩短到 1,000 字以内。").font(.footnote).foregroundStyle(.red) }
                    if mode == .phone {
                        Text("只查这台 iPhone 保存的随记和当前空间的本机原文。离线可用，不调用模型。")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button {
                            focused = false
                            submitted = query
                        } label: {
                            Label("查找原文", systemImage: "magnifyingglass").font(.headline).frame(maxWidth: .infinity)
                        }.buttonStyle(.borderedProminent).controlSize(.large).disabled(invalid)
                    } else {
                        if canAsk {
                            Text("在资料库中寻找证据并生成有引用的简报。任务提交后可以离开，稍后在「记录」查看。")
                                .font(.footnote).foregroundStyle(.secondary)
                        } else {
                            Text(model.active == nil ? "配对后可向指定空间提问。你也可以切到「本机原文」直接查笔记。" :
                                "请在 Mac 资料库管理页启用设备问答，并在「云模型与预算」配置服务。完成后点同步。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Button {
                            guard let space = model.workspace, let identity = model.active?.identity else { return }
                            focused = false
                            review = PhoneReview(text: query, destination: .workspace(space, identity, question: true, moving: nil))
                        } label: {
                            Label("核对问题", systemImage: "text.bubble").font(.headline).frame(maxWidth: .infinity)
                        }.buttonStyle(.borderedProminent).controlSize(.large).disabled(invalid || !canAsk)
                    }
                }.phoneSurface()
                if mode == .phone && !submitted.isEmpty {
                    let matches = NoteMatch.search(submitted, in: model.records)
                    if matches.isEmpty {
                        ContentUnavailableView("未找到相关原文", systemImage: "doc.text.magnifyingglass",
                            description: Text("试试更短的关键词，或先保存一条随记。"))
                    } else {
                        Text("相关原文 · \(matches.count)").font(.headline)
                        ForEach(matches) { result in
                            NavigationLink(destination: PhoneRecordDetail(id: result.id)) {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(verbatim: result.excerpt).lineLimit(8)
                                    HStack {
                                        Label(result.record.label, systemImage: result.record.symbol)
                                        Spacer()
                                        Text("查看整条").foregroundStyle(Color.agentTeal)
                                        Image(systemName: "chevron.right")
                                    }.font(.caption).foregroundStyle(.secondary)
                                }
                            }.buttonStyle(.plain).phoneSurface()
                        }
                    }
                }
                if mode != .phone { PhoneConnectionRow() }
            }.padding(16)
        }.scrollDismissesKeyboard(.interactively)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("查资料")
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { focused = false }
            }
        }
        .onChange(of: query) { _, _ in submitted = "" }
        .onChange(of: mode) { _, _ in submitted = "" }
        .onChange(of: model.selectedWorkspaceID) { _, _ in submitted = "" }
        .sheet(item: $review) { item in
            PhoneReviewSheet(review: item) {
                query = ""
                showHistory()
            }
        }
    }
}

import SwiftUI
import WatchCore

extension PhoneRecord {
    var label: String {
        switch self {
        case .local: return "仅本机"
        case .preview(let row): return isQuestion ? jobStateText(row.status) : "资料库摘要"
        case .submitted(let item, let row):
            switch item.state {
            case .pending: return "待发送"
            case .submissionUnknown: return "提交结果待确认"
            case .blocked: return "需要处理"
            case .acknowledged:
                if isQuestion { return row.map { jobStateText($0.status) } ?? "已接收" }
                if row?.indexStatus == "failed" { return "已保存，索引失败" }
                if row?.indexStatus == "pending" { return "已保存，正在索引" }
                return "已同步"
            }
        }
    }

    var symbol: String {
        if isPending { return "clock" }
        if isQuestion { return "text.bubble" }
        if case .local = self { return "iphone" }
        return "doc.text"
    }
}

struct PhoneRecordRow: View {
    let record: PhoneRecord
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(record.label, systemImage: record.symbol)
                    .foregroundStyle(record.isPending ? Color.orange : Color.agentTeal)
                Spacer()
                Text(record.date, format: .dateTime.month().day().hour().minute()).foregroundStyle(.secondary)
            }.font(.caption.weight(.medium))
            Text(verbatim: record.text.trimmingCharacters(in: .whitespacesAndNewlines))
                .lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.vertical, 3).accessibilityElement(children: .combine)
    }
}

struct PhoneHistoryView: View {
    enum Filter: String, CaseIterable { case all = "全部", notes = "随记", asks = "问答", pending = "待发送" }
    @EnvironmentObject private var model: WatchModel
    @State private var search = ""
    @State private var filter: Filter = .all

    private var records: [PhoneRecord] {
        model.records.filter { item in
            guard search.isEmpty || item.text.localizedStandardContains(search) else { return false }
            switch filter {
            case .all: return true
            case .notes: return !item.isQuestion
            case .asks: return item.isQuestion
            case .pending: return item.isPending
            }
        }
    }

    var body: some View {
        List {
            if let active = model.active, !active.allowedWorkspaces.isEmpty {
                Picker("资料库空间", selection: $model.selectedWorkspaceID) {
                    ForEach(active.allowedWorkspaces) { Text($0.name).tag($0.id) }
                }
            }
            Picker("记录分类", selection: $filter) {
                ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            let visible = records
            if visible.isEmpty {
                ContentUnavailableView("没有匹配的记录", systemImage: "books.vertical",
                    description: Text(search.isEmpty ? "在随记页写下第一条想法，或切换分类和空间。" : "换个关键词，或加载更早的记录。"))
                    .listRowBackground(Color.clear)
            }
            ForEach(visible) { record in
                NavigationLink(destination: PhoneRecordDetail(id: record.id)) { PhoneRecordRow(record: record) }
            }
            if model.nextFeedCursor != nil {
                Button("加载更早的记录") { Task { await model.loadMoreFeed() } }.disabled(model.busy)
            }
            if let date = model.feedDate {
                Text("资料库列表更新于 \(date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.clear)
            }
            if filter == .pending && model.pendingCount > visible.count {
                NavigationLink("查看所有空间的待发送记录", destination: OutboxView())
            }
        }
        .navigationTitle("记录")
        .searchable(text: $search, prompt: "搜索本机和已加载的记录")
        .refreshable { await model.refreshFeed() }
        .task(id: model.foreground) { await model.pollFeed() }
    }
}

struct PhoneRecordDetail: View {
    @EnvironmentObject private var model: WatchModel
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var editing: LocalNote?
    @State private var review: PhoneReview?
    @State private var deleting: LocalNote?
    @State private var error = ""

    var body: some View {
        Group {
            if let record = model.records.first(where: { $0.id == id }) {
                if let job = record.jobID {
                    PhoneJobView(jobID: job, record: record)
                } else {
                    List {
                        Section {
                            Label(record.label, systemImage: record.symbol).foregroundStyle(Color.agentTeal)
                            Text(record.date.formatted(date: .long, time: .shortened)).font(.footnote).foregroundStyle(.secondary)
                            Text(verbatim: record.text).textSelection(.enabled)
                            if case .preview = record {
                                Text("这是资料库返回的标题预览。完整内容可在 Mac 管理页核对。")
                                    .font(.footnote).foregroundStyle(.secondary)
                            } else {
                                ShareLink(item: record.text) { Label("分享原文", systemImage: "square.and.arrow.up") }
                            }
                        }
                        switch record {
                        case .local(let note):
                            Section {
                                Button("编辑随记") { editing = note }
                                if let space = model.workspace, let identity = model.active?.identity {
                                    Button("移到「\(space.name)」…") {
                                        review = PhoneReview(text: note.text, destination: .workspace(space, identity, question: false, moving: note))
                                    }
                                } else {
                                    NavigationLink("连接 Mac 资料库", destination: ConnectionView())
                                }
                                Button("删除这条本机随记…", role: .destructive) { deleting = note }
                            }
                        case .submitted(let item, _):
                            Section("保存位置") {
                                Text(item.workspaceNameAtCreation)
                                if record.isPending {
                                    Button("同步并核对") { Task { await model.sync() } }.disabled(model.busy)
                                    if item.attemptCount == 0 && !record.isQuestion {
                                        Button("改为仅保留在本机") {
                                            Task { if !(await model.keepOnDevice(item)) { error = model.message } }
                                        }
                                    } else if item.attemptCount > 0 {
                                        Text("服务可能已接收。再次同步会核对原请求。").font(.footnote).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        case .preview: EmptyView()
                        }
                        if !error.isEmpty { Text(error).foregroundStyle(.red) }
                    }.navigationTitle(record.isQuestion ? "资料问题" : "随记原文")
                }
            } else {
                ContentUnavailableView("当前列表中已无这条记录", systemImage: "tray",
                    description: Text("请返回列表核对当前空间。"))
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { note in PhoneEditView(note: note) }
        .sheet(item: $review) { item in PhoneReviewSheet(review: item) {} }
        .confirmationDialog("删除后无法恢复这条仅保存在 iPhone 的随记。", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { note in
            Button("删除", role: .destructive) {
                Task { if await model.removeLocal(note) { dismiss() } else { error = model.message } }
            }
            Button("取消", role: .cancel) {}
        }
    }
}

private struct PhoneEditView: View {
    let note: LocalNote
    @EnvironmentObject private var model: WatchModel
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var saving = false
    @State private var error = ""
    init(note: LocalNote) { self.note = note; _text = State(initialValue: note.text) }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading) {
                TextEditor(text: $text).accessibilityLabel("编辑本机随记")
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                Text("仅此 iPhone · \(text.unicodeScalars.count) / 4,000")
                    .font(.caption).foregroundStyle(text.unicodeScalars.count > 4000 ? Color.red : Color.secondary)
            }.padding()
            .navigationTitle("编辑随记").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        guard !saving else { return }
                        saving = true
                        Task {
                            if await model.saveLocal(text, replacing: note) { dismiss() }
                            else { error = model.message; saving = false }
                        }
                    }.disabled(saving || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text.unicodeScalars.count > 4000)
                }
            }
        }.interactiveDismissDisabled(saving || !text.utf8.elementsEqual(note.text.utf8))
    }
}

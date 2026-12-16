import SwiftUI
import UniformTypeIdentifiers
import WatchCore

struct PhoneReview: Identifiable {
    enum Destination {
        case local(LocalNote?)
        case workspace(Workspace, BackendIdentity, question: Bool, moving: LocalNote?)
    }
    let id = UUID()
    let text: String
    let destination: Destination
}

func phoneImportError(_ error: Error) -> String {
    switch error as? WatchCoreError {
    case .textTooLong: return "文件超过 4,000 字。请分成几条随记，或在 Mac 导入完整资料。"
    case .invalidText: return "请选择非空的 UTF-8 文本或 Markdown 文件。也可从随记页点「导入文本」。"
    default: return "文件读取失败，请确认它已下载并可访问。"
    }
}

struct PhoneReviewSheet: View {
    @EnvironmentObject private var model: WatchModel
    @Environment(\.dismiss) private var dismiss
    let review: PhoneReview
    var cancelLabel = "返回修改"
    let didSave: () -> Void
    @State private var saving = false
    @State private var error = ""

    private var title: String {
        switch review.destination {
        case .local(let original): return original == nil ? "保存到本机" : "保存修改"
        case .workspace(_, _, let question, let original):
            if question { return "确认提问" }
            return original == nil ? "确认保存" : "移到资料库"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch review.destination {
                    case .local:
                        Label("仅此 iPhone", systemImage: "iphone")
                        Text("原文保存在本机。连接资料库后也不会自动上传。")
                            .font(.subheadline).foregroundStyle(.secondary)
                    case .workspace(let space, _, let question, _):
                        Label(space.name, systemImage: "books.vertical")
                        Text(question ? "先保存在手机，恢复连接后提交。资料库会把问题和选中的证据发给已配置的模型，可能产生用量。"
                                      : "先保存在手机，恢复连接后同步到这个空间。保存随记不会调用模型。")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Divider()
                    Text(verbatim: review.text).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }.padding(22)
            }
            .navigationTitle("核对内容")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(cancelLabel) { dismiss() }.disabled(saving) }
            }
            .safeAreaInset(edge: .bottom) {
                VStack {
                    if !error.isEmpty { Text(error).font(.footnote).foregroundStyle(.red) }
                    Button(action: save) {
                        Text(saving ? "保存中…" : title).font(.headline).frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).controlSize(.large).disabled(saving || model.deletingLocalContent)
                }.padding().background(.regularMaterial)
            }
        }.interactiveDismissDisabled(saving)
    }

    private func save() {
        guard !saving else { return }
        saving = true
        Task {
            let ok: Bool
            let shouldSync: Bool
            switch review.destination {
            case .local(let note):
                ok = await model.saveLocal(review.text, replacing: note)
                shouldSync = false
            case .workspace(let space, let identity, let question, let note):
                if let note {
                    ok = await model.queueReviewedNote(note, workspace: space, identity: identity)
                } else {
                    ok = await model.saveCapture(review.text, operation: question ? "ask" : "capture",
                                                 workspace: space, confirmedIdentity: identity)
                }
                shouldSync = true
            }
            guard ok else { error = model.message; saving = false; return }
            dismiss()
            didSave()
            if shouldSync { await model.sync() }
        }
    }
}

struct PhoneCaptureView: View {
    @EnvironmentObject private var model: WatchModel
    let showHistory: () -> Void
    @State private var text = ""
    @State private var localOnly = true
    @State private var importing = false
    @State private var reading = false
    @State private var importError = ""
    @State private var review: PhoneReview?
    @FocusState private var focused: Bool

    private var count: Int { text.unicodeScalars.count }
    private var invalid: Bool { count > 4000 || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var destination: String { localOnly ? "仅此 iPhone" : model.workspace?.name ?? "选择空间" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Label("记灵感", systemImage: "pencil.line").font(.headline).foregroundStyle(Color.agentTeal)
                        Spacer()
                        Button { importing = true } label: {
                            Label(reading ? "读取中…" : "导入文本", systemImage: "doc.badge.plus").font(.subheadline)
                        }.disabled(!text.isEmpty || reading)
                    }
                    TextField("写下一个想法，或用键盘听写…", text: $text, axis: .vertical)
                        .font(.body).lineLimit(5...12).focused($focused)
                        .accessibilityLabel("随记正文").accessibilityIdentifier("phone.capture")
                    Divider()
                    HStack {
                        if let active = model.active, !active.allowedWorkspaces.isEmpty {
                            Menu {
                                Button { localOnly = true } label: { Label("仅此 iPhone", systemImage: "iphone") }
                                ForEach(active.allowedWorkspaces) { space in
                                    Button {
                                        model.selectedWorkspaceID = space.id
                                        localOnly = false
                                    } label: { Label(space.name, systemImage: "books.vertical") }
                                }
                            } label: {
                                Label(destination, systemImage: localOnly ? "iphone" : "books.vertical")
                                Image(systemName: "chevron.down").font(.caption)
                            }.accessibilityLabel("保存位置，\(destination)")
                        } else { Label("仅此 iPhone", systemImage: "iphone").foregroundStyle(.secondary) }
                        Spacer()
                        Text("\(count) / 4,000").monospacedDigit()
                            .foregroundStyle(count > 4000 ? Color.red : Color.secondary)
                    }.font(.footnote)
                    if count > 4000 { Text("请把长文分成多条，或在 Mac 导入完整资料。").font(.footnote).foregroundStyle(.red) }
                    Button(action: confirm) {
                        Text("核对并保存").font(.headline).frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).controlSize(.large).disabled(invalid || model.deletingLocalContent)
                }.phoneSurface()
                if !model.message.isEmpty {
                    Text(model.message).font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
                }
                PhoneConnectionRow()
                let recent = Array(model.records.prefix(3))
                if !recent.isEmpty {
                    HStack {
                        Text("最近记录").font(.headline)
                        Spacer()
                        Button("查看全部", action: showHistory).font(.subheadline)
                    }.padding(.horizontal, 4)
                    ForEach(recent) { item in
                        NavigationLink(destination: PhoneRecordDetail(id: item.id)) {
                            PhoneRecordRow(record: item)
                        }.buttonStyle(.plain).phoneSurface()
                    }
                }
            }.padding(.horizontal, 16).padding(.vertical, 12)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("智能助手")
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { focused = false }
            }
        }
        .onChange(of: model.active?.deviceID, initial: true) { _, _ in
            // Never switch an unsaved private draft to a different account.
            localOnly = !text.isEmpty || model.workspace == nil
        }
        .onChange(of: model.selectedWorkspaceID) { old, _ in
            if !old.isEmpty && !text.isEmpty && !localOnly && model.workspace == nil { localOnly = true }
        }
        .sheet(item: $review) { value in
            PhoneReviewSheet(review: value) { text = "" }
        }
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: [.plainText, UTType(filenameExtension: "md") ?? .text]) { result in
            reading = true
            Task {
                defer { reading = false }
                do {
                    let value = try await PhoneTextFile.read(result.get())
                    guard text.isEmpty else {
                        importError = "已保留刚才输入的内容。请先保存这条随记，再导入文件。"
                        return
                    }
                    text = value
                    localOnly = true
                } catch let error as CocoaError where error.code == .userCancelled { return }
                catch { importError = phoneImportError(error) }
            }
        }
        .alert("导入未完成", isPresented: Binding(get: { !importError.isEmpty }, set: { if !$0 { importError = "" } })) {
            Button("知道了", role: .cancel) {}
        } message: { Text(importError) }
    }

    private func confirm() {
        focused = false
        if !localOnly, let space = model.workspace, let identity = model.active?.identity {
            review = PhoneReview(text: text, destination: .workspace(space, identity, question: false, moving: nil))
        } else {
            review = PhoneReview(text: text, destination: .local(nil))
        }
    }
}

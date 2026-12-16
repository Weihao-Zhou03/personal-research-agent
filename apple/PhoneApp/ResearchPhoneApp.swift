import SwiftUI
import WatchCore

@main
@MainActor
struct ResearchPhoneApp: App {
#if DEBUG && PHONE_DEVICE_CHECKS
    var body: some Scene {
        WindowGroup { PhoneDeviceChecks() }
    }
#else
    @StateObject private var model = WatchModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            PhoneHomeView()
                .environmentObject(model)
                .privacySensitive()
                .overlay {
                    if phase == .background {
                        Color(uiColor: .systemBackground).ignoresSafeArea()
                            .overlay { Label("智能助手", systemImage: "book.closed").font(.title2.bold()) }
                    }
                }
                .onChange(of: phase, initial: true) { _, value in
                    Task { await model.setForeground(value == .active) }
                }
        }
    }
#endif
}

private enum PhoneTab { case capture, research, library }

private struct PhoneHomeView: View {
    @State private var tab = PhoneTab.capture
    @State private var incoming: PhoneReview?
    @State private var reading = false
    @State private var openError = ""

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack {
                PhoneCaptureView { tab = .library }
                    .phoneToolbar()
            }.tabItem { Label("随记", systemImage: "square.and.pencil") }.tag(PhoneTab.capture)
            NavigationStack {
                PhoneResearchView { tab = .library }
                    .phoneToolbar()
            }.tabItem { Label("查资料", systemImage: "text.magnifyingglass") }.tag(PhoneTab.research)
            NavigationStack {
                PhoneHistoryView().phoneToolbar()
            }.tabItem { Label("记录", systemImage: "books.vertical") }.tag(PhoneTab.library)
        }.tint(Color.agentTeal)
        .onOpenURL { url in
            guard !reading, incoming == nil else { return }
            reading = true
            Task {
                defer { reading = false }
                do {
                    let value = try await PhoneTextFile.read(url, fromOpenURL: true)
                    incoming = PhoneReview(text: value, destination: .local(nil))
                } catch { openError = phoneImportError(error) }
            }
        }
        .sheet(item: $incoming) { item in
            PhoneReviewSheet(review: item, cancelLabel: "取消") { tab = .library }
        }
        .alert("未能打开文本", isPresented: Binding(get: { !openError.isEmpty }, set: { if !$0 { openError = "" } })) {
            Button("知道了", role: .cancel) {}
        } message: { Text(openError) }
    }
}

extension Color {
    static let agentTeal = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.40, green: 0.87, blue: 0.78, alpha: 1)
            : UIColor(red: 0.00, green: 0.40, blue: 0.36, alpha: 1)
    })
}

private struct PhoneToolbar: ViewModifier {
    @EnvironmentObject private var model: WatchModel

    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if model.pendingCount > 0 {
                    NavigationLink(destination: OutboxView()) {
                        Label("待发送 \(model.pendingCount)", systemImage: "tray.and.arrow.up").labelStyle(.titleAndIcon)
                    }
                }
                NavigationLink(destination: SettingsView()) {
                    Image(systemName: "gearshape").accessibilityLabel("设置与连接")
                }
            }
        }
    }
}

extension View {
    fileprivate func phoneToolbar() -> some View { modifier(PhoneToolbar()) }
    func phoneSurface() -> some View {
        padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

struct PhoneConnectionRow: View {
    @EnvironmentObject private var model: WatchModel

    var body: some View {
        if model.active == nil {
            NavigationLink(destination: ConnectionView()) {
                Label {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.pending == nil ? "连接 Mac 资料库" : "继续配对").font(.headline)
                        Text(model.pending == nil ? "配对后可同步随记。检索原文需授权，AI 问答需配置模型。" : "在 Mac 输入 8 位配对码，核对后批准。")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "laptopcomputer").foregroundStyle(Color.agentTeal)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }.buttonStyle(.plain).phoneSurface()
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label(model.workspace?.name ?? "未选择空间", systemImage: "books.vertical")
                        .font(.subheadline.bold())
                    Spacer()
                    if model.busy { ProgressView() }
                    else { Button("同步") { Task { await model.sync() } } }
                }
                if let reason = model.connectionIssue {
                    Text(reason).font(.footnote).foregroundStyle(.secondary)
                } else if let date = model.lastContact {
                    Text("上次连接 \(date.formatted(date: .abbreviated, time: .shortened))")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }.phoneSurface()
        }
    }
}

import SwiftUI

@main
@MainActor
struct ResearchPhoneApp: App {
    @StateObject private var model = WatchModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            PhoneHomeView()
                .environmentObject(model)
                .task { await model.setForeground(phase == .active) }
                .onChange(of: phase) { _, value in
                    Task { await model.setForeground(value == .active) }
                }
        }
    }
}

private struct PhoneHomeView: View {
    @EnvironmentObject private var model: WatchModel

    var body: some View {
        NavigationStack {
            List {
                if let active = model.active {
                    Section {
                        Picker("当前空间", selection: $model.selectedWorkspaceID) {
                            ForEach(active.allowedWorkspaces) { Text($0.name).tag($0.id) }
                        }
                        NavigationLink(destination: CaptureView()) {
                            Label("记灵感", systemImage: "square.and.pencil")
                        }.disabled(model.workspace == nil)
                        NavigationLink(destination: CaptureView(operation: "ask")) {
                            Label("问资料", systemImage: "text.bubble")
                        }.disabled(model.workspace == nil || !model.askAvailable)
                    } footer: {
                        if !model.askAvailable { Text("资料问答暂未就绪。灵感仍可保存。") }
                    }

                    Section {
                        NavigationLink(destination: FeedView()) {
                            Label("研究记录", systemImage: "list.bullet.rectangle")
                        }
                    }
                } else {
                    Section {
                        NavigationLink(destination: ConnectionView()) {
                            Label("连接研究资料库", systemImage: "link")
                        }
                    }
                }

                if model.pendingCount > 0 {
                    Section {
                        NavigationLink(destination: OutboxView()) {
                            Label("待发送 · \(model.pendingCount)", systemImage: "tray.and.arrow.up")
                        }
                    }
                }
                if !model.message.isEmpty {
                    Text(model.message).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("研究随记")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(destination: SettingsView()) {
                        Image(systemName: "gearshape").accessibilityLabel("设置与连接")
                    }
                }
            }
        }.tint(.teal)
    }
}

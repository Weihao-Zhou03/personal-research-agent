import SwiftUI
import WatchCore

@main
@MainActor
struct ResearchWatchApp: App {
    @StateObject private var model = WatchModel()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            HomeView().environmentObject(model)
                .task { await model.setForeground(true) }
                .onChange(of: phase) { _, value in
                    Task { await model.setForeground(value == .active) }
                }
        }
    }
}

struct HomeView: View {
    @EnvironmentObject private var model: WatchModel
    var body: some View {
        NavigationStack {
            List {
                if model.active != nil {
                    Section {
                        Text(model.workspace?.name ?? "请先选择空间").font(.headline)
                        NavigationLink("记灵感", destination: CaptureView())
                            .disabled(model.workspace == nil)
                        NavigationLink("问资料", destination: CaptureView(operation: "ask"))
                            .disabled(model.workspace == nil || !model.askAvailable)
                        NavigationLink("看简报", destination: FeedView())
                        if !model.askAvailable { Text("资料问答暂未就绪").font(.footnote).foregroundStyle(.secondary) }
                    }
                } else {
                    Section { NavigationLink("连接研究资料库", destination: ConnectionView()) }
                }
                if model.pendingCount > 0 {
                    NavigationLink("待发送 · \(model.pendingCount)", destination: OutboxView())
                }
                NavigationLink("设置与连接", destination: SettingsView())
                if !model.message.isEmpty { Text(model.message).font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle("研究随记")
        }.tint(.green)
    }
}

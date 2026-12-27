import Foundation
import GuanXingCore
import SwiftUI

/// 所有隐私页面只共享本容器的栈；普通片源路由不参与。
enum PrivateEntry: Hashable {
    case detail(VodItem)
    case sections(VodItem)
    case player(VodItem, PlayLine, Int)
    case privateResume(PrivatePlaybackProgress, Int)
    case privateResumePlayback(PrivatePlaybackProgress, Int, Int, PlayLine)
}

/// 唯一的隐私全屏容器：直接提供发现/搜索/片源/管理，不递归嵌入。面板只关闭一次，关闭后旧会话失效。
struct PrivateInterfaceView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app
    @State private var state = PrivateWorkspaceState(files: PrivateLibraryFiles(directory: FileManager.default.temporaryDirectory))
    @State private var pushed: [PrivateEntry] = []
    @State private var activeURL: String?
    @State private var opened = false
    private let presentationID = UUID()

    var body: some View {
        NavigationStack(path: $pushed) {
            PrivateSectionsView(item: VodItem(sourceID: "", sourceName: "", vodID: "", name: ""), snapshot: state.snapshot, state: state)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { close() } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                            .accessibilityLabel("关闭隐私界面")
                    }
                }
                .navigationDestination(for: PrivateEntry.self, destination: destination)
                .navigationDestination(isPresented: Binding(get: { activeURL != nil }, set: { if !$0 { activeURL = nil } })) {
                    if let activeURL { PrivateWebView(urlString: activeURL) }
                }
        }
        .onAppear { openOnce() }
        .onDisappear { close() }
    }

    private func openOnce() {
        guard !opened, PrivateWorkspaceState.activePresentation == nil else { return }
        opened = true
        PrivateWorkspaceState.activePresentation = presentationID
        app.pendingPrivateOpen = false
        state.attach(app)
        app.isIsolated = false
        app.privateSessionToken = nil
        state.open(app)
    }

    private func close() {
        guard opened else { return }
        opened = false
        if PrivateWorkspaceState.activePresentation == presentationID { PrivateWorkspaceState.activePresentation = nil }
        state.close(app)
        dismiss()
    }

    @ViewBuilder private func destination(_ entry: PrivateEntry) -> some View {
        switch entry {
        case .detail(let item):
            PrivateDetailView(session: state.run, item: item, snapshot: state.snapshot)
        case .sections(let item):
            PrivateSectionsView(item: item, snapshot: state.snapshot, state: state)
        case .player(let item, let line, let episode):
            if let source = state.sources.first(where: { $0.id == item.sourceID }) {
                PrivatePlayerView(item: item, line: line, episodeIndex: episode, source: source, run: state.run)
            } else { Text("此源已停用。返回「片源」重新选择。").font(.caption).foregroundStyle(GXTheme.secondaryText) }
        case .privateResume(let progress, let line):
            if let run = state.run, state.enabled {
                PrivateResumePlaybackView(entry: progress, lineIndex: line, snapshot: state.snapshot, run: run, path: $pushed)
            } else { Text("请先启用成人源再继续播放。").font(.caption).foregroundStyle(GXTheme.secondaryText) }
        case .privateResumePlayback(let progress, let line, let episode, let resolved):
            if !progress.isWatched, let source = state.sources.first(where: { $0.id == progress.item.sourceID }) {
                PrivatePlayerView(item: progress.item, line: resolved, episodeIndex: episode, source: source, run: state.run, resumePosition: progress.position)
            } else { Text("此隐私源已停用，请从「片源」重新打开。").font(.caption).foregroundStyle(GXTheme.secondaryText) }
        }
    }
}

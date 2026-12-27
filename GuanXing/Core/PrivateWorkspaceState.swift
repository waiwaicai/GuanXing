import Foundation
import GuanXingCore
import Observation

/// 单一配置与会话状态。管理面板、发现、搜索和播放器都观察同一份快照，而不是再嵌入一个旧页面。
@MainActor @Observable
final class PrivateWorkspaceState {
    // Only one active private sheet. Private UI never embeds this view again.
    static var presentationID = UUID().uuidString
    static var activePresentation: UUID?

    let files: PrivateLibraryFiles
    private(set) var snapshot: PrivateCatalogSnapshot
    private(set) var enabled = false
    private(set) var coordinator: PrivatePlaybackCoordinator
    @ObservationIgnored weak var app: AppModel?
    @ObservationIgnored private(set) var token: UUID
    @ObservationIgnored private(set) var run: PrivateSessionRun?

    init(files: PrivateLibraryFiles) {
        self.files = files
        self.snapshot = PrivateCatalogSnapshot()
        self.coordinator = PrivatePlaybackCoordinator(files: files)
        self.token = UUID()
    }

    var sources: [VodSource] { snapshot.sources.filter { $0.isEnabled && $0.isAdult } }

    func attach(_ app: AppModel) {
        self.app = app
    }

    /// 新会话从磁盘确定配置；只有显式启用后才把启用项提供给子页面。关闭后的旧 token 不能悄悄恢复。
    func open(_ app: AppModel) {
        self.app = app
        let stored = PrivateCatalogStore(files: files).load()
        snapshot = stored
        run?.close()
        let next = PrivateSessionRun(files: files)
        coordinator = next.coordinator
        run = next
        token = next.token
        enabled = !stored.sources.filter(\.isEnabled).isEmpty
        app.isIsolated = enabled
        app.privateSessionToken = next.token
    }

    func replaceSnapshot(_ updated: PrivateCatalogSnapshot) {
        snapshot = updated
    }

    func enable(_ active: Bool, app: AppModel) {
        if active, snapshot.sources.contains(where: { $0.isEnabled && $0.isAdult }) {
            enabled = true
            app.isIsolated = true
            app.privateSessionToken = coordinator.token
        } else {
            enabled = false
            app.isIsolated = false
            app.privateSessionToken = nil
        }
    }

    func close(_ app: AppModel) {
        enabled = false
        app.isIsolated = false
        app.privateSessionToken = nil
        for index in snapshot.sources.indices { snapshot.sources[index].isEnabled = false }
        run?.close()
    }
}

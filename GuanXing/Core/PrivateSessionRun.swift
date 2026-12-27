import Foundation
import GuanXingCore
import Observation

/// 只管理一轮隐私会话：打开时加载，关闭后清空，下次重新建档；旧播放回调凭 generation 失效。
@MainActor @Observable
final class PrivateSessionRun {
    let token: UUID
    let coordinator: PrivatePlaybackCoordinator
    let snapshot: PrivateCatalogSnapshot
    @ObservationIgnored private var open = false
    @ObservationIgnored private var generation = 0

    init(files: PrivateLibraryFiles) {
        coordinator = PrivatePlaybackCoordinator(files: files)
        token = coordinator.token
        snapshot = PrivateCatalogStore(files: files).load()
        coordinator.open()
        open = !coordinator.revoked
    }

    func valid(_ authority: Int) -> Bool { open && authority == generation }

    func close() {
        if open { coordinator.close() }
        open = false
        generation += 1
    }
}

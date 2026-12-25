import GuanXingCore
import Observation

@MainActor @Observable
final class PrivateCatalogPageModel {
    private var sourceID: String
    private var categoryID: String = "1"
    private(set) var items: [VodItem] = []
    private(set) var categories: [VodCategory] = []
    private(set) var page = 0
    private(set) var pageCount = 0
    private(set) var loading = false
    var failure: String?
    var selectedCategory: String { categoryID }
    private var run = 0

    init(sourceID: String) { self.sourceID = sourceID }

    func load(source: VodSource, category: String? = nil) async {
        guard !loading else { return }
        run += 1
        let currentRun = run
        sourceID = source.id
        if let category {
            categoryID = category
            page = 0
            pageCount = 0
            items = []
            failure = nil
        } else if !categories.isEmpty && page >= pageCount {
            return
        }
        await fetch(source: source, next: page + 1, currentRun: currentRun)
    }

    func loadMore(source: VodSource) async {
        guard page > 0 && page < pageCount && !loading && failure == nil else { return }
        run += 1
        let currentRun = run
        await fetch(source: source, next: page + 1, currentRun: currentRun)
    }

    private func fetch(source: VodSource, next: Int, currentRun: Int) async {
        loading = true
        defer { if run == currentRun { loading = false } }
        do {
            let client = PrivateCatalogClient(source: source)
            var reply: PrivateCatalogPage
            if categoryID == "1" {
                if categories.isEmpty {
                    let groups = try await client.categories()
                    guard run == currentRun, !Task.isCancelled else { return }
                    categories = groups
                }
                reply = try await client.list(page: next)
            } else {
                reply = try await client.page(typeID: categoryID, page: next)
                if reply.items.isEmpty { reply = try await client.list(page: next) }
            }
            guard run == currentRun, !Task.isCancelled else { return }
            items = PrivateCatalogClient.dedup(items + reply.items)
            // 后端无数据时不虚拟递增页号，避免反复发相同请求。
            page = reply.items.isEmpty ? reply.pageCount : reply.page
            pageCount = reply.items.isEmpty ? page : max(page, reply.pageCount)
            failure = nil
        } catch is CancellationError { return }
        catch {
            if run == currentRun {
                // 重试的是失败的追加请求，不能把已载入影片当空列表清掉。
                failure = items.isEmpty ? "列表暂时无法加载，请检查网络或稍后重试。" : "未能加载更多影片，请稍后重试。"
            }
        }
    }
}

@MainActor @Observable
final class PrivateSearchModel {
    private var run = 0
    private var task: Task<Void, Never>?
    private(set) var searchText = ""
    private(set) var results: [VodItem] = []
    private(set) var searching = false
    var failures: [String] = []

    var items: [VodItem] { PrivateCatalogClient.dedup(results) }
    var resultCount: Int { items.count }

    func clear() {
        run += 1
        task?.cancel()
        task = nil
        searching = false
        searchText = ""
        results = []
        failures = []
    }

    func search(_ text: String, sources: [VodSource]) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        task?.cancel()
        run += 1
        let expected = run
        searchText = value
        results = []
        failures = []
        guard !sources.isEmpty else { return }
        searching = true
        task = Task { [weak self] in
            // 一次输入只探测一个已启用源；其他源不请求、不追加失败。
            guard let source = sources.first else { return }
            let result = await Self.probe(source: source, value: value)
            guard let self, !Task.isCancelled, expected == self.run else { return }
            if let result {
                self.results = result
                self.failures = []
            } else {
                self.results = []
                self.failures = [source.name]
            }
            self.searching = false
            self.task = nil
        }
    }

    private nonisolated static func probe(source: VodSource, value: String) async -> [VodItem]? {
        await withTaskGroup(of: [VodItem]?.self) { attempts in
            attempts.addTask {
                do {
                    return try await PrivateCatalogClient(source: source).search(keyword: value, maximumPages: 1)
                } catch {
                    return nil
                }
            }
            attempts.addTask {
                do {
                    try await Task.sleep(for: .seconds(6))
                    return nil
                } catch {
                    return nil
                }
            }
            let result = await attempts.next() ?? nil
            attempts.cancelAll()
            return result
        }
    }
}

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
    private(set) var requestSourceID = ""
    var failure: String?
    var selectedCategory: String { categoryID }
    private var run = 0

    init(sourceID: String) { self.sourceID = sourceID }

    /// 换源或切分类时替代旧请求，不把旧源的返回写到新源列表里；重试也不会被遗留 loading 卡死。
    func load(source: VodSource, category: String? = nil, force: Bool = false) async {
        if !force, !categories.isEmpty, category == nil, page >= pageCount { return }
        run += 1
        let currentRun = run
        sourceID = source.id
        requestSourceID = source.id
        if category != nil || categoryID.isEmpty { categoryID = category ?? "1" }
        if force || category != nil {
            categories = []
            page = 0
            pageCount = 0
            items = []
            failure = nil
        }
        await fetch(source: source, next: page + 1, currentRun: currentRun)
    }

    func loadMore(source: VodSource) async {
        guard page > 0 && page < pageCount, let source = currentSource, source.id == sourceID, requestSourceID == source.id else { return }
        run += 1
        let currentRun = run
        await fetch(source: source, next: page + 1, currentRun: currentRun)
    }

    @ObservationIgnored private var currentSource: VodSource?

    func cancelLoads() {
        run += 1
        currentSource = nil
        loading = false
    }

    private func fetch(source: VodSource, next: Int, currentRun: Int) async {
        currentSource = source
        loading = true
        defer { if run == currentRun { loading = false } }
        do {
            let client = PrivateCatalogClient(source: source)
            var reply: PrivateCatalogPage
            if categoryID == "1" {
                if categories.isEmpty {
                    do {
                        let groups = try await client.categories()
                        guard run == currentRun, !Task.isCancelled else { return }
                        categories = groups
                    } catch is CancellationError { return }
                    catch { categories = [] }
                }
                do { reply = try await client.list(page: next) }
                catch {
                    guard run == currentRun, !Task.isCancelled else { return }
                    if Task.isCancelled || categories.isEmpty { throw error }
                    // 若列表接口异常重试已自动选中的分类，不能卡在空分类。
                    if let selected = categories.first { reply = try await client.page(typeID: selected.id, page: next) } else { throw error }
                }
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

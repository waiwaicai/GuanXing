import Foundation

public struct PrivateCatalogPage: Codable, Hashable, Sendable {
    public var items: [VodItem]
    public var page: Int
    public var pageCount: Int

    public init(items: [VodItem], page: Int, pageCount: Int) {
        self.items = items
        self.page = page
        self.pageCount = max(page, pageCount)
    }
    public var hasMore: Bool { page < pageCount }
}

/// 只供隐私页调用：公开接口解析、分页、搜索与直接 HLS 片单，不经过普通搜索结果或主源查询。
public struct PrivateCatalogClient: Sendable {
    public let source: VodSource
    private let timeout: TimeInterval

    public init(source: VodSource, timeout: TimeInterval = 12) {
        self.source = source
        self.timeout = timeout
    }

    private func data(_ action: String, id: String? = nil, typeID: String? = nil, keyword: String? = nil, page: Int = 1) async throws -> Data {
        var items = [("ac", action), ("pg", String(max(1, page)))]
        if let id { items += [("ids", id)] }
        if let typeID { items.append(("t", typeID)) }
        if let keyword { items.append(("wd", keyword)) }
        guard let endpoint = URLNormalizer.appendQuery(to: source.api, items: items) else {
            throw GuanXingError.invalidURL(source.api)
        }
        return try await GuanXingHTTP.get(endpoint, headers: source.headers, timeout: timeout).0
    }

    public func categories() async throws -> [VodCategory] {
        if source.isAdult, source.api == PrivateSourceCatalog.hentaiCityAPI {
            return PrivateHentaiCityClient(source: source).categories()
        }
        let fromIndex = Self.categories(body: try await data("list"))
        if !fromIndex.isEmpty { return fromIndex }
        return Self.categories(body: try await data("detail"))
    }

    public func list(page: Int = 1) async throws -> PrivateCatalogPage {
        if source.isAdult, source.api == PrivateSourceCatalog.hentaiCityAPI {
            return try await PrivateHentaiCityClient(source: source).list(categoryID: nil, page: page)
        }
        let body = try await data("detail", page: page)
        guard let root = try? JSONC.parse(body) as? [String: Any] else { throw GuanXingError.empty("成人目录数据格式暂不支持") }
        return Self.page(root: root, source: source, requested: page)
    }

    public func page(typeID: String?, page: Int = 1, keyword: String? = nil) async throws -> PrivateCatalogPage {
        let trimmed = keyword?.trimmingCharacters(in: .whitespacesAndNewlines)
        if source.isAdult, source.api == PrivateSourceCatalog.hentaiCityAPI {
            if let query = trimmed, !query.isEmpty {
                return PrivateCatalogPage(items: try await PrivateHentaiCityClient(source: source).search(keyword: query, page: page), page: page, pageCount: page)
            }
            return try await PrivateHentaiCityClient(source: source).list(categoryID: typeID, page: page)
        }
        let body = try await data("videolist", typeID: typeID, keyword: trimmed?.isEmpty == true ? nil : trimmed, page: page)
        guard let root = try? JSONC.parse(body) as? [String: Any] else { throw GuanXingError.empty("成人目录数据格式暂不支持") }
        return Self.page(root: root, source: source, requested: page)
    }

    public func detail(id: String, fallbackName: String? = nil) async throws -> VodDetail {
        if source.isAdult, source.api == PrivateSourceCatalog.hentaiCityAPI {
            if let detail = try await PrivateHentaiCityClient(source: source).detail(id: id, fallbackName: fallbackName) { return detail }
            throw GuanXingError.empty("此线路暂无可用成人片单")
        }
        let body = try await data("videolist", id: id)
        guard let root = try? JSONC.parse(body) as? [String: Any],
              let rows = root["list"] as? [[String: Any]], let row = rows.first(where: {
                  guard let raw = $0["vod_id"] else { return false }
                  return String(describing: raw) == id
              }) else { throw GuanXingError.empty("此线路暂无可用成人片单") }
        let names = (row["vod_play_from"] as? String ?? "").components(separatedBy: "$$$")
        var lines: [PlayLine] = []
        let groups = (row["vod_play_url"] as? String ?? "").components(separatedBy: "$$$")
        for (index, group) in groups.enumerated() {
            var seen = Set<String>()
            var episodes: [Episode] = []
            for entry in group.components(separatedBy: "#") {
                let values = entry.split(separator: "$", maxSplits: 1).map(String.init)
                guard values.count == 2, let url = URLNormalizer.normalized(values[1], trimTrailingSlash: false),
                      Self.allowsHLS(url, for: source), seen.insert(url).inserted else { continue }
                episodes.append(Episode(name: values[0].isEmpty ? "正片" : values[0], url: url))
            }
            if !episodes.isEmpty {
                lines.append(PlayLine(name: names.indices.contains(index) && !names[index].isEmpty ? names[index] : "线路 \(index + 1)", episodes: episodes))
            }
        }
        guard !lines.isEmpty else { throw GuanXingError.empty("此线路没有可直接播放的 HLS") }
        let title = (row["vod_name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackName ?? id
        let text = row["vod_content"] as? String ?? row["vod_blurb"] as? String ?? ""
        let description = TextSanitizer.plainText(fromHTML: text).trimmingCharacters(in: .whitespacesAndNewlines)
        return VodDetail(item: VodItem(sourceID: source.id, sourceName: source.name, vodID: id, name: title),
                         content: description.isEmpty ? nil : String(description.prefix(1200)), lines: lines)
    }

    static func isHLS(_ url: String) -> Bool {
        // Apple HTTP media (.m3u8) only; Progressive MP4 may need Range and should not masquerade as tested HLS.
        let value = url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard value.hasPrefix("https://") || value.hasPrefix("http://") else { return false }
        return value.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first?.hasSuffix(".m3u8") == true
    }

    public static func allowsHLS(_ url: String, for source: VodSource) -> Bool {
        let original = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.contains("#") else { return false }
        let schemeMarker = "://"
        guard let schemeEnd = original.range(of: schemeMarker),
              original[..<schemeEnd.lowerBound].lowercased() == "https" || original[..<schemeEnd.lowerBound].lowercased() == "http" else { return false }
        let remainder = original[schemeEnd.upperBound...]
        guard let authority = remainder.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first,
              !authority.contains("@"), !authority.contains(":") else { return false }
        let host = authority.lowercased()
        // 不把带用户名或额外端口的输入当作可信媒体 URL，下列静态主机映射不接收通配域。
        let sourceHost = URLNormalizer.host(of: source.api).lowercased()
        guard !host.isEmpty else { return false }
        if host == sourceHost { return false }
        let isSecure = original[..<schemeEnd.lowerBound].lowercased() == "https"
        if !isSecure && !["api.ddapi.cc", "api.douapi.cc"].contains(host) { return false }
        // 只允许 HentaiCity 或两侧同属一个已登记成人源基础域名（允许备用 CDN 子域）；不自外推任意第三方 CDN。
        let trustedCDN: [String: [String]] = [
            "www.ckzy1.com": ["ckzy1.com", "ckzy3.com"],
            "www.heiliaozyapi.com": ["heiliaozyapi.com", "qugt.com", "zsxsf.com"],
            "www.hentaicity.com": ["hls.hentaicity.com", "cdn.hls.hentaicity.com"]
        ]
        let allowed = trustedCDN[sourceHost]?.contains(where: { domain in host == domain || host.hasSuffix("." + domain) })
            ?? (host == sourceHost || (!sourceHost.contains("/") && host.hasSuffix("." + sourceHost)))
        guard allowed else { return false }
        guard isHLS(url) else { return false }
        if sourceHost == "www.hentaicity.com" {
            return isSecure && (remainder.hasPrefix("hls.hentaicity.com/_hls/") || remainder.hasPrefix("cdn.hls.hentaicity.com/_hls/"))
        }
        // 部分 MacCMS 资源站用 m3u8 查询参数填第三方解析页，不能把解析页当视频段。
        let lower = url.lowercased()
        for cue in ["url=", "url%3d", "http=", "r=", "v=", "link="] {
            guard let start = lower.range(of: cue, options: .backwards) else { continue }
            let value = lower[start.upperBound...].replacingOccurrences(of: "%2f", with: "/").replacingOccurrences(of: "%3a", with: ":")
            if ["http://", "https://", "/"].contains(where: { value.hasPrefix($0) }) { return false }
        }
        return true
    }

    public static func dedup(_ values: [VodItem]) -> [VodItem] {
        var seen = Set<String>()
        return values.filter { seen.insert($0.vodID).inserted }
    }

    static func page(root: [String: Any], source: VodSource, requested: Int = 1) -> PrivateCatalogPage {
        let items = dedup((root["list"] as? [[String: Any]] ?? []).compactMap { row in
            guard let rawID = row["vod_id"], let name = row["vod_name"] as? String, !name.isEmpty else { return nil }
            return VodItem(sourceID: source.id, sourceName: source.name, vodID: String(describing: rawID), name: name)
        })
        let index = max(1, LooseValue.int(root["page"]) ?? requested)
        let count = max(index, LooseValue.int(root["pagecount"]) ?? (items.isEmpty ? 0 : index))
        return PrivateCatalogPage(items: items, page: index, pageCount: count)
    }

    static func categories(body: Data) -> [VodCategory] {
        guard let json = try? JSONC.parse(body) as? [String: Any] else { return [] }
        var seen = Set<String>()
        var output: [VodCategory] = []
        let direct: [[String: Any]]
        if let list = json["class"] as? [[String: Any]] { direct = list }
        else if let list = json["class"] as? [Any] { direct = list.compactMap { $0 as? [String: Any] } }
        else { direct = [] }
        for row in direct {
            guard let id = LooseValue.string(row["type_id"]), let name = LooseValue.string(row["type_name"]),
                  seen.insert(id).inserted else { continue }
            output.append(VodCategory(id: id, name: name, parentID: LooseValue.string(row["type_pid"])))
        }
        if output.isEmpty {
            for row in json["list"] as? [[String: Any]] ?? [] {
                guard let id = LooseValue.string(row["type_id"]), let name = LooseValue.string(row["type_name"]),
                      seen.insert(id).inserted else { continue }
                output.append(VodCategory(id: id, name: name, parentID: LooseValue.string(row["type_pid"])))
            }
        }
        return output
    }

    /// 后端在无结果时可能返回首页，或在长查询时返回泛化结果，必须对照关键词并禁止跨源。
    static func matching(_ page: PrivateCatalogPage, keyword: String, sourceID: String) -> PrivateCatalogPage {
        let normalized = keyword.lowercased().filter { !$0.isWhitespace }
        guard !normalized.isEmpty else { return PrivateCatalogPage(items: [], page: page.page, pageCount: page.pageCount) }
        return PrivateCatalogPage(items: page.items.filter {
            $0.sourceID == sourceID && $0.name.lowercased().filter({ !$0.isWhitespace }).contains(normalized)
        }, page: page.page, pageCount: page.pageCount)
    }

    public func search(keyword: String, page: Int = 1, maximumPages: Int = 2) async throws -> [VodItem] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if source.isAdult, source.api == PrivateSourceCatalog.hentaiCityAPI {
            return try await PrivateHentaiCityClient(source: source).search(keyword: trimmed, page: page)
        }
        if source.isAdult, source.api.lowercased().contains("hsckzy.xyz/api.php") {
            // 实测该站 API 的 wd 会漏掉 HTML 搜索能列出的结果，链接指向已验证的直连 HLS 组。
            let found = try await Self.htmlSearch(keyword: trimmed, page: page, source: source)
            if !found.isEmpty || page > 1 { return found }
            // 仅无结果时尝试原 API；匹配过滤可避免后端泛化返回被当搜索命中。
        }
        var offset = max(page, 1)
        var all: [VodItem] = []
        var visited = Set<Int>()
        // 成人源可能忽略 pg 或把重复页返回成首页。页号和累计最多几次请求的限额都防止无限追页。
        for _ in 0..<max(1, min(maximumPages, 3)) {
            try Task.checkCancellation()
            guard visited.insert(offset).inserted else { break }
            let raw = try await self.page(typeID: nil, page: offset, keyword: trimmed)
            if all.isEmpty && raw.items.first(where: { $0.vodID == trimmed && TextSanitizer.normalizedTitle($0.name).contains(TextSanitizer.normalizedTitle(trimmed)) }) != nil {
                return [raw.items.first { $0.vodID == trimmed && TextSanitizer.normalizedTitle($0.name).contains(TextSanitizer.normalizedTitle(trimmed)) }!]
            }
            if let firstSeen = all.first, raw.items.first?.vodID == firstSeen.vodID { break }
            let matches = Self.matching(raw, keyword: trimmed, sourceID: source.id).items
            let already = Set(all.map(\.vodID))
            let fresh = Self.dedup(matches).filter { !already.contains($0.vodID) }
            all.append(contentsOf: fresh)
            if fresh.isEmpty || !raw.hasMore || raw.page != offset { break }
            offset = raw.page + 1
        }
        return all
    }

    static func htmlSearch(keyword: String, page: Int, source: VodSource) async throws -> [VodItem] {
        let encoded = keyword.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? ""
        guard let origin = URLNormalizer.origin(of: source.api), !encoded.isEmpty,
              let url = URL(string: "\(origin)/index.php/vod/search/page/\(max(1, page))/wd/\(encoded).html") else { return [] }
        let body = try await GuanXingHTTP.get(url.absoluteString, headers: source.headers, timeout: 10).0
        let text = String(decoding: body, as: UTF8.self)
        // 返回的记录只保留 ID 和标题，过滤广告标记；链接本身不进入导航栈或普通源。
        let pattern = #"(?is)<a\b[^>]*href\s*=\s*["'][^"']*index\.php/vod/detail/id/(\d+)\.html[^"']*["'][^>]*>(.*?)</a>"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        var items: [VodItem] = []
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let raw = ns.substring(with: match.range(at: 2))
            guard !raw.localizedCaseInsensitiveContains("<img"),
                  ns.substring(with: match.range(at: 1)).allSatisfy(\.isNumber) else { continue }
            let title = TextSanitizer.plainText(fromHTML: raw).trimmingCharacters(in: .whitespacesAndNewlines)
            guard title.count >= 2, title.count <= 300, !title.contains("登录"), !title.contains("搜索") else { continue }
            items.append(VodItem(sourceID: source.id, sourceName: source.name, vodID: ns.substring(with: match.range(at: 1)), name: title))
        }
        return dedup(items)
    }
}

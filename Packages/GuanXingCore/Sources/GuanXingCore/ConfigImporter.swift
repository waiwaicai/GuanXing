import Foundation

public enum ImportedConfigParser {
    public static func parse(text: String, fallbackName: String? = nil, baseURL: String? = nil) throws -> ImportedConfig {
        let json: Any
        do {
            json = try JSONC.parse(text)
        } catch {
            throw GuanXingError.decode("无法识别订阅格式，请确认是 TVBox / LibreTV JSON，或 M3U / TXT / JSON 直播列表")
        }

        if let object = json as? [String: Any] {
            if object["sites"] == nil, object["sources"] == nil,
               object["tvbox"] != nil || object["url"] != nil {
                let repositories = extractRepositories(object["url"], baseURL: baseURL)
                return ImportedConfig(
                    name: LooseValue.string(object["name"]) ?? fallbackName,
                    sources: [],
                    liveSources: [],
                    repositoryURLs: repositories,
                    report: ImportReport(format: "远程仓库", sourceCount: 0, liveCount: 0, repositoryCount: repositories.count)
                )
            }
            return parseObject(object, fallbackName: fallbackName, baseURL: baseURL)
        }

        if let array = json as? [Any] {
            return parseArray(array, fallbackName: fallbackName, baseURL: baseURL)
        }

        throw GuanXingError.decode("订阅内容既不是对象也不是数组")
    }

    private static func parseObject(_ object: [String: Any], fallbackName: String?, baseURL: String?) -> ImportedConfig {
        let name = LooseValue.string(object["name"]) ?? fallbackName
        let rawSites = LooseValue.array(object["sites"]) ?? []
        let rawLives = LooseValue.array(object["lives"]) ?? []
        let rawParses = LooseValue.array(object["parses"]) ?? []
        let repositories = extractRepositories(
            object["urls"] ?? object["repos"] ?? object["repositories"],
            baseURL: baseURL
        )

        var skipped = 0
        var reasons: [String: Int] = [:]
        var sources: [VodSource] = []
        var seenSources = Set<String>()

        for raw in rawSites {
            guard let site = LooseValue.dictionary(raw) else {
                skipped += 1
                reasons["格式错误", default: 0] += 1
                continue
            }
            guard let rawAPI = LooseValue.string(site["api"]) else {
                skipped += 1
                reasons["地址无效", default: 0] += 1
                continue
            }

            let type = LooseValue.int(site["type"]) ?? 1
            let searchable = LooseValue.int(site["searchable"]) ?? 1
            // type=3/4 的 csp_ 站点，能还原成纯 HTTP 的那些在这里挂上 Spider 绑定
            let spider = SpiderBindingResolver.resolve(api: rawAPI, ext: site["ext"], type: type)

            // 能挂 Spider 的源，api 可能是类名，真实地址从 ext 里取
            let api: String
            if let root = SpiderBindingResolver.apiRoot(api: rawAPI, binding: spider) {
                api = URLNormalizer.resolve(root, base: baseURL, trimTrailingSlash: false) ?? root
            } else if let normalized = URLNormalizer.resolve(rawAPI, base: baseURL) {
                api = normalized
            } else {
                skipped += 1
                reasons["地址无效", default: 0] += 1
                continue
            }

            let siteID = LooseValue.string(site["key"]) ?? URLNormalizer.host(of: api)
            if seenSources.contains(api) { continue }

            let isAppleCMS = rawAPI.lowercased().contains("/api.php/provide/vod")
            if type == 3 || type == 4 {
                if !isAppleCMS && spider == nil {
                    skipped += 1
                    reasons["需要 Spider 运行时", default: 0] += 1
                    continue
                }
            } else if type == 0 && !isAppleCMS {
                skipped += 1
                reasons["XML 接口不支持", default: 0] += 1
                continue
            } else if type != 1 && type != 0 && !isAppleCMS {
                skipped += 1
                reasons["不支持的类型", default: 0] += 1
                continue
            }
            if searchable == 0 {
                skipped += 1
                reasons["不可搜索", default: 0] += 1
                continue
            }

            let key = "site_\(sources.count)_\(siteID)"
            let displayName = LooseValue.string(site["name"]) ?? URLNormalizer.host(of: api)
            var headers: [String: String] = [:]
            if let rawHeaders = LooseValue.dictionary(site["headers"]) {
                for (key, value) in rawHeaders {
                    if let value = LooseValue.string(value) {
                        headers[key] = value
                    }
                }
            }
            sources.append(VodSource(
                id: StableID.make("site", key),
                name: displayName,
                api: api,
                detailURL: URLNormalizer.resolve(LooseValue.string(site["detail"]), base: baseURL),
                origin: .imported,
                headers: headers,
                spider: spider
            ))
            seenSources.insert(api)
        }

        var liveSources: [LiveSource] = []
        var seenLives = Set<String>()
        for raw in rawLives {
            guard let live = LooseValue.dictionary(raw) else {
                skipped += 1
                reasons["格式错误", default: 0] += 1
                continue
            }
            let type = LooseValue.int(live["type"]) ?? 0
            guard type == 0 else {
                skipped += 1
                reasons["非 M3U/TXT 直播", default: 0] += 1
                continue
            }
            guard let url = URLNormalizer.resolve(LooseValue.string(live["url"]), base: baseURL, trimTrailingSlash: false) else {
                skipped += 1
                reasons["地址无效", default: 0] += 1
                continue
            }
            if seenLives.contains(url) { continue }
            let displayName = LooseValue.string(live["name"]) ?? URLNormalizer.host(of: url)
            liveSources.append(LiveSource(
                id: StableID.make("live", url),
                name: displayName,
                url: url,
                epg: URLNormalizer.resolve(LooseValue.string(live["epg"]), base: baseURL, trimTrailingSlash: false),
                origin: .imported
            ))
            seenLives.insert(url)
        }

        if sources.isEmpty && liveSources.isEmpty, let rawSources = LooseValue.array(object["sources"]) {
            let nested = parseArray(rawSources, fallbackName: name, baseURL: baseURL, allowsRepositories: false)
            var merged = nested
            if let rawLive = LooseValue.array(object["liveSources"]) {
                let liveParsed = parseArray(rawLive, fallbackName: name, baseURL: baseURL, allowsRepositories: false)
                merged = merge(merged, liveParsed)
            }
            if let rawRepositories = LooseValue.array(object["repositories"]) {
                let repositoryNames = rawRepositories.compactMap { item -> String? in
                    if let url = LooseValue.string(item) { return URLNormalizer.resolve(url, base: baseURL) }
                    if let dict = LooseValue.dictionary(item),
                       let url = LooseValue.string(dict["url"]) ?? LooseValue.string(dict["api"]) {
                        return URLNormalizer.resolve(url, base: baseURL)
                    }
                    return nil
                }
                merged.repositoryURLs.append(contentsOf: repositoryNames)
            }
            merged.name = name ?? merged.name
            merged.report.format = "LibreTV"
            merged.report.sourceCount = merged.sources.count
            merged.report.liveCount = merged.liveSources.count
            return merged
        }

        var parsers: [ParseEndpoint] = []
        for raw in rawParses {
            guard let parser = LooseValue.dictionary(raw),
                  let url = URLNormalizer.resolve(LooseValue.string(parser["url"]), base: baseURL, trimTrailingSlash: false) else {
                continue
            }
            parsers.append(ParseEndpoint(
                id: StableID.make("parse", url),
                name: LooseValue.string(parser["name"]) ?? URLNormalizer.host(of: url),
                url: url,
                type: LooseValue.int(parser["type"]) ?? 1
            ))
        }

        if let rawSources = LooseValue.array(object["sources"]) {
            let legacy = parseArray(rawSources, fallbackName: name, baseURL: baseURL, allowsRepositories: false)
            for source in legacy.sources where !seenSources.contains(source.api) {
                sources.append(source)
                seenSources.insert(source.api)
            }
        }
        if let rawLive = LooseValue.array(object["liveSources"]) {
            let legacy = parseArray(rawLive, fallbackName: name, baseURL: baseURL, allowsRepositories: false)
            for source in legacy.liveSources where !seenLives.contains(source.url) {
                liveSources.append(source)
                seenLives.insert(source.url)
            }
        }

        let format: String
        if object["sites"] != nil || object["lives"] != nil {
            format = "TVBox"
        } else if object["sources"] != nil || object["liveSources"] != nil {
            format = "LibreTV"
        } else {
            format = "通用 JSON"
        }

        return ImportedConfig(
            name: name,
            sources: sources,
            liveSources: liveSources,
            parsers: parsers,
            repositoryURLs: Array(Set(repositories)).sorted(),
            report: ImportReport(
                format: format,
                sourceCount: sources.count,
                liveCount: liveSources.count,
                parserCount: parsers.count,
                skipped: skipped,
                skippedReasons: reasons,
                repositoryCount: repositories.count
            )
        )
    }

    private static func parseArray(
        _ array: [Any],
        fallbackName: String?,
        baseURL: String?,
        allowsRepositories: Bool = true
    ) -> ImportedConfig {
        let allObjects = array.allSatisfy { $0 is [String: Any] }
        let repositoryItems = allowsRepositories && allObjects && !array.isEmpty && array.allSatisfy { raw in
            guard let item = raw as? [String: Any],
                  item["baseUrl"] == nil, item["api"] == nil,
                  let url = LooseValue.string(item["url"]) else { return false }
            return !isLiveURL(url)
        }
        if repositoryItems {
            let repositories = extractRepositories(array, baseURL: baseURL)
            return ImportedConfig(
                name: fallbackName,
                sources: [],
                liveSources: [],
                repositoryURLs: repositories,
                report: ImportReport(format: "多仓目录", sourceCount: 0, liveCount: 0, repositoryCount: repositories.count)
            )
        }
        let isCatalog = allObjects && array.contains { item in
            guard let dict = item as? [String: Any] else { return false }
            return dict["baseUrl"] != nil
        }

        var sources: [VodSource] = []
        var lives: [LiveSource] = []
        var skipped = 0
        var reasons: [String: Int] = [:]
        var seen = Set<String>()

        for raw in array {
            guard let item = raw as? [String: Any] else {
                skipped += 1
                reasons["格式错误", default: 0] += 1
                continue
            }
            if LooseValue.bool(item["enabled"]) == false {
                skipped += 1
                reasons["已停用", default: 0] += 1
                continue
            }
            let apiValue = LooseValue.string(item["baseUrl"]) ?? LooseValue.string(item["url"]) ?? LooseValue.string(item["api"])
            guard let url = URLNormalizer.resolve(apiValue, base: baseURL, trimTrailingSlash: !isM3U(item)) else {
                skipped += 1
                reasons["地址无效", default: 0] += 1
                continue
            }
            if seen.contains(url) { continue }
            if isM3U(item) || isLiveURL(url) {
                lives.append(LiveSource(
                    id: StableID.make("live", url),
                    name: LooseValue.string(item["name"]) ?? URLNormalizer.host(of: url),
                    url: url,
                    epg: URLNormalizer.resolve(LooseValue.string(item["epg"]), base: baseURL, trimTrailingSlash: false),
                    origin: .imported
                ))
            } else {
                sources.append(VodSource(
                    id: StableID.make("site", url),
                    name: LooseValue.string(item["name"]) ?? URLNormalizer.host(of: url),
                    api: url,
                    detailURL: URLNormalizer.resolve(LooseValue.string(item["detail"]), base: baseURL),
                    origin: .imported,
                    isAdult: LooseValue.bool(item["isAdult"]) ?? false
                ))
            }
            seen.insert(url)
        }

        let format = isCatalog ? "接口目录" : "LibreTV-SourceList"
        return ImportedConfig(
            name: fallbackName,
            sources: sources,
            liveSources: lives,
            report: ImportReport(
                format: format,
                sourceCount: sources.count,
                liveCount: lives.count,
                skipped: skipped,
                skippedReasons: reasons
            )
        )
    }

    private static func isM3U(_ item: [String: Any]) -> Bool {
        if LooseValue.int(item["type"]) == 1 { return true }
        if let raw = LooseValue.string(item["url"]) ?? LooseValue.string(item["baseUrl"]) {
            return isLiveURL(raw)
        }
        return false
    }

    private static func isLiveURL(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        if lower.contains(".m3u") || lower.contains("/live/") || lower.contains("iptv") { return true }
        if lower.contains(".txt"), lower.contains("live") || lower.contains("iptv") { return true }
        return false
    }

    private static func extractRepositories(_ raw: Any?, baseURL: String?) -> [String] {
        var output: [String] = []
        func append(_ item: Any?) {
            var value = LooseValue.string(item)
            if let dict = item as? [String: Any] {
                value = LooseValue.string(dict["url"]) ?? LooseValue.string(dict["api"])
            }
            guard var text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
            if let separator = text.range(of: "|||", options: .backwards) {
                text = String(text[separator.upperBound...])
            }
            guard let url = URLNormalizer.resolve(text, base: baseURL, trimTrailingSlash: false),
                  !output.contains(url) else { return }
            output.append(url)
        }
        if let list = raw as? [Any] { list.forEach(append) } else { append(raw) }
        return output
    }

    private static func merge(_ first: ImportedConfig, _ second: ImportedConfig) -> ImportedConfig {
        var sources = first.sources
        var existing = Set(sources.map(\.api))
        for source in second.sources where !existing.contains(source.api) {
            sources.append(source)
            existing.insert(source.api)
        }
        var lives = first.liveSources
        var existingLives = Set(lives.map(\.url))
        for live in second.liveSources where !existingLives.contains(live.url) {
            lives.append(live)
            existingLives.insert(live.url)
        }
        return ImportedConfig(
            name: first.name ?? second.name,
            sources: sources,
            liveSources: lives,
            parsers: first.parsers + second.parsers,
            repositoryURLs: Array(Set(first.repositoryURLs + second.repositoryURLs)),
            report: ImportReport(
                format: "混合订阅",
                sourceCount: sources.count,
                liveCount: lives.count,
                parserCount: first.parsers.count + second.parsers.count,
                skipped: first.report.skipped + second.report.skipped,
                skippedReasons: first.report.skippedReasons.merging(second.report.skippedReasons) { $0 + $1 }
            )
        )
    }
}

public enum SourceImportType: String, Sendable {
    case tvbox
    case libretv
    case sourceCatalog
    case m3u
    case repository

    public var title: String {
        switch self {
        case .tvbox: return "TVBox 配置"
        case .libretv: return "LibreTV 源列表"
        case .sourceCatalog: return "接口目录"
        case .m3u: return "直播列表"
        case .repository: return "远程仓库"
        }
    }
}

public enum ConfigLoader {
    public static func load(urlString: String, timeout: TimeInterval = 18) async throws -> ImportedConfig {
        guard let url = URLNormalizer.normalized(urlString, trimTrailingSlash: false) else {
            throw GuanXingError.invalidURL(urlString)
        }
        let (data, response) = try await GuanXingHTTP.get(url, timeout: timeout)
        let text = decodedText(TextDecoder.decode(data) ?? "")

        _ = response
        if let index = RepositoryIndexParser.parse(text: text, baseURL: url) {
            return index
        }
        if let format = LivePlaylist.detect(text) {
            let sourceID = StableID.make("live", url)
            let name = URLNormalizer.host(of: url)
            let result = LivePlaylist.parse(text, sourceID: sourceID, sourceName: name)
            let count = result?.channels.count ?? 0
            var messages = ["订阅含 \(count) 个频道"]
            if let alternates = result?.alternateURLCount, alternates > 0 {
                messages.append("忽略 \(alternates) 个备用地址")
            }
            return ImportedConfig(
                name: name,
                sources: [],
                liveSources: [LiveSource(id: sourceID, name: name, url: url, origin: .imported)],
                report: ImportReport(
                    format: format.title,
                    sourceCount: 0,
                    liveCount: 1,
                    messages: messages
                )
            )
        }
        let config = try ImportedConfigParser.parse(
            text: text,
            fallbackName: URLNormalizer.host(of: url),
            baseURL: url
        )
        if config.sources.isEmpty, config.liveSources.isEmpty, config.repositoryURLs.isEmpty,
           url.lowercased().contains("/provide/vod") {
            let source = VodSource(
                id: StableID.make("site", url),
                name: URLNormalizer.host(of: url),
                api: url,
                origin: .imported
            )
            return ImportedConfig(
                name: source.name,
                sources: [source],
                liveSources: [],
                report: ImportReport(format: "苹果 CMS 接口", sourceCount: 1, liveCount: 0)
            )
        }
        return config
    }

    public static func looksLikeM3U(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("#EXTM3U") || trimmed.hasPrefix("#EXTINF")
    }

    /// 是否为可直接导入的直播列表（M3U / TXT / JSON 频道表）。
    public static func looksLikeLivePlaylist(_ text: String) -> Bool {
        LivePlaylist.detect(text) != nil
    }

    static func decodedText(_ text: String) -> String {
        guard text.first == "\"",
              let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              let wrapped = object as? String else { return text }
        return wrapped
    }
}

enum RepositoryIndexParser {
    static func parse(text: String, baseURL: String) -> ImportedConfig? {
        var repositories: [String] = []
        let isHTML = text.range(of: "<(?:html|input)\\b", options: [.regularExpression, .caseInsensitive]) != nil
        if isHTML {
            guard let regex = try? NSRegularExpression(
                pattern: #"(?is)<input\b[^>]*\bvalue\s*=\s*(["'])(.*?)\1"#
            ) else { return nil }
            let range = NSRange(text.startIndex..., in: text)
            for match in regex.matches(in: text, range: range) {
                guard let valueRange = Range(match.range(at: 2), in: text) else { continue }
                let value = String(text[valueRange])
                    .replacingOccurrences(of: "&amp;", with: "&")
                    .replacingOccurrences(of: "&#38;", with: "&")
                append(value, baseURL: baseURL, requireRepositoryLike: false, output: &repositories)
            }
        } else {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.hasPrefix("{"), !trimmed.hasPrefix("["),
                  !trimmed.uppercased().hasPrefix("#EXTM3U"),
                  !trimmed.uppercased().hasPrefix("#EXTINF"),
                  !trimmed.contains("#genre#"),
                  LivePlaylist.detect(trimmed) == nil else { return nil }
            for line in trimmed.components(separatedBy: .newlines) {
                let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.isEmpty, !value.hasPrefix("#"), !value.hasPrefix("//") else { continue }
                append(value, baseURL: baseURL, requireRepositoryLike: true, output: &repositories)
            }
        }
        guard !repositories.isEmpty else { return nil }
        let format = isHTML ? "网页仓库目录" : "文本仓库目录"
        return ImportedConfig(
            name: URLNormalizer.host(of: baseURL),
            sources: [],
            liveSources: [],
            repositoryURLs: repositories,
            report: ImportReport(
                format: format,
                sourceCount: 0,
                liveCount: 0,
                repositoryCount: repositories.count,
                messages: ["从\(format)提取 \(repositories.count) 个配置地址"]
            )
        )
    }

    private static func append(
        _ raw: String,
        baseURL: String,
        requireRepositoryLike: Bool,
        output: inout [String]
    ) {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let separator = value.range(of: "|||", options: .backwards) {
            value = String(value[separator.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if requireRepositoryLike {
            let extracted = RepositoryInputParser.address(from: value)
            if extracted != value { value = extracted }
            guard !value.contains(","), !value.contains("，") else { return }
            let lower = value.lowercased()
            let isRelative = value.hasPrefix("/") || value.hasPrefix("./") || value.hasPrefix("../")
            let path = lower.split(separator: "?", maxSplits: 1).first.map(String.init) ?? lower
            let hasConfigExtension = [".json", ".txt", ".m3u", ".m3u8"].contains { path.hasSuffix($0) }
            guard URLNormalizer.normalized(value, trimTrailingSlash: false) != nil || isRelative || hasConfigExtension else {
                return
            }
        }
        guard let url = URLNormalizer.resolve(value, base: baseURL, trimTrailingSlash: false),
              !output.contains(url) else { return }
        output.append(url)
    }
}

public enum RepositoryInputParser {
    public static func candidates(_ rawText: String) -> [String] {
        rawText.components(separatedBy: .newlines).flatMap { rawLine -> [String] in
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { return [] }
            if line.contains("|||") || address(from: line) != line { return [line] }
            return line.components(separatedBy: CharacterSet(charactersIn: ",，;； \t"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
    }

    public static func address(from candidate: String) -> String {
        let value = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        if let separator = value.range(of: "|||", options: .backwards) {
            return String(value[separator.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let separator = value.firstIndex(where: { $0 == "," || $0 == "，" }) {
            let name = String(value[value.startIndex..<separator]).trimmingCharacters(in: .whitespacesAndNewlines)
            let address = String(value[value.index(after: separator)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            let isRelative = address.hasPrefix("/") || address.hasPrefix("./") || address.hasPrefix("../")
            if URLNormalizer.normalized(name, trimTrailingSlash: false) == nil,
               URLNormalizer.normalized(address, trimTrailingSlash: false) != nil || isRelative {
                return address
            }
        }
        return value
    }
}

import Foundation

/// 仅针对用户明确安装的 HentaiCity 来源，解析页面公开的片名、详情和 native HLS 地址。
/// 不加载站外脚本，不分享 Cookie；登录或打码内容不参与解析。
public struct PrivateHentaiCityClient: Sendable {
    let source: VodSource
    private let origin = "https://www.hentaicity.com"
    private let headers = ["User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/124 Safari/537.36",
                           "Referer": "https://www.hentaicity.com/"]

    public init(source: VodSource) {
        self.source = source
    }

    public func search(keyword: String, page: Int = 1) async throws -> [VodItem] {
        let query = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, page >= 1 else { return [] }
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))),
              let url = URL(string: "\(origin)/search/video/\(encoded)") else { return [] }
        let html = try await GuanXingHTTP.getText(url.absoluteString, headers: headers, timeout: 10)
        guard !Self.htmlText(html).lowercased().contains("no files matching") else { return [] }
        return Self.items(html: html, source: source)
    }

    public func categories() -> [VodCategory] {
        ["all", "3d", "hentai"].enumerated().map { index, key in
            VodCategory(id: key, name: key == "all" ? "最新影片" : (key == "3d" ? "3D 动画" : "成人动画"))
        }
    }

    public func list(categoryID: String?, page: Int = 1) async throws -> PrivateCatalogPage {
        let key = categoryID ?? "all"
        guard ["all", "3d", "hentai"].contains(key), page >= 1 else { throw GuanXingError.invalidURL(source.api) }
        let path = page == 1 ? "/videos/straight/\(key)-popular.html" : "/videos/straight/\(key)-popular-\(page).html"
        let categories: [String: String] = ["all": "Most Popular", "3d": "3D Hentai Porn Videos", "hentai": "Hentai & Anime Porn Videos"]
        let html = try await GuanXingHTTP.getText(origin + path, headers: headers, timeout: 10)
        guard Self.isExpectedList(html, heading: categories[key] ?? "", page: page) else { throw GuanXingError.empty("此源暂时未返回对应类别的列表") }
        guard !html.contains("Access denied") else { throw GuanXingError.empty("此源暂时未返回列表") }
        let items = Self.items(html: html, source: source)
        return PrivateCatalogPage(items: items, page: page, pageCount: items.isEmpty ? page : page + 1)
    }

    public func detail(id: String, fallbackName: String? = nil) async throws -> VodDetail? {
        guard let path = Self.path(from: id), let url = URL(string: origin + path) else { return nil }
        let html = try await GuanXingHTTP.getText(url.absoluteString, headers: headers, timeout: 12)
        guard let stream = Self.playback(from: html), let title = Self.title(from: html) ?? fallbackName else {
            if Self.hasDetail(html) { return nil }
            return nil
        }
        guard let host = URLComponents(string: stream)?.host,
              host == "hls.hentaicity.com" || host.hasSuffix(".hls.hentaicity.com") else { return nil }
        return VodDetail(item: VodItem(sourceID: source.id, sourceName: source.name, vodID: id, name: title), lines: [
            PlayLine(name: "原文 HLS", episodes: [Episode(name: "播放", url: stream)])
        ])
    }

    static func hasDetail(_ html: String) -> Bool {
        html.contains("/video/") || html.contains("/videos/straight/")
    }

    static func items(html: String, source: VodSource) -> [VodItem] {
        let regex = try? NSRegularExpression(pattern: #"(?is)<a\b[^>]*href\s*=\s*["'](?:https://www\.hentaicity\.com)?(?:/click/[0-9-]+)?(/video/[^"'<>]+\.html)["']"#)
        let ns = html as NSString
        var found: [VodItem] = []
        var seen = Set<String>()
        let cards = html.components(separatedBy: #"class="video-title"#).dropFirst()
        for match in regex?.matches(in: html, range: NSRange(location: 0, length: ns.length)) ?? [] {
            let path = ns.substring(with: match.range(at: 1))
            let candidate = NSRange(location: match.range.upperBound, length: min(3400, ns.length - match.range.upperBound))
            let tag = ns.substring(with: candidate)
            // 优先卡片标题文本，仅在其不可用时回退缩略图 alt；不跟随卡片外链接或播放器地址。
            var title: String?
            if let card = cards.first(where: { $0.hasPrefix(" pop-execute\"") && ($0.contains("href=\"/video/") || $0.contains("href=\"https://www.hentaicity.com/click/") || $0.contains("href=\"https://www.hentaicity.com/video/")) && $0.contains(path) }),
               let start = card.firstIndex(of: ">") {
                title = Self.htmlText(String(card[card.index(after: start)...].prefix { $0 != "<" })).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if title?.isEmpty != false, let img = try? NSRegularExpression(pattern: #"(?is)<img\b[^>]*\balt\s*=\s*(?:"([^"]+)"|'([^']+)')"#),
               let titleRange = img.firstMatch(in: tag, range: NSRange(location: 0, length: (tag as NSString).length)),
               titleRange.range(at: 1).location != NSNotFound {
                title = Self.htmlText((tag as NSString).substring(with: titleRange.range(at: 1))).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard let title, path.allSatisfy({ $0.isASCII }), !path.contains(".."), seen.insert(path).inserted,
                  title.count >= 2, title.count <= 300 else { continue }
            guard !title.lowercased().contains("login") else { continue }
            found.append(VodItem(sourceID: source.id, sourceName: source.name, vodID: path, name: title))
        }
        return found
    }

    static func path(from id: String) -> String? {
        guard id.hasPrefix("/video/"), id.hasSuffix(".html"), !id.contains(".."),
              id.count < 430, id.allSatisfy({ $0.isASCII && !$0.isWhitespace && $0 != "?" && $0 != "#" }) else { return nil }
        return id
    }

    static func title(from html: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"(?is)<title\b[^>]*>(.*?)</title>"#) else { return nil }
        let ns = html as NSString
        guard let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let text = TextSanitizer.plainText(fromHTML: ns.substring(with: match.range(at: 1)))
        return text.components(separatedBy: " - Hentai City").first.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    static func htmlText(_ html: String) -> String { TextSanitizer.plainText(fromHTML: html) }

    static func isExpectedList(_ html: String, heading: String, page: Int) -> Bool {
        guard let fullTitle = Self.title(from: html) else { return false }
        let text = Self.htmlText(fullTitle)
        let section = text.components(separatedBy: " | ").prefix(2).joined(separator: " | ")
        let pageMarker = page == 1 ? (!section.lowercased().contains("page ")) : section.lowercased().contains("page \(page)")
        return section.lowercased().contains(heading.lowercased()) && pageMarker
    }

    static func playback(from html: String) -> String? {
        let pattern = #"(?i)<source\b[^>]*(?:src|data-src)\s*=\s*["'](https://hls\.hentaicity\.com/[^"'<>]+\.m3u8[^"'<>]*)["'][^>]*>"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = html as NSString
        guard let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let escaped = ns.substring(with: match.range(at: 1))
        return escaped.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#x2F;", with: "/").replacingOccurrences(of: "&#47;", with: "/")
    }

    public func playbackRefresh(previousURL: String, rejecting expiredURL: String? = nil) async -> String? {
        let url = URLComponents(string: previousURL)
        let path = url?.path ?? ""
        guard previousURL.hasPrefix("https://hls.hentaicity.com/_hls/"), url?.scheme == "https", url?.host == "hls.hentaicity.com",
              let match = path.range(of: #"/flv/\d+/\d+/"#, options: .regularExpression) else { return nil }
        let key = String(path[match]).split(separator: "/").map(String.init)
        guard key.count == 3 else { return nil }
        guard !Self.isKnownPlaybackExpired(previousURL), !(expiredURL.map(Self.isKnownPlaybackExpired) ?? false) else { return nil }
        let master = origin + "/_hls/flv/\(key[0])/\(key[1])/,default,mobile,480p,720p,1080p,.mp4.urlset/master.m3u8"
        guard let body = try? await GuanXingHTTP.getText(master, headers: headers, timeout: 10) else { return nil }
        let paths = Self.playlistPaths(parent: "", text: body)
        for response in paths {
            guard let candidate = Self.resolvingFile(master: master, relative: response, in: body) else { continue }
            let parsed = URLComponents(string: candidate)
            if parsed?.host == "hls.hentaicity.com", parsed?.path.hasPrefix("/_hls/flv/\(key[0])/\(key[1])/") == true,
               parsed?.scheme == "https", parsed?.query?.contains("hash=") == true, expiredURL == nil || candidate != expiredURL { return candidate }
        }
        return nil
    }

    /// 保留播放器自己选中的清晰度，只替换 playlist 的 hash/有效期，不能只刷新 master。
    static func resolvingFile(master: String, relative: String, in masterBody: String) -> String? {
        let candidates = masterBody.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        // 取整 URL 路径的结尾而非参数内的 ".m3u8?"，防止代理型远端变体通过。
        let token = candidates.lazy.compactMap { line -> String? in
            guard line.hasPrefix("https://hls.hentaicity.com/"), let mark = line.firstIndex(of: "?") else { return nil }
            let query = String(line[line.index(after: mark)...])
            guard line[..<mark].lowercased().hasSuffix(".m3u8"), query.hasPrefix("validfrom="),
                  query.split(separator: "&").contains(where: { $0.hasPrefix("hash=") }) else { return nil }
            return query
        }.first ?? ""
        let safeToken = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789=&+-_%")
        guard token.hasPrefix("validfrom="), token.unicodeScalars.allSatisfy({ safeToken.contains($0) }) else { return nil }
        guard !relative.contains("#"), !relative.contains("\\"), !relative.contains(".."), !relative.contains("@"), !relative.contains(":") else { return nil }
        let clean = relative.split(separator: "?", maxSplits: 1).first.map(String.init) ?? ""
        let safeCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_./")
        let validPath = clean.unicodeScalars.allSatisfy { safeCharacters.contains($0) } && clean.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
        // 播放器选择的 rendition 是单个路径分量；目录越级和多段注入不接受。
        guard !clean.isEmpty, validPath, clean.hasSuffix(".m3u8"), !clean.contains("/") else { return nil }
        // 更新只在同一媒体的父清单下，签名来自 master 响应本身，不接收调用方的 token。
        let absoluteMaster = master.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        guard absoluteMaster.hasPrefix("https://hls.hentaicity.com/") else { return nil }
        let prefix = "https://hls.hentaicity.com/"
        let folder = String(absoluteMaster.dropFirst(prefix.count).split(separator: "/").dropLast().joined(separator: "/"))
        guard !folder.isEmpty, folder.split(separator: "/").allSatisfy({ !$0.contains("..") && !$0.isEmpty }) else { return nil }
        let expected = prefix + folder + "/" + clean
        // 不使用可能丢弃父段的相对 URL 解析：以经过白名单的目录为基准，再复核最终路径。
        guard expected.split(separator: "/").allSatisfy({ $0 != ".." && $0 != "." }) else { return nil }
        return expected + "?" + token
    }

    static func playlistPaths(parent: String, text: String) -> [String] {
        let parts = parent.split(separator: "/").map(String.init)
        return text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .map { line -> String in
                if line.hasPrefix("https://") || line.hasPrefix("http://") { return line }
                let combo = line.split(separator: "?", maxSplits: 1).map(String.init)
                var total = parts
                if let last = total.popLast() { total.append(contentsOf: [last, combo[0]]) }
                var out: [String] = []
                for part in total {
                    if part == "." || part.isEmpty { continue }
                    if part == ".." { if !out.isEmpty { out.removeLast() }; continue }
                    out.append(part)
                }
                return out.joined(separator: "/") + (combo.count > 1 ? "?" + combo[1] : "")
            }
    }

    /// 实际过期提示可由 HLS 母清单返回普通 EXT 注释；未据此判断服务器到期时间，也不当作签名成功。
    static func isKnownPlaybackExpired(_ body: String) -> Bool {
        let markers = ["expired", "signature is invalid", "signing key has expired", "x-url-expired"]
        let text = body.prefix(8192).lowercased()
        return markers.contains { text.contains($0) }
    }
}

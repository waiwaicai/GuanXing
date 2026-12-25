import Foundation
import GuanXingCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 同一份人工触发的验证脚本可在 macOS CI 与 Windows 检查；它只访问清单与已选媒体，不保存影片。
/// 输出为 JSON；无绝对播放地址，令牌不会进入源码、错误或报告。任何失败均在报告里给出原因。
private struct Evidence: Codable {
    let title: String
    let api: String
    let http: Int?
    let probes: Int
    let errors: [String]
    let segments: Int
    let signatureRefreshed: Bool
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let lock = NSLock()
    private var didRedirect = false
    func markRedirected() { lock.lock(); didRedirect = true; lock.unlock() }
    var redirected: Bool { lock.lock(); defer { lock.unlock() }; return didRedirect }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        markRedirected()
        completionHandler(nil)
    }
}

private struct SignatureEvidence {
    var refreshed = false
    var error: String?
    var detailRoute: PrivateDetailRequestRoute?
}

@main struct PrivateCatalogCheck {
    static func main() async {
        let selected = Set(CommandLine.arguments.dropFirst())
        let offers = PrivateSourceCatalog.current.offers.filter { selected.isEmpty || selected.contains($0.id) }
        if offers.isEmpty { fputs("用法：PrivateCatalogCheck [offer-id ...]\n", stderr); exit(64) }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config)
        var reports: [Evidence] = []
        for offer in offers {
            var status: Int?
            var errors: [String] = []
            var probes = 0
            var segments = 0
            var signature = SignatureEvidence()
            var sample: [String: Any]?
            do {
                let list = try await fetch(first: offer.api, query: [("ac", "list"), ("pg", "1")], session: session)
                status = list.0.statusCode; probes += 1
                let object = try asObject(list.1)
                let page = object["list"] as? [[String: Any]] ?? []
                if !page.isEmpty {
                    var sampleID = String(describing: page[0]["vod_id"] ?? "")
                    if !sampleID.isEmpty {
                        let detail = try await fetch(first: offer.api, query: [("ac", "detail"), ("ids", sampleID)], session: session)
                        status = detail.0.statusCode; probes += 1
                        let details = (try asObject(detail.1)["list"] as? [[String: Any]])?.first
                        if let details, !(details["vod_play_url"] as? String ?? "").isEmpty { sample = details }
                        else { errors.append("detail_empty") }
                    }
                } else { errors.append("list_empty") }
            } catch { errors.append(label(error)) }
            if let sample = sample, let candidate = firstHLS(sample) {
                do {
                    let variants = try await fetch(first: candidate, query: [], session: session)
                    status = variants.0.statusCode; probes += 1
                    guard let body = variants.1, variants.0.statusCode == 200, variants.0.value(forHTTPHeaderField: "Content-Type")?.lowercased().contains("mpegurl") == true,
                          let text = String(data: body, encoding: .utf8), text.hasPrefix("#EXTM3U") else { throw Failure.invalid("master_not_hls") }
                    let children = playlistEntries(text)
                    if children.contains(where: { !isPlaylist($0) }) { errors.append("image_or_direct_segment_route") }
                    else if let path = children.first(where: isPlaylist) {
                        let childURL = absolute(path, base: candidate)
                        let child = try await fetch(first: childURL, query: [], session: session)
                        status = child.0.statusCode; probes += 1
                        guard let raw = child.1, child.0.statusCode == 200, let media = String(data: raw, encoding: .utf8),
                              media.hasPrefix("#EXTM3U") else { throw Failure.invalid("child_not_hls") }
                        let keys = media.split(separator: "\n").filter { $0.hasPrefix("#EXT-X-KEY:") }
                        let entries = playlistEntries(media)
                        if keys.contains(where: { !$0.contains("METHOD=NONE") }) {
                            errors.append("encrypted_or_external_key_media_not_probed")
                        } else if entries.count > 0, let seg = entries.first, let data = try await fetch(first: absolute(seg, base: childURL), query: [], session: session).1 {
                            probes += 1
                            segments = data.count
                            if data.count < 1024 { errors.append("short_segment") }
                        } else { errors.append("media_entry_missing") }
                    } else { errors.append("no_variant") }
                } catch { errors.append(label(error)) }
            } else if errors.isEmpty { errors.append("no_direct_hls_url") }
            if offer.api == PrivateSourceCatalog.hentaicityAPI {
                signature = await verifyHTML(offer: offer, session: session, report: &errors, onProbe: { probes += 1 })
            } else {
                signature.error = "not_applicable_api"
            }
            reports.append(Evidence(title: offer.name, api: offer.api, http: status, probes: probes, errors: errors, segments: segments, signatureRefreshed: signature.refreshed))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let result = try! encoder.encode(reports)
        FileHandle.standardOutput.write(result + Data("\n".utf8))
        if reports.contains(where: { $0.http != 200 || $0.segments < 1024 }) { exit(2) }
    }

    enum Failure: Error { case invalid(String) }
    static func label(_ e: Error) -> String { if case Failure.invalid(let why) = e { return why }; let value = e as NSError; return "network_\(value.code)" }
    static func asObject(_ body: Data?) throws -> [String: Any] {
        guard let body, let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { throw Failure.invalid("not_json") }
        return json
    }
    static func firstHLS(_ detail: [String: Any]) -> String? {
        guard let play = detail["vod_play_url"] as? String else { return nil }
        for group in play.components(separatedBy: "$$$") {
            guard let first = group.components(separatedBy: "#").first,
                  let value = first.split(separator: "$", maxSplits: 1).last.map(String.init),
                  let url = URL(string: value), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                  url.absoluteString.lowercased().contains(".m3u8") else { continue }
            return url.absoluteString
        }
        return nil
    }
    static func playlistEntries(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }
    static func isPlaylist(_ path: String) -> Bool { path.lowercased().split(separator: "?", maxSplits: 1).first?.hasSuffix(".m3u8") == true }
    static func absolute(_ value: String, base: String) -> String { URL(string: value, relativeTo: URL(string: base))?.absoluteURL.absoluteString ?? value }

    /// 只请求公开详情页、HLS 清单和子清单，验证限时变体仍能解析回本媒体；不写入响应或签名到输出。
    static func verifyHTML(offer: PrivateSourceOffer, session: URLSession, report: inout [String], onProbe: () -> Void) async -> SignatureEvidence {
        var status = SignatureEvidence()
        guard let source = PrivateSourceCatalog.current.offers.first(where: { $0.id == offer.id }), let path = source.entryID else {
            status.error = "entry_not_pinned_for_live_check"
            return status
        }
        let client = PrivateHentaiCityClient(source: source.source())
        do {
            status.detailRoute = PrivateDetailRequestRoute(path: path, owner: "https://www.hentaicity.com")
            guard status.detailRoute != nil else { throw Failure.invalid("public_detail_route_invalid") }
            let detail = try await client.detail(id: path)
            let old = detail?.lines.first?.episodes.first?.url ?? ""
            guard !old.isEmpty else { throw Failure.invalid("html_detail_not_live_or_no_hls") }
            onProbe()
            let response = try await fetch(first: "https://www.hentaicity.com/", query: [("s", "Miss Muramata")], session: session)
            onProbe()
            guard response.0.statusCode == 200, let body = response.1 else { throw Failure.invalid("html_search_unavailable") }
            let html = String(decoding: body, as: UTF8.self)
            let query = html.contains("No files matching") ? "busty" : "Miss Muramata"
            let searched = html.contains("No files matching") ? try await fetch(first: "https://www.hentaicity.com/", query: [("s", query)], session: session) : response
            if html.contains("No files matching") { onProbe() }
            guard searched.0.statusCode == 200, let result = searched.1 else { throw Failure.invalid("html_search_unavailable") }
            let choices = PrivateHentaiCityClient.items(html: String(decoding: result, as: UTF8.self), source: source.source())
            guard choices.contains(where: { $0.vodID == path }) else { throw Failure.invalid("html_search_sample_missing") }
            guard let refreshed = await client.playbackRefresh(previousURL: old, rejecting: old),
                  SignedResumeScope.permitsRefresh(from: old, to: refreshed, isPrivate: true, originAPI: source.api) else { throw Failure.invalid("variant_refresh_not_verified") }
            onProbe()
            let variant = try await fetch(first: refreshed, query: [], session: session)
            status.refreshed = variant.0.statusCode == 200 && variant.1.map { String(decoding: $0.prefix(7), as: UTF8.self) == "#EXTM3U" } == true && String(decoding: variant.1?.prefix(256) ?? Data(), as: UTF8.self).contains("EXT-X-TARGETDURATION")
            if !status.refreshed { status.error = "refresh_variant_not_hls" }
        } catch {
            status.error = label(error)
        }
        if let error = status.error { report.append(error) }
        return status
    }

    private static func fetch(first url: String, query: [(String, String)], session: URLSession) async throws -> (HTTPURLResponse, Data?) {
        guard var components = URLComponents(string: url) else { throw Failure.invalid("bad_url") }
        components.queryItems = (components.queryItems ?? []) + query.map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let endpoint = components.url else { throw Failure.invalid("bad_url") }
        var request = URLRequest(url: endpoint)
        request.timeoutInterval = 10
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        // 只跟随同主机的跳转，防止清单把检查器导到别的服务或协议。
        let noRedirect = NoRedirect()
        let data: Data
        let response: URLResponse
        if #available(macOS 12.0, *) {
            (data, response) = try await session.data(for: request, delegate: noRedirect)
        } else {
            (data, response) = try await session.dataTask(with: request).value
        }
        guard !noRedirect.redirected, let http = response as? HTTPURLResponse, http.url == endpoint else {
            throw Failure.invalid("redirect_or_host_change_not_followed")
        }
        return (http, data)
    }
}

import Foundation

/// 将受管理的目录转为固定的 offer 描述，不含源站简介、封面或媒体。
/// 更新目录时只取这条协议的固定字段，不执行服务器返回的脚本或 header。
enum PrivateSourceOfferParser {
    static func offers(text: String) -> [PrivateSourceOffer]? {
        guard text.utf8.count <= 1_048_576,
              let object = try? JSONC.parse(text) as? [String: Any],
              let version = object["version"] as? String,
              version.count <= 40,
              let entries = object["sources"] as? [[String: Any]], !entries.isEmpty else { return nil }
        if let declared = object["count"] as? Int,
           (declared < 0 || declared != entries.count) { return nil }
        let trusted = PrivateSourceCatalog.current
        var ids = Set<String>()
        var apis = Set<String>()
        var output: [PrivateSourceOffer] = []
        let known = trusted.offers
        for entry in entries.prefix(256) {
            guard let id = entry["id"] as? String,
                  let known = known.first(where: { $0.id == id }),
                  id == known.id,
                  let name = entry["name"] as? String, !name.isEmpty, name.count <= 80,
                  let raw = entry["api"] as? String, raw.count <= 512,
                  let api = URLNormalizer.normalized(raw),
                  ids.insert(id).inserted, apis.insert(api).inserted else { continue }
            // 只分发本次已审核的端点；同 ID 变更地址必须同步复核，不能只刷新标签。
            guard known.id == id, SourceDeduplicator.isDuplicate(known.api, api), sourceMayRun(api) else { continue }
            output.append(PrivateSourceOffer(
                id: id, name: name, summary: "成人目录 · \(URLNormalizer.host(of: api))",
                api: known.api, labels: known.labels, region: known.region
            ))
        }
        return output.isEmpty ? nil : output
    }

    private static func sourceMayRun(_ api: String) -> Bool {
        guard let parts = URLComponents(string: api), let host = parts.host?.lowercased() else { return false }
        if parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil, parts.port == nil {
            return PrivateSourceCatalog.curatedSourceKeys.contains(host)
        }
        // 国内部分公开源仅提供 HTTP；不赋予任何新主机，也不允许其他协议。
        return parts.scheme?.lowercased() == "http" && ["beiyong.slapibf.com", "api.ddapi.cc", "api.douapi.cc"].contains(host)
    }
}

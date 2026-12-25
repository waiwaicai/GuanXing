import Foundation

public struct PrivateSourceOffer: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let summary: String
    public let api: String
    public let labels: [String]
    public let region: String
    public let initialEpisode: String?
    public let initialTitle: String?

    public init(id: String, name: String, summary: String, api: String, labels: [String], region: String, initialEpisode: String? = nil, initialTitle: String? = nil) {
        self.id = id; self.name = name; self.summary = summary; self.api = api
        self.labels = labels; self.region = region
        self.initialEpisode = initialEpisode
        self.initialTitle = initialTitle
    }

    public func source() -> VodSource {
        VodSource(id: "private_offer_\(id)", name: name, api: api, origin: .imported, isAdult: true)
    }

    public var entryID: String? { initialEpisode }
    public var entryTitle: String? { initialTitle }

    private enum CodingKeys: String, CodingKey {
        case id, name, summary, api, labels, region, initialEpisode, initialTitle
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        summary = try values.decode(String.self, forKey: .summary)
        api = try values.decode(String.self, forKey: .api)
        labels = try values.decode([String].self, forKey: .labels)
        region = try values.decode(String.self, forKey: .region)
        initialEpisode = try values.decodeIfPresent(String.self, forKey: .initialEpisode)
        initialTitle = try values.decodeIfPresent(String.self, forKey: .initialTitle)
    }
}

public struct PrivateSourceCatalog: Codable, Hashable, Sendable {
    public static let hentaiCityAPI = "https://www.hentaicity.com/hls"
    public let version: String
    public let verifiedAt: String
    public let offers: [PrivateSourceOffer]

    public init(version: String, verifiedAt: String, offers: [PrivateSourceOffer]) {
        self.version = version; self.verifiedAt = verifiedAt; self.offers = offers
    }

    public static let current = PrivateSourceCatalog(
        version: "2026.12.25.5", verifiedAt: "2026-12-25",
        offers: [
            offer("xingba", "杏吧", "v.xbcdn12.com · HLS", "https://json.xingba222.com/api.php/provide/vod", labels: ["中文", "已验 HLS"]),
            offer("laosex", "老色X", "lsbbf12.com · HLS", "https://apilsbzy1.com/api.php/provide/vod", labels: ["中文", "已验 HLS"]),
            offer("yutu", "玉兔", "lsbbf12.com · HLS", "https://apiyutu.com/api.php/provide/vod/", labels: ["中文", "已验 HLS"]),
            offer("forest", "森林", "2612.senlin2026.com · HLS", "https://beiyong.slapibf.com/api.php/provide/vod", labels: ["中文", "已验 HLS"]),
            offer("jkun", "JKUN", "sryndbsfvd.com · HLS", "https://jkunzyapi.com/api.php/provide/vod", labels: ["中文", "证书受限"]),
            offer("didi", "滴滴资源", "v.didibo2.com · HLS", "https://api.ddapi.cc/api.php/provide/vod", labels: ["中文", "已验 HLS"]),
            offer("doudou", "豆豆资源", "v.didibo2.com · HLS", "https://api.douapi.cc/api.php/provide/vod", labels: ["中文", "已验 HLS"]),
            offer("hsck", "黄色仓库", "hsm3.hwzcfz.com · 加密 HLS", "https://hsckzy.xyz/api.php/provide/vod", labels: ["中文", "HLS 密钥可达"]),
            offer("hentaicity", "HentaiCity", "hls.hentaicity.com · 成人动画", hentaiCityAPI, labels: ["3D / 动画", "已验 TS"], region: "动画", initialEpisode: "/video/miss-muramata-s-affection-3-busty-hentai-boss-in-lingerie-gets-hentai-asshole-fucked-RPjP613Ki3z.html", initialTitle: "Miss Muramata's Affection 3")
        ]
    )

    private static func offer(_ id: String, _ name: String, _ summary: String, _ api: String, labels: [String], region: String = "中文", initialEpisode: String? = nil, initialTitle: String? = nil) -> PrivateSourceOffer {
        PrivateSourceOffer(id: id, name: name, summary: summary, api: api, labels: labels, region: region, initialEpisode: initialEpisode, initialTitle: initialTitle)
    }

    public static func startsWithKnownEntry(offer: PrivateSourceOffer, source: VodSource, id: String) -> Bool {
        offer.entryID == id && offer.id == "hentaicity" && source.id == "private_offer_\(id)" && source.api == hentaiCityAPI
    }

    /// 无需知道安装映射即可识别后台创建过的私有源；只依赖固定源 ID 前缀。
    public static func privateSourceID(_ id: String, in snapshot: PrivateCatalogSnapshot) -> String? {
        if snapshot.sources.contains(where: { $0.id == id }) { return id }
        if snapshot.sources.contains(where: { id.hasPrefix($0.id + "_") }) { return id }
        let offers = current.offers
        if id.hasPrefix("private_offer_") {
            let key = String(id.dropFirst("private_offer_".count))
            if let offerID = offers.map(\.id).first(where: { key.hasPrefix($0) }) {
                let knownOffer = offers.first { $0.id == offerID }?.id
                return snapshot.installedOffers.first {
                    ($0.key == id || $0.key.hasPrefix(id + "_")) && $0.value == knownOffer
                }?.key ?? (snapshot.sources.contains { $0.id == "private_offer_\(offerID)" } ? "private_offer_\(offerID)" : nil)
            }
        }
        return nil
    }

    public static let curatedSourceKeys: Set<String> = [
        "json.xingba222.com", "apilsbzy1.com", "apiyutu.com", "jkunzyapi.com",
        "beiyong.slapibf.com", "api.ddapi.cc", "api.douapi.cc", "hsckzy.xyz", "www.hentaicity.com"
    ]
}

import Foundation

/// 内置点播源目录。
///
/// 标准 CMS 条目都经过实测：片单必须返回非空 `list`，且能从详情里拿到真实播放地址。
/// APP 采集条目使用已实现的纯 Swift 专用协议；需要通用 jar / js 运行时的源不在此列。
/// 列表里的源用户可以随时停用、修改地址或删除，删除后不会被“更新内置源”重新加回。
public enum BuiltinSources {

    /// 最近一次全量验证时间。
    public static let verifiedAt = "2026-12-31"

    /// 内置源目录版本；目录变动时改这个值，App 会提示可更新。
    public static let catalogVersion = "2026.12.31.1"

    /// 本次验证覆盖的候选接口数（juwanhezi 三类清单 + GitHub 同类配置）。
    public static let verifiedCandidateCount = 253

    /// 目录内源数量；标准 CMS 已逐项验证片单与播放地址，APP 采集保留专用协议。
    public static let verifiedAvailableCount = 69

    /// 实测能直接加载视频流的数量（余下为片单可用、播放链路可拿到但 CDN 对机房 IP 限制）。
    public static let verifiedMediaCount = 53

    public static let vod: [VodSource] = [
        VodSource(
            id: "builtin_modu_anime",
            name: "魔都动漫",
            api: "https://caiji.moduapi.cc/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_modu",
            name: "魔都资源",
            api: "https://www.mdzyapi.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_guangsu",
            name: "光速资源",
            api: "https://api.guangsuapi.com/api.php/provide/vod/from/gsm3u8",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_iqiyi",
            name: "爱奇艺资源",
            api: "https://iqiyizyapi.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_zy360",
            name: "360资源",
            api: "https://360zy.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_ckzy",
            name: "CK资源",
            api: "https://ckzy.me/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_ffzy_direct",
            name: "非凡直连",
            api: "https://ffzy.tv/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_zuid",
            name: "最大资源",
            api: "https://api.zuidapi.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_ok",
            name: "OK资源",
            api: "https://api.okzyw.net/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_yaya",
            name: "丫丫资源",
            api: "https://cj.yayazy.net/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_shandian",
            name: "闪电资源",
            api: "https://sdzyapi.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_niuniu",
            name: "牛牛资源",
            api: "https://api.niuniuzy.me/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_tianya_backup",
            name: "天涯备用",
            api: "http://tyyszy.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_tianya",
            name: "天涯资源",
            api: "https://tyyszyapi.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_huya",
            name: "虎牙资源",
            api: "https://www.huyaapi.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_uku88",
            name: "U酷资源",
            api: "https://api.ukuapi88.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_wujin",
            name: "无尽资源",
            api: "https://api.wujinapi.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_wujin_backup",
            name: "无尽备用",
            api: "https://api.wujinapi.me/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_wujin_mirror",
            name: "无尽镜像",
            api: "https://api.wujinapi.net/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_baidu",
            name: "百度资源",
            api: "https://api.apibdzy.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_zuida",
            name: "最大资源",
            api: "https://zuida.xyz/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_caiji_jjzyapi_com",
            name: "佳佳资源",
            api: "http://caiji.jjzyapi.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_dyttzy5_tv",
            name: "电影天堂",
            api: "http://dyttzy5.tv/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_www_jisuziyuan_com",
            name: "极速资源",
            api: "http://www.jisuziyuan.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_zuidazy_me",
            name: "最大备用",
            api: "http://zuidazy.me/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_360zyzz_com",
            name: "360镜像",
            api: "https://360zyzz.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_api_changzhang_tv",
            name: "厂长资源",
            api: "https://api.changzhang.tv/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_api_ffzyapi_com",
            name: "非凡资源",
            api: "https://api.ffzyapi.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_api_juliang_live",
            name: "巨量资源",
            api: "https://api.juliang.live/api/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_api_wujinapi_cc",
            name: "无尽CC",
            api: "https://api.wujinapi.cc/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_api_yyzy_tv_vip",
            name: "优质资源",
            api: "https://api.yyzy-tv.vip/inc/api_mac10_all.php",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_api_zeqaht_com",
            name: "秒播资源",
            api: "https://api.zeqaht.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_apibfzy_com",
            name: "暴风资源",
            api: "https://apibfzy.com/api.php/provide/vod/",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_bfzy2_tv",
            name: "暴风备用",
            api: "https://bfzy2.tv/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_dd_jzcbed_xyz",
            name: "九州点播",
            api: "https://dd.jzcbed.xyz/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_hong_hgyx_vip",
            name: "鸿鹄资源",
            api: "https://hong.hgyx.vip/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_huyazy_net",
            name: "虎牙备用",
            api: "https://huyazy.net/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_jinyingzy_com",
            name: "金鹰点播",
            api: "https://jinyingzy.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_jszyapicj_com",
            name: "极速采集",
            api: "https://jszyapicj.com/api.php/provide/vod/",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_lovedan_net",
            name: "艾旦影视",
            api: "https://www.lovedan.net/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_lzizy8_com",
            name: "量子备用",
            api: "https://lzizy8.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_lzzyapi_com",
            name: "量子资源",
            api: "https://lzzyapi.com/api.php/provide/vod/",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_mujiziyuan_com",
            name: "母鸡主站",
            api: "https://mujiziyuan.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_mujiziyuan00_com",
            name: "母鸡资源",
            api: "https://mujiziyuan00.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_mujiziyuan01_com",
            name: "母鸡镜像",
            api: "https://mujiziyuan01.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_subocj_com",
            name: "速播资源",
            api: "https://subocj.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_www_hongniuzy3_com",
            name: "红牛资源",
            api: "https://www.hongniuzy3.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_app_wangzi",
            name: "王子 APP",
            api: "https://app.95112475.xyz",
            origin: .builtin,
            spider: SpiderBinding(kind: .appGet, payload: "{\"url\":\"https://app.95112475.xyz\",\"dataKey\":\"5a9w6x58dsq6z3a6\",\"dataIv\":\"5a9w6x58dsq6z3a6\"}")
        ),
        VodSource(
            id: "builtin_app_mifan",
            name: "米饭动漫",
            api: "https://get.mymifun.com",
            origin: .builtin,
            spider: SpiderBinding(kind: .appGet, payload: "{\"url\":\"https://get.mymifun.com\",\"site\":\"\",\"dataKey\":\"GETMIFUNGEIMIFUN\",\"dataIv\":\"GETMIFUNGEIMIFUN\",\"deviceId\":\"\",\"version\":\"\"}")
        ),
        VodSource(
            id: "builtin_app_fanshu",
            name: "番薯动漫",
            api: "https://new.app.bytegooty.com",
            origin: .builtin,
            spider: SpiderBinding(kind: .appGet, payload: "{\"url\":\"https://new.app.bytegooty.com\",\"site\":\"\",\"dataKey\":\"N4yj7l7xKxHF4*gz\",\"dataIv\":\"N4yj7l7xKxHF4*gz\",\"deviceId\":\"\",\"version\":\"\",\"ua\":\"\"}")
        ),
        VodSource(
            id: "builtin_app_yuanxiao",
            name: "元咲动漫",
            api: "http://cic.aicg.fun",
            origin: .builtin,
            spider: SpiderBinding(kind: .appGet, payload: "{\"url\":\"http://cic.aicg.fun\",\"site\":\"\",\"dataKey\":\"2c4h36abd96se10u\",\"dataIv\":\"2c4h36abd96se10u\",\"deviceId\":\"\",\"version\":\"\",\"ua\":\"\"}")
        ),
        VodSource(
            id: "builtin_app_lanying",
            name: "蓝鹰 APP",
            api: "http://103.217.190.91:5566",
            origin: .builtin,
            spider: SpiderBinding(kind: .appQi, payload: "{\"url\":\"http://103.217.190.91:5566\",\"dataKey\":\"hagYExMdMkeWfemK\",\"dataIv\":\"hagYExMdMkeWfemK\",\"init\":\"initV122\",\"ua\":\"https://9877.kstore.space/okhttp/3.10.0\"}")
        ),
        VodSource(
            id: "builtin_app_rebo",
            name: "热播 APP",
            api: "http://v.rbotv.cn",
            origin: .builtin,
            spider: SpiderBinding(kind: .appRJ, payload: "{\"url\":\"http://v.rbotv.cn\"}")
        ),
        VodSource(
            id: "builtin_haohuazy_com",
            name: "豪华资源",
            api: "https://haohuazy.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_hhzyapi_com",
            name: "豪华备用",
            api: "https://hhzyapi.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_mtzy5_com",
            name: "茅台资源",
            api: "https://mtzy5.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_bycj_rytvapi_com",
            name: "如意资源",
            api: "https://bycj.rytvapi.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_www_ryzyw_com",
            name: "如意备用",
            api: "https://www.ryzyw.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_api_xinlangapi_me",
            name: "新浪资源",
            api: "https://api.xinlangapi.me/xinlangapi.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_caiji_diyizy_net",
            name: "第一资源",
            api: "https://caiji.diyizy.net/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_xiguazy_tv",
            name: "西瓜资源",
            api: "https://xiguazy.tv/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_cdn_dzzyapi_com",
            name: "大众资源",
            api: "https://cdn.dzzyapi.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_www_cmov_cn",
            name: "全民影视",
            api: "https://www.cmov.cn/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_jyzyapi_com",
            name: "金鹰资源",
            api: "https://jyzyapi.com/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_suboziyuan_net",
            name: "速播备用",
            api: "https://suboziyuan.net/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_yonghu_ffzyapi8_com",
            name: "非凡线路2",
            api: "https://yonghu.ffzyapi8.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_api_dyttcj_com",
            name: "天堂资源",
            api: "https://api.dyttcj.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_www_jisuzy_com",
            name: "极速备用",
            api: "https://www.jisuzy.com/api.php/provide/vod",
            origin: .builtin
        ),
        VodSource(
            id: "builtin_360zy_net",
            name: "360备用",
            api: "https://360zy.net/api.php/provide/vod",
            origin: .builtin
        ),
    ]

    /// APP 采集型源（csp_AppGet / csp_AppQi / csp_AppRJ 的纯 Swift 复刻）。
    /// 这些不是标准 CMS，接口需要签名与 AES 解密，密钥取自站点 ext。
    public static let appCms: [VodSource] = vod.filter { $0.spider != nil }

    public static let live: [LiveSource] = [
        LiveSource(
            id: "builtin_live_vbskycn",
            name: "小雅 IPTV（vbskycn）",
            url: "https://raw.githubusercontent.com/vbskycn/iptv/master/tv/iptv4.m3u",
            origin: .builtin
        ),
        LiveSource(
            id: "builtin_live_vbskycn_txt",
            name: "小雅 IPTV TXT",
            url: "https://raw.githubusercontent.com/vbskycn/iptv/master/tv/iptv4.txt",
            origin: .builtin
        ),
        LiveSource(
            id: "builtin_live_iptvorg_cn",
            name: "IPTV-org 中国",
            url: "https://iptv-org.github.io/iptv/countries/cn.m3u",
            origin: .builtin
        ),
        LiveSource(
            id: "builtin_live_iptvorg_hk",
            name: "IPTV-org 香港",
            url: "https://iptv-org.github.io/iptv/countries/hk.m3u",
            origin: .builtin
        ),
        LiveSource(
            id: "builtin_live_iptvorg_tw",
            name: "IPTV-org 台湾",
            url: "https://iptv-org.github.io/iptv/countries/tw.m3u",
            origin: .builtin
        ),
        LiveSource(
            id: "builtin_live_iptvorg_zho",
            name: "IPTV-org 汉语",
            url: "https://iptv-org.github.io/iptv/languages/zho.m3u",
            origin: .builtin
        ),
        LiveSource(
            id: "builtin_live_iptvorg_jp",
            name: "IPTV-org 日本",
            url: "https://iptv-org.github.io/iptv/countries/jp.m3u",
            origin: .builtin
        ),
        LiveSource(
            id: "builtin_live_iptvorg_kr",
            name: "IPTV-org 韩国",
            url: "https://iptv-org.github.io/iptv/countries/kr.m3u",
            origin: .builtin
        ),
        LiveSource(
            id: "builtin_live_iptvorg_sg",
            name: "IPTV-org 新加坡",
            url: "https://iptv-org.github.io/iptv/countries/sg.m3u",
            origin: .builtin
        ),
        LiveSource(
            id: "builtin_live_iptvorg_th",
            name: "IPTV-org 泰国",
            url: "https://iptv-org.github.io/iptv/countries/th.m3u",
            origin: .builtin
        ),
        LiveSource(
            id: "builtin_live_iptvorg_vn",
            name: "IPTV-org 越南",
            url: "https://iptv-org.github.io/iptv/countries/vn.m3u",
            origin: .builtin
        ),
        LiveSource(
            id: "builtin_live_iptvorg_ph",
            name: "IPTV-org 菲律宾",
            url: "https://iptv-org.github.io/iptv/countries/ph.m3u",
            origin: .builtin
        ),
        LiveSource(
            id: "builtin_live_iptvorg_us",
            name: "IPTV-org 美国",
            url: "https://iptv-org.github.io/iptv/countries/us.m3u",
            origin: .builtin
        ),
        LiveSource(
            id: "builtin_live_iptvorg_uk",
            name: "IPTV-org 英国",
            url: "https://iptv-org.github.io/iptv/countries/uk.m3u",
            origin: .builtin
        ),
        LiveSource(
            id: "builtin_live_iptvorg_ca",
            name: "IPTV-org 加拿大",
            url: "https://iptv-org.github.io/iptv/countries/ca.m3u",
            origin: .builtin
        ),
        LiveSource(
            id: "builtin_live_iptvorg_au",
            name: "IPTV-org 澳洲",
            url: "https://iptv-org.github.io/iptv/countries/au.m3u",
            origin: .builtin
        ),
        LiveSource(
            id: "builtin_live_iptvorg_de",
            name: "IPTV-org 德国",
            url: "https://iptv-org.github.io/iptv/countries/de.m3u",
            origin: .builtin
        ),
        LiveSource(
            id: "builtin_live_iptvorg_fr",
            name: "IPTV-org 法国",
            url: "https://iptv-org.github.io/iptv/countries/fr.m3u",
            origin: .builtin
        ),
        LiveSource(
            id: "builtin_live_freeview_cn",
            name: "Free-TV 中国",
            url: "https://raw.githubusercontent.com/Free-TV/IPTV/master/playlists/playlist_china.m3u8",
            origin: .builtin
        ),
        LiveSource(
            id: "builtin_live_guovin",
            name: "Guovin 直播",
            url: "https://raw.githubusercontent.com/Guovin/iptv-api/gd/output/result.m3u",
            origin: .builtin
        ),
        LiveSource(
            id: "builtin_live_kimentanm",
            name: "Kimentanm 直播",
            url: "https://raw.githubusercontent.com/Kimentanm/aptv/master/m3u/iptv.m3u",
            origin: .builtin
        ),
        LiveSource(
            id: "builtin_live_fanmingming",
            name: "Fanmingming 直播",
            url: "https://raw.githubusercontent.com/fanmingming/live/main/tv/m3u/ipv6.m3u",
            origin: .builtin
        )
    ]

    /// 推荐的多仓配置地址，供「导入中心」一键导入使用。
    public static let singleRepositoryIndexURL = "https://juwanhezi.com/jsonlist?type=one"
    public static let multiRepositoryIndexURL = "https://juwanhezi.com/jsonlist?type=many"

    public static let repositoryURLs: [String] = [
        "http://xhztv.top/dc",
        "http://ztha.top/TVBox/GYCK.json",
        "http://xmbjm.fh4u.org/dc.txt"
    ]

    /// 「批量导入」页的预填内容：多仓 + 已实测可用的单仓接口。
    /// 用户可以直接在此基础上删改，导入时会按指纹自动去重。
    /// APP 采集型源不走这里（它们需要 spider 绑定），由内置目录直接提供。
    public static var batchSeed: String {
        (repositoryURLs + vod.filter { $0.spider == nil }.map(\.api)).joined(separator: "\n")
    }

    /// 接口地址或 ID 重复即视为同一个源，用于导入与更新时去重。
    public static func isDuplicate(_ source: VodSource, in list: [VodSource]) -> Bool {
        let api = source.api.lowercased()
        return list.contains { $0.id == source.id || $0.api.lowercased() == api }
    }

    /// 按 ID 查找目录里的标准定义。
    public static func canonical(id: String) -> VodSource? {
        vod.first { $0.id == id }
    }
}

import { SourceSite } from './SourceParser';

export interface BuiltinLiveSource {
  id: string;
  name: string;
  url: string;
}

export class BuiltinCatalog {
  static readonly version: string = '2026.12.24.2';
  static readonly verifiedDate: string = '2026-12-24';

  private static readonly vodItems: SourceSite[] = [
    { name: "魔都动漫", api: "https://caiji.moduapi.cc/api.php/provide/vod" },
    { name: "魔都资源", api: "https://www.mdzyapi.com/api.php/provide/vod" },
    { name: "光速资源", api: "https://api.guangsuapi.com/api.php/provide/vod/from/gsm3u8" },
    { name: "爱奇艺资源", api: "https://iqiyizyapi.com/api.php/provide/vod" },
    { name: "360资源", api: "https://360zy.com/api.php/provide/vod" },
    { name: "CK资源", api: "https://ckzy.me/api.php/provide/vod" },
    { name: "非凡直连", api: "https://ffzy.tv/api.php/provide/vod" },
    { name: "最大资源", api: "https://api.zuidapi.com/api.php/provide/vod" },
    { name: "OK资源", api: "https://api.okzyw.net/api.php/provide/vod" },
    { name: "丫丫资源", api: "https://cj.yayazy.net/api.php/provide/vod" },
    { name: "闪电资源", api: "https://sdzyapi.com/api.php/provide/vod" },
    { name: "牛牛资源", api: "https://api.niuniuzy.me/api.php/provide/vod" },
    { name: "天涯备用", api: "http://tyyszy.com/api.php/provide/vod" },
    { name: "天涯资源", api: "https://tyyszyapi.com/api.php/provide/vod" },
    { name: "虎牙资源", api: "https://www.huyaapi.com/api.php/provide/vod" },
    { name: "U酷资源", api: "https://api.ukuapi88.com/api.php/provide/vod" },
    { name: "无尽资源", api: "https://api.wujinapi.com/api.php/provide/vod" },
    { name: "无尽备用", api: "https://api.wujinapi.me/api.php/provide/vod" },
    { name: "无尽镜像", api: "https://api.wujinapi.net/api.php/provide/vod" },
    { name: "百度资源", api: "https://api.apibdzy.com/api.php/provide/vod" },
    { name: "最大资源", api: "https://zuida.xyz/api.php/provide/vod" },
    { name: "佳佳资源", api: "http://caiji.jjzyapi.com/api.php/provide/vod" },
    { name: "电影天堂", api: "http://dyttzy5.tv/api.php/provide/vod" },
    { name: "155资源", api: "https://155api.com/api.php/provide/vod" },
    { name: "极速资源", api: "http://www.jisuziyuan.com/api.php/provide/vod" },
    { name: "最大备用", api: "http://zuidazy.me/api.php/provide/vod" },
    { name: "360镜像", api: "https://360zyzz.com/api.php/provide/vod" },
    { name: "厂长资源", api: "https://api.changzhang.tv/api.php/provide/vod" },
    { name: "非凡资源", api: "https://api.ffzyapi.com/api.php/provide/vod" },
    { name: "巨量资源", api: "https://api.juliang.live/api/provide/vod" },
    { name: "无尽CC", api: "https://api.wujinapi.cc/api.php/provide/vod" },
    { name: "小鸡资源", api: "https://api.xiaojizy.live/provide/vod" },
    { name: "优质资源", api: "https://api.yyzy-tv.vip/inc/api_mac10_all.php" },
    { name: "秒播资源", api: "https://api.zeqaht.com/api.php/provide/vod" },
    { name: "暴风资源", api: "https://apibfzy.com/api.php/provide/vod/" },
    { name: "暴风备用", api: "https://bfzy2.tv/api.php/provide/vod" },
    { name: "九州点播", api: "https://dd.jzcbed.xyz/api.php/provide/vod" },
    { name: "番茄资源", api: "https://fqzy.me/api.php/provide/vod" },
    { name: "鸿鹄资源", api: "https://hong.hgyx.vip/api.php/provide/vod" },
    { name: "虎牙备用", api: "https://huyazy.net/api.php/provide/vod" },
    { name: "金鹰点播", api: "https://jinyingzy.com/api.php/provide/vod" },
    { name: "极速采集", api: "https://jszyapicj.com/api.php/provide/vod/" },
    { name: "艾旦影视", api: "https://www.lovedan.net/api.php/provide/vod" },
    { name: "量子备用", api: "https://lzizy8.com/api.php/provide/vod" },
    { name: "量子资源", api: "https://lzzyapi.com/api.php/provide/vod/" },
    { name: "母鸡主站", api: "https://mujiziyuan.com/api.php/provide/vod" },
    { name: "母鸡资源", api: "https://mujiziyuan00.com/api.php/provide/vod" },
    { name: "母鸡镜像", api: "https://mujiziyuan01.com/api.php/provide/vod" },
    { name: "速播资源", api: "https://subocj.com/api.php/provide/vod" },
    { name: "红牛资源", api: "https://www.hongniuzy3.com/api.php/provide/vod" }
  ];

  private static readonly liveItems: BuiltinLiveSource[] = [
    { id: "builtin_live_vbskycn", name: "小雅 IPTV（vbskycn）", url: "https://raw.githubusercontent.com/vbskycn/iptv/master/tv/iptv4.m3u" },
    { id: "builtin_live_vbskycn_txt", name: "小雅 IPTV TXT", url: "https://raw.githubusercontent.com/vbskycn/iptv/master/tv/iptv4.txt" },
    { id: "builtin_live_iptvorg_cn", name: "IPTV-org 中国", url: "https://iptv-org.github.io/iptv/countries/cn.m3u" },
    { id: "builtin_live_iptvorg_hk", name: "IPTV-org 香港", url: "https://iptv-org.github.io/iptv/countries/hk.m3u" },
    { id: "builtin_live_iptvorg_tw", name: "IPTV-org 台湾", url: "https://iptv-org.github.io/iptv/countries/tw.m3u" },
    { id: "builtin_live_iptvorg_zho", name: "IPTV-org 汉语", url: "https://iptv-org.github.io/iptv/languages/zho.m3u" },
    { id: "builtin_live_iptvorg_jp", name: "IPTV-org 日本", url: "https://iptv-org.github.io/iptv/countries/jp.m3u" },
    { id: "builtin_live_iptvorg_kr", name: "IPTV-org 韩国", url: "https://iptv-org.github.io/iptv/countries/kr.m3u" },
    { id: "builtin_live_iptvorg_sg", name: "IPTV-org 新加坡", url: "https://iptv-org.github.io/iptv/countries/sg.m3u" },
    { id: "builtin_live_iptvorg_th", name: "IPTV-org 泰国", url: "https://iptv-org.github.io/iptv/countries/th.m3u" },
    { id: "builtin_live_iptvorg_vn", name: "IPTV-org 越南", url: "https://iptv-org.github.io/iptv/countries/vn.m3u" },
    { id: "builtin_live_iptvorg_ph", name: "IPTV-org 菲律宾", url: "https://iptv-org.github.io/iptv/countries/ph.m3u" },
    { id: "builtin_live_iptvorg_us", name: "IPTV-org 美国", url: "https://iptv-org.github.io/iptv/countries/us.m3u" },
    { id: "builtin_live_iptvorg_uk", name: "IPTV-org 英国", url: "https://iptv-org.github.io/iptv/countries/uk.m3u" },
    { id: "builtin_live_iptvorg_ca", name: "IPTV-org 加拿大", url: "https://iptv-org.github.io/iptv/countries/ca.m3u" },
    { id: "builtin_live_iptvorg_au", name: "IPTV-org 澳洲", url: "https://iptv-org.github.io/iptv/countries/au.m3u" },
    { id: "builtin_live_iptvorg_de", name: "IPTV-org 德国", url: "https://iptv-org.github.io/iptv/countries/de.m3u" },
    { id: "builtin_live_iptvorg_fr", name: "IPTV-org 法国", url: "https://iptv-org.github.io/iptv/countries/fr.m3u" },
    { id: "builtin_live_freeview_cn", name: "Free-TV 中国", url: "https://raw.githubusercontent.com/Free-TV/IPTV/master/playlists/playlist_china.m3u8" },
    { id: "builtin_live_guovin", name: "Guovin 直播", url: "https://raw.githubusercontent.com/Guovin/iptv-api/gd/output/result.m3u" },
    { id: "builtin_live_kimentanm", name: "Kimentanm 直播", url: "https://raw.githubusercontent.com/Kimentanm/aptv/master/m3u/iptv.m3u" },
    { id: "builtin_live_fanmingming", name: "Fanmingming 直播", url: "https://raw.githubusercontent.com/fanmingming/live/main/tv/m3u/ipv6.m3u" }
  ];

  static vod(): SourceSite[] {
    return this.vodItems.slice();
  }

  static live(): BuiltinLiveSource[] {
    return this.liveItems.slice();
  }
}

import { http } from '@kit.NetworkKit';
import { preferences } from '@kit.ArkData';

interface SourceSite {
  name: string;
  api: string;
}

interface VideoItem {
  id: string;
  name: string;
  pic: string;
  remarks: string;
  playUrl: string;
}

interface CategoryItem {
  id: string;
  name: string;
}

interface EpisodeItem {
  name: string;
  url: string;
}

interface ParsedRepository {
  sites: SourceSite[];
  repositories: string[];
  lives: string[];
}

@Entry
@Component
struct Index {
  @State private tab: number = 0;
  @State private loading: boolean = false;
  @State private status: string = '正在准备影视资源';
  @State private keyword: string = '';
  @State private inputUrl: string = '';
  @State private repositories: string[] = [
    'https://juwanhezi.com/jsonlist?type=one',
    'https://juwanhezi.com/jsonlist?type=many'
  ];
  @State private sites: SourceSite[] = [];
  @State private currentApi: string = '';
  @State private categories: CategoryItem[] = [];
  @State private videos: VideoItem[] = [];
  @State private liveChannels: VideoItem[] = [];
  @State private favorites: VideoItem[] = [];
  @State private showDetail: boolean = false;
  @State private selected: VideoItem = { id: '', name: '', pic: '', remarks: '', playUrl: '' };
  @State private episodes: EpisodeItem[] = [];
  @State private playUrl: string = '';
  private store?: preferences.Preferences;
  private selectionVersion: number = 0;

  aboutToAppear(): void {
    this.store = preferences.getPreferencesSync(getContext(this), { name: 'guanxing' });
    const savedRepositories = this.store.getSync('repositories', '') as string;
    const savedFavorites = this.store.getSync('favorites', '[]') as string;
    if (savedRepositories.length > 0) {
      try {
        this.repositories = JSON.parse(savedRepositories) as string[];
      } catch (error) {
        this.status = '仓库配置已恢复默认值';
      }
    }
    try {
      this.favorites = JSON.parse(savedFavorites) as VideoItem[];
    } catch (error) {
      this.favorites = [];
    }
    this.refreshRepositories();
  }

  private async fetchText(url: string): Promise<string> {
    const client = http.createHttp();
    try {
      const response = await client.request(url, {
        method: http.RequestMethod.GET,
        connectTimeout: 15000,
        readTimeout: 25000,
        expectDataType: http.HttpDataType.STRING,
        header: { 'User-Agent': 'GuanXing/1.0 HarmonyOS' }
      });
      if (response.responseCode < 200 || response.responseCode >= 400) {
        throw new Error('HTTP ' + response.responseCode.toString());
      }
      return response.result.toString();
    } finally {
      client.destroy();
    }
  }

  private stringOf(map: Record<string, Object>, key: string): string {
    const value = map[key];
    if (value === undefined || value === null) {
      return '';
    }
    return typeof value === 'string' ? value : String(value);
  }

  private hostOf(url: string): string {
    return url.replace(/^https?:\/\//, '').split('/')[0];
  }

  private videoOf(value: Object): VideoItem {
    const map = value as Record<string, Object>;
    return {
      id: this.stringOf(map, 'vod_id') || this.stringOf(map, 'id') || this.stringOf(map, 'url'),
      name: this.stringOf(map, 'vod_name') || this.stringOf(map, 'name') || '未命名',
      pic: this.stringOf(map, 'vod_pic') || this.stringOf(map, 'pic'),
      remarks: this.stringOf(map, 'vod_remarks') || this.stringOf(map, 'remarks'),
      playUrl: this.stringOf(map, 'vod_play_url') || this.stringOf(map, 'url')
    };
  }

  private isHttpUrl(url: string): boolean {
    return url.startsWith('http://') || url.startsWith('https://');
  }

  private resolveUrl(origin: string, url: string): string {
    if (this.isHttpUrl(url)) {
      return url;
    }
    const schemeEnd = origin.indexOf('://');
    const pathStart = origin.indexOf('/', schemeEnd + 3);
    const host = pathStart >= 0 ? origin.substring(0, pathStart) : origin;
    if (url.startsWith('/')) {
      return host + url;
    }
    return origin.substring(0, origin.lastIndexOf('/') + 1) + url;
  }

  private parseRepository(text: string, origin: string): ParsedRepository {
    const result: ParsedRepository = { sites: [], repositories: [], lives: [] };
    const trimmed = text.trim();
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        const parsed = JSON.parse(trimmed) as Object;
        const roots = Array.isArray(parsed) ? parsed as Object[] : [parsed];
        for (const entry of roots) {
          const root = entry as Record<string, Object>;
          const sites = root['sites'];
          if (Array.isArray(sites)) {
            for (const value of sites as Object[]) {
              const map = value as Record<string, Object>;
              const api = this.stringOf(map, 'api');
              const type = this.stringOf(map, 'type');
              const supported = type === '0' || type === '1' || api.includes('/provide/vod') || api.includes('/api.php');
              if (this.isHttpUrl(api) && supported) {
                result.sites.push({ name: this.stringOf(map, 'name') || this.hostOf(api), api: api });
              }
            }
          }
          const urls = root['urls'];
          if (Array.isArray(urls)) {
            for (const value of urls as Object[]) {
              const map = value as Record<string, Object>;
              const url = this.resolveUrl(origin, this.stringOf(map, 'url'));
              if (this.isHttpUrl(url)) {
                result.repositories.push(url);
              }
            }
          }
          const lives = root['lives'];
          if (Array.isArray(lives)) {
            for (const value of lives as Object[]) {
              const map = value as Record<string, Object>;
              const api = this.resolveUrl(origin, this.stringOf(map, 'api') || this.stringOf(map, 'url'));
              if (this.isHttpUrl(api)) {
                result.lives.push(api);
              }
            }
          }
          if (root['list'] !== undefined) {
            result.sites.push({ name: this.hostOf(origin), api: origin });
          } else if (Array.isArray(parsed)) {
            const url = this.resolveUrl(origin, this.stringOf(root, 'url') || this.stringOf(root, 'api'));
            if (this.isHttpUrl(url)) {
              result.repositories.push(url);
            }
          }
        }
        return result;
      } catch (error) {
      }
    }
    if (trimmed.includes('<html') || trimmed.includes('<input') || trimmed.includes('<!DOCTYPE')) {
      const expression = /value=["'](https?:\/\/[^"']+)["']/g;
      let match = expression.exec(trimmed);
      while (match !== null) {
        const api = match[1].replace(/&amp;/g, '&');
        result.repositories.push(api);
        match = expression.exec(trimmed);
      }
      return result;
    }
    const lines = trimmed.split(/\r?\n/);
    for (const line of lines) {
      const clean = line.trim();
      if (!clean.startsWith('http') && !clean.includes(',http')) {
        continue;
      }
      const separator = clean.indexOf(',');
      const api = (separator >= 0 ? clean.substring(separator + 1) : clean).trim();
      if (this.isHttpUrl(api)) {
        result.repositories.push(api);
      }
    }
    return result;
  }

  private async refreshRepositories(): Promise<void> {
    if (this.loading) {
      return;
    }
    this.loading = true;
    this.status = '正在自动更新仓库与影视源';
    const collected: SourceSite[] = [];
    const pending: string[] = this.repositories.slice();
    const visited: string[] = [];
    let liveUrl = '';
    try {
      while (pending.length > 0 && visited.length < 30) {
        const url = pending.shift() as string;
        if (visited.includes(url)) {
          continue;
        }
        visited.push(url);
        try {
          const parsed = this.parseRepository(await this.fetchText(url), url);
          for (const site of parsed.sites) {
            if (!collected.some((item: SourceSite) => item.api === site.api)) {
              collected.push(site);
            }
          }
          for (const repository of parsed.repositories) {
            if (!visited.includes(repository) && !pending.includes(repository)) {
              pending.push(repository);
            }
          }
          if (liveUrl.length === 0 && parsed.lives.length > 0) {
            liveUrl = parsed.lives[0];
          }
        } catch (error) {
        }
      }
      if (collected.length > 0) {
        this.sites = collected;
      }
      if (this.sites.length > 0) {
        let loaded = false;
        for (const site of this.sites) {
          this.currentApi = site.api;
          if (await this.loadHome()) {
            loaded = true;
            break;
          }
        }
        this.status = loaded ? '已更新 ' + this.sites.length.toString() + ' 条影视线路' : '线路暂时不可用，已保留仓库，可稍后更新';
      } else {
        this.status = '未读取到线路，请检查网络或更换仓库';
      }
      if (liveUrl.length > 0) {
        await this.loadLive(liveUrl);
      }
    } finally {
      this.loading = false;
    }
  }

  private apiUrl(api: string, query: string): string {
    return api + (api.includes('?') ? '&' : '?') + query;
  }

  private async loadHome(category: string = '', search: string = ''): Promise<boolean> {
    if (this.currentApi.length === 0) {
      return false;
    }
    this.loading = true;
    try {
      let query = 'ac=detail&pg=1';
      if (category.length > 0) {
        query += '&t=' + encodeURIComponent(category);
      }
      if (search.length > 0) {
        query += '&wd=' + encodeURIComponent(search);
      }
      const root = JSON.parse(await this.fetchText(this.apiUrl(this.currentApi, query))) as Record<string, Object>;
      const classList = root['class'];
      if (!search && Array.isArray(classList)) {
        const nextCategories: CategoryItem[] = [{ id: '', name: '最新' }];
        for (const value of classList as Object[]) {
          const map = value as Record<string, Object>;
          nextCategories.push({
            id: this.stringOf(map, 'type_id'),
            name: this.stringOf(map, 'type_name')
          });
        }
        this.categories = nextCategories;
      }
      const list = root['list'];
      this.videos = Array.isArray(list) ? (list as Object[]).map((value: Object) => this.videoOf(value)) : [];
      if (this.videos.length === 0) {
        this.status = '当前线路没有匹配内容，可切换其他线路';
      }
      return true;
    } catch (error) {
      this.status = '线路读取失败：' + String(error);
      this.videos = [];
      return false;
    } finally {
      this.loading = false;
    }
  }

  private async loadLive(url: string): Promise<void> {
    try {
      const text = await this.fetchText(url);
      const channels: VideoItem[] = [];
      if (text.includes('#EXTM3U')) {
        const lines = text.split(/\r?\n/);
        for (let index = 0; index < lines.length - 1; index++) {
          if (lines[index].startsWith('#EXTINF')) {
            const parts = lines[index].split(',');
            const stream = lines[index + 1].trim();
            if (stream.startsWith('http')) {
              channels.push({ id: stream, name: parts[parts.length - 1], pic: '', remarks: '直播', playUrl: stream });
            }
          }
        }
      } else {
        const root = JSON.parse(text) as Record<string, Object>;
        const list = root['list'];
        if (Array.isArray(list)) {
          for (const value of list as Object[]) {
            channels.push(this.videoOf(value));
          }
        }
      }
      this.liveChannels = channels;
    } catch (error) {
    }
  }

  private parseEpisodes(raw: string): EpisodeItem[] {
    const result: EpisodeItem[] = [];
    const firstSource = raw.split('$$$')[0];
    for (const item of firstSource.split('#')) {
      const separator = item.lastIndexOf('$');
      if (separator > 0) {
        result.push({ name: item.substring(0, separator), url: item.substring(separator + 1) });
      } else if (item.startsWith('http')) {
        result.push({ name: '播放', url: item });
      }
    }
    return result;
  }

  private async selectVideo(item: VideoItem): Promise<void> {
    const selectionVersion = ++this.selectionVersion;
    this.selected = item;
    this.showDetail = true;
    this.playUrl = '';
    this.episodes = this.parseEpisodes(item.playUrl);
    if (this.episodes.length === 0 && this.tab !== 1 && this.currentApi.length > 0) {
      try {
        const root = JSON.parse(await this.fetchText(this.apiUrl(this.currentApi, 'ac=detail&ids=' + encodeURIComponent(item.id)))) as Record<string, Object>;
        const list = root['list'];
        if (selectionVersion !== this.selectionVersion) {
          return;
        }
        if (Array.isArray(list) && list.length > 0) {
          this.selected = this.videoOf(list[0]);
          this.episodes = this.parseEpisodes(this.selected.playUrl);
        }
      } catch (error) {
        if (selectionVersion === this.selectionVersion) {
          this.status = '详情读取失败，请稍后重试';
        }
      }
    }
    if (this.episodes.length > 0) {
      this.playUrl = this.episodes[0].url;
    }
  }

  private saveFavorites(): void {
    this.store?.putSync('favorites', JSON.stringify(this.favorites));
    this.store?.flush();
  }

  private toggleFavorite(): void {
    const index = this.favorites.findIndex((item: VideoItem) => item.id === this.selected.id);
    if (index >= 0) {
      this.favorites.splice(index, 1);
    } else {
      this.favorites.push(this.selected);
    }
    this.favorites = this.favorites.slice();
    this.saveFavorites();
  }

  private addRepository(): void {
    const url = this.inputUrl.trim();
    if (!this.isHttpUrl(url)) {
      this.status = '请输入有效的 http/https 仓库地址';
      return;
    }
    if (!this.repositories.includes(url)) {
      this.repositories.push(url);
      this.repositories = this.repositories.slice();
      this.store?.putSync('repositories', JSON.stringify(this.repositories));
      this.store?.flush();
    }
    this.inputUrl = '';
    this.refreshRepositories();
  }

  @Builder
  private videoRows(items: VideoItem[]) {
    ForEach(items, (item: VideoItem) => {
      Row({ space: 12 }) {
        if (item.pic.length > 0) {
          Image(item.pic)
            .width(96)
            .height(136)
            .objectFit(ImageFit.Cover)
            .borderRadius(10);
        } else {
          Column() {
            Text('观星').fontColor('#8D95A8');
          }
          .width(96)
          .height(136)
          .justifyContent(FlexAlign.Center)
          .backgroundColor('#202633')
          .borderRadius(10);
        }
        Column({ space: 8 }) {
          Text(item.name).fontSize(18).fontWeight(FontWeight.Medium).fontColor(Color.White).maxLines(2);
          Text(item.remarks.length > 0 ? item.remarks : '点击查看详情与选集').fontSize(13).fontColor('#8D95A8');
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1);
        Text('›').fontSize(30).fontColor('#8D95A8');
      }
      .width('100%')
      .padding(12)
      .backgroundColor('#171C26')
      .borderRadius(14)
      .onClick(() => this.selectVideo(item));
    }, (item: VideoItem) => item.id + item.name);
  }

  @Builder
  private navigationButton(label: string, index: number) {
    Button(label)
      .type(ButtonType.Normal)
      .layoutWeight(1)
      .height(48)
      .fontSize(14)
      .fontColor(this.tab === index ? '#FFFFFF' : '#8D95A8')
      .backgroundColor(this.tab === index ? '#635BFF' : Color.Transparent)
      .borderRadius(12)
      .onClick(() => this.tab = index);
  }

  build() {
    Stack() {
      Column() {
        Row() {
          Text('观星').fontSize(30).fontWeight(FontWeight.Bold).fontColor(Color.White);
          Blank();
          Button(this.loading ? '更新中' : '更新')
            .type(ButtonType.Normal)
            .backgroundColor('#202633')
            .fontColor('#B9C1D4')
            .onClick(() => this.refreshRepositories());
        }
        .width('100%')
        .padding({ left: 18, right: 18, top: 14, bottom: 10 });

        Scroll() {
          Column({ space: 12 }) {
            if (this.tab === 0) {
              Row({ space: 8 }) {
                TextInput({ placeholder: '搜索影片', text: this.keyword })
                  .layoutWeight(1)
                  .height(44)
                  .fontColor(Color.White)
                  .placeholderColor('#8D95A8')
                  .backgroundColor('#202633')
                  .onChange((value: string) => this.keyword = value)
                  .onSubmit(() => this.loadHome('', this.keyword));
                Button('搜索').type(ButtonType.Normal).backgroundColor('#635BFF').onClick(() => this.loadHome('', this.keyword));
              }
              Scroll() {
                Row({ space: 8 }) {
                  ForEach(this.categories, (category: CategoryItem) => {
                    Button(category.name)
                      .type(ButtonType.Normal)
                      .height(34)
                      .fontSize(13)
                      .backgroundColor('#202633')
                      .fontColor('#D9DEEB')
                      .onClick(() => this.loadHome(category.id));
                  }, (category: CategoryItem) => category.id + category.name);
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%');
              if (this.videos.length === 0) {
                Text(this.status).fontColor('#8D95A8').padding(30);
              } else {
                this.videoRows(this.videos);
              }
            } else if (this.tab === 1) {
              Text('直播频道').fontSize(22).fontWeight(FontWeight.Bold).fontColor(Color.White);
              if (this.liveChannels.length === 0) {
                Text('仓库包含直播源时会自动加载；也可在影视详情播放直播地址。').fontColor('#8D95A8').padding(20);
              } else {
                this.videoRows(this.liveChannels);
              }
            } else if (this.tab === 2) {
              Text('我的收藏').fontSize(22).fontWeight(FontWeight.Bold).fontColor(Color.White);
              if (this.favorites.length === 0) {
                Text('在影片详情中点击收藏，内容会保存在本机。').fontColor('#8D95A8').padding(30);
              } else {
                this.videoRows(this.favorites);
              }
            } else {
              Text('资源设置').fontSize(22).fontWeight(FontWeight.Bold).fontColor(Color.White);
              Text('支持单仓、多仓、聚合源，以及 JSON、TXT、HTML 地址。启动和点击更新时自动刷新资源信息。')
                .fontSize(14)
                .fontColor('#8D95A8');
              TextInput({ placeholder: '输入仓库或影视源网址', text: this.inputUrl })
                .height(46)
                .fontColor(Color.White)
                .placeholderColor('#8D95A8')
                .backgroundColor('#202633')
                .onChange((value: string) => this.inputUrl = value);
              Button('添加并自动更新').type(ButtonType.Normal).backgroundColor('#635BFF').onClick(() => this.addRepository());
              ForEach(this.repositories, (repository: string) => {
                Row({ space: 8 }) {
                  Text(repository).fontSize(12).fontColor('#C7CEDD').layoutWeight(1).maxLines(2);
                  Button('删除').type(ButtonType.Normal).fontSize(12).backgroundColor('#48252B').onClick(() => {
                    this.repositories = this.repositories.filter((item: string) => item !== repository);
                    this.store?.putSync('repositories', JSON.stringify(this.repositories));
                    this.store?.flush();
                  });
                }
                .width('100%')
                .padding(10)
                .backgroundColor('#171C26')
                .borderRadius(10);
              }, (repository: string) => repository);
              Text('影视线路 ' + this.sites.length.toString()).fontSize(18).fontColor(Color.White).margin({ top: 12 });
              ForEach(this.sites, (site: SourceSite) => {
                Button(site.name + ' · ' + this.hostOf(site.api))
                  .type(ButtonType.Normal)
                  .width('100%')
                  .fontSize(13)
                  .backgroundColor(this.currentApi === site.api ? '#635BFF' : '#202633')
                  .onClick(() => {
                    this.currentApi = site.api;
                    this.tab = 0;
                    this.loadHome();
                  });
              }, (site: SourceSite) => site.api);
            }
            Text(this.status).fontSize(12).fontColor('#697386').padding(8);
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 18 });
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off);

        Row({ space: 6 }) {
          this.navigationButton('影视', 0);
          this.navigationButton('直播', 1);
          this.navigationButton('收藏', 2);
          this.navigationButton('设置', 3);
        }
        .width('100%')
        .padding(10)
        .backgroundColor('#11151D');
      }
      .width('100%')
      .height('100%')
      .backgroundColor('#0B0D12');

      if (this.showDetail) {
        Column({ space: 12 }) {
          Row() {
            Button('‹ 返回').type(ButtonType.Normal).backgroundColor(Color.Transparent).fontColor(Color.White)
              .onClick(() => {
                this.selectionVersion++;
                this.showDetail = false;
                this.playUrl = '';
              });
            Blank();
            Button('收藏 / 取消').type(ButtonType.Normal).backgroundColor('#202633').onClick(() => this.toggleFavorite());
          }.width('100%');
          if (this.playUrl.length > 0) {
            Video({ src: this.playUrl })
              .width('100%')
              .height(230)
              .autoPlay(true)
              .controls(true);
          } else {
            Column() {
              LoadingProgress().width(42).color('#635BFF');
              Text('正在读取播放地址').fontColor('#8D95A8').margin(12);
            }.height(230).justifyContent(FlexAlign.Center);
          }
          Text(this.selected.name).fontSize(25).fontWeight(FontWeight.Bold).fontColor(Color.White);
          Text(this.selected.remarks).fontColor('#8D95A8');
          Text('选集').fontSize(18).fontWeight(FontWeight.Medium).fontColor(Color.White).margin({ top: 8 });
          Scroll() {
            Column({ space: 8 }) {
              ForEach(this.episodes, (episode: EpisodeItem) => {
                Button(episode.name)
                  .type(ButtonType.Normal)
                  .width('100%')
                  .backgroundColor(this.playUrl === episode.url ? '#635BFF' : '#202633')
                  .onClick(() => this.playUrl = episode.url);
              }, (episode: EpisodeItem) => episode.url);
            }.width('100%');
          }.layoutWeight(1);
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .height('100%')
        .padding(16)
        .backgroundColor('#0B0D12')
        .zIndex(2);
      }
    }
    .width('100%')
    .height('100%');
  }
}

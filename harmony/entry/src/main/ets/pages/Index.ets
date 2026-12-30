import { http } from '@kit.NetworkKit';
import { preferences } from '@kit.ArkData';
import { fileIo as fs } from '@kit.CoreFileKit';
import { request } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { SourceParser, SourceSite, VideoItem, EpisodeItem, ParsedRepository } from '../utils/SourceParser';
import { BuiltinCatalog, BuiltinLiveSource } from '../utils/BuiltinCatalog';

interface CategoryItem {
  id: string;
  name: string;
}

interface MediaCacheItem {
  key: string;
  url: string;
  file: string;
  name: string;
  kind: string;
  size: number;
  createdAt: number;
}

interface HistoryRecord {
  video: VideoItem;
  episodeIndex: number;
  position: number;
  duration: number;
  updatedAt: number;
}

@Entry
@Component
struct Index {
  @State private tab: number = 0;
  @State private loading: boolean = false;
  @State private pageNumber: number = 1;
  @State private hasMore: boolean = false;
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
  @State private liveRepositories: string[] = [];
  @State private activeLiveUrl: string = '';
  @State private liveKeyword: string = '';
  @State private liveLoading: boolean = false;
  @State private favorites: VideoItem[] = [];
  @State private history: HistoryRecord[] = [];
  @State private searchMode: boolean = false;
  @State private searchSummary: string = '';
  @State private playbackTime: number = 0;
  @State private playbackDuration: number = 0;
  @State private currentEpisode: number = 0;
  @State private cachedMedia: MediaCacheItem[] = [];
  @State private cacheDownloading: boolean = false;
  @State private cacheProgress: number = 0;
  @State private cacheMessage: string = '';
  @State private forceRemote: boolean = false;
  private appContext?: common.Context;
  private cacheVersion: number = 0;
  private controller: VideoController = new VideoController();
  private pendingSeekPosition: number = 0;
  private lastHistorySaveAt: number = 0;
  private historyVersion: number = 0;
  private searchVersion: number = 0;
  private searchCompleted: number = 0;
  private searchTotal: number = 0;
  private searchSourcesFound: number = 0;
  @State private showDetail: boolean = false;
  @State private selected: VideoItem = { id: '', name: '', pic: '', remarks: '', playUrl: '', sourceApi: '' };
  @State private episodes: EpisodeItem[] = [];
  @State private playUrl: string = '';
  @State private detailError: string = '';
  @State private playError: string = '';
  private store?: preferences.Preferences;
  private selectionVersion: number = 0;
  private homeVersion: number = 0;
  private liveVersion: number = 0;
  private refreshInProgress: boolean = false;
  private refreshQueued: boolean = false;
  private lastAutoRefreshAt: number = 0;
  private activeCategory: string = '';

  private readPreference(key: string, fallback: string): string {
    try {
      const countValue = this.store?.getSync(key + '#count', '');
      if (typeof countValue === 'string' && countValue.length > 0) {
        const count = Number(countValue);
        if (count > 0 && Math.floor(count) === count && count <= 4096) {
          let value = '';
          const missing = '__GUANXING_MISSING_CHUNK__';
          for (let index = 0; index < count; index++) {
            const chunk = this.store?.getSync(key + '#' + index.toString(), missing);
            if (typeof chunk !== 'string' || chunk === missing) {
              return fallback;
            }
            value += chunk;
          }
          return value;
        }
      }
      return (this.store?.getSync(key, fallback) ?? fallback) as string;
    } catch (error) {
      return fallback;
    }
  }

  private savePreference(key: string, value: string): void {
    try {
      const chunkSize = 2048;
      const count = Math.max(1, Math.ceil(value.length / chunkSize));
      for (let index = 0; index < count; index++) {
        this.store?.putSync(key + '#' + index.toString(), value.substring(index * chunkSize, (index + 1) * chunkSize));
      }
      this.store?.putSync(key + '#count', count.toString());
      this.store?.flush();
    } catch (error) {
      this.status = '本机配置保存失败，请检查存储空间';
    }
  }

  aboutToAppear(): void {
    try {
      const context = this.getUIContext().getHostContext();
      if (context) {
        this.store = preferences.getPreferencesSync(context, { name: 'guanxing' });
        this.appContext = context;
      }
    } catch (error) {
      this.status = '本机配置不可用，已使用默认设置';
    }
    const savedRepositories = this.readPreference('repositories', '');
    const savedFavorites = this.readPreference('favorites', '[]');
    const savedSites = this.readPreference('sites', '[]');
    const savedLives = this.readPreference('liveRepositories', '[]');
    const savedVideos = this.readPreference('cachedVideos', '[]');
    const savedCategories = this.readPreference('cachedCategories', '[]');
    const savedHistory = this.readPreference('history', '[]');
    const cachedLive = this.readPreference('cachedLiveChannels', '[]');
    const savedMediaCache = this.readPreference('mediaCacheIndex', '[]');
    this.sites = BuiltinCatalog.vod();
    this.liveRepositories = BuiltinCatalog.live().map((item: BuiltinLiveSource) => item.url);
    if (savedRepositories.length > 0) {
      try {
        const parsed = JSON.parse(savedRepositories) as Object;
        if (Array.isArray(parsed)) {
          const valid: string[] = [];
          for (const value of parsed as Object[]) {
            if (typeof value === 'string' && SourceParser.isHttpUrl(value)) {
              valid.push(value);
            }
          }
          this.repositories = valid;
        }
      } catch (error) {
        this.status = '仓库配置已恢复默认值';
      }
    }
    try {
      const parsed = JSON.parse(savedFavorites) as Object;
      if (Array.isArray(parsed)) {
        for (const value of parsed as Object[]) {
          const map = value as Record<string, Object>;
          const favorite = SourceParser.videoOf(value, SourceParser.stringOf(map, 'sourceApi'));
          if (favorite.id.length > 0) {
            this.favorites.push(favorite);
          }
        }
      }
    } catch (error) {
      this.favorites = [];
    }
    try {
      const parsed = JSON.parse(savedSites) as Object;
      if (Array.isArray(parsed)) {
        for (const value of parsed as Object[]) {
          const map = value as Record<string, Object>;
          const api = SourceParser.stringOf(map, 'api');
          if (SourceParser.isHttpUrl(api) && !this.sites.some((site: SourceSite) => site.api === api)) {
            this.sites.push({ name: SourceParser.stringOf(map, 'name') || SourceParser.hostOf(api), api: api });
          }
        }
      }
    } catch (error) {
    }
    const savedApi = this.readPreference('currentApi', '');
    if (this.sites.some((site: SourceSite) => site.api === savedApi)) {
      this.currentApi = savedApi;
    } else if (this.sites.length > 0) {
      this.currentApi = this.sites[0].api;
    }
    for (const favorite of this.favorites) {
      if (favorite.sourceApi.length === 0 && this.currentApi.length > 0) {
        favorite.sourceApi = this.currentApi;
      }
    }
    try {
      const parsed = JSON.parse(savedVideos) as Object;
      if (Array.isArray(parsed)) {
        const valid: VideoItem[] = [];
        for (const value of parsed as Object[]) {
          const map = value as Record<string, Object>;
          const sourceApi = SourceParser.stringOf(map, 'sourceApi') || this.currentApi;
          const video = SourceParser.videoOf(value, sourceApi);
          if (video.id.length > 0) {
            valid.push(video);
          }
        }
        this.videos = valid;
      }
    } catch (error) {
      this.videos = [];
    }
    try {
      const parsed = JSON.parse(savedCategories) as Object;
      if (Array.isArray(parsed)) {
        const cached: CategoryItem[] = [{ id: '', name: '最新' }];
        for (const value of parsed as Object[]) {
          const map = value as Record<string, Object>;
          const id = this.stringOf(map, 'id');
          const name = this.stringOf(map, 'name');
          if (id.length > 0 && name.length > 0 && !cached.some((item: CategoryItem) => item.id === id)) {
            cached.push({ id: id, name: name });
          }
        }
        this.categories = cached;
      }
    } catch (error) {
      this.categories = [];
    }
    try {
      const parsed = JSON.parse(savedHistory) as Object;
      if (Array.isArray(parsed)) {
        const records: HistoryRecord[] = [];
        for (const value of parsed as Object[]) {
          const map = value as Record<string, Object>;
          const videoValue = map['video'];
          if (videoValue === undefined || videoValue === null) {
            continue;
          }
          const videoMap = videoValue as Record<string, Object>;
          const sourceApi = SourceParser.stringOf(videoMap, 'sourceApi') || this.currentApi;
          const video = SourceParser.videoOf(videoValue, sourceApi);
          const record: HistoryRecord = {
            video: video,
            episodeIndex: Math.max(0, Number(SourceParser.stringOf(map, 'episodeIndex')) || 0),
            position: Math.max(0, Number(SourceParser.stringOf(map, 'position')) || 0),
            duration: Math.max(0, Number(SourceParser.stringOf(map, 'duration')) || 0),
            updatedAt: Number(SourceParser.stringOf(map, 'updatedAt')) || 0
          };
          if (video.id.length > 0 && !records.some((item: HistoryRecord) => SourceParser.videoIdentity(item.video) === SourceParser.videoIdentity(video))) {
            records.push(record);
          }
        }
        records.sort((first: HistoryRecord, second: HistoryRecord) => second.updatedAt - first.updatedAt);
        this.history = records.slice(0, 30);
      }
    } catch (error) {
      this.history = [];
    }
    if (savedLives.length > 0) {
      try {
        const parsed = JSON.parse(savedLives) as Object;
        if (Array.isArray(parsed)) {
          for (const value of parsed as Object[]) {
            if (typeof value === 'string' && SourceParser.isHttpUrl(value) && !this.liveRepositories.includes(value)) {
              this.liveRepositories.push(value);
            }
          }
        }
      } catch (error) {
      }
    }
    try {
      const parsed = JSON.parse(cachedLive) as Object;
      if (Array.isArray(parsed)) {
        const cachedChannels: VideoItem[] = [];
        for (const value of parsed as Object[]) {
          const video = SourceParser.videoOf(value, '');
          if (video.id.length > 0) {
            cachedChannels.push(video);
          }
        }
        this.liveChannels = cachedChannels;
      }
    } catch (error) {
      this.liveChannels = [];
    }
    try {
      const parsed = JSON.parse(savedMediaCache) as Object;
      if (Array.isArray(parsed)) {
        const records: MediaCacheItem[] = [];
        for (const value of parsed as Object[]) {
          const map = value as Record<string, Object>;
          const file = SourceParser.stringOf(map, 'file');
          const url = SourceParser.stringOf(map, 'url');
          if (file.length === 0 || url.length === 0) {
            continue;
          }
          try {
            if (!fs.accessSync(file)) {
              continue;
            }
          } catch (error) {
            continue;
          }
          records.push({
            key: SourceParser.stringOf(map, 'key'),
            url: url,
            file: file,
            name: SourceParser.stringOf(map, 'name'),
            kind: SourceParser.stringOf(map, 'kind') || 'video',
            size: Number(SourceParser.stringOf(map, 'size')) || 0,
            createdAt: Number(SourceParser.stringOf(map, 'createdAt')) || 0
          });
        }
        this.cachedMedia = records;
      }
    } catch (error) {
      this.cachedMedia = [];
    }
    this.autoRefresh();
    this.restoreLiveChannels();
  }

  private autoRefresh(): void {
    const now = Date.now();
    if (now - this.lastAutoRefreshAt < 30 * 60 * 1000) {
      return;
    }
    this.lastAutoRefreshAt = now;
    this.refreshRepositories();
  }

  onPageShow(): void {
    this.autoRefresh();
  }

  onBackPress(): boolean {
    if (this.showDetail) {
      this.closeDetail();
      return true;
    }
    return false;
  }

  private closeDetail(): void {
    this.recordHistory();
    this.selectionVersion++;
    this.cacheVersion++;
    this.cacheDownloading = false;
    this.cacheProgress = 0;
    this.cacheMessage = '';
    this.forceRemote = false;
    this.pendingSeekPosition = 0;
    this.showDetail = false;
    this.playUrl = '';
    this.episodes = [];
    this.playbackTime = 0;
    this.playbackDuration = 0;
    this.currentEpisode = 0;
    this.detailError = '';
    this.playError = '';
  }

  private async restoreLiveChannels(): Promise<void> {
    const saved = this.readPreference('currentLiveUrl', '');
    if (SourceParser.isHttpUrl(saved)) {
      this.activeLiveUrl = saved;
    }
    const candidates: string[] = [];
    if (this.activeLiveUrl.length > 0) {
      candidates.push(this.activeLiveUrl);
    }
    for (const url of this.liveRepositories) {
      if (!candidates.includes(url)) {
        candidates.push(url);
      }
    }
    for (const url of candidates.slice(0, 12)) {
      if (await this.loadLive(url)) {
        return;
      }
    }
  }

  private async fetchText(url: string): Promise<string> {
    let client: http.HttpRequest | undefined;
    try {
      client = http.createHttp();
      const response = await client.request(url, {
        method: http.RequestMethod.GET,
        connectTimeout: 12000,
        readTimeout: 18000,
        expectDataType: http.HttpDataType.STRING,
        header: { 'User-Agent': 'GuanXing/1.0 HarmonyOS' }
      });
      if (response.responseCode < 200 || response.responseCode >= 400) {
        throw new Error('HTTP ' + response.responseCode.toString());
      }
      return response.result.toString();
    } catch (error) {
      throw new Error('网络请求失败：' + String(error));
    } finally {
      client?.destroy();
    }
  }

  private stringOf(map: Record<string, Object>, key: string): string {
    return SourceParser.stringOf(map, key);
  }

  private hostOf(url: string): string {
    return SourceParser.hostOf(url);
  }

  private videoOf(value: Object, sourceApi: string = ''): VideoItem {
    return SourceParser.videoOf(value, sourceApi);
  }

  private isHttpUrl(url: string): boolean {
    return SourceParser.isHttpUrl(url);
  }

  private parseRepository(text: string, origin: string): ParsedRepository {
    return SourceParser.parseRepository(text, origin);
  }

  private async refreshRepositories(): Promise<void> {
    if (this.refreshInProgress) {
      this.refreshQueued = true;
      return;
    }
    this.refreshInProgress = true;
    this.lastAutoRefreshAt = Date.now();
    this.homeVersion++;
    this.searchVersion++;
    this.searchMode = false;
    this.searchSummary = '';
    this.loading = true;
    this.status = '正在自动更新仓库与影视源';
    const collected: SourceSite[] = [];
    const collectedLives: string[] = [];
    const pending: string[] = this.repositories.slice();
    const visited: string[] = [];
    const previousApi = this.currentApi;
    const previousVideos = this.videos.slice();
    const previousCategories = this.categories.slice();
    const previousPage = this.pageNumber;
    const previousHasMore = this.hasMore;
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
          for (const live of parsed.lives) {
            if (!collectedLives.includes(live)) {
              collectedLives.push(live);
            }
          }
        } catch (error) {
        }
      }
      const mergedSites: SourceSite[] = [];
      for (const site of this.sites) {
        if (!mergedSites.some((item: SourceSite) => item.api === site.api)) {
          mergedSites.push(site);
        }
      }
      for (const site of BuiltinCatalog.vod()) {
        if (!mergedSites.some((item: SourceSite) => item.api === site.api)) {
          mergedSites.push(site);
        }
      }
      for (const site of collected) {
        if (!mergedSites.some((item: SourceSite) => item.api === site.api)) {
          mergedSites.push(site);
        }
      }
      this.sites = mergedSites;
      this.savePreference('sites', JSON.stringify(mergedSites));
      if (this.sites.length > 0) {
        let loaded = false;
        const candidates: SourceSite[] = [];
        const previousSite = this.sites.find((site: SourceSite) => site.api === previousApi);
        if (previousSite) {
          candidates.push(previousSite);
        }
        for (const site of this.sites) {
          if (!candidates.some((item: SourceSite) => item.api === site.api)) {
            candidates.push(site);
          }
        }
        for (const site of candidates.slice(0, 6)) {
          this.currentApi = site.api;
          if (await this.loadHome('', '', true)) {
            loaded = true;
            break;
          }
        }
        if (!loaded) {
          this.currentApi = this.sites.some((site: SourceSite) => site.api === previousApi) ? previousApi : '';
          this.videos = previousVideos;
          this.categories = previousCategories;
          this.pageNumber = previousPage;
          this.hasMore = previousHasMore;
        } else {
          this.savePreference('currentApi', this.currentApi);
        }
        this.status = loaded ? '已更新 ' + this.sites.length.toString() + ' 条影视线路' :
          (this.videos.length > 0 ? '线路暂时不可用，已显示上次内容' : '线路暂时不可用，已保留仓库，可稍后更新');
      } else {
        this.videos = previousVideos;
        this.categories = previousCategories;
        this.pageNumber = previousPage;
        this.hasMore = previousHasMore;
        this.status = this.videos.length > 0 ? '线路暂时不可用，已显示上次内容' : '未读取到线路，请检查网络或更换仓库';
      }
      const mergedLives: string[] = [];
      for (const item of BuiltinCatalog.live()) {
        if (!mergedLives.includes(item.url)) {
          mergedLives.push(item.url);
        }
      }
      for (const liveUrl of this.liveRepositories.concat(collectedLives)) {
        if (!mergedLives.includes(liveUrl)) {
          mergedLives.push(liveUrl);
        }
      }
      this.liveRepositories = mergedLives;
      this.savePreference('liveRepositories', JSON.stringify(mergedLives));
      if (mergedLives.length > 0) {
        const candidates: string[] = [];
        if (this.activeLiveUrl.length > 0 && mergedLives.includes(this.activeLiveUrl)) {
          candidates.push(this.activeLiveUrl);
        }
        for (const liveUrl of mergedLives) {
          if (!candidates.includes(liveUrl)) {
            candidates.push(liveUrl);
          }
        }
        for (const liveUrl of candidates.slice(0, 8)) {
          if (await this.loadLive(liveUrl)) {
            break;
          }
        }
      }
    } finally {
      this.refreshInProgress = false;
      this.loading = false;
    }
    if (this.refreshQueued) {
      this.refreshQueued = false;
      await this.refreshRepositories();
    }
  }

  private apiUrl(api: string, query: string): string {
    return api + (api.includes('?') ? '&' : '?') + query;
  }

  private async loadHome(category: string = '', search: string = '', fromRefresh: boolean = false,
    page: number = 1, append: boolean = false): Promise<boolean> {
    if (this.currentApi.length === 0 || (this.refreshInProgress && !fromRefresh)) {
      return false;
    }
    if (append && (this.loading || this.refreshInProgress)) {
      return false;
    }
    const api = this.currentApi;
    const requestVersion = ++this.homeVersion;
    this.searchVersion++;
    this.searchMode = false;
    this.searchSummary = '';
    const targetPage = page < 1 ? 1 : Math.floor(page);
    this.loading = true;
    if (!append) {
      this.hasMore = false;
    }
    try {
      let query = 'ac=detail&pg=' + targetPage.toString();
      if (category.length > 0) {
        query += '&t=' + encodeURIComponent(category);
      }
      if (search.length > 0) {
        query += '&wd=' + encodeURIComponent(search);
      }
      const root = JSON.parse(await this.fetchText(this.apiUrl(api, query))) as Record<string, Object>;
      if (requestVersion !== this.homeVersion || api !== this.currentApi) {
        return false;
      }
      const list = root['list'];
      const nextVideos: VideoItem[] = Array.isArray(list) ?
        (list as Object[]).map((value: Object) => this.videoOf(value, api)).filter((video: VideoItem) => video.id.length > 0) : [];
      if (fromRefresh && nextVideos.length === 0) {
        return false;
      }
      const classList = root['class'];
      if (!search && !append) {
        const nextCategories: CategoryItem[] = [{ id: '', name: '最新' }];
        if (Array.isArray(classList)) {
          for (const value of classList as Object[]) {
            const map = value as Record<string, Object>;
            const id = this.stringOf(map, 'type_id');
            const name = this.stringOf(map, 'type_name');
            if (id.length > 0 && name.length > 0 && !nextCategories.some((item: CategoryItem) => item.id === id)) {
              nextCategories.push({ id: id, name: name });
            }
          }
        }
        this.categories = nextCategories;
      }
      let added = 0;
      if (append) {
        const merged = this.videos.slice();
        const known: string[] = merged.map((item: VideoItem) => SourceParser.videoIdentity(item));
        for (const video of nextVideos) {
          const key = SourceParser.videoIdentity(video);
          if (!known.includes(key)) {
            known.push(key);
            merged.push(video);
            added++;
          }
        }
        this.videos = merged;
      } else {
        this.videos = nextVideos;
        this.activeCategory = category;
      }
      this.pageNumber = targetPage;
      const countText = this.stringOf(root, 'pagecount');
      const pageCount = countText.length > 0 ? Number(countText) : 0;
      this.hasMore = nextVideos.length > 0 && (!(pageCount > 0) || targetPage < pageCount);
      if (append && added === 0) {
        this.hasMore = false;
      }
      if (!search && !append && this.videos.length > 0) {
        this.savePreference('cachedVideos', JSON.stringify(this.videos.slice(0, 100)));
        this.savePreference('cachedCategories', JSON.stringify(this.categories));
      }
      if (this.videos.length === 0) {
        this.status = append ? '已加载全部可播放内容' : '当前线路没有匹配内容，可切换其他线路';
      } else if (append) {
        this.status = added > 0 ? '已加载第 ' + targetPage.toString() + ' 页' : '已加载全部可播放内容';
      } else {
        this.status = '已加载 ' + this.videos.length.toString() + ' 条内容';
      }
      return Array.isArray(list) && (!fromRefresh || this.videos.length > 0);
    } catch (error) {
      if (requestVersion === this.homeVersion && api === this.currentApi) {
        this.status = '线路读取失败：' + String(error);
        if (!fromRefresh && !append) {
          this.videos = [];
          this.hasMore = false;
          this.pageNumber = 1;
        }
      }
      return false;
    } finally {
      if (requestVersion === this.homeVersion && !this.refreshInProgress) {
        this.loading = false;
      }
    }
  }

  private loadMore(): void {
    if (this.loading || this.refreshInProgress || !this.hasMore) {
      return;
    }
    this.loadHome(this.activeCategory, this.keyword, false, this.pageNumber + 1, true);
  }

  private searchAll(): void {
    const term = this.keyword.trim();
    if (term.length === 0) {
      this.status = '请输入搜索关键词';
      return;
    }
    if (this.refreshInProgress) {
      this.status = '资源正在更新，请稍后再搜索';
      return;
    }
    const candidates: SourceSite[] = [];
    const currentSite = this.sites.find((site: SourceSite) => site.api === this.currentApi);
    if (currentSite) {
      candidates.push(currentSite);
    }
    for (const site of this.sites) {
      if (!candidates.some((item: SourceSite) => item.api === site.api)) {
        candidates.push(site);
      }
    }
    const selected = candidates.slice(0, 12);
    if (selected.length === 0) {
      this.status = '没有可搜索的影视线路';
      return;
    }
    this.homeVersion++;
    const version = ++this.searchVersion;
    this.searchMode = true;
    this.searchCompleted = 0;
    this.searchTotal = selected.length;
    this.searchSourcesFound = 0;
    this.videos = [];
    this.hasMore = false;
    this.loading = true;
    this.searchSummary = '正在并行搜索 ' + selected.length.toString() + ' 条线路';
    this.status = this.searchSummary;
    for (const site of selected) {
      this.searchSource(site, term, version);
    }
  }

  private async searchSource(site: SourceSite, term: string, version: number): Promise<void> {
    try {
      const query = 'ac=detail&wd=' + encodeURIComponent(term) + '&pg=1';
      const root = JSON.parse(await this.fetchText(this.apiUrl(site.api, query))) as Record<string, Object>;
      if (version !== this.searchVersion) {
        return;
      }
      const list = root['list'];
      if (Array.isArray(list)) {
        const mapped: VideoItem[] = (list as Object[]).map((value: Object) => {
          const video = this.videoOf(value, site.api);
          video.remarks = site.name + (video.remarks.length > 0 ? ' · ' + video.remarks : '');
          return video;
        }).filter((video: VideoItem) => video.id.length > 0);
        if (mapped.length > 0) {
          const merged = this.videos.slice();
          const known = merged.map((item: VideoItem) => SourceParser.videoIdentity(item));
          let added = 0;
          for (const video of mapped) {
            const key = SourceParser.videoIdentity(video);
            if (!known.includes(key)) {
              known.push(key);
              merged.push(video);
              added++;
            }
          }
          if (added > 0) {
            this.searchSourcesFound++;
            this.videos = merged;
          }
        }
      }
    } catch (error) {
    } finally {
      if (version === this.searchVersion) {
        this.searchCompleted++;
        this.searchSummary = '已搜索 ' + this.searchCompleted.toString() + '/' + this.searchTotal.toString() +
          ' 条线路，找到 ' + this.videos.length.toString() + ' 条内容';
        this.status = this.searchSummary;
        if (this.searchCompleted >= this.searchTotal) {
          this.loading = false;
          this.status = this.videos.length > 0 ?
            '聚合搜索完成：' + this.searchSourcesFound.toString() + ' 条线路返回 ' + this.videos.length.toString() + ' 条内容' :
            '没有找到匹配内容，请更换关键词或其他线路';
          this.searchSummary = this.status;
        }
      }
    }
  }

  private async loadLive(url: string): Promise<boolean> {
    const requestVersion = ++this.liveVersion;
    this.liveLoading = true;
    try {
      const text = await this.fetchText(url);
      const channels = SourceParser.parseLive(text);
      if (channels.length > 0 && requestVersion === this.liveVersion) {
        this.liveChannels = channels;
        this.activeLiveUrl = url;
        this.savePreference('currentLiveUrl', url);
        this.savePreference('cachedLiveChannels', JSON.stringify(channels.slice(0, 300)));
        return true;
      }
    } catch (error) {
    } finally {
      if (requestVersion === this.liveVersion) {
        this.liveLoading = false;
      }
    }
    return false;
  }

  private liveSourceName(url: string): string {
    const builtin = BuiltinCatalog.live().find((item: BuiltinLiveSource) => item.url === url);
    return builtin ? builtin.name : this.hostOf(url);
  }

  private filteredLiveChannels(): VideoItem[] {
    const term = this.liveKeyword.trim().toLowerCase();
    if (term.length === 0) {
      return this.liveChannels;
    }
    return this.liveChannels.filter((item: VideoItem) =>
      item.name.toLowerCase().includes(term) || item.remarks.toLowerCase().includes(term));
  }

  private parseEpisodes(raw: string): EpisodeItem[] {
    return SourceParser.parseEpisodes(raw);
  }

  private recordHistory(): void {
    if (!this.showDetail || this.selected.id.length === 0 || this.episodes.length === 0) {
      return;
    }
    const snapshot: VideoItem = {
      id: this.selected.id,
      name: this.selected.name,
      pic: this.selected.pic,
      remarks: this.selected.remarks,
      playUrl: '',
      sourceApi: this.selected.sourceApi
    };
    const key = SourceParser.videoIdentity(snapshot);
    const record: HistoryRecord = {
      video: snapshot,
      episodeIndex: this.currentEpisode,
      position: this.playbackTime,
      duration: this.playbackDuration,
      updatedAt: Date.now()
    };
    const rest = this.history.filter((item: HistoryRecord) => SourceParser.videoIdentity(item.video) !== key);
    this.history = [record].concat(rest).slice(0, 30);
    this.lastHistorySaveAt = record.updatedAt;
    this.savePreference('history', JSON.stringify(this.history));
  }

  private resumeHistory(item: VideoItem): void {
    const key = SourceParser.videoIdentity(item);
    const saved = this.history.find((record: HistoryRecord) => SourceParser.videoIdentity(record.video) === key);
    if (saved) {
      this.selectVideo(saved.video, saved.position, saved.episodeIndex);
    } else {
      this.selectVideo(item);
    }
  }

  private formatTime(seconds: number): string {
    const safe = seconds > 0 && seconds < 864000 ? Math.floor(seconds) : 0;
    const hours = Math.floor(safe / 3600);
    const minutes = Math.floor((safe % 3600) / 60);
    const remain = safe % 60;
    const tail = minutes.toString().padStart(2, '0') + ':' + remain.toString().padStart(2, '0');
    return hours > 0 ? hours.toString() + ':' + tail : tail;
  }

  private switchEpisode(index: number, position: number = 0): void {
    if (index < 0 || index >= this.episodes.length) {
      return;
    }
    this.recordHistory();
    this.cacheVersion++;
    this.cacheDownloading = false;
    this.cacheProgress = 0;
    this.cacheMessage = '';
    this.forceRemote = false;
    this.currentEpisode = index;
    this.playUrl = this.episodes[index].url;
    this.playbackTime = position;
    this.playbackDuration = 0;
    this.pendingSeekPosition = position;
    this.playError = '';
    this.detailError = '';
  }

  private async selectVideo(item: VideoItem, resumePosition: number = 0, resumeEpisode: number = -1): Promise<void> {
    const selectionVersion = ++this.selectionVersion;
    this.cacheVersion++;
    this.cacheDownloading = false;
    this.cacheProgress = 0;
    this.cacheMessage = '';
    this.forceRemote = false;
    let targetPosition = resumePosition;
    let targetEpisode = resumeEpisode;
    if (targetPosition <= 0 && targetEpisode < 0) {
      const key = SourceParser.videoIdentity(item);
      const saved = this.history.find((record: HistoryRecord) => SourceParser.videoIdentity(record.video) === key);
      if (saved) {
        targetPosition = saved.duration > 0 && saved.position >= saved.duration - 3 ? 0 : saved.position;
        targetEpisode = saved.episodeIndex;
      }
    }
    this.selected = item;
    this.showDetail = true;
    this.playUrl = '';
    this.detailError = '';
    this.playError = '';
    this.playbackTime = targetPosition > 0 ? targetPosition : 0;
    this.playbackDuration = 0;
    this.currentEpisode = 0;
    this.pendingSeekPosition = 0;
    this.lastHistorySaveAt = 0;
    this.episodes = this.parseEpisodes(item.playUrl);
    const detailApi = item.sourceApi || this.currentApi;
    if (this.episodes.length === 0 && this.tab !== 1 && detailApi.length > 0) {
      try {
        const root = JSON.parse(await this.fetchText(this.apiUrl(detailApi, 'ac=detail&ids=' + encodeURIComponent(item.id)))) as Record<string, Object>;
        const list = root['list'];
        if (selectionVersion !== this.selectionVersion) {
          return;
        }
        if (Array.isArray(list) && list.length > 0) {
          this.selected = this.videoOf(list[0], detailApi);
          this.episodes = this.parseEpisodes(this.selected.playUrl);
        }
      } catch (error) {
        if (selectionVersion === this.selectionVersion) {
          this.status = '详情读取失败，请稍后重试';
          this.detailError = '详情读取失败，请稍后重试或切换其他线路';
        }
      }
    }
    if (this.episodes.length > 0) {
      this.currentEpisode = targetEpisode >= 0 && targetEpisode < this.episodes.length ? targetEpisode : 0;
      this.pendingSeekPosition = targetPosition > 0 ? targetPosition : 0;
      this.playUrl = this.episodes[this.currentEpisode].url;
    } else if (this.detailError.length === 0) {
      this.detailError = this.tab === 1 ? '直播地址暂不可用' : '未找到可播放剧集，请返回切换其他线路';
    }
  }

  private effectivePlayUrl(): string {
    if (!this.forceRemote && this.playUrl.length > 0) {
      const cached = this.cachedMedia.find((item: MediaCacheItem) => item.url === this.playUrl);
      if (cached) {
        return 'file://' + cached.file;
      }
    }
    return this.playUrl;
  }

  private isCurrentCached(): boolean {
    return this.playUrl.length > 0 && this.cachedMedia.some((item: MediaCacheItem) => item.url === this.playUrl);
  }

  private cacheButtonLabel(): string {
    if (this.cacheDownloading) {
      return '缓存中 ' + this.cacheProgress.toString() + '%';
    }
    if (this.isCurrentCached()) {
      return '已缓存 · 本地播放';
    }
    return '缓存本集到本机';
  }

  private cacheKey(url: string): string {
    let first = 5381;
    let second = 52711;
    for (let index = 0; index < url.length; index++) {
      const code = url.charCodeAt(index);
      first = (first * 33 + code) % 2147483647;
      second = (second * 131 + code + index) % 2147483647;
    }
    return first.toString(36) + '_' + second.toString(36) + '_' + url.length.toString(36);
  }

  private mediaRoot(): string {
    return (this.appContext?.filesDir ?? '') + '/media_cache';
  }

  private videoExtension(path: string): string {
    const extensions: string[] = ['.mp4', '.mkv', '.webm', '.mov', '.flv', '.m4v', '.avi', '.ts'];
    for (const extension of extensions) {
      if (path.endsWith(extension)) {
        return extension;
      }
    }
    return '.mp4';
  }

  private writeTextFile(path: string, text: string): void {
    let file: fs.File | undefined;
    try {
      file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, text);
    } catch (error) {
      throw new Error('写入缓存播放列表失败：' + String(error));
    } finally {
      if (file) {
        try {
          fs.closeSync(file);
        } catch (error) {
        }
      }
    }
  }

  private directorySize(directory: string): number {
    let total = 0;
    try {
      for (const name of fs.listFileSync(directory)) {
        try {
          total += fs.statSync(directory + '/' + name).size;
        } catch (error) {
        }
      }
    } catch (error) {
    }
    return total;
  }

  private downloadMedia(url: string, filePath: string, reportProgress: boolean): Promise<void> {
    return new Promise<void>((resolve, reject) => {
      const context = this.appContext;
      if (!context) {
        reject(new Error('应用存储上下文不可用'));
        return;
      }
      const temporary = filePath + '.download';
      try {
        if (fs.accessSync(temporary)) {
          fs.unlinkSync(temporary);
        }
      } catch (error) {
      }
      request.downloadFile(context, {
        url: url,
        filePath: temporary,
        enableMetered: true,
        enableRoaming: true,
        background: false,
        title: '观星视频缓存'
      }).then((task) => {
        task.on('progress', (received: number, total: number) => {
          if (reportProgress && total > 0) {
            this.cacheProgress = Math.max(0, Math.min(99, Math.floor(received * 100 / total)));
            this.cacheMessage = '正在下载视频 ' + this.cacheProgress.toString() + '%';
          }
        });
        task.on('complete', () => {
          try {
            if (fs.accessSync(filePath)) {
              fs.unlinkSync(filePath);
            }
            fs.renameSync(temporary, filePath);
            resolve();
          } catch (error) {
            reject(new Error(String(error)));
          }
        });
        task.on('fail', (code: number) => {
          reject(new Error('下载任务失败（' + code.toString() + '）'));
        });
      }).catch((error: Error) => {
        reject(new Error(String(error)));
      });
    });
  }

  private async cacheHls(url: string, directory: string, depth: number, version: number): Promise<string> {
    const source = await this.fetchText(url);
    const lines = source.replace(/\r/g, '').split('\n');
    let variant = '';
    for (let index = 0; index < lines.length; index++) {
      if (lines[index].trim().startsWith('#EXT-X-STREAM-INF')) {
        for (let next = index + 1; next < lines.length; next++) {
          const candidate = lines[next].trim();
          if (candidate.length > 0 && !candidate.startsWith('#')) {
            variant = candidate;
            break;
          }
        }
        if (variant.length > 0) {
          break;
        }
      }
    }
    if (variant.length > 0) {
      if (depth >= 2) {
        throw new Error('HLS 嵌套层级超出限制');
      }
      return this.cacheHls(SourceParser.resolveUrl(url, variant), directory, depth + 1, version);
    }
    let total = 0;
    for (const rawLine of lines) {
      const line = rawLine.trim();
      if (line.length > 0 && !line.startsWith('#')) {
        total++;
      }
    }
    if (total === 0) {
      throw new Error('播放列表中没有可缓存的视频片段');
    }
    const output: string[] = [];
    let segmentIndex = 0;
    let resourceIndex = 0;
    let completed = 0;
    for (const rawLine of lines) {
      const line = rawLine.trim();
      if (line.length === 0) {
        output.push('');
        continue;
      }
      if (line.startsWith('#')) {
        if (line.startsWith('#EXT-X-KEY') || line.startsWith('#EXT-X-MAP')) {
          const match = line.match(/URI="([^"]+)"/);
          if (match) {
            const extension = line.startsWith('#EXT-X-MAP') ? '.mp4' : '.key';
            const local = directory + '/resource_' + resourceIndex.toString() + extension;
            resourceIndex++;
            if (version === this.cacheVersion) {
              this.cacheMessage = '正在缓存密钥或初始化片段';
            }
            await this.downloadMedia(SourceParser.resolveUrl(url, match[1]), local, false);
            output.push(line.replace(match[0], 'URI="file://' + local + '"'));
            continue;
          }
        }
        output.push(line);
        continue;
      }
      const local = directory + '/segment_' + segmentIndex.toString() + '.ts';
      segmentIndex++;
      if (version === this.cacheVersion) {
        this.cacheMessage = '正在缓存片段 ' + completed.toString() + '/' + total.toString();
        this.cacheProgress = Math.floor(completed * 90 / total);
      }
      await this.downloadMedia(SourceParser.resolveUrl(url, line), local, false);
      completed++;
      output.push('file://' + local);
    }
    const playlist = directory + '/index.m3u8';
    this.writeTextFile(playlist, output.join('\n'));
    return playlist;
  }

  private async cacheCurrentEpisode(): Promise<void> {
    if (this.cacheDownloading) {
      return;
    }
    if (this.playUrl.length === 0 || this.selected.sourceApi.length === 0) {
      this.cacheMessage = '直播频道不支持离线缓存';
      return;
    }
    if (this.isCurrentCached()) {
      this.forceRemote = false;
      this.cacheMessage = '本集已缓存，可直接本地播放';
      return;
    }
    if (!this.appContext) {
      this.cacheMessage = '应用存储上下文不可用';
      return;
    }
    const sourceUrl = this.playUrl;
    const version = ++this.cacheVersion;
    const key = this.cacheKey(sourceUrl);
    const directory = this.mediaRoot() + '/' + key;
    this.cacheDownloading = true;
    this.cacheProgress = 0;
    this.cacheMessage = '正在准备缓存...';
    try {
      fs.mkdirSync(directory, true);
      const pathOnly = sourceUrl.split('?')[0].toLowerCase();
      let file = '';
      let kind = 'video';
      if (pathOnly.endsWith('.m3u8')) {
        kind = 'hls';
        file = await this.cacheHls(sourceUrl, directory, 0, version);
      } else {
        file = directory + '/video' + this.videoExtension(pathOnly);
        await this.downloadMedia(sourceUrl, file, true);
      }
      const item: MediaCacheItem = {
        key: key,
        url: sourceUrl,
        file: file,
        name: this.selected.name + ' · 第 ' + (this.currentEpisode + 1).toString() + '集',
        kind: kind,
        size: this.directorySize(directory),
        createdAt: Date.now()
      };
      this.cachedMedia = [item].concat(this.cachedMedia.filter((existing: MediaCacheItem) => existing.url !== sourceUrl));
      this.savePreference('mediaCacheIndex', JSON.stringify(this.cachedMedia));
      if (version === this.cacheVersion) {
        this.cacheDownloading = false;
        this.cacheProgress = 100;
        this.cacheMessage = kind === 'hls' ? 'HLS 播放列表、密钥及全部分片已缓存到本机' : '视频文件已缓存到本机';
        this.forceRemote = false;
      }
    } catch (error) {
      try {
        if (fs.accessSync(directory)) {
          fs.rmdirSync(directory);
        }
      } catch (cleanupError) {
      }
      if (version === this.cacheVersion) {
        this.cacheDownloading = false;
        this.cacheProgress = 0;
        this.cacheMessage = '缓存失败：' + String(error);
      }
    }
  }

  private saveFavorites(): void {
    this.savePreference('favorites', JSON.stringify(this.favorites));
  }

  private toggleFavorite(): void {
    const selectedKey = SourceParser.videoIdentity(this.selected);
    const index = this.favorites.findIndex((item: VideoItem) => SourceParser.videoIdentity(item) === selectedKey);
    if (index >= 0) {
      this.favorites.splice(index, 1);
    } else {
      this.favorites.push(this.selected);
    }
    this.favorites = this.favorites.slice();
    this.saveFavorites();
  }

  private isFavoriteSelected(): boolean {
    const selectedKey = SourceParser.videoIdentity(this.selected);
    return this.favorites.some((item: VideoItem) => SourceParser.videoIdentity(item) === selectedKey);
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
      this.savePreference('repositories', JSON.stringify(this.repositories));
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
    }, (item: VideoItem) => SourceParser.videoIdentity(item) + item.name);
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
                TextInput({ placeholder: '搜索影片（同时检索多个线路）', text: this.keyword })
                  .layoutWeight(1)
                  .height(44)
                  .fontColor(Color.White)
                  .placeholderColor('#8D95A8')
                  .backgroundColor('#202633')
                  .onChange((value: string) => this.keyword = value)
                  .onSubmit(() => this.searchAll());
                Button(this.loading ? '搜索中' : '聚合搜索').type(ButtonType.Normal).backgroundColor('#635BFF').onClick(() => this.searchAll());
              }
              Scroll() {
                Row({ space: 8 }) {
                  ForEach(this.categories, (category: CategoryItem) => {
                    Button(category.name)
                      .type(ButtonType.Normal)
                      .height(34)
                      .fontSize(13)
                      .fontColor(this.activeCategory === category.id ? '#FFFFFF' : '#D9DEEB')
                      .backgroundColor(this.activeCategory === category.id ? '#635BFF' : '#202633')
                      .onClick(() => {
                        this.keyword = '';
                        this.loadHome(category.id);
                      });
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
                if (this.hasMore) {
                  Button(this.loading ? '加载中...' : '加载更多')
                    .type(ButtonType.Normal)
                    .width('100%')
                    .height(42)
                    .fontSize(14)
                    .fontColor('#FFFFFF')
                    .backgroundColor('#202633')
                    .borderRadius(12)
                    .enabled(!this.loading)
                    .onClick(() => this.loadMore());
                }
              }
            } else if (this.tab === 1) {
              Text('直播频道').fontSize(22).fontWeight(FontWeight.Bold).fontColor(Color.White);
              TextInput({ placeholder: '搜索频道或分组', text: this.liveKeyword })
                .height(42)
                .fontColor(Color.White)
                .placeholderColor('#8D95A8')
                .backgroundColor('#202633')
                .onChange((value: string) => this.liveKeyword = value);
              Scroll() {
                Row({ space: 8 }) {
                  ForEach(this.liveRepositories, (url: string) => {
                    Button(this.liveSourceName(url))
                      .type(ButtonType.Normal)
                      .height(34)
                      .fontSize(12)
                      .fontColor(this.activeLiveUrl === url ? '#FFFFFF' : '#D9DEEB')
                      .backgroundColor(this.activeLiveUrl === url ? '#635BFF' : '#202633')
                      .onClick(() => {
                        if (!this.liveLoading) {
                          this.loadLive(url);
                        }
                      });
                  }, (url: string) => url);
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%');
              if (this.liveChannels.length === 0) {
                if (this.liveLoading) {
                  LoadingProgress().width(36).color('#635BFF');
                  Text('正在加载直播频道').fontColor('#8D95A8');
                } else {
                  Text('仓库包含直播源时会自动加载；可从上方切换 22 条内置直播列表。').fontColor('#8D95A8').padding(20);
                }
              } else if (this.filteredLiveChannels().length === 0) {
                Text('没有匹配的直播频道').fontColor('#8D95A8').padding(20);
              } else {
                Text('共 ' + this.filteredLiveChannels().length.toString() + ' 个频道').fontSize(12).fontColor('#8D95A8');
                this.videoRows(this.filteredLiveChannels());
              }
            } else if (this.tab === 2) {
              Text('观看记录').fontSize(22).fontWeight(FontWeight.Bold).fontColor(Color.White);
              Text('播放进度最多每 5 秒保存一次；再次打开影片会自动从上次位置续播。')
                .fontSize(13).fontColor('#8D95A8');
              if (this.history.length === 0) {
                Text('还没有观看记录。播放任意影视后，这里会保存剧集和播放进度。').fontColor('#8D95A8').padding(30);
              } else {
                ForEach(this.history, (record: HistoryRecord) => {
                  Row({ space: 12 }) {
                    if (record.video.pic.length > 0) {
                      Image(record.video.pic).width(76).height(106).objectFit(ImageFit.Cover).borderRadius(8);
                    }
                    Column({ space: 6 }) {
                      Text(record.video.name).fontSize(17).fontWeight(FontWeight.Medium).fontColor(Color.White).maxLines(2);
                      Text('第 ' + (record.episodeIndex + 1).toString() + ' 集 · ' +
                        this.formatTime(record.position) + ' / ' + this.formatTime(record.duration))
                        .fontSize(13).fontColor('#A8B3C9');
                      Text('点击继续播放').fontSize(12).fontColor('#8D95A8');
                    }.alignItems(HorizontalAlign.Start).layoutWeight(1);
                    Text('›').fontSize(28).fontColor('#8D95A8');
                  }
                  .width('100%').padding(12).backgroundColor('#171C26').borderRadius(14)
                  .onClick(() => this.resumeHistory(record.video));
                }, (record: HistoryRecord) => SourceParser.videoIdentity(record.video) + '#' + record.updatedAt.toString());
              }
            } else if (this.tab === 3) {
              Text('我的收藏').fontSize(22).fontWeight(FontWeight.Bold).fontColor(Color.White);
              if (this.favorites.length === 0) {
                Text('在影片详情中点击收藏，内容会保存在本机。').fontColor('#8D95A8').padding(30);
              } else {
                this.videoRows(this.favorites);
              }
            } else {
              Text('资源设置').fontSize(22).fontWeight(FontWeight.Bold).fontColor(Color.White);
              Text('支持单仓、多仓、聚合源，以及 JSON、TXT、HTML 地址。已内置 ' + this.sites.length.toString() +
                ' 条影视线路（其中 50 条为实测 CMS）及 ' + this.liveRepositories.length.toString() +
                ' 条直播列表；启动和点击更新时自动刷新资源信息。')
                .fontSize(14)
                .fontColor('#8D95A8');
              Text('内置目录版本 ' + BuiltinCatalog.version + ' · 清单核验日期 ' + BuiltinCatalog.verifiedDate)
                .fontSize(12).fontColor('#697386');
              Text('本机视频缓存 ' + this.cachedMedia.length.toString() + ' 集 · ' +
                (this.cachedMedia.reduce((sum: number, item: MediaCacheItem) => sum + item.size, 0) / 1048576).toFixed(1) + ' MB')
                .fontSize(12).fontColor('#8D95A8');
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
          this.navigationButton('记录', 2);
          this.navigationButton('收藏', 3);
          this.navigationButton('设置', 4);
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
              .onClick(() => this.closeDetail());
            Blank();
            Button(this.isFavoriteSelected() ? '取消收藏' : '收藏').type(ButtonType.Normal)
              .backgroundColor(this.isFavoriteSelected() ? '#48252B' : '#202633').onClick(() => this.toggleFavorite());
          }.width('100%');
          if (this.playUrl.length > 0) {
            Video({ src: this.effectivePlayUrl(), controller: this.controller })
              .width('100%')
              .height(230)
              .autoPlay(true)
              .controls(true)
              .onPrepared((event) => {
                this.playbackDuration = event.duration > 0 ? event.duration : this.playbackDuration;
                if (this.pendingSeekPosition > 0) {
                  let target = this.pendingSeekPosition;
                  if (event.duration > 0 && target >= event.duration) {
                    target = Math.max(0, event.duration - 1);
                  }
                  this.controller.setCurrentTime(target);
                  this.pendingSeekPosition = 0;
                }
              })
              .onUpdate((event) => {
                if (Math.abs(event.time - this.playbackTime) >= 1) {
                  this.playbackTime = event.time;
                }
                if (Date.now() - this.lastHistorySaveAt >= 5000) {
                  this.recordHistory();
                }
              })
              .onFinish(() => {
                if (this.currentEpisode + 1 < this.episodes.length) {
                  this.playbackTime = this.playbackDuration;
                  this.recordHistory();
                  this.switchEpisode(this.currentEpisode + 1, 0);
                } else {
                  this.playbackTime = 0;
                  this.recordHistory();
                  this.status = '本集播放完成';
                }
              })
              .onPause(() => {
                this.recordHistory();
              })
              .onError(() => {
                if (!this.forceRemote && this.isCurrentCached()) {
                  this.forceRemote = true;
                  this.playError = '本地缓存暂不可播放，正在切回在线线路';
                } else {
                  this.playError = '视频无法播放，请尝试切换其他线路或剧集';
                }
              });
            Row({ space: 10 }) {
              Text(this.formatTime(this.playbackTime) + ' / ' + this.formatTime(this.playbackDuration))
                .fontSize(13).fontColor('#8D95A8').layoutWeight(1);
              Button('上一集').type(ButtonType.Normal).fontSize(13).backgroundColor('#202633')
                .enabled(this.currentEpisode > 0)
                .onClick(() => this.switchEpisode(this.currentEpisode - 1, 0));
              Button('下一集').type(ButtonType.Normal).fontSize(13).backgroundColor('#202633')
                .enabled(this.currentEpisode + 1 < this.episodes.length)
                .onClick(() => this.switchEpisode(this.currentEpisode + 1, 0));
              Button('全屏').type(ButtonType.Normal).fontSize(13).backgroundColor('#635BFF')
                .onClick(() => this.controller.requestFullscreen(true));
            }.width('100%');
            Row({ space: 10 }) {
              Button(this.cacheButtonLabel())
                .type(ButtonType.Normal)
                .fontSize(13)
                .backgroundColor(this.isCurrentCached() ? '#1E4D3A' : '#202633')
                .enabled(!this.cacheDownloading && this.playUrl.length > 0 && this.selected.sourceApi.length > 0)
                .onClick(() => this.cacheCurrentEpisode());
              if (this.cacheMessage.length > 0) {
                Text(this.cacheMessage).fontSize(12).fontColor('#8D95A8').layoutWeight(1).maxLines(2);
              }
            }.width('100%');
            if (this.playError.length > 0) {
              Text(this.playError).fontSize(13).fontColor('#F0A8A8');
            }
          } else if (this.detailError.length > 0) {
            Column({ space: 8 }) {
              Text('播放失败').fontSize(18).fontWeight(FontWeight.Medium).fontColor(Color.White);
              Text(this.detailError).fontColor('#8D95A8').textAlign(TextAlign.Center);
            }.height(230).justifyContent(FlexAlign.Center);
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
                  .onClick(() => {
                    this.playUrl = episode.url;
                    this.playError = '';
                  });
              }, (episode: EpisodeItem) => episode.name + '|' + episode.url);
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

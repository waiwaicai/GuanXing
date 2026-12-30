export interface SourceSite {
  name: string;
  api: string;
}

export interface VideoItem {
  id: string;
  name: string;
  pic: string;
  remarks: string;
  playUrl: string;
  sourceApi: string;
}

export interface EpisodeItem {
  name: string;
  url: string;
}

export interface ParsedRepository {
  sites: SourceSite[];
  repositories: string[];
  lives: string[];
}

export class SourceParser {
  static stringOf(map: Record<string, Object>, key: string): string {
    const value = map[key];
    if (value === undefined || value === null) {
      return '';
    }
    if (typeof value === 'string') {
      return value;
    }
    if (typeof value === 'number' || typeof value === 'boolean') {
      return String(value);
    }
    return '';
  }

  static hostOf(url: string): string {
    return url.replace(/^https?:\/\//i, '').split('/')[0];
  }

  static isHttpUrl(url: string): boolean {
    return /^https?:\/\//i.test(url);
  }

  private static recordOf(value: Object): Record<string, Object> | undefined {
    if (typeof value !== 'object' || value === null || Array.isArray(value)) {
      return undefined;
    }
    return value as Record<string, Object>;
  }

  private static appendUnique(items: string[], value: string): void {
    if (value.length > 0 && !items.includes(value)) {
      items.push(value);
    }
  }

  private static resolveUrl(origin: string, rawUrl: string): string {
    let value = rawUrl.trim().replace(/&amp;/g, '&').replace(/&#38;/g, '&');
    if (value.includes('|||')) {
      value = value.substring(value.lastIndexOf('|||') + 3).trim();
    }
    if (this.isHttpUrl(value)) {
      return value;
    }
    const cleanOrigin = origin.split('#')[0].split('?')[0];
    const schemeEnd = cleanOrigin.indexOf('://');
    if (schemeEnd < 0 || value.length === 0) {
      return '';
    }
    if (value.startsWith('//')) {
      return cleanOrigin.substring(0, schemeEnd) + ':' + value;
    }
    const pathStart = cleanOrigin.indexOf('/', schemeEnd + 3);
    const host = pathStart >= 0 ? cleanOrigin.substring(0, pathStart) : cleanOrigin;
    if (value.startsWith('/')) {
      return host + value;
    }
    if (value.startsWith('?')) {
      return cleanOrigin + value;
    }
    const base = pathStart >= 0 ? cleanOrigin.substring(0, cleanOrigin.lastIndexOf('/') + 1) : host + '/';
    const combined = base + value;
    const combinedPathStart = combined.indexOf('/', schemeEnd + 3);
    const combinedHost = combined.substring(0, combinedPathStart);
    const path = combined.substring(combinedPathStart);
    const segments: string[] = [];
    for (const segment of path.split('/')) {
      if (segment.length === 0 || segment === '.') {
        continue;
      }
      if (segment === '..') {
        segments.pop();
      } else {
        segments.push(segment);
      }
    }
    return combinedHost + '/' + segments.join('/') + (path.endsWith('/') ? '/' : '');
  }

  private static decodeBase64(value: string): string {
    let compact = value.replace(/\s/g, '').replace(/-/g, '+').replace(/_/g, '/');
    if (compact.length < 16 || !/^[A-Za-z0-9+/]*={0,2}$/.test(compact) || compact.length % 4 === 1) {
      return value;
    }
    while (compact.length % 4 !== 0) {
      compact += '=';
    }
    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    const bytes: number[] = [];
    let buffer = 0;
    let bits = 0;
    for (const character of compact) {
      if (character === '=') {
        break;
      }
      const digit = alphabet.indexOf(character);
      if (digit < 0) {
        return value;
      }
      buffer = buffer * 64 + digit;
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        bytes.push(Math.floor(buffer / Math.pow(2, bits)) & 0xFF);
        buffer = buffer % Math.pow(2, bits);
      }
    }
    let encoded = '';
    for (const byte of bytes) {
      encoded += '%' + byte.toString(16).padStart(2, '0');
    }
    try {
      return decodeURIComponent(encoded);
    } catch (error) {
      return value;
    }
  }

  private static cleanJson(value: string): string {
    const text = value.trim().replace(/^\uFEFF/, '');
    let output = '';
    let inString = false;
    let escaped = false;
    let index = 0;
    while (index < text.length) {
      const character = text[index];
      if (inString) {
        if (escaped) {
          escaped = false;
          if (character === '\n') {
            output += 'n';
          } else if (character === '\r') {
            output += 'r';
          } else if (character === '\t') {
            output += 't';
          } else if (character < ' ') {
            output += 'u' + character.charCodeAt(0).toString(16).padStart(4, '0');
          } else {
            output += character;
          }
        } else if (character === '\\') {
          escaped = true;
          output += character;
        } else if (character === '"') {
          inString = false;
          output += character;
        } else if (character === '\n') {
          output += '\\n';
        } else if (character === '\r') {
          output += '\\r';
        } else if (character === '\t') {
          output += '\\t';
        } else if (character < ' ') {
          output += '\\u' + character.charCodeAt(0).toString(16).padStart(4, '0');
        } else {
          output += character;
        }
        index++;
        continue;
      }
      if (character === '"') {
        inString = true;
        output += character;
        index++;
        continue;
      }
      if (character === '/' && index + 1 < text.length && text[index + 1] === '/') {
        index += 2;
        while (index < text.length && text[index] !== '\n') {
          index++;
        }
        continue;
      }
      if (character === '/' && index + 1 < text.length && text[index + 1] === '*') {
        index += 2;
        while (index + 1 < text.length && !(text[index] === '*' && text[index + 1] === '/')) {
          index++;
        }
        index += 2;
        continue;
      }
      output += character;
      index++;
    }
    return output.replace(/,(\s*[}\]])/g, '$1').trim();
  }

  static decodedText(text: string): string {
    const trimmed = text.trim().replace(/^\uFEFF/, '');
    if (trimmed.startsWith('"')) {
      try {
        const unwrapped = JSON.parse(trimmed) as string;
        return this.decodedText(unwrapped);
      } catch (error) {
      }
    }
    if (!trimmed.startsWith('{') && !trimmed.startsWith('[')) {
      const decoded = this.decodeBase64(trimmed);
      if (decoded.trim().startsWith('{') || decoded.trim().startsWith('[')) {
        return decoded;
      }
    }
    return text;
  }

  private static parseJson(text: string): Object | undefined {
    try {
      return JSON.parse(this.cleanJson(this.decodedText(text))) as Object;
    } catch (error) {
      return undefined;
    }
  }

  private static addSite(result: ParsedRepository, value: Object, origin: string, direct: boolean = false): void {
    const map = this.recordOf(value);
    if (!map || map['enabled'] === false) {
      return;
    }
    const rawApi = this.stringOf(map, 'baseUrl') || this.stringOf(map, 'api') || (direct ? this.stringOf(map, 'url') : '');
    if (rawApi.length === 0 || (!this.isHttpUrl(rawApi) && !rawApi.startsWith('?') &&
      !rawApi.includes('/') && !rawApi.includes('.'))) {
      return;
    }
    const api = this.resolveUrl(origin, rawApi);
    if (!this.isHttpUrl(api)) {
      return;
    }
    const type = this.stringOf(map, 'type') || '1';
    const appleCms = api.toLowerCase().includes('/provide/vod') || api.toLowerCase().includes('/api.php');
    if (!direct && type !== '0' && type !== '1' && !appleCms) {
      return;
    }
    if (!result.sites.some((site: SourceSite) => site.api === api)) {
      result.sites.push({ name: this.stringOf(map, 'name') || this.hostOf(api), api: api });
    }
  }

  private static addRepository(result: ParsedRepository, value: Object, origin: string): void {
    let raw = '';
    if (typeof value === 'string') {
      raw = value;
    } else {
      const map = this.recordOf(value);
      if (map) {
        raw = this.stringOf(map, 'url') || this.stringOf(map, 'api');
      }
    }
    this.appendUnique(result.repositories, this.resolveUrl(origin, raw));
  }

  private static addLive(result: ParsedRepository, value: Object, origin: string): void {
    if (typeof value === 'string') {
      this.appendUnique(result.lives, this.resolveUrl(origin, value));
      return;
    }
    const map = this.recordOf(value);
    if (!map || (this.stringOf(map, 'type').length > 0 && this.stringOf(map, 'type') !== '0')) {
      return;
    }
    const raw = this.stringOf(map, 'url') || this.stringOf(map, 'api');
    this.appendUnique(result.lives, this.resolveUrl(origin, raw));
  }

  private static parseObject(result: ParsedRepository, root: Record<string, Object>, origin: string): void {
    const sites = root['sites'];
    if (Array.isArray(sites)) {
      for (const value of sites as Object[]) {
        this.addSite(result, value, origin);
      }
    }
    const sources = root['sources'];
    if (Array.isArray(sources)) {
      for (const value of sources as Object[]) {
        this.addSite(result, value, origin, true);
      }
    }
    const apiSiteKeys: string[] = ['api_site', 'apiSite'];
    for (const key of apiSiteKeys) {
      const apiSites = root[key];
      if (Array.isArray(apiSites)) {
        for (const value of apiSites as Object[]) {
          this.addSite(result, value, origin);
        }
      }
    }
    const repositoryKeys: string[] = ['urls', 'repos', 'repositories'];
    for (const key of repositoryKeys) {
      const values = root[key];
      if (Array.isArray(values)) {
        for (const value of values as Object[]) {
          this.addRepository(result, value, origin);
        }
      } else if (values !== undefined) {
        this.addRepository(result, values, origin);
      }
    }
    if (root['sites'] === undefined && root['sources'] === undefined && root['url'] !== undefined) {
      this.addRepository(result, root['url'], origin);
    }
    const liveKeys: string[] = ['lives', 'liveSources'];
    for (const key of liveKeys) {
      const values = root[key];
      if (Array.isArray(values)) {
        for (const value of values as Object[]) {
          this.addLive(result, value, origin);
        }
      }
    }
    if (root['list'] !== undefined && (origin.toLowerCase().includes('/provide/vod') || origin.toLowerCase().includes('/api.php'))) {
      if (!result.sites.some((site: SourceSite) => site.api === origin)) {
        result.sites.push({ name: this.hostOf(origin), api: origin });
      }
    }
  }

  static parseRepository(text: string, origin: string): ParsedRepository {
    const result: ParsedRepository = { sites: [], repositories: [], lives: [] };
    const decoded = this.decodedText(text);
    const trimmed = decoded.trim();
    const parsed = this.parseJson(trimmed);
    if (parsed) {
      if (Array.isArray(parsed)) {
        for (const value of parsed as Object[]) {
          const map = this.recordOf(value);
          if (!map) {
            this.addRepository(result, value, origin);
          } else if (map['baseUrl'] !== undefined || map['api'] !== undefined) {
            this.addSite(result, map, origin, true);
          } else {
            this.addRepository(result, map, origin);
          }
        }
      } else {
        const root = this.recordOf(parsed);
        if (root) {
          this.parseObject(result, root, origin);
        }
      }
      return result;
    }
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      return result;
    }
    if (/<(?:html|input)\b/i.test(trimmed)) {
      const expression = /<input\b[^>]*\bvalue\s*=\s*(["'])([\s\S]*?)\1/gi;
      let match = expression.exec(trimmed);
      while (match !== null) {
        this.addRepository(result, match[2], origin);
        match = expression.exec(trimmed);
      }
      return result;
    }
    if (trimmed.toUpperCase().includes('#EXTM3U') || trimmed.toUpperCase().includes('#EXTINF') || trimmed.includes('#genre#')) {
      this.appendUnique(result.lives, origin);
      return result;
    }
    for (const line of trimmed.split(/\r?\n/)) {
      let clean = line.trim();
      if (clean.length === 0 || clean.startsWith('#') || clean.startsWith('//')) {
        continue;
      }
      if (clean.includes('|||')) {
        clean = clean.substring(clean.lastIndexOf('|||') + 3).trim();
      } else {
        const comma = clean.search(/[,，]/);
        if (comma > 0 && !this.isHttpUrl(clean.substring(0, comma).trim())) {
          clean = clean.substring(comma + 1).trim();
        }
      }
      this.addRepository(result, clean, origin);
    }
    return result;
  }

  static videoOf(value: Object, sourceApi: string = ''): VideoItem {
    const map = this.recordOf(value);
    if (!map) {
      return { id: '', name: '未命名', pic: '', remarks: '', playUrl: '', sourceApi: sourceApi };
    }
    return {
      id: this.stringOf(map, 'vod_id') || this.stringOf(map, 'id') || this.stringOf(map, 'url'),
      name: this.stringOf(map, 'vod_name') || this.stringOf(map, 'name') || '未命名',
      pic: this.stringOf(map, 'vod_pic') || this.stringOf(map, 'pic'),
      remarks: this.stringOf(map, 'vod_remarks') || this.stringOf(map, 'remarks'),
      playUrl: this.stringOf(map, 'vod_play_url') || this.stringOf(map, 'playUrl') || this.stringOf(map, 'url'),
      sourceApi: sourceApi
    };
  }

  static videoIdentity(video: VideoItem): string {
    return (video.sourceApi || '') + '::' + video.id;
  }

  static parseEpisodes(raw: string): EpisodeItem[] {
    const result: EpisodeItem[] = [];
    for (const source of raw.split('$$$')) {
      const before = result.length;
      for (const item of source.split('#')) {
        const clean = item.trim();
        const separator = clean.lastIndexOf('$');
        const name = separator > 0 ? clean.substring(0, separator).trim() : '播放';
        const rawUrl = separator > 0 ? clean.substring(separator + 1).trim() : clean;
        const url = rawUrl.startsWith('//') ? 'https:' + rawUrl : rawUrl;
        if (this.isHttpUrl(url)) {
          result.push({ name: name.length > 0 ? name : '第 ' + (result.length + 1).toString() + ' 集', url: url });
        }
      }
      if (result.length > before) {
        break;
      }
    }
    return result;
  }

  private static parseLiveJson(value: Object, channels: VideoItem[], depth: number = 0): void {
    if (depth > 4) {
      return;
    }
    if (Array.isArray(value)) {
      for (const item of value as Object[]) {
        this.parseLiveJson(item, channels, depth + 1);
      }
      return;
    }
    const map = this.recordOf(value);
    if (!map) {
      return;
    }
    let rawUrl = this.stringOf(map, 'url') || this.stringOf(map, 'playUrl');
    const alternateUrls = map['urls'];
    if (rawUrl.length === 0 && Array.isArray(alternateUrls)) {
      for (const value of alternateUrls as Object[]) {
        if (typeof value === 'string' && this.isHttpUrl(value)) {
          rawUrl = value;
          break;
        }
      }
    }
    if (this.isHttpUrl(rawUrl)) {
      const id = this.stringOf(map, 'id') || rawUrl;
      if (!channels.some((channel: VideoItem) => channel.id === id)) {
        channels.push({
          id: id,
          name: this.stringOf(map, 'name') || this.stringOf(map, 'title') || '直播频道',
          pic: this.stringOf(map, 'logo') || this.stringOf(map, 'pic'),
          remarks: this.stringOf(map, 'group') || '直播',
          playUrl: rawUrl,
          sourceApi: ''
        });
      }
      return;
    }
    const nestedKeys: string[] = ['list', 'channels', 'groups', 'data', 'lives', 'sources', 'items'];
    for (const key of nestedKeys) {
      const nested = map[key];
      if (nested !== undefined) {
        this.parseLiveJson(nested, channels, depth + 1);
      }
    }
  }

  static parseLive(text: string): VideoItem[] {
    const channels: VideoItem[] = [];
    const trimmed = this.decodedText(text).trim();
    if (trimmed.toUpperCase().includes('#EXTM3U') || trimmed.toUpperCase().includes('#EXTINF')) {
      const lines = trimmed.split(/\r?\n/);
      let name = '';
      let logo = '';
      let group = '';
      for (const rawLine of lines) {
        const line = rawLine.trim();
        if (line.toUpperCase().startsWith('#EXTINF')) {
          const comma = line.lastIndexOf(',');
          const attributes = comma > 0 ? line.substring(0, comma) : line;
          name = comma > 0 ? line.substring(comma + 1).trim() : '';
          const logoMatch = attributes.match(/tvg-logo=["']([^"']*)["']/i);
          const groupMatch = attributes.match(/group-title=["']([^"']*)["']/i);
          logo = logoMatch ? logoMatch[1] : '';
          group = groupMatch ? groupMatch[1] : '';
          continue;
        }
        if (line.startsWith('#') || line.length === 0) {
          continue;
        }
        const stream = line.startsWith('//') ? 'https:' + line : line;
        if (this.isHttpUrl(stream) && !channels.some((channel: VideoItem) => channel.playUrl === stream)) {
          channels.push({ id: stream, name: name || stream, pic: logo, remarks: group || '直播', playUrl: stream, sourceApi: '' });
        }
        name = '';
        logo = '';
        group = '';
      }
      return channels;
    }
    const parsed = this.parseJson(trimmed);
    if (parsed) {
      this.parseLiveJson(parsed, channels);
      return channels;
    }
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      return channels;
    }
    let group = '直播';
    for (const rawLine of trimmed.split(/\r?\n/)) {
      const line = rawLine.trim();
      if (line.length === 0 || line.startsWith('#')) {
        continue;
      }
      const separator = line.search(/[,，]/);
      if (separator <= 0) {
        continue;
      }
      const name = line.substring(0, separator).trim();
      const rawUrl = line.substring(separator + 1).trim();
      if (rawUrl.toLowerCase() === '#genre#') {
        group = name.length > 0 ? name : '直播';
        continue;
      }
      const stream = rawUrl.startsWith('//') ? 'https:' + rawUrl : rawUrl;
      if (this.isHttpUrl(stream) && !channels.some((channel: VideoItem) => channel.playUrl === stream)) {
        channels.push({ id: stream, name: name, pic: '', remarks: group, playUrl: stream, sourceApi: '' });
      }
    }
    return channels;
  }
}

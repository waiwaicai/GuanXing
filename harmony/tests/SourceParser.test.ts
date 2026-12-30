import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { SourceParser } from '../entry/src/main/ets/utils/SourceParser.ts';
import { BuiltinCatalog } from '../entry/src/main/ets/utils/BuiltinCatalog.ts';

const fixtures = process.env.GUANXING_RESEARCH_FIXTURES;

test('parses real single and multi repository pages', { skip: !fixtures }, () => {
  const single = SourceParser.parseRepository(readFileSync(fixtures + '/juwan-one.html', 'utf8'), 'https://juwanhezi.com/jsonlist?type=one');
  const multi = SourceParser.parseRepository(readFileSync(fixtures + '/juwan-many.html', 'utf8'), 'https://juwanhezi.com/jsonlist?type=many');
  assert.equal(single.repositories.length, 20);
  assert.equal(multi.repositories.length, 5);
  assert.ok(single.repositories.every((url) => SourceParser.isHttpUrl(url)));
});

test('parses HTML repository input values', () => {
  const parsed = SourceParser.parseRepository('<input class="source" value="https://example.com/one.json?a=1&amp;b=2">', 'https://example.com/');
  assert.deepEqual(parsed.repositories, ['https://example.com/one.json?a=1&b=2']);
});

test('parses JSONC, relative URLs, string repositories and lives', () => {
  const parsed = SourceParser.parseRepository(`{
    // TVBox configuration
    "sites": [{"name":"demo","api":"../api.php/provide/vod","type":1,}],
    "urls": ["nested.json", {"url":"/root.json"}],
    "lives": [{"name":"live","url":"live.txt","type":0}],
  }`, 'https://example.com/config/repo/main.json');
  assert.deepEqual(parsed.sites, [{ name: 'demo', api: 'https://example.com/config/api.php/provide/vod' }]);
  assert.deepEqual(parsed.repositories, ['https://example.com/config/repo/nested.json', 'https://example.com/root.json']);
  assert.deepEqual(parsed.lives, ['https://example.com/config/repo/live.txt']);
});

test('decodes Base64 UTF-8 configuration', () => {
  const encoded = Buffer.from(JSON.stringify({ sites: [{ name: '测试', api: 'https://example.com/api.php/provide/vod' }] })).toString('base64');
  const parsed = SourceParser.parseRepository(encoded, 'https://example.com/config.txt');
  assert.equal(parsed.sites[0].name, '测试');
  assert.equal(parsed.sites[0].api, 'https://example.com/api.php/provide/vod');
});

test('supports LibreTV arrays and direct CMS responses', () => {
  const parsed = SourceParser.parseRepository(JSON.stringify([
    { name: 'direct', baseUrl: '/vod', enabled: true },
    { name: 'disabled', baseUrl: '/disabled', enabled: false },
    { name: 'nested', url: './next.json' }
  ]), 'https://example.com/catalog/list.json');
  assert.deepEqual(parsed.sites, [{ name: 'direct', api: 'https://example.com/vod' }]);
  assert.deepEqual(parsed.repositories, ['https://example.com/catalog/next.json']);
  const cms = SourceParser.parseRepository('{"list":[]}', 'https://example.com/api.php/provide/vod');
  assert.equal(cms.sites[0].api, 'https://example.com/api.php/provide/vod');
});

test('supports API-only source catalog entries', () => {
  const parsed = SourceParser.parseRepository('[{"name":"api","api":"https://example.com/api.php/provide/vod"}]', 'https://example.com/list.json');
  assert.equal(parsed.sites.length, 1);
  assert.equal(parsed.repositories.length, 0);
});

test('parses repository TXT without treating comments as URLs', () => {
  const parsed = SourceParser.parseRepository('# comment\n单仓,https://example.com/one.json\n备用|||/two.json\n', 'https://example.com/list.txt');
  assert.deepEqual(parsed.repositories, ['https://example.com/one.json', 'https://example.com/two.json']);
});

test('parses episodes and ignores unsupported URLs', () => {
  assert.deepEqual(SourceParser.parseEpisodes('第一集$https://example.com/1.m3u8#第二集$//example.com/2.m3u8$$$ ignored$ftp://bad'), [
    { name: '第一集', url: 'https://example.com/1.m3u8' },
    { name: '第二集', url: 'https://example.com/2.m3u8' }
  ]);
});

test('parses M3U with optional metadata lines', () => {
  const channels = SourceParser.parseLive('#EXTM3U\n#EXTINF:-1,CCTV1\n#EXTVLCOPT:https://example.com\nhttps://example.com/live.m3u8\n');
  assert.equal(channels.length, 1);
  assert.equal(channels[0].name, 'CCTV1');
  assert.equal(channels[0].playUrl, 'https://example.com/live.m3u8');
});

test('parses TXT and grouped JSON live channels', () => {
  assert.equal(SourceParser.parseLive('新闻,#genre#\nCCTV1,https://example.com/cctv1.m3u8').length, 1);
  const channels = SourceParser.parseLive(JSON.stringify({ groups: [{ channels: [{ name: 'CCTV2', url: 'https://example.com/cctv2.m3u8' }] }] }));
  assert.equal(channels[0].name, 'CCTV2');
});

test('parses live alternate URLs and root lives collections', () => {
  const channels = SourceParser.parseLive(JSON.stringify({
    lives: [{ name: 'CCTV3', urls: ['bad', 'https://example.com/cctv3-a.m3u8', 'https://example.com/cctv3-b.m3u8'] }]
  }));
  assert.equal(channels.length, 1);
  assert.equal(channels[0].name, 'CCTV3');
  assert.equal(channels[0].playUrl, 'https://example.com/cctv3-a.m3u8');
});

test('restores persisted favorites without losing source or play URL', () => {
  const favorite = SourceParser.videoOf({ id: '7', name: 'demo', playUrl: 'https://example.com/7.m3u8' }, 'https://example.com/api.php');
  assert.equal(favorite.id, '7');
  assert.equal(favorite.playUrl, 'https://example.com/7.m3u8');
  assert.equal(favorite.sourceApi, 'https://example.com/api.php');
});

test('keeps favorite identities separate across sources', () => {
  const first = SourceParser.videoOf({ id: '1', name: 'demo' }, 'https://one.example/api.php');
  const second = SourceParser.videoOf({ id: '1', name: 'demo' }, 'https://two.example/api.php');
  assert.notEqual(SourceParser.videoIdentity(first), SourceParser.videoIdentity(second));
  assert.equal(SourceParser.videoIdentity(first), SourceParser.videoIdentity(SourceParser.videoOf({ id: '1' }, 'https://one.example/api.php')));
});

test('recovers malformed JSON strings and keeps browse-only CMS sources', () => {
  const parsed = SourceParser.parseRepository('{\n' +
    '"sites":[{"name":"browse","api":"https://example.com/api.php/provide/vod","searchable":0},],\n' +
    '"intro":"first line\nsecond line"\n}', 'https://example.com/config.json');
  assert.deepEqual(parsed.sites, [{ name: 'browse', api: 'https://example.com/api.php/provide/vod' }]);
});

test('does not scrape broken JSON objects as text sources or live channels', () => {
  const text = '{ "sites": [ broken #EXTM3U\nCCTV,https://example.com/live.m3u8';
  const parsed = SourceParser.parseRepository(text, 'https://example.com/config.json');
  assert.deepEqual(parsed.sites, []);
  assert.deepEqual(parsed.repositories, []);
  assert.deepEqual(parsed.lives, []);
  assert.deepEqual(SourceParser.parseLive(text), []);
});

test('decodes unpadded URL-safe Base64 catalogs', () => {
  const raw = JSON.stringify({ sites: [{ name: 'urlsafe', api: 'https://example.com/api.php/provide/vod' }] });
  const encoded = Buffer.from(raw).toString('base64url');
  assert.equal(encoded.includes('='), false);
  assert.equal(SourceParser.parseRepository(encoded, 'https://example.com/config.txt').sites[0].name, 'urlsafe');
});

test('parses api_site collections and removes duplicate endpoints', () => {
  const parsed = SourceParser.parseRepository(JSON.stringify({
    api_site: [
      { name: 'first', api: 'https://example.com/api.php/provide/vod' },
      { name: 'duplicate', api: 'https://example.com/api.php/provide/vod' },
      { name: 'script', api: 'csp_Unsupported' }
    ]
  }), 'https://example.com/catalog.json');
  assert.deepEqual(parsed.sites, [{ name: 'first', api: 'https://example.com/api.php/provide/vod' }]);
  assert.deepEqual(parsed.repositories, []);
});

test('bundles unique verified CMS and live catalog entries', () => {
  const vod = BuiltinCatalog.vod();
  const live = BuiltinCatalog.live();
  assert.equal(vod.length, 50);
  assert.equal(live.length, 22);
  assert.equal(new Set(vod.map((item) => item.api.toLowerCase())).size, 50);
  assert.equal(new Set(live.map((item) => item.url)).size, 22);
  assert.ok(vod.every((item) => SourceParser.isHttpUrl(item.api) && item.name.length > 0));
  assert.ok(live.every((item) => SourceParser.isHttpUrl(item.url) && item.name.length > 0));
});

test('falls back to the next playable episode source', () => {
  const episodes = SourceParser.parseEpisodes('坏线路$ftp://invalid$$$备用$https://example.com/a.m3u8#续集$https://example.com/b.m3u8');
  assert.deepEqual(episodes, [
    { name: '备用', url: 'https://example.com/a.m3u8' },
    { name: '续集', url: 'https://example.com/b.m3u8' }
  ]);
});

test('keeps M3U logos, groups and removes duplicate streams', () => {
  const channels = SourceParser.parseLive('#EXTM3U\n#EXTINF:-1 tvg-logo="https://example.com/logo.png" group-title="央视",CCTV1\nhttps://example.com/live.m3u8\nhttps://example.com/live.m3u8\n');
  assert.equal(channels.length, 1);
  assert.equal(channels[0].pic, 'https://example.com/logo.png');
  assert.equal(channels[0].remarks, '央视');
});

test('assigns TXT live groups from genre markers', () => {
  const channels = SourceParser.parseLive('央视,#genre#\nCCTV1,https://example.com/cctv1.m3u8\n卫视,#genre#\n湖南卫视,https://example.com/hunan.m3u8');
  assert.equal(channels.length, 2);
  assert.equal(channels[0].remarks, '央视');
  assert.equal(channels[1].remarks, '卫视');
});

test('resolves HLS child playlists, keys and segments relative to signed parent URLs', () => {
  assert.equal(SourceParser.resolveUrl('https://cdn.example/a/b/master.m3u8?token=1', 'low/index.m3u8'), 'https://cdn.example/a/b/low/index.m3u8');
  assert.equal(SourceParser.resolveUrl('https://cdn.example/a/b/index.m3u8?token=1', '../seg/1.ts'), 'https://cdn.example/a/seg/1.ts');
  assert.equal(SourceParser.resolveUrl('https://cdn.example/a/b/index.m3u8?token=1', '/key.bin'), 'https://cdn.example/key.bin');
  assert.equal(SourceParser.resolveUrl('https://cdn.example/a/b/index.m3u8?token=1', '//other.example/seg.ts'), 'https://other.example/seg.ts');
});

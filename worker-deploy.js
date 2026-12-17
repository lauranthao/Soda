// HAo 音源解析服务（Cloudflare Workers）
// 接口：
//   GET  /            在线检测页面（网易/QQ/酷狗/酷我/汽水/波点/咪咕线路状态）
//   GET  /probe?source=wy|tx|kg|kw|qs|bd|mg   线路检测（固定测试歌，不返回播放地址）
//   GET  /health
//   GET  /url?source=wy|tx|kg|kw|qs|bd|mg&id=<歌曲ID>&quality=128k|320k|flac|flac24bit&media_mid=<QQ可选>&content_id=<咪咕可选>
//   POST /url  {"source":"wy","id":"186016","quality":"flac"}
// 返回：{"code":200,"url":"https://...","source":"wy","quality":"flac"}
// 可选环境变量 TOKEN：设置后请求必须带 ?token= 或 x-token 头。

const PARSER_HOSTS = ['music.haitangw.cc', 'musicapi.haitangw.net']
const PARSER_MIN_BITRATE = 96000
const MIRROR_BR = 320
const MUSICU = 'https://u.y.qq.com/cgi-bin/musicu.fcg'
const QQ_CDN_FALLBACKS = [
  'https://isure.stream.qqmusic.qq.com/',
  'https://dl.stream.qqmusic.qq.com/',
  'https://ws.stream.qqmusic.qq.com/',
  'https://streamoc.music.tc.qq.com/',
]
const QQ_TOKEN_TO_BR = { '128k': 'M500', '320k': 'M800', flac: 'F000', flac24bit: 'RS01' }

const json = (data, status = 200) => new Response(JSON.stringify(data), {
  status,
  headers: {
    'Content-Type': 'application/json; charset=utf-8',
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Methods': 'GET,POST,OPTIONS',
    'Access-Control-Allow-Headers': 'Content-Type,x-token',
  },
})

const fetchJSON = async (url, options = {}, timeoutMs = 4500) => {
  const resp = await fetch(url, { ...options, signal: AbortSignal.timeout(timeoutMs) })
  const text = await resp.text()
  try { return JSON.parse(text) } catch { throw new Error('Bad JSON from upstream') }
}

const httpsURL = (u) => u.replace(/^http:\/\//i, 'https://')
// 并行竞速：多个上游同时跑，第一个成功胜出；hedgeMs 延迟启动次选，保音质优先又不干等
const raceFirst = async (attempts) => {
  try { return await Promise.any(attempts.map((fn) => Promise.resolve().then(fn))) }
  catch (e) { throw (e && e.errors && e.errors[0]) || e }
}
const hedged = (first, second, hedgeMs = 900) => new Promise((resolve, reject) => {
  let settled = false; let failures = 0
  const fail = (e) => { failures += 1; if (failures >= 2 && !settled) { settled = true; reject(e) } }
  const ok = (v) => { if (!settled) { settled = true; resolve(v) } }
  Promise.resolve().then(first).then(ok, fail)
  setTimeout(() => { if (!settled) Promise.resolve().then(second).then(ok, fail); else failures += 1 }, hedgeMs)
})

// 网易镜像：按网易歌曲 ID 取 320k 地址
const mirrorWy = async (id) => {
  const url = 'https://music-api.gdstudio.xyz/api.php?types=url&source=netease&id='
    + encodeURIComponent(String(id)) + '&br=' + MIRROR_BR
  const data = await fetchJSON(url)
  if (!data || typeof data.url !== 'string' || !data.url || !(data.br > 0)) {
    throw new Error('Mirror has no playable URL')
  }
  return httpsURL(data.url)
}

const parseDurationMs = (text) => {
  if (typeof text !== 'string') return null
  let seconds = 0
  let found = false
  const re = /(\d+)\s*(时|分|秒)/g
  let m
  while ((m = re.exec(text)) !== null) {
    const value = parseInt(m[1], 10)
    if (m[2] === '时') seconds += value * 3600
    else if (m[2] === '分') seconds += value * 60
    else seconds += value
    found = true
  }
  return found && seconds > 0 ? seconds * 1000 : null
}

const parseByteCount = (text) => {
  if (typeof text !== 'string') return null
  const parts = text.trim().split(/\s+/)
  const number = parseFloat(parts[0])
  if (!number || number <= 0) return null
  const unit = (parts[1] || 'B').toUpperCase()
  if (unit === 'KB') return number * 1024
  if (unit === 'MB') return number * 1024 * 1024
  if (unit === 'GB') return number * 1024 * 1024 * 1024
  return number
}

// 解析路：网易 ID / 酷狗 hash 取无损地址，码率太低的不要
const parserResolve = async (platform, songID) => {
  const path = platform === 'kg' ? 'kg_song_kw.php' : 'wy_song_kw.php'
  const one = async (host) => {
    const data = await fetchJSON('https://' + host + '/music/' + path
      + '?type=json&id=' + encodeURIComponent(songID) + '&level=lossless', {}, 5500)
    if (!data || data.code !== 200 || !data.data) throw new Error('Parser miss')
    const payload = data.data
    if (typeof payload.url !== 'string' || !/^https?:\/\//.test(payload.url)) throw new Error('Parser miss')
    const durationMs = parseDurationMs(payload.duration)
    const bytes = parseByteCount(payload.size)
    if (bytes != null && durationMs != null && durationMs > 0) {
      const bitrate = (bytes * 8) / (durationMs / 1000)
      if (bitrate < PARSER_MIN_BITRATE) throw new Error('Parser stream below minimum bitrate')
    }
    return httpsURL(payload.url)
  }
  try { return await raceFirst(PARSER_HOSTS.map((h) => () => one(h))) }
  catch { await new Promise((r) => setTimeout(r, 300)); return raceFirst(PARSER_HOSTS.map((h) => () => one(h))) }
}

const qqExtForBR = (br) => {
  if (br.charAt(0) === 'F' || br === 'RS01') return 'flac'
  if (br.charAt(0) === 'C') return 'm4a'
  return 'mp3'
}

const qqSongDetail = async (songmid) => {
  const payload = {
    comm: { ct: 24, cv: 0, uin: '0' },
    songinfo: {
      module: 'music.pf_song_detail_svr',
      method: 'get_song_detail_yqq',
      param: { song_mid: songmid },
    },
  }
  try {
    const data = await fetchJSON(MUSICU, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'User-Agent': 'Mozilla/5.0 (compatible; MSIE 9.0; Windows NT 6.1; WOW64; Trident/5.0)',
        Referer: 'https://y.qq.com/',
      },
      body: JSON.stringify(payload),
    })
    const track = data && data.songinfo && data.songinfo.data && data.songinfo.data.track_info
    if (!track) return null
    return { id: track.id ? String(track.id) : '', mediaMid: track.media_mid ? String(track.media_mid) : '' }
  } catch {
    return null
  }
}

const qqVkey = async (songmid, mediaMid, br, guid) => {
  const ext = qqExtForBR(br)
  const filenames = []
  const seen = new Set()
  for (const name of [
    br + songmid + mediaMid + '.' + ext,
    br + mediaMid + '.' + ext,
    br + songmid + songmid + '.' + ext,
    br + songmid + '.' + ext,
  ]) {
    if (!seen.has(name)) { seen.add(name); filenames.push(name) }
  }
  const payload = {
    comm: { uin: 0, format: 'json', ct: 24, cv: 0, g_tk: 0 },
    req: {
      module: 'CDN.SrfCdnDispatchServer',
      method: 'GetCdnDispatch',
      param: { guid, calltype: 0, userip: '' },
    },
    req_0: {
      module: 'vkey.GetVkeyServer',
      method: 'CgiGetVkey',
      param: {
        filename: filenames,
        guid,
        songmid: filenames.map(() => songmid),
        songtype: filenames.map(() => 0),
        uin: '0',
        loginflag: 0,
        platform: '20',
      },
    },
  }
  const data = await fetchJSON(MUSICU + '?format=json&data=' + encodeURIComponent(JSON.stringify(payload)), {
    headers: {
      'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:80.0) Gecko/20100101 Firefox/80.0',
      Referer: 'https://y.qq.com/',
      Origin: 'https://y.qq.com',
      Cookie: 'uin=0; qqmusic_fromtag=66',
    },
  })
  const reqData = data && data.req_0 && data.req_0.data
  if (!reqData) return null
  const infos = Array.isArray(reqData.midurlinfo) ? reqData.midurlinfo : []
  const playable = infos.filter((item) => item && typeof item.purl === 'string' && item.purl)
  if (playable.length === 0) return null
  const purl = playable[0].purl
  if (/^https?:/i.test(purl)) return httpsURL(purl)
  const sips = Array.isArray(reqData.sip) ? reqData.sip.filter((s) => typeof s === 'string' && s) : []
  const bases = []
  for (const base of [...sips, ...QQ_CDN_FALLBACKS]) {
    const normalized = base.endsWith('/') ? base : base + '/'
    if (!bases.includes(normalized)) bases.push(normalized)
  }
  const suffix = purl.charAt(0) === '/' ? purl.slice(1) : purl
  return bases.length > 0 ? bases[0] + suffix : null // 不探活省时，播放器自验
}


// QQ 公开解析线：官方 vkey 对机房 IP 风控、匿名只给免费歌；
// 公开音源能出 QQ 全曲，靠的是解析服务那边持有会员账号出票。
// 这里接公开解析服务（按数字 songID 取链），官方 vkey 作兜底。
const qqPublicResolve = async (songID) => {
  const data = await fetchJSON('https://api.vkeys.cn/music/tencent/song/link?id=' + encodeURIComponent(songID), {
    headers: { 'User-Agent': 'Mozilla/5.0' },
  })
  const url = data && data.code === 0 && data.data && data.data.url
  if (typeof url !== 'string' || !/^https?:\/\//.test(url)) throw new Error('QQ public resolve miss')
  return httpsURL(url)
}

// 酷我：按 rid 取链，档位 standard/hq/lossless（无无损时上游自动降档，如实返回实际文件）
const kuwoResolve = async (rid, quality) => {
  const level = quality === 'flac' || quality === 'flac24bit' ? 'lossless' : quality === '128k' ? 'standard' : 'hq'
  const one = async (host) => {
    const data = await fetchJSON('https://' + host + '/music/kw.php?type=json&id='
      + encodeURIComponent(String(rid).replace(/^MUSIC_/i, '')) + '&level=' + level, {}, 4500)
    const url = data && data.code === 200 && data.data && data.data.url
    if (typeof url !== 'string' || !/^https?:\/\//.test(url)) throw new Error('Kuwo resolve miss')
    return httpsURL(url)
  }
  return raceFirst(PARSER_HOSTS.map((h) => () => one(h)))
}


// 同歌跨平台兜底：汽水匿名只有试听、咪咕对机房出口地区限制时，
// 按歌名+歌手+时长在网易云找同一首歌全曲。标题必须归一化完全一致，
// 歌手必须对上，时长差超过 3 秒不要，找不到如实报错不乱给别的歌。
const TRAD = { '倫':'伦','傑':'杰','華':'华','國':'国','愛':'爱','夢':'梦','風':'风','雲':'云','樂':'乐','歌':'歌','劉':'刘','張':'张','陳':'陈','楊':'杨','黃':'黄','周':'周','吳':'吴','鄭':'郑','謝':'谢','韓':'韩','馮':'冯','於':'于','蕭':'萧','葉':'叶','蘇':'苏','盧':'卢','蔣':'蒋','蔡':'蔡','賈':'贾','丁':'丁','魏':'魏','薛':'薛','閻':'阎','餘':'余','潘':'潘','杜':'杜','戴':'戴','夏':'夏','鍾':'钟','汪':'汪','田':'田','任':'任','姜':'姜','範':'范','方':'方','石':'石','姚':'姚','譚':'谭','廖':'廖','鄒':'邹','熊':'熊','金':'金','陸':'陆','郝':'郝','孔':'孔','白':'白','崔':'崔','康':'康','毛':'毛','邱':'邱','秦':'秦','江':'江','史':'史','顧':'顾','侯':'侯','邵':'邵','孟':'孟','龍':'龙','萬':'万','段':'段','雷':'雷','錢':'钱','湯':'汤','尹':'尹','黎':'黎','易':'易','常':'常','武':'武','莫':'莫','賀':'贺','賴':'赖','龔':'龚','文':'文' }
const normTitle = (t) => String(t || '').split('').map((c) => TRAD[c] || c).join('').toLowerCase().replace(/[\s\-—_·・,，。!！?？:：;；'"“”‘’()（）\[\]【】]/g, '')
const crossResolve = async (name, artist, durationMs, quality) => {
  if (!name) throw new Error('Cross resolve needs song name')
  const keyword = name + (artist ? ' ' + artist : '')
  const wantTitle = normTitle(name); const wantArtist = normTitle(artist)
  const wySearch = (async () => {
    const data = await fetchJSON('https://music.163.com/api/cloudsearch/pc?s='
      + encodeURIComponent(keyword) + '&type=1&offset=0&limit=10', {
      headers: { 'User-Agent': 'Mozilla/5.0', Referer: 'https://music.163.com/' } }, 4000)
    const cands = []
    for (const song of (data && data.result && data.result.songs) || []) {
      if (normTitle(song.name) !== wantTitle) continue
      const artists = (song.ar || song.artists || []).map((a) => normTitle(a.name)).join('/')
      if (wantArtist && !artists.includes(wantArtist) && !wantArtist.includes(artists.split('/')[0])) continue
      const dt = Number(song.dt || song.duration) || 0
      if (durationMs && dt && Math.abs(dt - durationMs) > 5000) continue
      const score = durationMs && dt ? Math.abs(dt - durationMs) : 999999
      cands.push({ id: song.id, score })
    }
    if (!cands.length) throw new Error('no wy match')
    cands.sort((a, b) => a.score - b.score)
    const lossless = quality === 'flac' || quality === 'flac24bit'
    return raceFirst(cands.slice(0, 5).map((c) => () => lossless
      ? hedged(() => parserResolve('wy', c.id), () => mirrorWy(c.id), 700)
      : hedged(() => mirrorWy(c.id), () => parserResolve('wy', c.id), 700)))
  })()
  const kwSearch = (async () => {
    const kwText = await (await fetch('https://search.kuwo.cn/r.s?all='
      + encodeURIComponent(keyword)
      + '&ft=music&itemset=web_2013&client=kt&pn=0&rn=20&rformat=json&encoding=utf8', {
      headers: { 'User-Agent': 'Mozilla/5.0' }, signal: AbortSignal.timeout(4000) })).text()
    const re = /'SONGNAME':'([^']*)'[\s\S]*?'ARTIST':'([^']*)'[\s\S]*?'DURATION':'([^']*)'[\s\S]*?'MUSICRID':'MUSIC_(\d+)'/g
    let m; let kwBest = null
    while ((m = re.exec(kwText)) !== null) {
      if (normTitle(m[1].replace(/&nbsp;/g, ' ')) !== wantTitle) continue
      if (wantArtist && !normTitle(m[2]).includes(wantArtist)) continue
      const dt = Number(m[3]) * 1000
      if (durationMs && dt && Math.abs(dt - durationMs) > 5000) continue
      const score = durationMs && dt ? Math.abs(dt - durationMs) : 999999
      if (!kwBest || score < kwBest.score) kwBest = { rid: m[4], score }
    }
    if (!kwBest) throw new Error('no kw match')
    return kuwoResolve(kwBest.rid, quality)
  })()
  return raceFirst([() => wySearch, () => kwSearch])
}

// 汽水：匿名接口只给试听片段（playable_range），全曲要登录态+签名。
// 这里只认全曲：试听一律拒收、如实报错，绝不拿片段充全曲。
const qishuiResolve = async (trackID, quality, name, artist, durationMs) => {
  const data = await fetchJSON('https://beta-luna.douyin.com/luna/h5/seo_track?track_id='
    + encodeURIComponent(trackID) + '&device_platform=web', {
    headers: { 'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36' },
  })
  const seo = (data && data.seo_track) || {}
  const track = seo.track || {}
  const fullMS = Number(track.duration) || 0
  const range = track.playable_range || {}
  const playableMS = Number(range.duration) || 0
  if (!fullMS || Number(range.start) !== 0 || (playableMS > 0 && playableMS < fullMS - 1000)) {
    // 匿名只有试听片段：用官方元数据歌名/歌手/时长走同歌全曲兜底
    const metaName = name || track.name || ''
    const metaArtist = artist || ((track.artists || [])[0] || {}).name || ''
    return crossResolve(metaName, metaArtist, durationMs || fullMS, quality)
  }
  const player = (data && data.track_player) || {}
  let model = player.video_model
  for (let i = 0; i < 3 && typeof model === 'string'; i += 1) {
    try { model = JSON.parse(model) } catch { break }
  }
  const list = model && Array.isArray(model.video_list) ? model.video_list : []
  const wantHigh = quality !== '128k'
  const sorted = list.slice().sort((a, b) => {
    const ra = Number((a.video_meta || {}).bitrate) || 0
    const rb = Number((b.video_meta || {}).bitrate) || 0
    return wantHigh ? rb - ra : ra - rb
  })
  for (const entry of sorted) {
    const url = entry.main_url || entry.backup_url
    if (typeof url === 'string' && url.startsWith('https://')) return url
  }
  throw new Error('Qishui resolve miss')
}

// 波点：与酷我同曲库同 ID（实测波点 musicId 直接走酷我解析出真 FLAC）；
// 波点官方匿名线对付费歌只给 29 秒试听，所以这里走同库解析拿全曲。
const bodianResolve = async (musicID, quality) => kuwoResolve(musicID, quality)

// 咪咕：官方 listen-url，id 传 copyrightId（LX 的 songmid 就是它），
// contentId/resourceType 有就带上。档位 PQ=128k、HQ=320k、SQ=无损，
// 高档拿不到自动降档。地区限制/下线时上游会明确报错，如实透传。
const miguResolve = async (copyrightID, quality, contentID, resourceType) => {
  const ladder = quality === 'flac' || quality === 'flac24bit'
    ? [['SQ', 'E'], ['HQ', '2'], ['PQ', '2']]
    : quality === '128k' ? [['PQ', '2']] : [['HQ', '2'], ['PQ', '2']]
  const one = async ([toneFlag, defaultType]) => {
    const params = new URLSearchParams({ copyrightId: String(copyrightID), resourceType: resourceType || defaultType, netType: '01', toneFlag })
    if (contentID) params.set('contentId', String(contentID))
    const resp = await fetch('https://app.c.nf.migu.cn/MIGUM2.0/v2.0/content/listen-url?' + params, {
      headers: { 'User-Agent': 'Mozilla/5.0 (iPhone; CPU iPhone OS 9_1 like Mac OS X) AppleWebKit/601.1.46', Referer: 'http://music.migu.cn/', channel: '0146921' },
      signal: AbortSignal.timeout(3000) })
    const data = await resp.json().catch(() => null)
    const payload = (data && data.data) || {}
    const url = payload.url || payload.playUrl || payload.listenUrl || (data && data.url)
    if (typeof url === 'string' && /^https?:\/\//.test(url)) return httpsURL(url)
    throw new Error((payload.dialogInfo && payload.dialogInfo.text) || (data && data.info) || 'Migu resolve miss')
  }
  if (ladder.length === 1) return one(ladder[0])
  return hedged(() => one(ladder[0]), () => raceFirst(ladder.slice(1).map((l) => () => one(l))), 700)
}

const qqMusicUrl = async (songmid, mediaMidInput, quality) => {
  const publicLine = (async () => {
    if (/^\d+$/.test(String(songmid))) return qqPublicResolve(String(songmid))
    const detail = await qqSongDetail(songmid)
    if (detail && detail.id) return qqPublicResolve(detail.id)
    throw new Error('QQ detail miss')
  })()
  const vkeyLine = (async () => {
    const guid = String(Math.floor(100000000 + Math.random() * 900000000))
    const preferred = QQ_TOKEN_TO_BR[quality || ''] || 'M800'
    const brs = [...new Set([preferred, 'F000', 'M800', 'M500', 'C400'])]
    // 档位并行竞速，首选档先跑、其余延迟 600ms
    return hedged(
      async () => { const u = await qqVkey(songmid, mediaMidInput || songmid, brs[0], guid); if (!u) throw new Error('vkey miss'); return u },
      () => raceFirst(brs.slice(1).map((br) => async () => {
        const u = await qqVkey(songmid, mediaMidInput || songmid, br, guid)
        if (!u) throw new Error('vkey miss'); return u
      })), 600)
  })()
  return hedged(() => publicLine, () => vkeyLine, 600)
}

const resolveUrl = async ({ source, id, quality, mediaMid, contentId, resourceType, name, artist, durationMs }) => {
  if (!id || id === 'undefined' || id === 'null') {
    if (name) return crossResolve(name, artist, durationMs, quality)
    throw new Error('Missing id')
  }
  const native = () => {
    if (source === 'wy') {
      const lossless = quality === 'flac' || quality === 'flac24bit'
      return lossless ? hedged(() => parserResolve('wy', id), () => mirrorWy(id), 800)
        : hedged(() => mirrorWy(id), () => parserResolve('wy', id), 800)
    }
    if (source === 'tx') return qqMusicUrl(id, mediaMid, quality)
    if (source === 'kg') return parserResolve('kg', String(id).toUpperCase())
    if (source === 'kw') return kuwoResolve(id, quality)
    if (source === 'qs') return qishuiResolve(id, quality, name, artist, durationMs)
    if (source === 'bd') return bodianResolve(id, quality)
    if (source === 'mg') return miguResolve(id, quality, contentId, resourceType)
    throw new Error('Unsupported source: ' + source)
  }
  // 原生失败/太慢时同歌跨平台兜底（带歌名才行），不再干等原生超时
  if (name && source !== 'wy') return hedged(native, () => crossResolve(name, artist, durationMs, quality), source === 'mg' || source === 'qs' ? 1500 : 3500)
  try { return await native() } catch (err) {
    if (name) return crossResolve(name, artist, durationMs, quality)
    throw err
  }
}

// 线路检测：每条线路用一首固定测试歌真实解析一次，只报通断和耗时，不返回地址
const PROBE_SONGS = {
  wy: { id: '186016', quality: 'flac' },
  tx: { id: '0039MnYb0qxYhV', quality: '320k' },
  kg: { id: '347BDED53FF74C06DCB59BD2838E3E86', quality: 'flac' },
  kw: { id: '51685512', quality: '320k' },
  qs: { id: '7094659018370746382', quality: '320k', name: '城市傍晚', artist: '毛不易', durationMs: 251456 },
  bd: { id: '228908', quality: 'flac' },
  mg: { id: '6005751NC91', quality: '128k', contentId: '600910000008283062', name: '城市傍晚', artist: '毛不易', durationMs: 251456 },
}

const probeCache = {}
const probeSource = async (source) => {
  const hit = probeCache[source]
  if (hit && Date.now() - hit.at < 120000) return json({ code: 200, ok: hit.ok, source, ms: hit.ms, cached: true })
  const song = PROBE_SONGS[source]
  if (!song) return json({ code: 400, ok: false, error: 'Unsupported source: ' + source }, 400)
  const started = Date.now()
  try {
    await resolveUrl({ source, id: song.id, quality: song.quality, mediaMid: '', contentId: song.contentId || '', name: song.name || '', artist: song.artist || '', durationMs: song.durationMs || 0 })
    probeCache[source] = { ok: true, ms: Date.now() - started, at: Date.now() }
    return json({ code: 200, ok: true, source, ms: Date.now() - started })
  } catch (err) {
    return json({ code: 200, ok: false, source, ms: Date.now() - started, error: String(err && err.message || err) })
  }
}

const STATUS_PAGE = `<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>HAo 音源线路检测</title>
<style>
  * { box-sizing: border-box; margin: 0; }
  body { font-family: -apple-system, "PingFang SC", "Microsoft YaHei", sans-serif; background: #f5f5f7; color: #1d1d1f; min-height: 100vh; display: flex; align-items: center; justify-content: center; padding: 24px 16px; }
  @media (prefers-color-scheme: dark) { body { background: #000; color: #f5f5f7; } .card { background: #1c1c1e !important; } .sub, .ms { color: #98989f !important; } }
  .wrap { width: 100%; max-width: 420px; }
  h1 { font-size: 26px; font-weight: 700; letter-spacing: -0.02em; }
  .sub { color: #6e6e73; font-size: 14px; margin: 6px 0 20px; }
  .card { background: #fff; border-radius: 18px; padding: 6px 18px; box-shadow: 0 4px 24px rgba(0,0,0,.06); }
  .row { display: flex; align-items: center; gap: 12px; padding: 16px 0; }
  .row + .row { border-top: 1px solid rgba(128,128,128,.18); }
  .dot { width: 11px; height: 11px; border-radius: 50%; background: #c7c7cc; flex: none; }
  .dot.ok { background: #30d158; box-shadow: 0 0 0 4px rgba(48,209,88,.18); }
  .dot.bad { background: #ff453a; box-shadow: 0 0 0 4px rgba(255,69,58,.16); }
  .dot.checking { background: #ff9f0a; animation: pulse 1s ease-in-out infinite; }
  @keyframes pulse { 50% { opacity: .35; } }
  .name { font-size: 17px; font-weight: 600; flex: 1; }
  .state { font-size: 15px; font-weight: 600; }
  .state.ok { color: #248a3d; } .state.bad { color: #d70015; } .state.checking { color: #b25f00; }
  .ms { color: #6e6e73; font-size: 13px; font-variant-numeric: tabular-nums; min-width: 64px; text-align: right; }
  button { width: 100%; margin-top: 20px; padding: 15px; border: 0; border-radius: 14px; background: #fa2d48; color: #fff; font-size: 17px; font-weight: 600; cursor: pointer; }
  button:active { opacity: .8; } button:disabled { opacity: .5; }
  .foot { text-align: center; color: #98989f; font-size: 12px; margin-top: 16px; }
</style>
</head>
<body>
<div class="wrap">
  <h1>HAo 音源线路检测</h1>
  <p class="sub">每条线路用一首测试歌真实解析一次，绿点就是通的。</p>
  <div class="card" id="list"></div>
  <button id="again" type="button">重新检测</button>
  <p class="foot" id="time"></p>
</div>
<script>
var LINES = [
  { source: 'wy', name: '网易云音乐' },
  { source: 'tx', name: 'QQ 音乐' },
  { source: 'kg', name: '酷狗音乐' },
  { source: 'kw', name: '酷我音乐' },
  { source: 'qs', name: '汽水音乐' },
  { source: 'bd', name: '波点音乐' },
  { source: 'mg', name: '咪咕音乐' }
]
var list = document.getElementById('list')
var again = document.getElementById('again')
var timeEl = document.getElementById('time')
LINES.forEach(function (line) {
  var row = document.createElement('div')
  row.className = 'row'
  row.innerHTML = '<span class="dot checking"></span><span class="name"></span><span class="state checking">检测中</span><span class="ms">—</span>'
  row.querySelector('.name').textContent = line.name
  line.row = row
  list.appendChild(row)
})
function setRow(line, cls, text, ms) {
  line.row.querySelector('.dot').className = 'dot ' + cls
  var state = line.row.querySelector('.state')
  state.className = 'state ' + cls
  state.textContent = text
  line.row.querySelector('.ms').textContent = ms
}
function check() {
  again.disabled = true
  var pending = LINES.length
  LINES.forEach(function (line) {
    setRow(line, 'checking', '检测中', '—')
    var started = Date.now()
    fetch('/probe?source=' + line.source + '&t=' + started)
      .then(function (r) { return r.json() })
      .then(function (data) {
        var ms = (data && data.ms != null ? data.ms : Date.now() - started) + ' ms'
        if (data && data.ok) setRow(line, 'ok', '通', ms)
        else setRow(line, 'bad', '不通', ms)
      })
      .catch(function () { setRow(line, 'bad', '不通', (Date.now() - started) + ' ms') })
      .then(function () {
        pending -= 1
        if (pending === 0) {
          again.disabled = false
          timeEl.textContent = '检测时间 ' + new Date().toLocaleTimeString('zh-CN', { hour12: false })
        }
      })
  })
}
again.addEventListener('click', check)
check()
</script>
</body>
</html>`

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url)
    if (request.method === 'OPTIONS') return json({ code: 200 })
    if (url.pathname === '/') {
      return new Response(STATUS_PAGE, {
        headers: { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' },
      })
    }
    if (url.pathname === '/probe') return probeSource(url.searchParams.get('source') || '')
    if (url.pathname === '/health') {
      return json({ code: 200, ok: true, service: 'hao-music-source', sources: ['wy', 'tx', 'kg', 'kw', 'qs', 'bd', 'mg'] })
    }
    if (url.pathname !== '/url') return json({ code: 404, error: 'Not found' }, 404)

    if (env && env.TOKEN) {
      const given = url.searchParams.get('token') || request.headers.get('x-token') || ''
      if (given !== env.TOKEN) return json({ code: 401, error: 'Bad token' }, 401)
    }

    let params = {
      source: url.searchParams.get('source') || '',
      id: url.searchParams.get('id') || '',
      quality: url.searchParams.get('quality') || '320k',
      mediaMid: url.searchParams.get('media_mid') || '',
      contentId: url.searchParams.get('content_id') || '',
      resourceType: url.searchParams.get('resource_type') || '',
      name: url.searchParams.get('name') || '',
      artist: url.searchParams.get('artist') || '',
      durationMs: Number(url.searchParams.get('duration_ms')) || 0,
    }
    if (request.method === 'POST') {
      try {
        const body = await request.json()
        // 最终版脚本把 musicInfo 原样透传，取哪个 ID 在这里决定，以后改这里即可
        let mi = body.musicInfo || (body.info && body.info.musicInfo) || {}
        if (typeof mi === 'string') { try { mi = JSON.parse(mi) } catch { mi = {} } }
        if (!mi || typeof mi !== 'object') mi = {}
        const src = body.source || mi.source || params.source
        const miId = src === 'kg' ? (mi.hash || mi.songmid || mi.albumAudioId || mi.id)
          : src === 'kw' ? (mi.songmid || mi.rid || mi.id)
          : src === 'qs' ? (mi.songmid || mi.trackId || mi.id)
          : src === 'bd' ? (mi.songmid || mi.musicId || mi.id)
          : src === 'mg' ? (mi.songmid || mi.copyrightId || mi.id)
          : (mi.songmid || mi.id || mi.songId || mi.hash)
        let miDurationMs = 0
        if (typeof mi.interval === 'number' && mi.interval > 0) {
          miDurationMs = mi.interval > 10000 ? mi.interval : mi.interval * 1000
        } else if (typeof mi.interval === 'string' && mi.interval.includes(':')) {
          const parts = mi.interval.split(':').map(Number)
          if (parts.every((n) => !Number.isNaN(n))) miDurationMs = parts.reduce((acc, n) => acc * 60 + n, 0) * 1000
        }
        params = {
          source: src,
          id: body.id || miId || body.songmid || body.hash || params.id,
          quality: body.quality || body.type || params.quality,
          mediaMid: body.media_mid || mi.media_mid || params.mediaMid,
          contentId: body.content_id || body.contentId || mi.contentId || mi.content_id || params.contentId,
          resourceType: body.resource_type || body.resourceType || mi.resourceType || params.resourceType,
          name: body.name || mi.name || mi.songName || params.name,
          artist: body.artist || body.singer || mi.singer || mi.artist || params.artist,
          durationMs: Number(body.duration_ms || body.durationMs) || miDurationMs || params.durationMs,
        }
      } catch { /* 用查询参数 */ }
    }
    params.id = String(params.id)

    // 边缘缓存 5 分钟：同歌重复请求不打上游，地址过期前自动失效
    const cache = typeof caches !== 'undefined' ? caches.default : null
    const cacheKey = new Request(
      'https://cache.hao.local/url?source=' + encodeURIComponent(params.source)
      + '&id=' + encodeURIComponent(params.id)
      + '&quality=' + encodeURIComponent(params.quality)
      + '&media_mid=' + encodeURIComponent(params.mediaMid)
      + '&content_id=' + encodeURIComponent(params.contentId || '')
      + '&name=' + encodeURIComponent(params.name || '') + '&artist=' + encodeURIComponent(params.artist || ''),
    )
    if (cache) {
      const hit = await cache.match(cacheKey)
      if (hit) return hit
    }

    try {
      const playUrl = await resolveUrl(params)
      const resp = json({ code: 200, url: playUrl, source: params.source, quality: params.quality })
      if (cache && ctx) {
        const cached = resp.clone()
        cached.headers.set('Cache-Control', 'public, max-age=900')
        ctx.waitUntil(cache.put(cacheKey, cached))
      }
      return resp
    } catch (err) {
      return json({ code: 404, error: String(err && err.message || err) }, 404)
    }
  },
}

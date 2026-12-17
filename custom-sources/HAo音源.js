/*
 * @name HAo音源
 * @version 1.0.0
 * @author HAo Music
 * @description HAo Music 自建聚合音源：网易走镜像（320k）+ 解析（无损）双路，QQ 走 vkey，酷狗走 tracker + 解析兜底。一个文件导进 music 就能用。
 * @homepage https://github.com/lauranthao/HAoMusic
 */
'use strict'

const req = (url, options) => new Promise((resolve, reject) => {
  lx.request(url, options || {}, (err, resp, body) => {
    if (err) return reject(err)
    resolve({ status: resp.statusCode, headers: resp.headers || {}, body })
  })
})

// ---------------------------------------------------------------------------
// 网易镜像：pyncmd 镜像，按网易歌曲 ID 取 320k 播放地址。
// ---------------------------------------------------------------------------
const MIRROR_BR = 320

const mirrorWy = async (id) => {
  const url = 'https://music-api.gdstudio.xyz/api.php?types=url&source=netease&id='
    + encodeURIComponent(String(id)) + '&br=' + MIRROR_BR
  const { body } = await req(url, { timeout: 8000 })
  const data = typeof body === 'string' ? JSON.parse(body) : body
  if (!data || typeof data.url !== 'string' || !data.url || !(data.br > 0)) {
    throw new Error('Mirror has no playable URL for ' + id)
  }
  return data.url.replace(/^http:\/\//i, 'https://')
}

// ---------------------------------------------------------------------------
// 解析音源：haitangw 解析，按网易歌曲 ID 或酷狗 hash 取无损播放地址。
// ---------------------------------------------------------------------------
const PARSER_HOSTS = ['music.haitangw.cc', 'musicapi.haitangw.net']
const PARSER_MIN_BITRATE = 96000

// "4分29秒" / "1时2分3秒" -> 毫秒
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

// "52.83 MB" -> 字节数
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

const parserResolve = async (platform, songID) => {
  const path = platform === 'kg' ? 'kg_song_kw.php' : 'wy_song_kw.php'
  let lastError = null
  for (const host of PARSER_HOSTS) {
    const url = 'https://' + host + '/music/' + path
      + '?type=json&id=' + encodeURIComponent(songID) + '&level=lossless'
    let data
    try {
      const { body } = await req(url, { timeout: 8000 })
      data = typeof body === 'string' ? JSON.parse(body) : body
    } catch (err) {
      lastError = err
      continue
    }
    if (!data || data.code !== 200 || !data.data) throw new Error('Parser miss for ' + songID)
    const payload = data.data
    const stream = typeof payload.url === 'string' && payload.url ? payload.url : null
    if (!stream) throw new Error('Parser miss for ' + songID)
    const durationMs = parseDurationMs(payload.duration)
    const bytes = parseByteCount(payload.size)
    if (bytes != null && durationMs != null && durationMs > 0) {
      const bitrate = (bytes * 8) / (durationMs / 1000)
      if (bitrate < PARSER_MIN_BITRATE) throw new Error('Parser stream below minimum bitrate')
    }
    return stream.replace(/^http:\/\//i, 'https://')
  }
  throw lastError || new Error('Parser request failed')
}

// ---------------------------------------------------------------------------
// QQ：vkey 流程，按 QQ songmid 取播放地址；未登录时部分歌曲取不到地址。
// ---------------------------------------------------------------------------
const MUSICU = 'https://u.y.qq.com/cgi-bin/musicu.fcg'
const QQ_CDN_FALLBACKS = [
  'https://isure.stream.qqmusic.qq.com/',
  'https://dl.stream.qqmusic.qq.com/',
  'https://ws.stream.qqmusic.qq.com/',
  'https://streamoc.music.tc.qq.com/',
]
// vkey 与 guid 强相关：脚本加载时生成一个 9 位数字 guid，整次会话复用。
const QQ_GUID = String(Math.floor(100000000 + Math.random() * 900000000))

const QQ_TOKEN_TO_BR = { '128k': 'M500', '320k': 'M800', flac: 'F000', flac24bit: 'RS01' }

const qqExtForBR = (br) => {
  if (br.charAt(0) === 'F' || br === 'RS01') return 'flac'
  if (br.charAt(0) === 'C') return 'm4a'
  return 'mp3'
}

// 详情补 media_mid（搜索常不返回它，独家 VIP 歌的 media_mid 又常与 songmid 不同）。
const qqSongDetailMediaMid = async (songmid) => {
  const payload = {
    comm: { ct: 24, cv: 0, uin: '0' },
    songinfo: {
      module: 'music.pf_song_detail_svr',
      method: 'get_song_detail_yqq',
      param: { song_mid: songmid },
    },
  }
  try {
    const { body } = await req(MUSICU, {
      method: 'post',
      timeout: 5000,
      headers: {
        'Content-Type': 'application/json',
        'User-Agent': 'Mozilla/5.0 (compatible; MSIE 9.0; Windows NT 6.1; WOW64; Trident/5.0)',
        Referer: 'https://y.qq.com/',
      },
      body: JSON.stringify(payload),
    })
    const data = typeof body === 'string' ? JSON.parse(body) : body
    const track = data && data.songinfo && data.songinfo.data && data.songinfo.data.track_info
    return track && track.media_mid ? String(track.media_mid) : null
  } catch (err) {
    return null
  }
}

const qqVkey = async (songmid, mediaMid, br) => {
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
      param: { guid: QQ_GUID, calltype: 0, userip: '' },
    },
    req_0: {
      module: 'vkey.GetVkeyServer',
      method: 'CgiGetVkey',
      param: {
        filename: filenames,
        guid: QQ_GUID,
        songmid: filenames.map(() => songmid),
        songtype: filenames.map(() => 0),
        uin: '0',
        loginflag: 0,
        platform: '20',
      },
    },
  }
  const url = MUSICU + '?format=json&data=' + encodeURIComponent(JSON.stringify(payload))
  const { body } = await req(url, {
    timeout: 5000,
    headers: {
      'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:80.0) Gecko/20100101 Firefox/80.0',
      Referer: 'https://y.qq.com/',
      Origin: 'https://y.qq.com',
      Cookie: 'uin=0; qqmusic_fromtag=66',
    },
  })
  const data = typeof body === 'string' ? JSON.parse(body) : body
  const reqData = data && data.req_0 && data.req_0.data
  if (!reqData) return null
  const infos = Array.isArray(reqData.midurlinfo) ? reqData.midurlinfo : []
  const playable = infos.filter((item) => item && typeof item.purl === 'string' && item.purl)
  if (playable.length === 0) return null
  const sips = Array.isArray(reqData.sip) ? reqData.sip.filter((s) => typeof s === 'string' && s) : []
  const purl = playable[0].purl
  if (/^https?:/i.test(purl)) return { address: purl, bases: [] }
  const suffix = purl.charAt(0) === '/' ? purl.slice(1) : purl
  const bases = []
  for (const base of [...sips, ...QQ_CDN_FALLBACKS]) {
    const normalized = base.endsWith('/') ? base : base + '/'
    if (!bases.includes(normalized)) bases.push(normalized)
  }
  return { address: null, bases, suffix }
}

// 用 Range 请求确认一个候选地址真能出音频；确认不了就交给 app 再验。
const qqProbe = async (address) => {
  try {
    const { status, headers } = await req(address, {
      timeout: 2500,
      headers: { Range: 'bytes=0-1' },
    })
    if (status !== 200 && status !== 206) return false
    const type = String(headers['content-type'] || headers['Content-Type'] || '')
    return !/text\/html|application\/json/i.test(type)
  } catch (err) {
    return false
  }
}

const qqMusicUrl = async (musicInfo, type) => {
  const songmid = musicInfo.songmid ? String(musicInfo.songmid) : null
  if (!songmid) throw new Error('Missing songmid')
  let mediaMid = musicInfo.media_mid ? String(musicInfo.media_mid) : null
  if (!mediaMid) mediaMid = (await qqSongDetailMediaMid(songmid)) || songmid

  const preferred = QQ_TOKEN_TO_BR[type || ''] || 'M800'
  const brs = []
  for (const br of [preferred, 'F000', 'M800', 'M500', 'C400']) {
    if (!brs.includes(br)) brs.push(br)
  }
  for (const br of brs) {
    let result = null
    try {
      result = await qqVkey(songmid, mediaMid, br)
    } catch (err) {
      result = null
    }
    if (!result) continue
    if (result.address) return result.address
    const candidates = result.bases.slice(0, 4).map((base) => base + result.suffix)
    for (const candidate of candidates.slice(0, 3)) {
      if (await qqProbe(candidate)) return candidate
    }
    // 没有一个节点确认可播：把第一个候选交给 app 的 Range 校验再定。
    if (candidates.length > 0) return candidates[0]
  }
  throw new Error('QQ vkey has no playable URL for ' + songmid)
}

// ---------------------------------------------------------------------------
// 酷狗：tracker 流程，按酷狗 hash 取播放地址。
// ---------------------------------------------------------------------------
const kgTracker = async (musicInfo) => {
  const hash = musicInfo.hash ? String(musicInfo.hash) : null
  if (!hash) throw new Error('Missing hash')
  const albumID = musicInfo.album_id != null ? String(musicInfo.album_id) : ''
  const key = lx.utils.crypto.md5(hash + 'kgcloudv2')
  const url = 'https://trackercdn.kugou.com/i/v2/?key=' + key
    + '&hash=' + encodeURIComponent(hash)
    + '&appid=1005&pid=2&cmd=25&behavior=play&album_id=' + encodeURIComponent(albumID)
  const { body } = await req(url, { timeout: 8000 })
  const data = typeof body === 'string' ? JSON.parse(body) : body
  const urls = data && Array.isArray(data.url) ? data.url : []
  const first = urls.find((u) => typeof u === 'string' && u)
  if (!first) throw new Error('Kugou tracker has no playable URL for ' + hash)
  return first.replace(/^http:\/\//i, 'https://')
}

// ---------------------------------------------------------------------------
// 注册与分发
// ---------------------------------------------------------------------------
lx.send(lx.EVENT_NAMES.inited, {
  sources: {
    wy: {
      type: 'music',
      name: 'HAo音源',
      actions: ['musicUrl'],
      qualitys: ['128k', '320k', 'flac'],
    },
    tx: {
      type: 'music',
      name: 'HAo音源',
      actions: ['musicUrl'],
      qualitys: ['128k', '320k', 'flac', 'flac24bit'],
    },
    kg: {
      type: 'music',
      name: 'HAo音源',
      actions: ['musicUrl'],
      qualitys: ['128k', '320k', 'flac', 'flac24bit'],
    },
  },
})

lx.on(lx.EVENT_NAMES.request, async ({ source, action, info }) => {
  if (action !== 'musicUrl') throw new Error('Unsupported action: ' + action)
  const musicInfo = (info && info.musicInfo) || {}
  const type = (info && info.type) || ''
  if (source === 'wy') {
    if (!musicInfo.songmid) throw new Error('Missing songmid')
    const id = String(musicInfo.songmid)
    // 要无损先走解析（无损），不行再回镜像（320k）；要别的档先走镜像，
    // 镜像没拿到再走解析兜底。
    const first = (type === 'flac' || type === 'flac24bit') ? 'parser' : 'mirror'
    const order = first === 'parser'
      ? [() => parserResolve('wy', id), () => mirrorWy(id)]
      : [() => mirrorWy(id), () => parserResolve('wy', id)]
    let lastError = null
    for (const attempt of order) {
      try {
        return await attempt()
      } catch (err) {
        lastError = err
      }
    }
    throw lastError || new Error('No playable URL for ' + id)
  }
  if (source === 'tx') {
    return qqMusicUrl(musicInfo, type)
  }
  if (source === 'kg') {
    if (!musicInfo.hash) throw new Error('Missing hash')
    try {
      return await kgTracker(musicInfo)
    } catch (err) {
      return parserResolve('kg', String(musicInfo.hash).toUpperCase())
    }
  }
  throw new Error('Unsupported source: ' + source)
})

/*
 * @name QQ音乐
 * @version 1.0.0
 * @author HAo Music
 * @description 原 HAo Music 内置的 QQ 音源（vkey 流程），按 QQ songmid 取播放地址；未登录时部分歌曲取不到地址。
 * @homepage https://github.com/lauranthao/HAoMusic
 */
'use strict'

const MUSICU = 'https://u.y.qq.com/cgi-bin/musicu.fcg'
const CDN_FALLBACKS = [
  'https://isure.stream.qqmusic.qq.com/',
  'https://dl.stream.qqmusic.qq.com/',
  'https://ws.stream.qqmusic.qq.com/',
  'https://streamoc.music.tc.qq.com/',
]
// vkey 与 guid 强相关：脚本加载时生成一个 9 位数字 guid，整次会话复用。
const GUID = String(Math.floor(100000000 + Math.random() * 900000000))

const TOKEN_TO_BR = { '128k': 'M500', '320k': 'M800', flac: 'F000', flac24bit: 'RS01' }

const req = (url, options) => new Promise((resolve, reject) => {
  lx.request(url, options || {}, (err, resp, body) => {
    if (err) return reject(err)
    resolve({ status: resp.statusCode, headers: resp.headers || {}, body })
  })
})

const extForBR = (br) => {
  if (br.charAt(0) === 'F' || br === 'RS01') return 'flac'
  if (br.charAt(0) === 'C') return 'm4a'
  return 'mp3'
}

// 详情补 media_mid（搜索常不返回它，独家 VIP 歌的 media_mid 又常与 songmid 不同）。
const songDetailMediaMid = async (songmid) => {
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

const vkey = async (songmid, mediaMid, br) => {
  const ext = extForBR(br)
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
      param: { guid: GUID, calltype: 0, userip: '' },
    },
    req_0: {
      module: 'vkey.GetVkeyServer',
      method: 'CgiGetVkey',
      param: {
        filename: filenames,
        guid: GUID,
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
  for (const base of [...sips, ...CDN_FALLBACKS]) {
    const normalized = base.endsWith('/') ? base : base + '/'
    if (!bases.includes(normalized)) bases.push(normalized)
  }
  return { address: null, bases, suffix }
}

// 用 Range 请求确认一个候选地址真能出音频；确认不了就交给 app 再验。
const probe = async (address) => {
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

lx.send(lx.EVENT_NAMES.inited, {
  sources: {
    tx: {
      type: 'music',
      name: 'QQ音乐',
      actions: ['musicUrl'],
      qualitys: ['128k', '320k', 'flac', 'flac24bit'],
    },
  },
})

lx.on(lx.EVENT_NAMES.request, async ({ source, action, info }) => {
  if (action !== 'musicUrl') throw new Error('Unsupported action: ' + action)
  if (source !== 'tx') throw new Error('Unsupported source: ' + source)
  const musicInfo = (info && info.musicInfo) || {}
  const songmid = musicInfo.songmid ? String(musicInfo.songmid) : null
  if (!songmid) throw new Error('Missing songmid')
  let mediaMid = musicInfo.media_mid ? String(musicInfo.media_mid) : null
  if (!mediaMid) mediaMid = (await songDetailMediaMid(songmid)) || songmid

  const preferred = TOKEN_TO_BR[(info && info.type) || ''] || 'M800'
  const brs = []
  for (const br of [preferred, 'F000', 'M800', 'M500', 'C400']) {
    if (!brs.includes(br)) brs.push(br)
  }
  for (const br of brs) {
    let result = null
    try {
      result = await vkey(songmid, mediaMid, br)
    } catch (err) {
      result = null
    }
    if (!result) continue
    if (result.address) return result.address
    const candidates = result.bases.slice(0, 4).map((base) => base + result.suffix)
    for (const candidate of candidates.slice(0, 3)) {
      if (await probe(candidate)) return candidate
    }
    // 没有一个节点确认可播：把第一个候选交给 app 的 Range 校验再定。
    if (candidates.length > 0) return candidates[0]
  }
  throw new Error('QQ vkey has no playable URL for ' + songmid)
})

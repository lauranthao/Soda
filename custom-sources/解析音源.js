/*
 * @name 解析音源
 * @version 1.0.0
 * @author HAo Music
 * @description 原 HAo Music 内置的解析音源（haitangw），按网易歌曲 ID 或酷狗 hash 取无损播放地址。
 * @homepage https://github.com/lauranthao/HAoMusic
 */
'use strict'

const HOSTS = ['music.haitangw.cc', 'musicapi.haitangw.net']
const MIN_BITRATE = 96000

const req = (url, options) => new Promise((resolve, reject) => {
  lx.request(url, options || {}, (err, resp, body) => {
    if (err) return reject(err)
    resolve({ status: resp.statusCode, body })
  })
})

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

const resolveOne = async (platform, songID) => {
  const path = platform === 'kg' ? 'kg_song_kw.php' : 'wy_song_kw.php'
  let lastError = null
  for (const host of HOSTS) {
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
      if (bitrate < MIN_BITRATE) throw new Error('Parser stream below minimum bitrate')
    }
    return stream.replace(/^http:\/\//i, 'https://')
  }
  throw lastError || new Error('Parser request failed')
}

lx.send(lx.EVENT_NAMES.inited, {
  sources: {
    wy: {
      type: 'music',
      name: '解析音源',
      actions: ['musicUrl'],
      qualitys: ['flac'],
    },
    kg: {
      type: 'music',
      name: '解析音源',
      actions: ['musicUrl'],
      qualitys: ['flac'],
    },
  },
})

lx.on(lx.EVENT_NAMES.request, async ({ source, action, info }) => {
  if (action !== 'musicUrl') throw new Error('Unsupported action: ' + action)
  const musicInfo = (info && info.musicInfo) || {}
  if (source === 'wy') {
    if (!musicInfo.songmid) throw new Error('Missing songmid')
    return resolveOne('wy', String(musicInfo.songmid))
  }
  if (source === 'kg') {
    if (!musicInfo.hash) throw new Error('Missing hash')
    return resolveOne('kg', String(musicInfo.hash).toUpperCase())
  }
  throw new Error('Unsupported source: ' + source)
})

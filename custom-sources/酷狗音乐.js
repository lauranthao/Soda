/*
 * @name 酷狗音乐
 * @version 1.0.0
 * @author HAo Music
 * @description 原 HAo Music 内置的酷狗音源（tracker 流程），按酷狗 hash 取播放地址。
 * @homepage https://github.com/lauranthao/HAoMusic
 */
'use strict'

const req = (url, options) => new Promise((resolve, reject) => {
  lx.request(url, options || {}, (err, resp, body) => {
    if (err) return reject(err)
    resolve({ status: resp.statusCode, body })
  })
})

lx.send(lx.EVENT_NAMES.inited, {
  sources: {
    kg: {
      type: 'music',
      name: '酷狗音乐',
      actions: ['musicUrl'],
      qualitys: ['128k', '320k', 'flac', 'flac24bit'],
    },
  },
})

lx.on(lx.EVENT_NAMES.request, async ({ source, action, info }) => {
  if (action !== 'musicUrl') throw new Error('Unsupported action: ' + action)
  if (source !== 'kg') throw new Error('Unsupported source: ' + source)
  const musicInfo = (info && info.musicInfo) || {}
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
})

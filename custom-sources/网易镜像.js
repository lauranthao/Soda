/*
 * @name 网易镜像
 * @version 1.0.0
 * @author HAo Music
 * @description 原 HAo Music 内置的网易镜像音源（pyncmd 镜像），按网易歌曲 ID 取 320k 播放地址。
 * @homepage https://github.com/lauranthao/HAoMusic
 */
'use strict'

const BR = 320

const req = (url, options) => new Promise((resolve, reject) => {
  lx.request(url, options || {}, (err, resp, body) => {
    if (err) return reject(err)
    resolve({ status: resp.statusCode, body })
  })
})

lx.send(lx.EVENT_NAMES.inited, {
  sources: {
    wy: {
      type: 'music',
      name: '网易镜像',
      actions: ['musicUrl'],
      qualitys: ['320k'],
    },
  },
})

lx.on(lx.EVENT_NAMES.request, async ({ source, action, info }) => {
  if (action !== 'musicUrl') throw new Error('Unsupported action: ' + action)
  if (source !== 'wy') throw new Error('Unsupported source: ' + source)
  const id = info && info.musicInfo && info.musicInfo.songmid
  if (!id) throw new Error('Missing songmid')
  const url = 'https://music-api.gdstudio.xyz/api.php?types=url&source=netease&id='
    + encodeURIComponent(String(id)) + '&br=' + BR
  const { body } = await req(url, { timeout: 8000 })
  const data = typeof body === 'string' ? JSON.parse(body) : body
  if (!data || typeof data.url !== 'string' || !data.url || !(data.br > 0)) {
    throw new Error('Mirror has no playable URL for ' + id)
  }
  return data.url.replace(/^http:\/\//i, 'https://')
})

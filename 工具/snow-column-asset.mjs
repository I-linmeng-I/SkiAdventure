// 生成 assets/snow-column.png：一块「雪渐变 + 纯冰色」的合并图（24×1500，不透明）。
//
// 这一张图就是每列的那块板（见 技术文档/地形渲染.md §四）：
//   · 顶部约 1000px：纯白 → 冰色，渐变沿法向慢慢走完（曲线见下面的 STOPS 表）
//   · 其余 (boardLen - 这段)：纯冰色，保证板末端永远在屏外
// 真机上这块图由美术在素材库里拼成「素材组」；这里生成的是同一套尺寸/配色的占位图，
// 供网页测试台使用（模拟器只能加载官方图库 id，所以要么种进它的图片缓存，要么直接看 assets/）。
//
// 用法：
//   node 工具/snow-column-asset.mjs                # 只生成 assets/snow-column.png
//   node 工具/snow-column-asset.mjs --install 112001   # 同时种进模拟器图片缓存，占住该 id
//
// 种缓存 = 把 PNG 写成 %LOCALAPPDATA%\beyond-simulator\images\sprite-v1\<sourceHash>\<id>.png，
// 模拟器 106095/106096 就是这么做的（见 LuaUI/sim-workspace/README.md 与 studio/host/asset-cache.js）。

import { writeFileSync, mkdirSync, copyFileSync } from 'node:fs'
import { createHash } from 'node:crypto'
import { deflateSync } from 'node:zlib'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const OUT = join(ROOT, 'assets', 'snow-column.png')

// 与 WorldConfig.lua 的 boardWidth / boardLen 保持一致
const W = 24
const H = 1500

// 雪→冰的配色曲线（离板顶边的法向距离 px → 颜色）。
// 来源：从用户给的原游戏截图逐列找雪面、按「屏宽百分比 → 1600px 画布」换算后取平均（1124px 宽截图，
// 260~1100 列共 680 个采样点；角色区域已剔除）。前 ~80px 是纯白，之后一路缓慢过渡，
// 到 ~440px 是 #A2C6D2，到 ~1000px 才是 #7397A9 —— 就是原游戏那种「大片白、深处才泛蓝灰」的观感。
const STOPS = [
  [0, 0xffffff], [40, 0xfbfbfe], [80, 0xf3f7fa], [115, 0xeaf1f6], [145, 0xe3edf3],
  [185, 0xd8e6ed], [230, 0xcde0e7], [270, 0xc2d9e2], [315, 0xb7d2de], [355, 0xacccd9],
  [400, 0xa3c6d3], [445, 0xa2c6d2], [485, 0xa1c4d1], [540, 0x9cbfcc], [600, 0x99bcca],
  [655, 0x94b7c6], [712, 0x8eb2c0], [770, 0x88adbc], [826, 0x83a9b9], [883, 0x7fa3b3],
  [940, 0x789dad], [1000, 0x7397a9], [1100, 0x6f93a5], [H, 0x6f93a5]
]

function colorAt(depth) {
  let i = 0
  while (i < STOPS.length - 2 && STOPS[i + 1][0] < depth) i++
  const [d0, c0] = STOPS[i]
  const [d1, c1] = STOPS[i + 1]
  const t = d1 === d0 ? 0 : Math.min(1, Math.max(0, (depth - d0) / (d1 - d0)))
  const ch = (shift) => {
    const a = (c0 >> shift) & 0xff
    const b = (c1 >> shift) & 0xff
    return Math.round(a + (b - a) * t)
  }
  return [ch(16), ch(8), ch(0)]
}

const CRC_TABLE = (() => {
  const t = new Uint32Array(256)
  for (let n = 0; n < 256; n++) {
    let c = n
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1
    t[n] = c >>> 0
  }
  return t
})()
function crc32(buf) {
  let c = 0xffffffff
  for (let i = 0; i < buf.length; i++) c = CRC_TABLE[(c ^ buf[i]) & 0xff] ^ (c >>> 8)
  return (c ^ 0xffffffff) >>> 0
}
function chunk(type, data) {
  const len = Buffer.alloc(4)
  len.writeUInt32BE(data.length)
  const body = Buffer.concat([Buffer.from(type, 'ascii'), data])
  const crc = Buffer.alloc(4)
  crc.writeUInt32BE(crc32(body))
  return Buffer.concat([len, body, crc])
}

function buildPng() {
  const raw = Buffer.alloc(H * (1 + W * 4))
  for (let y = 0; y < H; y++) {
    const o = y * (1 + W * 4)
    raw[o] = 0 // filter: none
    const [r, g, b] = colorAt(y)
    for (let x = 0; x < W; x++) {
      const p = o + 1 + x * 4
      raw[p] = r; raw[p + 1] = g; raw[p + 2] = b; raw[p + 3] = 255
    }
  }
  const ihdr = Buffer.alloc(13)
  ihdr.writeUInt32BE(W, 0)
  ihdr.writeUInt32BE(H, 4)
  ihdr[8] = 8   // bit depth
  ihdr[9] = 6   // RGBA
  return Buffer.concat([
    Buffer.from('89504e470d0a1a0a', 'hex'),
    chunk('IHDR', ihdr),
    chunk('IDAT', deflateSync(raw, { level: 9 })),
    chunk('IEND', Buffer.alloc(0)),
  ])
}

const png = buildPng()
writeFileSync(OUT, png)
console.log(`写出 ${OUT}（${W}×${H}，雪→冰渐变到 ~1000px 后转纯色，${png.length} 字节）`)

// --install <imageId>：种进模拟器图片缓存（可选，只影响本地测试台）
const i = process.argv.indexOf('--install')
if (i >= 0) {
  const id = process.argv[i + 1]
  if (!/^\d+$/.test(id || '')) {
    console.error('--install 需要一个图片 id，例如 --install 112001')
    process.exit(2)
  }
  const source = await fetchSource()
  const dir = simImageDir(source)
  mkdirSync(dir, { recursive: true })
  copyFileSync(OUT, join(dir, `${id}.png`))
  writeFileSync(join(simBorderDir(source), `${id}.json`), 'null') // 无九宫格信息
  console.log(`已种进模拟器缓存：${id}.png → ${dir}`)
}

// 模拟器缓存目录 = <LOCALAPPDATA>/beyond-simulator/images/{sprite,border}-v1/<sha256(图片源).slice(0,12)>
async function fetchSource() {
  return 'https://oss.070077.xyz/images/'
}
function assetRoot() {
  const base = process.platform === 'win32'
    ? (process.env.LOCALAPPDATA || join(process.env.USERPROFILE || '.', 'AppData', 'Local'))
    : process.platform === 'darwin'
      ? join(process.env.HOME || '.', 'Library', 'Caches')
      : (process.env.XDG_CACHE_HOME || join(process.env.HOME || '.', '.cache'))
  return join(base, 'beyond-simulator', 'images')
}
function simImageDir(source) {
  const h = createHash('sha256').update(source).digest('hex').slice(0, 12)
  return join(assetRoot(), 'sprite-v1', h)
}
function simBorderDir(source) {
  const h = createHash('sha256').update(source).digest('hex').slice(0, 12)
  return join(assetRoot(), 'border-v1', h)
}


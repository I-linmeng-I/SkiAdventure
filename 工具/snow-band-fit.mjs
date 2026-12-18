// 雪板几何求解：算出「整列要沿法向多长」与「板要切向多宽」这两个不能拍脑袋的数。
//
// 做法：
//   1. 用 fengari 把真 LuaUI/WorldConfig.lua 的地形高度函数搬进 JS（同 工具/terrain-check.mjs 的用法）
//   2. 按渲染编排.md 的镜头/锚点公式，把「某一玩家位置 + 某档缩放」下的可视矩形换算到 FrontRoot 局部坐标
//   3. 对可视区的每个地面点，求它到地表曲线的垂直（法向）距离，取全局最大值 ⇒ 板的最小法向长度 L
//   4. 用实测曲率半径 R_min 反推「相邻板在深度 d 处的横向张开」，得出板的最小切向宽度 W
//
// 用法：node 工具/snow-band-fit.mjs [--canvas 1600] [--max 20000] [--col 4]

import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const require = createRequire(import.meta.url)
const fengari = require('fengari')
const { lua, lauxlib, lualib, to_luastring, to_jsstring } = fengari

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const WC = join(ROOT, 'LuaUI', 'WorldConfig.lua')

const args = process.argv.slice(2)
const argOf = (n, d) => {
  const i = args.indexOf(`--${n}`)
  return i >= 0 && args[i + 1] !== undefined ? args[i + 1] : d
}
const CANVAS = Number(argOf('canvas', 1600))
const MAX_X = Number(argOf('max', 20000))
const COL = Number(argOf('col', 4))

// ===== 1. 载入地形数学 =====
const L = lauxlib.luaL_newstate()
lualib.luaL_openlibs(L)
const src = readFileSync(WC, 'utf8')
if (src.includes(']===]')) throw new Error('WorldConfig.lua 里有断言分界符')
const status = lauxlib.luaL_dostring(
  L,
  to_luastring(`local f = load([===[${src}]===], ${JSON.stringify(WC)})
if not f then error('load fail') end
W = f()
W.SetRunOrigin(${CANVAS} * W.Terrain.playerAnchorX)
W.ResetTerrainCache()
return W.HeightAt(0)`)
)
if (status !== lua.LUA_OK) {
  console.error('Lua:', to_jsstring(lua.lua_tostring(L, -1)))
  process.exit(2)
}
lua.lua_settop(L, 0)

// ===== 2. 把 h(x) 整段搬成 JS 数组（x 每 1px 一点）=====
const X0 = -7000
const X1 = MAX_X + 7000
const N = X1 - X0
const H = new Float64Array(N)
runLua(
  `local M = W
__h = {}
for i = 0, ${N - 1} do __h[i + 1] = M.HeightAt(${X0} + i) end`,
  'fill'
)
{
  lua.lua_getglobal(L, to_luastring('__h'))
  for (let i = 0; i < N; i++) {
    lua.lua_rawgeti(L, -1, i + 1)
    H[i] = lua.lua_tonumber(L, -1)
    lua.lua_pop(L, 1)
  }
  lua.lua_settop(L, 0)
}
function runLua(code, name) {
  const st = lauxlib.luaL_dostring(L, to_luastring(code))
  if (st !== lua.LUA_OK) {
    console.error(`Lua 错误（${name}）：`, to_jsstring(lua.lua_tostring(L, -1)))
    process.exit(2)
  }
}
const h = (x) => {
  const i = x - X0
  if (i < 0 || i >= N - 1) throw new Error('超出采样范围 ' + x)
  const i0 = Math.floor(i)
  const f = i - i0
  return H[i0] + (H[i0 + 1] - H[i0]) * f
}
const slopeRad = (x) => Math.atan2(h(x + 0.5) - h(x - 0.5), 1)

// ===== 3. 镜头/可视区公式（来自 渲染编排.md §二/§三/§六）=====
const CHUNK_W = CANVAS
const CH = 900
const ANCHOR = -0.25
const CHAR_X = CHUNK_W * ANCHOR
const CAM_MIN = 0.56
const CAM_OFF_MAX = 155

function screenRect(cs) {
  // camScale 由高度插值 1.0→0.56，camOffsetY 同步 0→155（线性比例：两者都由同一个 altitude 驱动）
  const t = (1 - cs) / (1 - CAM_MIN)
  const posX = CHAR_X * (1 - cs)
  const posY = CAM_OFF_MAX * t
  return {
    lx0: (-CHUNK_W / 2 - posX) / cs,
    lx1: (CHUNK_W / 2 - posX) / cs,
    ly0: (-CH / 2 - posY) / cs,
    ly1: (CH / 2 - posY) / cs
  }
}

// 地表在局部坐标里：lx ↔ 世界 x = playerX + CHUNK_W*0.5?... 用 scroll 定义：
//   局部 x = 世界 x − scroll，角色局部 x = CHAR_X，玩家世界 x = scroll + CHAR_X
//   ⇒ 世界 x = playerX − CHAR_X + lx
function surfaceY(playerX, lx) {
  return h(playerX - CHAR_X + lx) - h(playerX)
}

// 点到地表曲线的垂直距离（法向距离）：粗扫 32px 再黄金分割细化
function normalDist(playerX, lx, ly) {
  const y = (l) => surfaceY(playerX, l)
  let best = Infinity
  let bestL = lx
  const lo = Math.max(lx - 2600, X0 + 10)
  const hi = Math.min(lx + 900, X1 - 10)
  for (let l = lo; l <= hi; l += 32) {
    const dy = y(l) - ly
    const d2 = (l - lx) * (l - lx) + dy * dy
    if (d2 < best) {
      best = d2
      bestL = l
    }
  }
  let a = bestL - 32
  let b = bestL + 32
  const phi = (Math.sqrt(5) - 1) / 2
  let c = b - phi * (b - a)
  let d = a + phi * (b - a)
  const f2 = (l) => (l - lx) * (l - lx) + (y(l) - ly) ** 2
  for (let k = 0; k < 40; k++) {
    if (f2(c) < f2(d)) b = d
    else a = c
    c = b - phi * (b - a)
    d = a + phi * (b - a)
  }
  return Math.sqrt(f2((a + b) / 2))
}

// ===== 4. 扫描：每个可视地面点的「法向深度」与「是否被板盖住」 =====
const CAM_STATES = [1.0, CAM_MIN]
const pts = [] // { px, cs, lx, ly, d, footX }
let maxVertical = 0
let worstPt = null

function footOf(px, lx, ly) {
  const y = (l) => surfaceY(px, l)
  let best = Infinity
  let bestL = lx
  const lo = Math.max(lx - 2600, X0 + 10)
  const hi = Math.min(lx + 900, X1 - 10)
  for (let l = lo; l <= hi; l += 32) {
    const dy = y(l) - ly
    const d2 = (l - lx) * (l - lx) + dy * dy
    if (d2 < best) {
      best = d2
      bestL = l
    }
  }
  let a = bestL - 32,
    b = bestL + 32
  const phi = (Math.sqrt(5) - 1) / 2
  let c = b - phi * (b - a),
    d = a + phi * (b - a)
  const f2 = (l) => (l - lx) * (l - lx) + (y(l) - ly) ** 2
  for (let k = 0; k < 40; k++) {
    if (f2(c) < f2(d)) b = d
    else a = c
    c = b - phi * (b - a)
    d = a + phi * (b - a)
  }
  const f = (a + b) / 2
  return { f, d: Math.sqrt(f2(f)) }
}

for (let px = 3000; px <= MAX_X; px += 60) {
  for (const cs of CAM_STATES) {
    const r = screenRect(cs)
    const list = []
    for (let lx = r.lx0; lx <= r.lx1; lx += 16) list.push([lx, r.ly0])
    for (let ly = r.ly0; ly <= r.ly1; ly += 24) {
      list.push([r.lx0, ly])
      list.push([r.lx1, ly])
    }
    for (const [lx, ly] of list) {
      const sy = surfaceY(px, lx)
      if (ly > sy) continue
      if (sy - ly > maxVertical) maxVertical = sy - ly
      const { f, d } = footOf(px, lx, ly)
      const rec = { px, cs, lx, ly, d, footX: f }
      pts.push(rec)
      if (!worstPt || d > worstPt.d) worstPt = rec
    }
  }
}

// ===== 5. 覆盖判定：对每个点，在所有列里找「法向深度 n ≤ L 且切向偏移 |t| 最小」的那一块板 =====
// 这块板就是唯一可能盖住它的候选 ⇒ |t| 必须 ≤ 板宽的一半
const LSET = [1300, 1400, 1500]
const SWEEP = 1600
const SWEEP_STEP = COL
console.log(`扫描点 ${pts.length} 个`)
console.log(`--- 需要的最大法向深度（垂直距离）---`)
console.log(
  `  L_min = ${worstPt.d.toFixed(1)}px  @ playerX=${worstPt.px} cs=${worstPt.cs} 局部(${worstPt.lx.toFixed(0)},${worstPt.ly.toFixed(0)})`
)
console.log(`  最大竖直深度 ${maxVertical.toFixed(1)}px（参考）`)

const bestT = LSET.map(() => new Float64Array(pts.length).fill(Infinity))
for (let i = 0; i < pts.length; i++) {
  const p = pts[i]
  for (let cx = p.lx - SWEEP; cx <= p.lx + SWEEP; cx += SWEEP_STEP) {
    const cy = surfaceY(p.px, cx)
    const phi = slopeRad(p.px - CHAR_X + cx)
    const tx = Math.cos(phi),
      ty = Math.sin(phi)
    const nx = Math.sin(phi),
      ny = -Math.cos(phi)
    const vx = p.lx - cx,
      vy = p.ly - cy
    const n = vx * nx + vy * ny
    if (n < -0.01) continue
    const t = Math.abs(vx * tx + vy * ty)
    for (let k = 0; k < LSET.length; k++) if (n <= LSET[k] && t < bestT[k][i]) bestT[k][i] = t
  }
}

console.log('--- 覆盖率：板宽 W 至少要多少，才能盖住全部可视地面点 ---')
console.log('  需要 W≥   L=1300     L=1400     L=1500   （未盖住点的百分比）')
for (const W of [4, 6, 8, 10, 12, 14, 16, 20, 24, 28, 32, 40]) {
  const row = LSET.map((_, k) => {
    let miss = 0
    const arr = bestT[k]
    for (let i = 0; i < arr.length; i++) if (arr[i] > W / 2) miss++
    return ((miss / arr.length) * 100).toFixed(3).padStart(9)
  })
  console.log(`  ${String(W).padStart(4)}    ` + row.join('  '))
}
// 最坏几个点的诊断（L=1300）
{
  const arr = bestT[0]
  const idx = Array.from(arr.keys())
    .sort((a, b) => arr[b] - arr[a])
    .slice(0, 5)
  console.log('--- 最难点（L=1300，|t| 最大的 5 个）---')
  for (const i of idx) {
    const p = pts[i]
    console.log(
      `  |t|=${arr[i].toFixed(1)}  d=${p.d.toFixed(0)}px @ playerX=${p.px} cs=${p.cs} 局部(${p.lx.toFixed(0)},${p.ly.toFixed(0)})`
    )
  }
}

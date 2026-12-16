// 地形离线断言：用 fengari 直接加载真 LuaUI/WorldConfig.lua（不开模拟器、不依赖编辑器）。
// 验的是「里程点缓坡窗口」这四条契约（见 技术文档/地形渲染.md §一）：
//   1. 高度只降不升（2px 步进）
//   2. 牌子脚下是平台：里程点 ±平台半宽内坡度 ≤ 目标坡度；牌子宽度两端高差远小于立柱余量
//   3. 窗口外坡度与「档位 0 = 关闭」逐点一致（缓坡只动里程点附近）
//   4. 窗口内坡度变化率（阴影要用的二阶导）≤ 地形自身的全局最大值 × 1.02（容差见 地形渲染.md §一）
// 用法：
//   node 工具/terrain-check.mjs                         # 1280 / 1560 / 1600 / 1960 / 2100 / 2400（设备宽度 + 邻近抽查）
//   node 工具/terrain-check.mjs --canvas 1600 --max 60000
//   node 工具/terrain-check.mjs --level 2               # 临时检查别的档位（默认用配置里的 FlatLevel）
//   node 工具/terrain-check.mjs --baseline <改动前的 WorldConfig.lua>   # 额外对拍「档位 0 == 改动前」
// 退出码 0 = 全部通过。

import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const require = createRequire(import.meta.url)
const fengari = require('fengari')
const { lua, lauxlib, lualib, to_luastring, to_jsstring } = fengari

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const WC_PATH = join(ROOT, 'LuaUI', 'WorldConfig.lua')
// 窗口曲率判据的容差：见 地形渲染.md §一「阴影护栏」——天然最大值本身有 2% 的测量/采样余量
const CURVE_TOLERANCE = 1.02

// ===== 参数 =====
const args = process.argv.slice(2)
function argOf(name, dflt) {
  const i = args.indexOf(`--${name}`)
  return i >= 0 && args[i + 1] !== undefined ? args[i + 1] : dflt
}
const canvases = argOf('canvas', '1280,1560,1600,1960,2100,2400')
  .split(',')
  .map((s) => Number(s.trim()))
  .filter((n) => Number.isFinite(n) && n > 0)
const maxX = Number(argOf('max', '60000'))
const levelArg = argOf('level', null)
const baselinePath = argOf('baseline', null)

// ===== Lua VM（与 bench-lua.mjs 同源用法）=====
const L = lauxlib.luaL_newstate()
lualib.luaL_openlibs(L)

function luaChunk(code, name, nret = 1) {
  const status = lauxlib.luaL_dostring(L, to_luastring(code))
  if (status !== lua.LUA_OK) {
    const msg = to_jsstring(lua.lua_tostring(L, -1))
    console.error(`Lua 错误（${name}）：${msg}`)
    process.exit(2)
  }
  const out = []
  for (let i = nret; i >= 1; i--) out.push(lua.lua_tonumber(L, -i))
  lua.lua_settop(L, 0)
  return nret === 1 ? out[0] : out
}

function loadModule(path, globalName) {
  const src = readFileSync(path, 'utf8')
  if (src.includes(']===]')) throw new Error(`${path} 里出现了断言分界符，换一个`)
  luaChunk(
    `local f = load([===[${src}]===], ${JSON.stringify(path)})
         if not f then error('load 失败') end
         ${globalName} = f()`,
    path
  )
}

loadModule(WC_PATH, 'W')
if (levelArg !== null) {
  const n = Number(levelArg)
  const levelCount = luaChunk('return #W.Miles.FlatLevels', 'levels')
  if (!Number.isInteger(n) || n < 0 || n > levelCount) {
    console.error(`--level 只能是 0~${levelCount} 的整数`)
    process.exit(2)
  }
  luaChunk(`W.Miles.FlatLevel = ${n}`, 'level')
}
if (baselinePath) loadModule(resolve(ROOT, baselinePath), 'W0')

// ===== 单个画布宽度的断言 =====
function runCheck(canvas) {
  const code = `
local M = W
local CANVAS = ${canvas}
local MAX_X = ${maxX}
local CURVE_TOL = ${CURVE_TOLERANCE}
local STEP = 2
M.SetRunOrigin(CANVAS * M.Terrain.playerAnchorX)
M.ResetTerrainCache()
local PX = M.Distance.pxPerMeter
local origin = M.Terrain.runOriginX
local LEVEL = M.Miles.FlatLevel
local cfg = LEVEL > 0 and M.Miles.FlatLevels[LEVEL] or nil

print(string.format('--- 画布 %dpx · 起点 %.0fpx · 档位 %d · 测到 x=%.0fpx', CANVAS, origin, LEVEL, MAX_X))

local fails = 0
local function report(ok, name, detail)
  if not ok then fails = fails + 1 end
  print(string.format('%s %s%s', ok and 'PASS' or 'FAIL', name, detail and (' | ' .. detail) or ''))
end

-- 里程碑（只取窗口中心在测量范围内的）
local miles = {}
for i = 1, 100000 do
  local mx = origin + M.MileAt(i) * PX
  if mx > MAX_X then break end
  if mx > 0 then miles[#miles + 1] = mx end
end
report(#miles >= 5, '里程点覆盖', string.format('%d 个（100m 起）', #miles))

local n = math.floor(MAX_X / STEP)
local s1, h1 = { [0] = M.SlopeDegAt(0) }, { [0] = M.HeightAt(0) }
local maxUp1, maxUp1X = 0, 0
for i = 1, n do
  local x = i * STEP
  local h = M.HeightAt(x)
  h1[i] = h
  local up = h - h1[i - 1]
  if up > maxUp1 then maxUp1, maxUp1X = up, x end
  s1[i] = M.SlopeDegAt(x)
end

-- 档位 0 = 关闭：同一条地形数学、只去掉缓坡窗口
M.Miles.FlatLevel = 0
M.ResetTerrainCache()
local s0, h0 = { [0] = M.SlopeDegAt(0) }, { [0] = M.HeightAt(0) }
local maxUp0, maxUp0X = 0, 0
for i = 1, n do
  local x = i * STEP
  local h = M.HeightAt(x)
  h0[i] = h
  local up = h - h0[i - 1]
  if up > maxUp0 then maxUp0, maxUp0X = up, x end
  s0[i] = M.SlopeDegAt(x)
end
-- 起点首段 Catmull-Rom 夹紧会带来亚像素回扬（改前就有），所以判据是「缓坡窗口不新增回扬」
report(maxUp1 <= maxUp0 + 1e-6, '缓坡窗口不新增回扬',
  string.format('档位 %d maxUp=%.6f px @ x=%.0f / 档位 0 %.6f px @ x=%.0f', LEVEL, maxUp1, maxUp1X, maxUp0, maxUp0X))

local natCurve, natCurveX = 0, 0
for i = 0, n - 1 do
  local d = math.abs(s0[i + 1] - s0[i]) / STEP
  if d > natCurve then natCurve, natCurveX = d, i * STEP end
end
M.Miles.FlatLevel = LEVEL
M.ResetTerrainCache()

-- 窗口外必须与档位 0 完全一致
local changed, outsideBad, outsideDiff = 0, 0, 0
for i = 0, n do
  local x = i * STEP
  local j = M.FirstMileIndexAtOrAbove((x - origin) / PX)
  local nearest = 1e18
  for t = j - 1, j do
    if t >= 1 then
      local d = math.abs(x - (origin + M.MileAt(t) * PX))
      if d < nearest then nearest = d end
    end
  end
  local diff = math.abs(s1[i] - s0[i])
  if diff > 1e-9 then
    changed = changed + 1
    if nearest > cfg.blendHalfPx + STEP then
      outsideBad = outsideBad + 1
      if diff > outsideDiff then outsideDiff = diff end
    end
  end
end
report(outsideBad == 0, '窗口外坡度不变',
  string.format('越界 %d 点（最大差 %.1e°）；窗口内调整 %d/%d 点', outsideBad, outsideDiff, changed, n + 1))

local ratio = 0
if cfg ~= nil then
  local coreIdx = math.floor(cfg.coreHalfPx / STEP)
  local signIdx = math.floor(75 / STEP)
  local blendIdx = math.ceil(cfg.blendHalfPx / STEP)
  local coreMax, coreMaxX = 0, 0
  local signSlopeMax, signSlopeX = 0, 0
  local dropMax, dropX = 0, 0
  local winCurve, winCurveX = 0, 0
  for k = 1, #miles do
    local mi = math.floor(miles[k] / STEP + 0.5)
    for i = mi - coreIdx, mi + coreIdx do
      if i >= 0 and i <= n and s1[i] > coreMax then coreMax, coreMaxX = s1[i], i * STEP end
    end
    for i = mi - signIdx, mi + signIdx do
      if i >= 0 and i <= n and s1[i] > signSlopeMax then signSlopeMax, signSlopeX = s1[i], i * STEP end
    end
    local drop = math.abs(h1[mi + signIdx] - h1[mi - signIdx])
    if drop > dropMax then dropMax, dropX = drop, miles[k] end
    for i = math.max(mi - blendIdx, 0), math.min(mi + blendIdx, n) - 1 do
      local d = math.abs(s1[i + 1] - s1[i]) / STEP
      if d > winCurve then winCurve, winCurveX = d, i * STEP end
    end
  end
  ratio = winCurve / natCurve
  report(coreMax <= cfg.targetDeg + 0.35, '平台内坡度',
    string.format('max=%.2f°（目标 %.1f°，容差 +0.35°）@ x=%.0f', coreMax, cfg.targetDeg, coreMaxX))
  report(signSlopeMax <= cfg.targetDeg + 0.35, '牌子宽度内坡度',
    string.format('max=%.2f°（目标 %.1f°）@ x=%.0f', signSlopeMax, cfg.targetDeg, signSlopeX))
  report(dropMax < 30, '牌子宽度两端高差',
    string.format('max=%.1f px（立柱余量 150px）@ x=%.0f', dropMax, dropX))
  report(ratio <= CURVE_TOL, string.format('窗口内坡度变化率 ≤ 天然最大值 × %.2f', CURVE_TOL),
    string.format('窗口 %.4f°/px = 天然 %.4f°/px 的 %.3f 倍 @ x=%.0f', winCurve, natCurve, ratio, winCurveX))
else
  print('SKIP 档位 0（关闭）：跳过平台相关断言')
end

if W0 ~= nil then
  local bad, maxDiff = 0, 0
  for i = 0, n do
    local d = math.abs(h0[i] - W0.HeightAt(i * STEP))
    if d > maxDiff then maxDiff = d end
    if d > 1e-6 then bad = bad + 1 end
  end
  report(bad == 0, '档位 0 与改动前地形逐点一致',
    string.format('最大差 %.2e px（%d/%d 点超差）', maxDiff, bad, n + 1))
end

print(('--- 本画布：%s'):format(fails == 0 and '全部通过' or (fails .. ' 项失败')))
return fails, ratio
`
  const [fails, ratio] = luaChunk(code, `canvas=${canvas}`, 2)
  return { fails, ratio }
}

// ===== 跑 =====
let totalFails = 0
let worst = { ratio: 0, canvas: 0 }
for (const canvas of canvases) {
  const r = runCheck(canvas)
  totalFails += r.fails
  if (r.ratio > worst.ratio) worst = { ratio: r.ratio, canvas }
}
console.log()
if (totalFails === 0) {
  const curve =
    worst.ratio > 0
      ? `；窗口曲率最坏 = 天然最大值的 ${worst.ratio.toFixed(3)} 倍（画布 ${worst.canvas}px）`
      : '；档位 0，无窗口曲率'
  console.log(
    `地形缓坡窗口离线断言：${canvases.length} 个画布宽度全部通过（每档测到 ${maxX}px${curve}）`
  )
  process.exit(0)
}
console.log(`地形缓坡窗口离线断言：共 ${totalFails} 项失败`)
process.exit(1)

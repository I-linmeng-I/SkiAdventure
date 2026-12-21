// 房子离线断言：用 fengari 直接加载真 LuaUI/WorldConfig.lua 与三个实体管理器（不开模拟器）。
// 验的是房子的生成契约（见 技术文档/渲染编排.md §八「房子」）：
//   1. 只在缓坡：落点房基（房子宽度内每 10px）坡度都 ≤ House.maxSlopeDeg
//   2. 避让路牌：落点与左/中/右三段路牌的中心距都 ≥ House.clearRadius
//   3. 石头 / 跳台 / 金币避让：后几批产出的石头、跳台、金币都不许进房子清净半径（含邻块的房子）
//   4. 稀有度：出现率 ≤ spawnChance，且确实会出现
//   5. 确定性 + 跨块一致：同段两次同落点；邻块算出的同一栋房子位置一致
//   6. 大规模反例扫描（--sweep，默认 2 万块）：直接断言「已产出的石头 / 跳台 / 金币与房子的最小中心距 ≥ clearRadius」
//      —— 逐块抽样只能证明抽样到的那些点，这一项专门用来抓「顺延后没复验」这类漏检
// 用法：
//   node 工具/house-check.mjs                        # 1600 画布、默认 400 段地形 + 2 万块反例扫描
//   node 工具/house-check.mjs --canvas 1600 --chunks 800
//   node 工具/house-check.mjs --sweep 40000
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
const HOUSE_PATH = join(ROOT, 'LuaUI', 'FrontLayer', 'EntityMgr_House.lua')
const ROCK_PATH = join(ROOT, 'LuaUI', 'FrontLayer', 'EntityMgr_Rock.lua')
const RAMP_PATH = join(ROOT, 'LuaUI', 'FrontLayer', 'EntityMgr_Ramp.lua')
const COIN_PATH = join(ROOT, 'LuaUI', 'FrontLayer', 'EntityMgr_Coin.lua')

const args = process.argv.slice(2)
function argOf(name, dflt) {
  const i = args.indexOf(`--${name}`)
  return i >= 0 && args[i + 1] !== undefined ? args[i + 1] : dflt
}
const canvas = Number(argOf('canvas', '1600'))
const chunkCount = Number(argOf('chunks', '400'))
const sweepCount = Number(argOf('sweep', '20000'))

const L = lauxlib.luaL_newstate()
lualib.luaL_openlibs(L)

function luaRun(code, name) {
  const status = lauxlib.luaL_dostring(L, to_luastring(code))
  if (status !== lua.LUA_OK) {
    console.error(`Lua 错误（${name}）：${to_jsstring(lua.lua_tostring(L, -1))}`)
    process.exit(2)
  }
}

function loadSource(path) {
  const src = readFileSync(path, 'utf8')
  if (src.includes(']===]')) throw new Error(`${path} 里出现了断言分界符，换一个`)
  return src
}

const wcSrc = loadSource(WC_PATH)
const houseSrc = loadSource(HOUSE_PATH)
const rockSrc = loadSource(ROCK_PATH)
const rampSrc = loadSource(RAMP_PATH)
const coinSrc = loadSource(COIN_PATH)

// 几个管理器都定义同名全局（Produce / OnInit / OnCollide），所以各装进自己的环境：
// 全局只挂在 env 上，模块之间的 require('WorldConfig') 仍然返回同一份 W。
luaRun(
  `
local W = load([===[${wcSrc}]===], 'WorldConfig')()
package.preload['WorldConfig'] = function() return W end
local function loadManager(src, name)
  local env = setmetatable({}, { __index = _G })
  local chunk = load(src, name, 't', env)
  if chunk == nil then error('load 失败：' .. name) end
  chunk()
  return env
end
_G.W = W
_G.House = loadManager([===[${houseSrc}]===], 'EntityMgr_House')
_G.Rock = loadManager([===[${rockSrc}]===], 'EntityMgr_Rock')
_G.Ramp = loadManager([===[${rampSrc}]===], 'EntityMgr_Ramp')
_G.Coin = loadManager([===[${coinSrc}]===], 'EntityMgr_Coin')
`,
  'load'
)

const code = `
local M = W
local E = M.Entities.House
local CANVAS = ${canvas}
local CHUNKS = ${chunkCount}
M.SetRunOrigin(CANVAS * M.Terrain.playerAnchorX)
M.ResetTerrainCache()

local COLW = M.Terrain.colWidth
local FLAT_DEG = 14 -- 与 TerrainChunk 的缓地段口径一致（房子自己用 maxSlopeDeg 抽查房基）

local fails = 0
local function report(ok, name, detail)
  if not ok then fails = fails + 1 end
  print(string.format('%s %s%s', ok and 'PASS' or 'FAIL', name, detail and (' | ' .. detail) or ''))
end

-- 与 TerrainChunk 一致的「本块地形摘要」（实体 Produce 的入参形状）
local function buildSummary(x0)
  local s = { x0 = x0, x1 = x0 + CANVAS, originX = CANVAS * M.Terrain.playerAnchorX, flat = {} }
  local last = nil
  for i = 1, math.ceil(CANVAS / COLW) do
    local wx = x0 + (i - 0.5) * COLW
    if M.SlopeDegAt(wx) <= FLAT_DEG then
      if last ~= nil and (wx - last[2]) <= COLW * 1.5 then
        last[2] = wx
      else
        last = { wx, wx }
        s.flat[#s.flat + 1] = last
      end
    end
  end
  return s
end

local function footprintMaxSlope(x)
  local maxDeg = 0
  local n = math.ceil(E.width / 10)
  for i = 0, n do
    local deg = M.SlopeDegAt(x - E.width * 0.5 + E.width * (i / n))
    if deg > maxDeg then maxDeg = deg end
  end
  return maxDeg
end

local function signXsNear(x0, x1, originX)
  if M.Entities.Sign.template == nil then return {} end
  local xs = {}
  local w = x1 - x0
  local function add(a, b)
    local signs = M.SignSlots(a, b, originX)
    for i = 1, #signs do xs[#xs + 1] = signs[i].worldX end
  end
  add(x0 - w, x0)
  add(x0, x1)
  add(x1, x1 + w)
  return xs
end

local function nearestOf(list, x)
  local d = 1e18
  for i = 1, #list do
    local dd = math.abs(list[i] - x)
    if dd < d then d = dd end
  end
  return d
end

local function nearestItem(list, x)
  local d = 1e18
  for i = 1, #list do
    local dd = math.abs(list[i].worldX - x)
    if dd < d then d = dd end
  end
  return d
end

local tried, produced = 0, 0
local badSlope, badSign, badRepeat, badNeighbor = 0, 0, 0, 0
local badRock, badRamp, badCoin = 0, 0, 0
local rockChecked, rampChecked, coinChecked = 0, 0, 0

math.randomseed(20261221)

for k = 0, CHUNKS - 1 do
  local x0 = k * CANVAS
  local x1 = x0 + CANVAS
  local summary = buildSummary(x0)
  tried = tried + 1

  local xs = M.HouseSlots(x0, x1, summary.originX)
  local again = M.HouseSlots(x0, x1, summary.originX)
  if #xs ~= #again or (#xs == 1 and xs[1] ~= again[1]) then badRepeat = badRepeat + 1 end
  if #xs > 1 then badRepeat = badRepeat + 1 end

  if #xs == 1 then
    produced = produced + 1
    local x = xs[1]
    if footprintMaxSlope(x) > E.maxSlopeDeg + 1e-6 then badSlope = badSlope + 1 end
    if nearestOf(signXsNear(x0, x1, summary.originX), x) < E.clearRadius - 1e-6 then badSign = badSign + 1 end

    -- 邻块避让时算出来的是同一栋：HouseXsNear 覆盖 [x-600, x+600] 必须包含 x（跨块避让的前提）
    local near = M.HouseXsNear(x - 600, x + 600, summary.originX)
    local found = false
    for i = 1, #near do if math.abs(near[i] - x) < 1e-9 then found = true end end
    if not found then badNeighbor = badNeighbor + 1 end

    -- 石头 / 跳台 / 金币（后几批）都不许进清净半径
    local rocks = Rock.Produce(x0, x1, summary, 4, {})
    if #rocks > 0 then
      rockChecked = rockChecked + 1
      if nearestItem(rocks, x) < E.clearRadius - 1e-6 then badRock = badRock + 1 end
    end
    local ramps = Ramp.Produce(x0, x1, summary, 3, {})
    if #ramps > 0 then
      rampChecked = rampChecked + 1
      if nearestItem(ramps, x) < E.clearRadius - 1e-6 then badRamp = badRamp + 1 end
    end
    for _ = 1, 8 do
      local coins = Coin.Produce(x0, x1, summary, 72, {})
      if #coins > 0 then
        coinChecked = coinChecked + 1
        if nearestItem(coins, x) < E.clearRadius - 1e-6 then badCoin = badCoin + 1 end
      end
    end
  end
end

report(badRepeat == 0, '确定性（同段两次同落点）', string.format('异常 %d 段', badRepeat))
report(badNeighbor == 0, '跨块一致（邻块算出同一栋）', string.format('不一致 %d 段', badNeighbor))
report(badSlope == 0, '缓坡', string.format('房基超 %.0f° 的 %d 段', E.maxSlopeDeg, badSlope))
report(badSign == 0, '避让路牌', string.format('挨太近的 %d 段', badSign))
report(badRock == 0, '石头避开清净半径', string.format('%d 段有石头，越界 %d 段', rockChecked, badRock))
report(badRamp == 0, '跳台避开清净半径', string.format('%d 段有跳台，越界 %d 段', rampChecked, badRamp))
report(badCoin == 0, '金币避开清净半径', string.format('%d 组金币，越界 %d 组', coinChecked, badCoin))
report(produced / tried <= E.spawnChance + 0.01, '稀有度',
  string.format('%d / %d 段出房子（上限概率 %.2f）', produced, tried, E.spawnChance))
report(produced > 0, '抽样覆盖', string.format('%d 段里出了 %d 栋', tried, produced))
print(string.format('--- 实测出现率 %.2f%%（= 每 %.0f 段一栋，约 %.0f 米）',
  100 * produced / tried, tried / math.max(produced, 1), tried / math.max(produced, 1) * CANVAS / M.Distance.pxPerMeter))

-- ===== 大规模反例扫描：逐块抽样只能证明抽样到的点，这里直接断言最小中心距 =====
math.randomseed(20261222)
local SWEEP = ${sweepCount}
local originX = CANVAS * M.Terrain.playerAnchorX
local sHouses, sRocks, sRamps, sCoins = 0, 0, 0, 0
local rMin, rBad, pMin, pBad, cMin, cBad = 1e18, 0, 1e18, 0, 1e18, 0
local rWorst = ''
for k = 0, SWEEP - 1 do
  local x0 = k * CANVAS
  local x1 = x0 + CANVAS
  local xs = M.HouseSlots(x0, x1, originX)
  if #xs == 1 then
    sHouses = sHouses + 1
    local summary = buildSummary(x0)
    local placed = { house = { w = E.width, h = E.height,
      items = { { worldX = xs[1], offsetY = E.height * 0.5 - E.sinkPx } } } }

    local rocks = Rock.Produce(x0, x1, summary, 4, placed)
    for i = 1, #rocks do
      sRocks = sRocks + 1
      local d = math.abs(rocks[i].worldX - xs[1])
      if d < rMin then rMin = d; rWorst = string.format('块 x0=%.0f 房=%.1f 石=%.1f', x0, xs[1], rocks[i].worldX) end
      if d < E.clearRadius then rBad = rBad + 1 end
    end

    local ramps = Ramp.Produce(x0, x1, summary, 3, placed)
    for i = 1, #ramps do
      sRamps = sRamps + 1
      local d = math.abs(ramps[i].worldX - xs[1])
      if d < pMin then pMin = d end
      if d < E.clearRadius then pBad = pBad + 1 end
    end

    local coins = Coin.Produce(x0, x1, summary, 72, placed)
    for i = 1, #coins do
      sCoins = sCoins + 1
      local d = math.abs(coins[i].worldX - xs[1])
      if d < cMin then cMin = d end
      if d < E.clearRadius then cBad = cBad + 1 end
    end
  end
end
print(string.format('--- 反例扫描 %d 块：房子 %d 栋 / 石头 %d、跳台 %d、金币 %d 件依半径 %.0fpx',
  SWEEP, sHouses, sRocks, sRamps, sCoins, E.clearRadius))
report(rBad == 0, '石头与房子的最小中心距',
  string.format('石头 %d 块，违规 %d，最小 %.1f%s', sRocks, rBad, rMin == 1e18 and -1 or rMin,
    rBad > 0 and ('（样本 ' .. rWorst .. '）') or ''))
report(pBad == 0, '跳台与房子的最小中心距', string.format('跳台 %d 个，违规 %d，最小 %.1f', sRamps, pBad, pMin == 1e18 and -1 or pMin))
report(cBad == 0, '金币与房子的最小中心距', string.format('金币 %d 颗，违规 %d，最小 %.1f', sCoins, cBad, cMin == 1e18 and -1 or cMin))
return fails
`

luaRun(`local fails = (function() ${code} end)()`, 'check')
const fails = lua.lua_tonumber(L, -1)
lua.lua_settop(L, 0)
if (fails > 0) {
  console.error(`\n共 ${fails} 项断言失败`)
  process.exit(1)
}
console.log('\n全部通过')

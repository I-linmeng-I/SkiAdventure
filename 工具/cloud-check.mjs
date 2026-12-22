// 云层离线断言：用 fengari 直接加载真 LuaUI 脚本（不开模拟器）。
// 验的是云实体与踩云判定（见 技术文档/渲染编排.md §八「云与云上金币」与 角色运动与碰撞.md §三之四）：
//   1. 云生成：整朵在块内、避开出生点、不重叠、随机横向拉伸范围、云底净空空范围
//   2. 云上金币：每朵云独立概率（没有或整排）、间距、贴云顶、额度不足整排放弃
//   3. 踩云判定：慢落能踩、快落/头朝下/角度不贴合穿过、下方向上穿过、离云下落、起跳离云、地面落地不受影响
//   4. 多朵云重叠：空中选「不高于脚底的最高云顶」；站在云上只认当前那朵，不被旁云云顶吸走
// 用法：node 工具/cloud-check.mjs
// 退出码 0 = 全部通过。

import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const require = createRequire(import.meta.url)
const fengari = require('fengari')
const { lua, lauxlib, lualib, to_luastring, to_jsstring } = fengari

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const read = (p) => readFileSync(join(ROOT, p), 'utf8')

const L = lauxlib.luaL_newstate()
lualib.luaL_openlibs(L)

function luaRun(code, name) {
  const status = lauxlib.luaL_dostring(L, to_luastring(code))
  if (status !== lua.LUA_OK) {
    console.error(`Lua 错误（${name}）：${to_jsstring(lua.lua_tostring(L, -1))}`)
    process.exit(2)
  }
}

const wcSrc = read('LuaUI/WorldConfig.lua')
const cloudSrc = read('LuaUI/FrontLayer/EntityMgr_Cloud.lua')
const coinSrc = read('LuaUI/FrontLayer/EntityMgr_Coin.lua')
const frontSrc = read('LuaUI/FrontLayer/FrontRoot.lua') +
  '\nreturn { stepBody = stepBody, forceDegOf = forceDegOf, alignOf = alignOf, normDeg = normDeg }\n'
const chunkSrc = read('LuaUI/FrontLayer/TerrainChunk.lua') +
  '\nreturn { SetActiveEntities = function(list) activeEntities = list end, CheckSAT = CheckSAT }\n'

luaRun(
  `
local W = load([===[${wcSrc}]===], 'WorldConfig')()
package.preload['WorldConfig'] = function() return W end
package.preload['Anim/PixelView'] = function() return {} end
package.preload['Anim/PixelDefs'] = function() return {} end
package.preload['Anim/CtlBake'] = function() return {} end

local function loadMgr(src, name)
  local env = setmetatable({}, { __index = _G })
  local chunk = assert(load(src, name, 't', env))
  chunk()
  return env
end

local function loadModule(src, name)
  local env = setmetatable({}, { __index = _G })
  env.script = { object = { anchoredPositionX = 0, anchoredPositionY = 0 } }
  env.game = { GetUICanvasSize = function() return 1600 end }
  env.Color = { FromRGBA = function(r, g, b, a) return { r = r, g = g, b = b, a = a } end }
  env.Enum = { ImageSource = { StaticReference = 1 } }
  local chunk = assert(load(src, name, 't', env))
  return chunk()
end

_G.W = W
_G.Cloud = loadMgr([===[${cloudSrc}]===], 'EntityMgr_Cloud')
_G.Coin = loadMgr([===[${coinSrc}]===], 'EntityMgr_Coin')
_G.F = loadModule([===[${frontSrc}]===], 'FrontRoot')
_G.TC = loadModule([===[${chunkSrc}]===], 'TerrainChunk')
`,
  'load'
)

const code = `
local M = W
local E = M.Entities.Cloud
local C = M.Entities.Coin
local P = M.Physics
local CANVAS = 1600
M.SetRunOrigin(CANVAS * M.Terrain.playerAnchorX)
M.ResetTerrainCache()
math.randomseed(20261223)

local fails = 0
local function check(ok, name, detail)
  if not ok then fails = fails + 1 end
  print(string.format('%s %s%s', ok and 'PASS' or 'FAIL', name, detail and (' | ' .. detail) or ''))
end
local function summary(x0)
  return { x0 = x0, x1 = x0 + CANVAS, originX = CANVAS * M.Terrain.playerAnchorX, flat = {} }
end

-- ===== 1. 云生成 =====
local baseW, baseH = 360, 110
local ctx = { baseW = baseW, baseH = baseH }
local chunks, cloudCount = 300, 0
local minW, maxW = 1e9, -1
local badStretch, badBounds, badClear, badOverlap = 0, 0, 0, 0
for k = 0, chunks - 1 do
  local x0 = k * CANVAS
  local x1 = x0 + CANVAS
  local list = Cloud.Produce(x0, x1, summary(x0), 2, {}, ctx)
  for i = 1, #list do
    cloudCount = cloudCount + 1
    local c = list[i]
    local w = c.width
    if w < minW then minW = w end
    if w > maxW then maxW = w end
    local s = w / baseW
    if s < E.stretchMin - 1e-6 or s > E.stretchMax + 1e-6 then badStretch = badStretch + 1 end
    local L, R = c.worldX - w * 0.5, c.worldX + w * 0.5
    if L < x0 + E.edgeMargin - 1e-6 or R > x1 - E.edgeMargin + 1e-6 then badBounds = badBounds + 1 end
    if L < math.max(x0 + E.edgeMargin, E.safeX) - 1e-6 then badBounds = badBounds + 1 end
    local top = M.HeightAt(c.worldX) + c.offsetY + baseH * 0.5
    local clearance = (top - baseH) - M.HeightAt(L)
    if clearance < E.clearanceMin - 1e-5 or clearance > E.clearanceMax + 1e-5 then badClear = badClear + 1 end
    for j = 1, i - 1 do
      local o = list[j]
      if math.abs(c.worldX - o.worldX) < (w + o.width) * 0.5 + E.minGap - 1e-6 then badOverlap = badOverlap + 1 end
    end
  end
end
check(cloudCount > 0 and minW < maxW, '云生成：有云且长短随机', string.format('%d 块 / %d 朵 / 宽 %.1f..%.1f', chunks, cloudCount, minW, maxW))
check(badStretch == 0, '云生成：横向拉伸在配置范围内', tostring(badStretch))
check(badBounds == 0, '云生成：整朵在块内且避开 safeX', tostring(badBounds))
check(badClear == 0, '云生成：云底净空在配置范围内', tostring(badClear))
check(badOverlap == 0, '云生成：同块不重叠', tostring(badOverlap))

-- ===== 2. 云上金币 =====
local sampleCloud = { worldX = 800, offsetY = 300, scaleX = 1, width = 360, height = baseH }
local expected = math.floor(360 / C.gap)
local zero, full, other, badSpacing, badY = 0, 0, 0, 0, 0
local top = M.HeightAt(sampleCloud.worldX) + sampleCloud.offsetY + baseH * 0.5
for _ = 1, 400 do
  local placed = { cloud = { w = baseW, h = baseH, items = { sampleCloud } } }
  local list = Coin.Produce(0, 1600, summary(0), 72, placed)
  local row = {}
  for i = 1, #list do
    local absY = M.HeightAt(list[i].worldX) + list[i].offsetY
    if absY > top - 10 then row[#row + 1] = list[i] end
  end
  if #row == 0 then
    zero = zero + 1
  elseif #row == expected then
    full = full + 1
    for i = 2, #row do
      if math.abs((row[i].worldX - row[i - 1].worldX) - C.gap) > 1e-6 then badSpacing = badSpacing + 1 end
    end
    for i = 1, #row do
      local y = M.HeightAt(row[i].worldX) + row[i].offsetY
      if math.abs(y - (top + C.height * 0.5)) > 1e-4 then badY = badY + 1 end
    end
  else
    other = other + 1
  end
end
check(zero > 0 and full > 0 and other == 0, '云上金币：没有或整排铺满', string.format('无金币 %d / 整排 %d / 其他 %d', zero, full, other))
check(badSpacing == 0 and badY == 0, '云上金币：间距与贴云顶', string.format('间距异常 %d / 高度异常 %d', badSpacing, badY))
local quotaRow = false
for _ = 1, 100 do
  local placed = { cloud = { w = baseW, h = baseH, items = { sampleCloud } } }
  local list = Coin.Produce(0, 1600, summary(0), expected - 1, placed)
  for i = 1, #list do
    if M.HeightAt(list[i].worldX) + list[i].offsetY > top - 10 then quotaRow = true end
  end
end
check(not quotaRow, '云上金币：额度不足整排放弃')

-- ===== 3. 踩云判定 =====
local px = 1000
local h0 = M.HeightAt(px)
local lowTop = h0 + 200
local highTop = h0 + 350
local idLow, idHigh = 960, 1080
local function mkMotion(extra)
  local m = { accelX = 0, boostAccel = 0, fallThreshold = P.baseMaxSpeedX, slopeBoost = 0, gravity = P.gravity,
    sumAx = 0, sumAy = 0, dvx = 0, dvy = 0 }
  if extra then for k, v in pairs(extra) do m[k] = v end end
  return m
end
local function mkBody(x, extraY, vx, vy, grounded)
  return { worldX = x, extraY = extraY, vx = vx, vy = vy, grounded = grounded, onRamp = false, onCloud = false,
    onCloudId = nil, supportNx = 0, supportNy = 1, forceDeg = 0, ignoreStatic = false }
end
local function contact(rotDeg, cloudTopY, cloudId)
  return { hitGround = false, hitRamp = false, satNx = 0, satNy = 1, rampTopOffsetY = 0,
    cloudTopY = cloudTopY, cloudId = cloudId, rotDeg = rotDeg }
end

-- 3a. 单云：慢落踩住、站立跟随、离云下落、起跳离云
local b = mkBody(px, lowTop - h0 + 30, 600, -100, false)
local landed, _, _, loc = F.stepBody(b, 0.016, mkMotion(), contact(0, lowTop, idLow))
for _ = 1, 120 do
  if landed then break end
  landed, _, _, loc = F.stepBody(b, 0.016, mkMotion(), contact(0, lowTop, idLow))
end
check(landed and loc and b.onCloud and b.onCloudId == idLow and b.grounded and b.vy == 0, '慢落踩住云顶并记住所在云')
check(math.abs((M.HeightAt(b.worldX) + b.extraY) - lowTop) < 1e-6, '站在云上：extraY 贴云顶世界高度')
local stayX = b.worldX
local landed2, _, _, loc2 = F.stepBody(b, 0.016, mkMotion(), contact(10, lowTop, idLow))
check(not landed2 and not loc2 and b.onCloud and b.onCloudId == idLow, '站在云上：同云继续支撑且不重复落地')
local bEdge = mkBody(stayX, lowTop - M.HeightAt(stayX), 600, 0, true)
bEdge.onCloud, bEdge.onCloudId = true, idLow
local le, _, _, loce = F.stepBody(bEdge, 0.016, mkMotion(), contact(10, nil, nil))
check(not le and not loce and not bEdge.onCloud and bEdge.onCloudId == nil and not bEdge.grounded, '离开云边：失去支撑下落')
local bJump = mkBody(stayX, lowTop - M.HeightAt(stayX), 600, 0, true)
bJump.onCloud, bJump.onCloudId = true, idLow
local lj, _, _, locj = F.stepBody(bJump, 0.016, mkMotion({ dvy = P.jumpImpulseVy }), contact(0, lowTop, idLow))
check(not lj and not locj and not bJump.onCloud and bJump.onCloudId == nil and not bJump.grounded, '云上起跳：离开云')

-- 3b. 速度过快 / 头朝下 / 角度不贴合 -> 穿过
local function fallAttempt(rotDeg, vy)
  local bb = mkBody(px, lowTop - h0 + 10, 600, vy or -100, false)
  local cloudLanded = false
  for _ = 1, 60 do
    local _, _, _, lo = F.stepBody(bb, 0.016, mkMotion(), contact(rotDeg, lowTop, idLow))
    if lo then cloudLanded = true; break end
    if bb.extraY < 0 then break end
  end
  return cloudLanded, bb
end
check(not fallAttempt(0, -1200), '下落速度过快：穿过云')
check(not fallAttempt(180, -100), '头朝下：穿过云')
check(not fallAttempt(60, -100), '角度不贴合（60°）：穿过云')
check(fallAttempt(20, -100), '角度贴合（20°）：踩住云')

-- 3c. 从下方顶上来 -> 穿过
local bUp = mkBody(px, lowTop - h0 - 20, 600, 400, false)
local lu, _, _, locu = F.stepBody(bUp, 0.016, mkMotion(), contact(0, lowTop, idLow))
check(not lu and not locu and not bUp.onCloud and bUp.onCloudId == nil, '从下方顶上来：穿过云')

-- 3d. 已在云上时，旁云云顶不同：只认当前云标识，不吸附
local bStay = mkBody(stayX, lowTop - M.HeightAt(stayX), 600, 0, true)
bStay.onCloud, bStay.onCloudId = true, idLow
local ls, _, _, locs = F.stepBody(bStay, 0.016, mkMotion(), contact(0, highTop, idHigh))
check(not ls and not locs and not bStay.onCloud and bStay.onCloudId == nil, '已在云上：不吸附到旁云云顶')

-- 3e. 地面落地不受影响
local gb = mkBody(px, 5, 600, -100, false)
local ga, _, _, glo = F.stepBody(gb, 0.016, mkMotion(), {
  hitGround = true, hitRamp = false, satNx = 0, satNy = 1, rampTopOffsetY = 0,
  cloudTopY = nil, cloudId = nil, rotDeg = 0,
})
check(ga and not glo and gb.grounded and gb.extraY == 0 and not gb.onCloud, '地面落地逻辑不受影响')
check(F.forceDegOf(mkBody(px, 300, 600, 0, true), false, false, 0, 1, px, true) == 0, '云顶支撑合力方向为水平')

-- ===== 4. CheckSAT 云顶选择（多朵云同时水平覆盖角色） =====
local hh = 55
local function cloudEntry(id, cx, topY)
  return { active = true, isCloud = true, cx = cx, cy = topY - hh, halfW = 130, halfH = hh, data = { worldX = id } }
end
local both = { cloudEntry(idLow, idLow, lowTop), cloudEntry(idHigh, idHigh, highTop) }
local onlyHigh = { cloudEntry(idHigh, idHigh, highTop) }
local function checkCloud(entries, footWorldY, onCloudId)
  TC.SetActiveEntities(entries)
  local p1x, p1y = px - 36, 0
  local p2x, p2y = px - 36, 56
  local p3x, p3y = px + 36, 56
  local p4x, p4y = px + 36, 0
  local extraY = footWorldY - h0
  local _, _, _, _, _, cloudTopY, cloudId = TC.CheckSAT(p1x, p1y, p2x, p2y, p3x, p3y, p4x, p4y,
    px, extraY, false, onCloudId)
  return cloudTopY, cloudId
end
local t1, i1 = checkCloud(both, lowTop + 25, nil)
check(t1 == lowTop and i1 == idLow, 'CheckSAT：空中脚底在两云之间选低云（不被高云遮掉）')
local t2, i2 = checkCloud(both, highTop + 25, nil)
check(t2 == highTop and i2 == idHigh, 'CheckSAT：空中脚底在两云之上选高云')
local t3, i3 = checkCloud(both, lowTop - 50, nil)
check(t3 == nil and i3 == nil, 'CheckSAT：脚底低于所有云时无候选（下方顶上来穿过）')
local t4, i4 = checkCloud(both, lowTop, idLow)
check(t4 == lowTop and i4 == idLow, 'CheckSAT：站在低云上只返回低云（不被高云吸走）')
local t5, i5 = checkCloud(onlyHigh, lowTop, idLow)
check(t5 == nil and i5 == nil, 'CheckSAT：当前云离开后返回空（不切到旁云）')
local t6, i6 = checkCloud(both, highTop, idHigh)
check(t6 == highTop and i6 == idHigh, 'CheckSAT：站在高云上只返回高云')

print(string.format('--- 云层检查完成：失败 %d 项', fails))
return fails
`

luaRun(`_G.__fails = (function() ${code} end)()`, 'cloud-check')
lua.lua_getglobal(L, to_luastring('__fails'))
const fails = lua.lua_tonumber(L, -1)
if (fails > 0) {
  console.error(`\n共 ${fails} 项断言失败`)
  process.exit(1)
}
console.log('\n全部通过')

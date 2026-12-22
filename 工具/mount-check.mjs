// 坐骑离线断言：用 fengari 直接加载真 LuaUI/WorldConfig.lua、Character.lua 与 EntityMgr_House.lua。
// 验的是：雪橇车占 1 号位、每坐骑独立空中旋转速度（雪橇车 < 人物）、挡伤顺序先雪橇车再企鹅、
// 木屋撞一次只在没有雪橇车时按概率判定。用法：npm run mount:check（退出码 0 = 全部通过）。

import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const require = createRequire(import.meta.url)
const fengari = require('fengari')
const { lua, lauxlib, lualib, to_luastring, to_jsstring } = fengari
const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const wc = readFileSync(join(ROOT, 'LuaUI/WorldConfig.lua'), 'utf8')
const chSrc = readFileSync(join(ROOT, 'LuaUI/FrontLayer/Character.lua'), 'utf8')
const houseSrc = readFileSync(join(ROOT, 'LuaUI/FrontLayer/EntityMgr_House.lua'), 'utf8')

const L = lauxlib.luaL_newstate()
lualib.luaL_openlibs(L)
const run = (code, name) => {
  const st = lauxlib.luaL_dostring(L, to_luastring(code))
  if (st !== lua.LUA_OK) {
    console.error('LUA ERR', name, to_jsstring(lua.lua_tostring(L, -1)))
    process.exit(2)
  }
}

run(
  `
local W = load([===[${wc}]===], 'WorldConfig')()
package.preload['WorldConfig'] = function() return W end

local function ctl()
  return setmetatable({}, { __index = function(t, k)
    if k == 'GetChild' then return function() return ctl() end end
    if k == 'GetScripts' then return function() return {} end end
    return function() end
  end })
end

local logs = {}
local realPrint = print
_G.print = function(...) logs[#logs+1] = table.concat({...}, ' ') end
_G.game = { GetUICanvasSize = function() return 1600 end, InstantiateClientUIControl = function() return ctl() end }
local frontScript = { path = 'FrontLayer/FrontRoot', Invoke = function(self, name, ...)
  if name == 'QueryEnvState' then return false, false, 0, 0, 0, 0, false, 0, 0, 0 end
  return nil
end }
local visualScript = { path = 'FrontLayer/PixelPlayer', Invoke = function() end }
local root = ctl()
root.parent = ctl()
root.parent.GetScripts = function() return { frontScript } end
root.GetScripts = function() return { visualScript } end
_G.script = { object = root, EnableUpdate = function() end }

local env = setmetatable({}, { __index = _G })
local chunk = load([===[${chSrc}]===], 'Character', 't', env)
chunk()
_G.CH = env

local ok = true
local function report(cond, name, detail)
  if not cond then ok = false end
  print((cond and 'PASS ' or 'FAIL ') .. name .. (detail and (' | ' .. detail) or ''))
end

report(W.Mounts.Sled.bit == 1 and W.Mounts.Sled.level == 1, '雪橇车占 1 号位')
report(W.Mounts.Sled.flipSpeedDeg < W.Character.flipSpeedDeg, '雪橇车空中旋转速度 < 人物',
  tostring(W.Mounts.Sled.flipSpeedDeg) .. ' < ' .. tostring(W.Character.flipSpeedDeg))
report(type(W.Mounts.Penguin.flipSpeedDeg) == 'number', '企鹅有独立空中旋转速度', tostring(W.Mounts.Penguin.flipSpeedDeg))
report(W.Physics.flipSpeedDeg == nil, '旧公共 flipSpeedDeg 已移除')

CH.OnInit()
-- 无坐骑：1 秒按住后空翻 460°
CH.OnPlayerInput(true)
CH.OnUpdate(0.5); CH.OnUpdate(0.5)
local _, rot0 = CH.QueryCharacterState()
report(math.abs(rot0 - 460) < 1, '无坐骑空中旋转 460°/s', string.format('rot=%.1f', rot0))

-- 雪橇车：260°/s
CH.SetMountBit(1, true)
CH.OnUpdate(0.5); CH.OnUpdate(0.5)
local _, rot1 = CH.QueryCharacterState()
report(math.abs((rot1 - rot0) - 260) < 1, '雪橇车空中旋转 260°/s', string.format('Δ=%.1f', rot1 - rot0))
report(CH.HasMount(1) == true, 'HasMount(1) 为真')
report(W.GetBlockingMount(1) == W.Mounts.Sled, '只有雪橇车时挡伤取雪橇车')
report(W.GetBottomMount(1) == W.Mounts.Sled, '只有雪橇车时取雪橇车')

-- 叠乘：雪橇车 + 企鹅
CH.SetMountBit(8, true)
CH.OnUpdate(0.5); CH.OnUpdate(0.5)
local _, rot2 = CH.QueryCharacterState()
report(math.abs((rot2 - rot1) - 260) < 1, '叠乘时旋转取最底层雪橇车 260°/s', string.format('Δ=%.1f', rot2 - rot1))
report(W.GetBlockingMount(9) == W.Mounts.Sled, '挡伤先雪橇车')
CH.SetMountBit(1, false)
report(W.GetBlockingMount(8) == W.Mounts.Penguin, '雪橇车掉落后挡伤轮到企鹅')
report(CH.HasMount(1) == false, '雪橇车掉落后 HasMount(1) 为假')
report(W.GetBottomMount(8) == W.Mounts.Penguin, '只剩企鹅时取企鹅')
CH.OnUpdate(0.5); CH.OnUpdate(0.5)
local _, rot3 = CH.QueryCharacterState()
report(math.abs((rot3 - rot2) - 460) < 1, '企鹅空中旋转 460°/s', string.format('Δ=%.1f', rot3 - rot2))

-- 木屋 OnCollide：已有雪橇车不判定；没有才掷骰子
local hEnv = setmetatable({}, { __index = _G })
load([===[${houseSrc}]===], 'House', 't', hEnv)()
_G.House = hEnv
local picked = 0
local has = false
local chHandle = { path = 'FrontLayer/Character', Invoke = function(self, name, bit)
  if name == 'HasMount' then return has end
  if name == 'OnEntityInteract' and bit then picked = picked + 1 end
end }
local chRoot = ctl()
chRoot.GetScripts = function() return { chHandle } end
local rootObj = { GetChild = function(_, n) return chRoot end }

local realRandom = math.random
math.random = function() return 0.1 end
has = true
House.OnCollide(rootObj, nil, nil, { worldX = 100 })
report(picked == 0, '已有雪橇车撞木屋不判定')
has = false
House.OnCollide(rootObj, nil, nil, { worldX = 100 })
report(picked == 1, '无雪橇车且命中概率 → 获得雪橇车')
math.random = function() return 0.9 end
House.OnCollide(rootObj, nil, nil, { worldX = 100 })
report(picked == 1, '无雪橇车但未命中概率 → 不获得')
math.random = realRandom
_G.print = realPrint
for i = 1, #logs do realPrint(logs[i]) end
return ok
`,
  'check'
)
if (!lua.lua_toboolean(L, -1)) {
  console.error('\n坐骑离线断言失败')
  process.exit(1)
}
console.log('\n全部通过')

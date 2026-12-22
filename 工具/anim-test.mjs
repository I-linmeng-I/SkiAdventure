// 控件帧 / 像素帧共用播放逻辑的离线断言（零平台依赖，用 fengari 跑真实 LuaUI 源码）。
// 用法：node 工具/anim-test.mjs  （= npm run anim:test）
// 验的是三件容易悄悄坏掉的事：
//   ① CtlBake 读出来的帧表字段与哨兵是否符合约定（每帧 8 字段、未变化打哨兵、第 1 帧全量）
//   ② 建池时（模板本身即第 1 帧）是否零写入
//   ③ 换帧是否只写变化字段、不写显隐、不写图片；重播是否回到第 1 帧复位

import { resolve } from 'node:path'
import { createRequire } from 'node:module'

const REPO = process.cwd()
const require = createRequire(resolve(REPO, 'package.json'))
const fengari = require('fengari')
const { lua, lauxlib, lualib, to_luastring } = fengari

const L = lauxlib.luaL_newstate()
lualib.luaL_openlibs(L)

const stubs = `
WRITES = { pos = 0, size = 0, color = 0, rot = 0, img = 0, visible = 0 }
ALIVE = 0
local function mkColor(r, g, b) return { r = r, g = g, b = b, a = 255 } end
local C1, C2 = mkColor(120, 128, 138), mkColor(40, 200, 40)

local function mkControl(name, imgId, x, y, w, h, rot, color)
  local c = { name = name, imageId = imgId, imageSource = 'StaticReference', children = {},
    _x = x or 0, _y = y or 0, _w = w or 0, _h = h or 0, _sx = 1, _sy = 1, _rot = rot or 0, _color = color }
  function c:SetActive() end
  function c:SetVisible() WRITES.visible = WRITES.visible + 1 end
  function c:GetChildren() return self.children end
  function c:GetChild(n)
    for i = 1, #self.children do if self.children[i].name == n then return self.children[i] end end
    return nil
  end
  function c:SetImage(src, id) WRITES.img = WRITES.img + 1; self.imageId = id end
  function c:SetPivot() end
  return setmetatable(c, {
    __index = function(t, k)
      if k == 'anchoredPositionX' then return rawget(t, '_x') end
      if k == 'anchoredPositionY' then return rawget(t, '_y') end
      if k == 'sizeDeltaX' then return rawget(t, '_w') end
      if k == 'sizeDeltaY' then return rawget(t, '_h') end
      if k == 'localScaleX' then return rawget(t, '_sx') end
      if k == 'localScaleY' then return rawget(t, '_sy') end
      if k == 'localRotationZ' then return rawget(t, '_rot') end
      if k == 'imageColor' then return rawget(t, '_color') end
      return nil
    end,
    __newindex = function(t, k, v)
      if k == 'anchoredPositionX' or k == 'anchoredPositionY' then WRITES.pos = WRITES.pos + 1
      elseif k == 'sizeDeltaX' or k == 'sizeDeltaY' then WRITES.size = WRITES.size + 1
      elseif k == 'localRotationZ' then WRITES.rot = WRITES.rot + 1
      elseif k == 'imageColor' then WRITES.color = WRITES.color + 1
      end
      rawset(t, k, v)
    end,
  })
end

-- 两帧模板：根 → 容器 → 图片（嵌套结构）；两张图片故意重名（按读取顺序当槽位，不靠名字）
-- a 在第 2 帧移动 / 放大 / 转 45° / 换色，b 两帧完全不动；非图片控件跳过
local function nestedFrame(first)
  local root = mkControl('frame', nil)
  local box = mkControl('外层容器', nil)
  if first then
    table.insert(box.children, mkControl('图片', 100001, 0, 0, 10, 10, 0, C1))
    table.insert(box.children, mkControl('图片', 100001, 20, 0, 10, 10, 0, C1))
    table.insert(box.children, mkControl('文字', nil, 0, 0, 4, 4, 0, C1)) -- 非图片控件：不参与槽位
  else
    table.insert(box.children, mkControl('图片', 100001, 5, 4, 12, 12, 45, C2))
    table.insert(box.children, mkControl('图片', 100001, 20, 0, 10, 10, 0, C1))
  end
  table.insert(root.children, box)
  table.insert(root.children, mkControl('外层文字', nil)) -- 非图片控件：跳过
  return root
end
local TEMPLATES = {
  [1] = function() return nestedFrame(true) end,
  [2] = function() return nestedFrame(false) end,
  [3] = function() -- 少一个图片控件：跨帧数量不一致必须报错
    local root = mkControl('frame3', nil)
    local box = mkControl('外层容器', nil)
    table.insert(box.children, mkControl('图片', 100001, 0, 0, 10, 10, 0, C1))
    table.insert(root.children, box)
    return root
  end,
}

game = {}
function game.InstantiateClientUIControl(idx) ALIVE = ALIVE + 1; return TEMPLATES[idx]() end
function game.DestroyClientUIControl() ALIVE = ALIVE - 1 end

Color = {}
function Color.FromRGBA(r, g, b, a) return { r = r, g = g, b = b, a = a or 255 } end
function Color.ToRGBA(c) return c.r, c.g, c.b, c.a end
Enum = { ImageSource = { StaticReference = 1 } }
package.loaded['WorldConfig'] = {
  ActiveScene = 'snow',
  Scenes = { snow = { pixel = { char = 'Anim/snow/CharBaked', missing = 'Anim/snow/MissingBaked' } } },
  Templates = { Rect = 9 },
}
package.loaded['Anim/snow/CharBaked'] = { marker = 1 }
`

function run(code, name) {
  const status = lauxlib.luaL_dostring(L, to_luastring(code))
  if (status !== lua.LUA_OK) {
    const p = lua.lua_tostring(L, -1)
    throw new Error(`${name}: ${p ? Buffer.from(p).toString('utf8') : '(non-string error)'}`)
  }
}

run(stubs, 'stubs')
run(
  `package.path = ${JSON.stringify(resolve(REPO, 'LuaUI').replaceAll('\\', '/'))} .. '/?.lua;' .. package.path\n` +
    `_G.Bake = require('Anim/CtlBake')\n_G.View = require('Anim/PixelView')\n_G.PixelDefs = require('Anim/PixelDefs')\n`,
  'modules'
)

run(
  `
-- 像素帧按场景解析：当前场景 pixel 表指定模块（仅角色），缺映射 / 缺模块直接报错
assert(PixelDefs.get('char').marker == 1, 'scene pixel map resolves module')
local okNoMap = pcall(function() PixelDefs.get('rock') end)
assert(okNoMap == false, 'unmapped appearance must error')
local okMissing = pcall(function() PixelDefs.get('missing') end)
assert(okMissing == false, 'missing pixel module must error')
local okUnknown = pcall(function() PixelDefs.get('no_such') end)
assert(okUnknown == false, 'unknown appearance must error')
`,
  'scenes'
)

run(
  `
-- ① 烘焙：嵌套容器 + 同名图片按顺序对齐 + 字段与哨兵
local def = Bake.bake({}, { frames = { 1, 2 }, fps = 10, loop = false })
assert(def.slots == 2, 'slots '..tostring(def.slots))
local f1, f2 = def.actions.anim.frames[1], def.actions.anim.frames[2]
assert(#f1 == 16 and #f2 == 16, 'frame field count '..#f1..'/'..#f2)
assert(f1[1] == 1 and f1[2] == 0 and f1[3] == 0 and f1[4] == 10 and f1[5] == 10, 'frame1 slot a full')
assert(f1[7] == 0 and f1[8] == 100001, 'frame1 rotation/img full')
assert(f2[2] == 5 and f2[3] == 4 and f2[4] == 12 and f2[5] == 12, 'frame2 slot a changed')
assert(f2[6] == 2 and f2[7] == 45 and f2[8] == 0, 'frame2 slot a colour/rotation/image')
assert(f2[10] == -5000 and f2[11] == -5000 and f2[12] == -1 and f2[13] == -1, 'frame2 slot b kept')
assert(f2[15] == 361, 'frame2 slot b rotation kept')
assert(#def.palette == 2, 'palette dedup '..#def.palette)
assert(ALIVE == 0, 'temp controls destroyed: '..tostring(ALIVE))

-- 跨帧图片数量不一致必须报错
local okCount = pcall(function()
  Bake.bake({}, { frames = { 1, 3 }, fps = 10, loop = false })
end)
assert(okCount == false, 'frame image count mismatch must error')

-- 时长契约：特效 duration 小于 (帧数-1)/fps ⇒ 必须报错（末帧会被截断）
local okShort = pcall(function()
  Bake.bake({}, { frames = { 1, 2 }, fps = 10, loop = false }, 0.05)
end)
assert(okShort == false, 'duration 过短应当报错')
local okOk = pcall(function()
  Bake.bake({}, { frames = { 1, 2 }, fps = 10, loop = false }, 0.1)
end)
assert(okOk == true, 'duration 合规时不应报错')

-- ② 建池：模板本身就是第 1 帧 ⇒ 零写入
WRITES.pos, WRITES.size, WRITES.rot, WRITES.color, WRITES.img, WRITES.visible = 0, 0, 0, 0, 0, 0
local pool = game.InstantiateClientUIControl(1)
local v = View.newCtl(pool, def)
assert(v.n == 2, 'ctl slots '..tostring(v.n))
assert(WRITES.pos + WRITES.size + WRITES.color + WRITES.rot == 0,
  'build wrote fields: '..WRITES.pos..'/'..WRITES.size..'/'..WRITES.color..'/'..WRITES.rot)

-- ③ 换帧：只写变化字段（图片嵌套在容器里且全部同名，按读取顺序对应）
v:update(0.1) -- 10fps ⇒ 第 2 帧
local slots = Bake.collectImages(pool)
assert(#slots == 2 and slots[1].name == '图片' and slots[2].name == '图片', 'nested same-name collection')
local a, b = slots[1], slots[2]
assert(a.anchoredPositionX == 5 and a.anchoredPositionY == 4, 'a moved')
assert(a.sizeDeltaX == 12 and a.sizeDeltaY == 12, 'a resized')
assert(a.localRotationZ == 45, 'a rotated '..tostring(a.localRotationZ))
assert(b.anchoredPositionX == 20 and b.sizeDeltaX == 10 and b.localRotationZ == 0, 'b untouched')
assert(WRITES.pos == 2 and WRITES.size == 2 and WRITES.rot == 1 and WRITES.color == 1,
  'writes: pos='..WRITES.pos..' size='..WRITES.size..' rot='..WRITES.rot..' color='..WRITES.color)
assert(WRITES.img == 0 and WRITES.visible == 0, 'no image/visibility writes')

-- ④ 重播：回到第 1 帧复位
v:play()
assert(a.anchoredPositionX == 0 and a.sizeDeltaX == 10 and a.localRotationZ == 0, 'replay resets')
assert(b.anchoredPositionX == 20 and b.localRotationZ == 0, 'replay keeps b')
`,
  'ctl'
)

console.log('anim:test OK —— 烘焙字段 / 哨兵 / 嵌套容器按序对齐 / 建池零写入 / 最小写入 / 重播复位 / 场景像素映射解析')

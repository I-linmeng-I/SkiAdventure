-- 序列帧播放器：像素帧与控件帧共用同一个 apply 循环，中间不判断外观来源。
-- 每帧每个槽位固定 8 个字段：槽位、x、y、宽、高、颜色、旋转、图片 id。
-- 未变化的字段用哨兵占位（x/y -5000、宽高 -1、颜色 -1、旋转 361、图片 0）：命中就跳过，不写控件。
-- 像素帧的槽位是代码建的矩形；控件帧的槽位是控件模板根下的图片控件（CtlBake 开局读出来的）。
-- 见 技术文档/动画呈现.md 五、六。

local WC = require('WorldConfig')
local CtlBake = require('Anim/CtlBake')

local PX = 0.5      -- 1 像素格 = 0.5 UI 单位
local RECT = 100001 -- 缺省图元：矩形
local TRANSPARENT = Color.FromRGBA(0, 0, 0, 0)

local STRIDE = 8
local X_KEEP = -5000 -- x / y 未变化
local SIZE_KEEP = -1 -- 宽 / 高未变化（颜色也用 -1，字段不同互不影响）
local COLOR_KEEP = -1
local ROT_KEEP = 361
local IMG_KEEP = 0

local View = {}
View.__index = View

local function buildPalette(src)
    local p = {}
    for i = 1, #src do
        local s = src[i]
        p[i] = Color.FromRGBA(tonumber(string.sub(s, 1, 2), 16), tonumber(string.sub(s, 3, 4), 16),
            tonumber(string.sub(s, 5, 6), 16), tonumber(string.sub(s, 7, 8), 16))
    end
    return p
end

-- 控件自己的颜色 → 调色板索引（控件帧的影子初值；颜色由 CtlBake 去重进调色板，必然能找到）
local function paletteIndexOf(src, c)
    local r, g, b, a = Color.ToRGBA(c)
    local key = string.format('%02x%02x%02x%02x', r, g, b, a)
    for i = 1, #src do
        if src[i] == key then return i end
    end
    return nil
end

-- host：向上挂池位的宿主控件；ax / ay：把「原点在脚底中心」的数据挪到宿主局部坐标系的偏移（UI 单位）
-- poolNOverride：可选池容量覆盖（用于按所有场景的最大值预建槽位，换场景不用重建池）
function View.new(host, def, ax, ay, poolNOverride)
    local v = setmetatable({
        host = host,
        def = def,
        ax = ax or 0,
        ay = ay or 0,
        px = PX, -- 像素帧：数据单位是「格」；控件帧改成 1（数据就是 UI 单位）
        pal = buildPalette(def.palette),
        slot = {}, -- 槽位控件，1 起
        n = poolNOverride or def.poolN,
        built = 0,
        -- 影子：上次真正写进控件的值（控件帧的图片源另存在 imgSrc，只读一次）
        sx = {}, sy = {}, sw = {}, sh = {}, sc = {}, sr = {}, si = {}, imgSrc = {},
        seen = {}, stamp = 0, -- 本帧用过哪些槽位（帧计数标记，零分配）
        prev = {}, prevN = 0, cur = {},
        name = '', act = nil, t = 0, frame = 1,
    }, View)
    v:setAction(def.default)
    return v
end

-- 控件帧：host 是池位（= 第 1 帧模板实例），槽位 = 用 CtlBake.collectImages 递归收集的图片控件
-- （与烘焙同一顺序；支持根下套容器；文本等非图片控件不参与）。
-- 美术摆的缩放在这里折算进尺寸、控件自身缩放归 1，之后帧数据里的宽高就是最终尺寸。
function View.newCtl(host, def)
    local slots = CtlBake.collectImages(host)
    local v = setmetatable({
        host = host,
        def = def,
        ax = 0,
        ay = 0,
        px = 1,
        pal = buildPalette(def.palette),
        slot = slots,
        n = 0,
        built = 0,
        sx = {}, sy = {}, sw = {}, sh = {}, sc = {}, sr = {}, si = {}, imgSrc = {},
        seen = {}, stamp = 0,
        prev = {}, prevN = 0, cur = {},
        name = '', act = nil, t = 0, frame = 1,
    }, View)
    v.n = #v.slot
    v.built = v.n
    for s = 1, v.n do
        local c = v.slot[s]
        local w = c.sizeDeltaX * c.localScaleX
        local h = c.sizeDeltaY * c.localScaleY
        if w ~= c.sizeDeltaX then c.sizeDeltaX = w end
        if h ~= c.sizeDeltaY then c.sizeDeltaY = h end
        if c.localScaleX ~= 1 then c.localScaleX = 1 end
        if c.localScaleY ~= 1 then c.localScaleY = 1 end
        v.sx[s], v.sy[s], v.sw[s], v.sh[s] = c.anchoredPositionX, c.anchoredPositionY, w, h
        v.sr[s], v.si[s], v.imgSrc[s] = c.localRotationZ, c.imageId, c.imageSource
        v.sc[s] = paletteIndexOf(def.palette, c.imageColor)
    end
    local act = def.actions[def.default]
    v.act, v.name = act, def.default
    if #act.frames > 1 then v:apply() end -- 单帧：模板本身就是那一帧，不铺
    return v
end

-- 分帧建槽位（InstantiateClientUIControl ≈ 92~150µs/个），返回是否建满
function View:step(budget)
    local def = self.def
    while budget > 0 and self.built < self.n do
        self.built = self.built + 1
        local s = self.built
        local c = game.InstantiateClientUIControl(WC.Templates.Rect, self.host)
        c:SetActive(true)
        c:SetPivot(0, 0) -- 左下角做锚：anchoredPosition 就是「格坐标 × PX + 偏移」
        c.anchoredPositionX = 0
        c.anchoredPositionY = 0
        c.sizeDeltaX = 0 -- 宽 0 = 不占屏幕，本帧用到时再写
        c.sizeDeltaY = PX
        c.imageColor = TRANSPARENT
        c:SetVisible(true)
        local t = def.slotType[s]
        if t ~= RECT then c:SetImage(Enum.ImageSource.StaticReference, t) end
        self.slot[s] = c
        self.sr[s] = 0 -- 新控件旋转 0、图片 0：影子先记上，首次写帧不重复写这两项
        self.si[s] = 0
        budget = budget - 1
    end
    return self.built >= self.n
end

function View:builtAll()
    return self.built >= self.n
end

-- 单帧动作不推进时间：宿主据此关掉逐帧更新
function View:static()
    return self.act ~= nil and #self.act.frames == 1
end

function View:setAction(name)
    if name == self.name then return end
    local act = self.def.actions[name]
    if act == nil then return end -- 数据里没有这个动作：什么都不做，保持上一动作（离线校验负责拦住）
    self.act, self.name = act, name
    self.t, self.frame = 0, 1
    self:apply()
end

-- 特效池位复用：回到第 1 帧重播。第 1 帧是全量数据，负责把上一轮留下的姿态/图片复位。
function View:play()
    if self.act == nil then return end
    self.t, self.frame = 0, 1
    self:apply()
end

-- 写当前帧：哨兵字段直接跳过，其余只有真正变了才落到控件上；
-- 上一帧用过、这一帧没用的槽位写宽 0（控件帧每帧都列全部槽位，用不到这条）。
function View:apply()
    if self.act == nil or self.built < self.n then return end
    local f = self.act.frames[self.frame]
    local slot, sx, sy, sw, sh, sc, sr, si, src = self.slot, self.sx, self.sy, self.sw, self.sh, self.sc,
        self.sr, self.si, self.imgSrc
    local pal = self.pal
    local px, ax, ay = self.px, self.ax, self.ay
    self.stamp = self.stamp + 1
    local stamp, seen, cur = self.stamp, self.seen, self.cur
    local n = 0

    for i = 1, #f, STRIDE do
        local s = f[i]
        local c = slot[s]
        local x = f[i + 1]
        if x ~= X_KEEP then
            x = x * px + ax
            if sx[s] ~= x then
                sx[s] = x
                c.anchoredPositionX = x
            end
        end
        local y = f[i + 2]
        if y ~= X_KEEP then
            y = y * px + ay
            if sy[s] ~= y then
                sy[s] = y
                c.anchoredPositionY = y
            end
        end
        local w = f[i + 3]
        if w ~= SIZE_KEEP then
            w = w * px
            if sw[s] ~= w then
                sw[s] = w
                c.sizeDeltaX = w
            end
        end
        local h = f[i + 4]
        if h ~= SIZE_KEEP then
            h = h * px
            if sh[s] ~= h then
                sh[s] = h
                c.sizeDeltaY = h
            end
        end
        local ci = f[i + 5]
        if ci ~= COLOR_KEEP and sc[s] ~= ci then
            sc[s] = ci
            c.imageColor = pal[ci]
        end
        local rot = f[i + 6]
        if rot ~= ROT_KEEP and sr[s] ~= rot then
            sr[s] = rot
            c.localRotationZ = rot
        end
        local img = f[i + 7]
        if img ~= IMG_KEEP and si[s] ~= img then
            si[s] = img
            c:SetImage(src[s] or Enum.ImageSource.StaticReference, img)
        end
        seen[s] = stamp
        n = n + 1
        cur[n] = s
    end

    local prev = self.prev
    for k = 1, self.prevN do
        local s = prev[k]
        if seen[s] ~= stamp then
            sw[s] = 0
            slot[s].sizeDeltaX = 0
        end
    end

    self.prev, self.cur = cur, prev
    self.prevN = n
end

function View:update(dt)
    local act = self.act
    if act == nil or #act.frames == 1 then return end
    self.t = self.t + dt
    local nf = #act.frames
    local idx = math.floor(self.t * act.fps) + 1
    if act.loop then
        idx = (idx - 1) % nf + 1
    elseif idx > nf then
        idx = nf
    end
    if idx ~= self.frame then
        self.frame = idx
        self:apply()
    end
end

-- 换场景复用控件帧池位：不重建控件，校验图片槽位数一致后清影子并重套第 1 帧。
function View:rebindCtl(def)
    if #self.slot ~= def.slots then
        error(string.format('[PIXEL] 换场景模板图片槽位数不一致: 原 %d ≠ 新 %d', #self.slot, def.slots))
    end
    self.def = def
    self.pal = buildPalette(def.palette)
    self.sx, self.sy, self.sw, self.sh, self.sc, self.sr, self.si = {}, {}, {}, {}, {}, {}, {}
    self.prev, self.prevN = {}, 0
    self.act, self.name = def.actions[def.default], def.default
    self.t, self.frame = 0, 1
    self:apply()
end

-- 换场景复用像素帧池位：校验新数据槽位数不超过预建容量后更新图元、清影子并重套第 1 帧。
function View:rebindPixel(def)
    if def.poolN > self.n then
        error(string.format('[PIXEL] 换场景像素槽位数超出池容量: 新 %d > 池 %d', def.poolN, self.n))
    end
    self.def = def
    self.pal = buildPalette(def.palette)
    for s = 1, self.built do
        local c = self.slot[s]
        local t = def.slotType[s] or RECT
        c:SetImage(Enum.ImageSource.StaticReference, t)
    end
    self.sx, self.sy, self.sw, self.sh, self.sc, self.sr, self.si = {}, {}, {}, {}, {}, {}, {}
    self.prev, self.prevN = {}, 0
    local name = self.name
    if def.actions[name] == nil then name = def.default end
    self.act, self.name = def.actions[name], name
    self.t, self.frame = 0, 1
    self:apply()
end

-- 供调试 / 压测：当前动作名、已建槽位、总槽位、上一帧写了几项
function View:state()
    return self.name, self.built, self.n, self.prevN
end

return View

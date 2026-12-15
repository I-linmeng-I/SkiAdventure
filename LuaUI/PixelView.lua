-- 像素外观播放器：把一份烘焙外观（AnimBaked.lua 的一项）铺到一组矩形子控件上。
-- 角色 / 坐骑 / 石头 / 跳台 / 特效共用这一份实现，不按实体类型分支 —— 见 技术文档/动画呈现.md 五。

local WC = require('WorldConfig')

local PX = 0.5      -- 1 像素格 = 0.5 UI 单位
local RECT = 100001 -- 缺省图元：矩形
local TRANSPARENT = Color.FromRGBA(0, 0, 0, 0)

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

-- host：向上挂池位的宿主控件；ax / ay：把「原点在脚底中心」的数据挪到宿主局部坐标系的偏移（UI 单位）
function View.new(host, def, ax, ay)
    local v = setmetatable({
        host = host,
        def = def,
        ax = ax or 0,
        ay = ay or 0,
        pal = buildPalette(def.palette),
        slot = {}, -- 槽位控件，1 起
        n = def.poolN,
        built = 0,
        sx = {}, sy = {}, sw = {}, sh = {}, sc = {}, -- 影子：上次真正写进控件的值
        seen = {}, stamp = 0,                        -- 本帧用过哪些槽位（帧计数标记，零分配）
        prev = {}, prevN = 0, cur = {},
        name = '', act = nil, t = 0, frame = 1,
    }, View)
    v:setAction(def.default)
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

-- 写当前帧：只有真正变了的字段才落到控件上；上一帧用过、这一帧没用的槽位写宽 0
function View:apply()
    if self.act == nil or self.built < self.n then return end
    local f = self.act.frames[self.frame]
    local slot, sx, sy, sw, sh, sc, pal = self.slot, self.sx, self.sy, self.sw, self.sh, self.sc, self.pal
    local ax, ay = self.ax, self.ay
    self.stamp = self.stamp + 1
    local stamp, seen, cur = self.stamp, self.seen, self.cur
    local n = 0

    for i = 1, #f, 6 do
        local s = f[i]
        local x = f[i + 1] * PX + ax
        local y = f[i + 2] * PX + ay
        local w = f[i + 3] * PX
        local h = f[i + 4] * PX
        local ci = f[i + 5]
        local c = slot[s]
        if sx[s] ~= x then
            sx[s] = x
            c.anchoredPositionX = x
        end
        if sy[s] ~= y then
            sy[s] = y
            c.anchoredPositionY = y
        end
        if sw[s] ~= w then
            sw[s] = w
            c.sizeDeltaX = w
        end
        if sh[s] ~= h then
            sh[s] = h
            c.sizeDeltaY = h
        end
        if sc[s] ~= ci then
            sc[s] = ci
            c.imageColor = pal[ci]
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

-- 供调试 / 压测：当前动作名、已建槽位、总槽位、上一帧写了几项
function View:state()
    return self.name, self.built, self.n, self.prevN
end

return View

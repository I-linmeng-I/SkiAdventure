-- 金币实体管理器（挂在 FrontRoot/Mgr_Coin 空容器上）
-- 契约见 TerrainChunk.lua：Produce / OnCollide 必须是裸全局函数（Invoke 按函数名查找）。
-- 外观不在这里画：由 WorldConfig.Entities.Coin.anim 指向的外观数据统一驱动。
-- 金币是一次性实体：TerrainChunk 先隐藏控件再回调 OnCollide，天然防重复触发。
-- 摆放走「按块概率自产」：一次调用里定完「要不要、几组、每组几颗、摆在哪」，不跨块续接
-- （同一段世界只归一个块、只决策一次，见 技术文档/渲染编排.md §八），所以这里允许 math.random。
-- 摆放依据是地形块的「实际摆放表」：只按表里真正摆出来的跳台铺直线，并让开表里已占的位置。

local W = require('WorldConfig')
local E = W.Entities.Coin
local P = W.Physics

local CONFIG = {
    id = E.id,
    anim = E.anim, -- 外观数据键（AnimBaked.lua 里的项）
    maxPerChunk = E.maxPerChunk,
    globalMax = E.globalMax,
    spawnChance = E.spawnChance,
    hasCollider = true,
    isRamp = false,
    oneShot = true,
    isEffect = false,
    width = E.width,
    height = E.height,
    batch = E.batch, -- 生成批次：回绕首帧算第一批，次帧算第二批（金币放第二批）
}

function OnInit()
    -- 本脚本在 Produce 里查地表高度（跳台金币线）：里程缓坡窗口需要起点，与路牌 / 地形块同值
    W.SetRunOrigin(game.GetUICanvasSize() * W.Terrain.playerAnchorX)
    local front = script.object.parent:GetScripts()[1]
    front:Invoke('RegisterEntityManager', script, CONFIG)
end

-- 贴地高度：0.5 = 外观底面正好落在地表线上（地形块会按每颗自己的 x 查高度）
local function groundOffset()
    return E.height * E.groundRatio
end

-- ===== 摆放用的「已占位置」清单 =====
-- 来源两处：本块「实际摆放表」（跳台/石头/前面批次的金币）+ 本趟刚生成的金币。
-- 判定口径：两中心距 < 各自半宽之和 ⇒ 视为重叠，金币让开（金币之间就是「一个金币宽」）。

local function collectOccupied(placed)
    local occupied = {}
    if placed == nil then return occupied end
    for _, rec in pairs(placed) do
        local w = rec.w or 0
        for i = 1, #rec.items do
            occupied[#occupied + 1] = { x = rec.items[i].worldX, w = w }
        end
    end
    return occupied
end

local function isClear(occupied, wx)
    local half = E.width * 0.5
    for i = 1, #occupied do
        local o = occupied[i]
        if math.abs(wx - o.x) < half + o.w * 0.5 then return false end
    end
    return true
end

local function pushCoin(out, occupied, wx, offsetY)
    out[#out + 1] = { worldX = wx, offsetY = offsetY }
    occupied[#occupied + 1] = { x = wx, w = E.width } -- 同一趟里后面的金币立刻能看到它
end

-- 跳台直线：从板面右端沿一条固定仰角的直线射出。
-- 真实轨迹是抛物线（离台时被硬给一个向上的速度），直线只覆盖起跳后能吃到的那一段，
-- 所以长度与仰角都进配置：仰角 = 起跳方向 × lineAngleScale（1 = 沿起跳方向，越小越贴弹道）。
-- 只有本块真的摆出了跳台才铺；整条线越过块末就一条都不铺（不截半条）。
local function emitRampLine(out, occupied, rampX, limitX, quota)
    local R = W.Entities.Ramp
    local halfW = R.width * 0.5
    local rotDeg = R.tiltUpDeg - W.SlopeDegAt(rampX)
    local exitX = rampX + halfW * math.cos(math.rad(rotDeg))
    local exitY = W.HeightAt(rampX) + R.height * 0.5 + halfW * math.sin(math.rad(rotDeg))
    local launchDeg = math.deg(math.atan(P.rampLaunchMinVy, P.baseMaxSpeedX)) * E.lineAngleScale
    local tanA = math.tan(math.rad(launchDeg))

    local n = math.floor(E.lineLen / E.gap)
    if exitX + n * E.gap > limitX then return end
    for i = 1, n do
        if #out >= quota then return end
        local wx = exitX + i * E.gap
        if isClear(occupied, wx) then
            pushCoin(out, occupied, wx, exitY + (wx - exitX) * tanA - W.HeightAt(wx))
        end
    end
end

-- 产出（自产清单）：一趟算完 —— 要不要出、出几组、每组几颗、摆在哪。
-- 入参 quota = 环境容器给的本次剩余名额（也可能是本块池位数，取小）。
-- 入参 placed = 本块「已决定」的实际摆放表（只读，结构 { kind = { w, items } }）。
function Produce(x0, x1, summary, quota, placed)
    if quota <= 0 then return {} end
    if math.random() > E.spawnChance then return {} end -- 这一段地形不出金币

    local out = {}
    local occupied = collectOccupied(placed)
    local halfW = E.width * 0.5
    local limitX = x1 - halfW -- 单颗金币允许的最右位置；整组越过它就不生成

    -- 跳台直线优先铺：只认表里真正摆出来的跳台（被名额裁掉的块没有直线）
    local ramps = placed ~= nil and placed.ramp ~= nil and placed.ramp.items or nil
    if ramps ~= nil and #ramps > 0 then
        emitRampLine(out, occupied, ramps[1].worldX, limitX, quota)
    end

    local groups = E.groupsMin + math.floor(math.random() * (E.groupsMax - E.groupsMin + 1))
    local x = math.max(x0, E.safeX) + halfW

    for _ = 1, groups do
        if #out >= quota then break end
        if math.random() < E.arcChance then
            -- 装饰弧：最后一颗越过块末就整组不生成
            if x + E.arcSpan > limitX then break end
            local n = E.arcCount
            local denom = math.max(n - 1, 1) -- 只有 1 颗时不能除 0
            for i = 1, n do
                if #out >= quota then return out end
                local t = (i - 1) / denom
                local wx = x + t * E.arcSpan
                if isClear(occupied, wx) then
                    pushCoin(out, occupied, wx, groundOffset() + E.arcRise * 4 * t * (1 - t))
                end
            end
            x = x + E.arcSpan + E.groupGap
        else
            local n = E.countMin + math.floor(math.random() * (E.countMax - E.countMin + 1))
            -- 贴地串：最后一颗越过块末就整组不生成（不截半串）
            if x + (n - 1) * E.gap > limitX then break end
            for _ = 1, n do
                if #out >= quota then return out end
                if isClear(occupied, x) then pushCoin(out, occupied, x, groundOffset()) end
                x = x + E.gap
            end
            x = x + E.groupGap
        end
    end
    return out
end

-- 拾取：只做两件事 —— 把「吃到金币」扔进瞬变事件通道（读后清空，不会漏）+ 打一行日志。
-- 计数真相在环境侧，金币管理器自己不攒数值。
function OnCollide(chunkObj, ctrl, collider, data, cx, cy, topCos)
    local front = script.object.parent:GetScripts()[1]
    front:Invoke('PushTransientEvent', 'pick_coin', 1)
    print(string.format('[COIN] 拾取 worldX=%.0f', data.worldX))
end

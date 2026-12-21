-- 跳台实体管理器（挂在 FrontRoot/Mgr_Ramp 空容器上）
-- 契约见 TerrainChunk.lua：Produce 必须是裸全局函数（Invoke 按函数名查找）。
-- 外观不在这里画：由 WorldConfig.Entities.Ramp.anim 指向的外观数据统一驱动。
-- 跳台的支撑力方向改写由 TerrainChunk.CheckSAT + FrontRoot 持续处理，这里不需要 OnCollide。

local W = require('WorldConfig')
local E = W.Entities.Ramp

local CONFIG = {
    id = E.id,
    renderLayer = E.renderLayer,
    anim = E.anim,         -- 外观数据键（AnimBaked.lua 里的项），实体池按它建像素槽位
    template = E.template, -- 客户端控件模板索引（美术手动摆放；与 anim 互斥）
    maxPerChunk = E.maxPerChunk,
    globalMax = E.globalMax,
    spawnChance = E.spawnChance,
    hasCollider = true,
    isRamp = true,
    oneShot = false,
    isEffect = false,
    width = E.width,
    height = E.height,
    tiltUpDeg = E.tiltUpDeg,
    minSpacing = E.minSpacing,
    batch = 3, -- 生成批次：跳台在第三批（能看见房子与石头/告示板的已决定表，用来避让）
}

function OnInit()
    -- 本脚本经 WorldConfig.RampSlots 查地表坡度（陡坡过滤）：里程缓坡窗口需要起点，与路牌 / 地形块 / 金币管理器同值
    W.SetRunOrigin(game.GetUICanvasSize() * W.Terrain.playerAnchorX)
    local front = script.object.parent:GetScripts()[1]
    front:Invoke('RegisterEntityManager', script, CONFIG)
end

-- 与已决定石头的间距：中心距 ≥ rockMinGap（石头前后都算）
local function clearOfRocks(x, rec)
    if rec == nil then return true end
    for i = 1, #rec.items do
        if math.abs(x - rec.items[i].worldX) < E.rockMinGap then return false end
    end
    return true
end

-- 路牌：位置是里程点的纯函数，左/中/右三段一起算 ⇒ 块缝两侧也不会留出跳台（块内 placed 表看不到邻块的牌子）。
-- 牌子没配模板时整局不生成路牌，这里直接给空表，省掉无用避让。
local function signXsNear(x0, x1, originX)
    if W.Entities.Sign.template == nil then return {} end
    local w = x1 - x0
    local xs = {}
    local function add(a, b)
        local slots = W.SignSlots(a, b, originX)
        for i = 1, #slots do xs[#xs + 1] = slots[i].worldX end
    end
    add(x0 - w, x0)
    add(x0, x1)
    add(x1, x1 + w)
    return xs
end

local function clearOfSigns(x, xs)
    for i = 1, #xs do
        if math.abs(x - xs[i]) < E.signMinGap then return false end
    end
    return true
end

-- 房子：房子在第一批决策，它划下的清净半径内不许落跳台（与躲石头 / 路牌同一套做法）
-- 附近房屋位置用 WorldConfig.HouseXsNear 算（含邻块的房子，块划分一致 ⇒ 缝对面也算得到）
local function clearOfHouses(x, xs)
    local clear = W.Entities.House.clearRadius
    for i = 1, #xs do
        if math.abs(x - xs[i]) < clear then return false end
    end
    return true
end

-- 产出（自产清单）：一次调用里完成"要不要出、要几个、摆在哪"，返回摆放清单（空表 = 这段地形不出跳台）
-- 入参 quota = 环境容器给的本次剩余名额（也可能是本块池位数，取小）
-- 入参 placed = 本块「已决定」的实际摆放表（第 1 批的房子、第 2 批的石头/告示板已在里面）
function Produce(x0, x1, summary, quota, placed)
    if quota <= 0 then return {} end
    local xs = W.RampSlots(x0, x1) -- 候选位置已按陡坡过滤（见 WorldConfig.RampSlots）
    local signs = signXsNear(x0, x1, summary.originX)
    local w = x1 - x0
    local houses = W.HouseXsNear(x0 - w, x1 + w, summary.originX)
    local out = {}
    for i = 1, #xs do
        if #out >= quota then break end
        local x = xs[i]
        -- 石头前后都要留 rockMinGap；路牌前后都要留 signMinGap；房子清净半径内不落台（都含块缝两侧）
        if clearOfRocks(x, placed and placed.rock) and clearOfSigns(x, signs) and clearOfHouses(x, houses) then
            out[#out + 1] = { worldX = x, offsetY = E.height * 0.5 }
        end
    end
    return out
end

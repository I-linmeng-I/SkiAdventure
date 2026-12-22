-- 石头实体管理器（挂在 FrontRoot/Mgr_Rock 空容器上）
-- 契约见 TerrainChunk.lua：Produce / OnCollide 必须是裸全局函数。
-- 外观不在这里画：由 WorldConfig.Entities.Rock.visual 指定的外观统一驱动（两态：像素帧 / 控件帧）。
-- 石头是一次性实体：TerrainChunk 先隐藏控件再回调 OnCollide，天然防重复触发。

local W = require('WorldConfig')
local E = W.Entities.Rock

local CONFIG = {
    id = E.id,
    renderLayer = E.renderLayer,
    visual = E.visual, -- 外观来源（两态：像素帧 / 控件帧）
    maxPerChunk = E.maxPerChunk,
    globalMax = E.globalMax,
    spawnChance = E.spawnChance,
    hasCollider = true,
    isRamp = false,
    oneShot = true,
    isEffect = false,
    width = E.width,
    height = E.height,
    minSpacing = E.minSpacing,
    batch = 2, -- 生成批次：石头与告示板 / 树同批（排在房子之后）：避让房子占下的空地
}

function OnInit()
    -- 本脚本经 WorldConfig.RampSlots 查地表坡度（石头避让跳台）：里程缓坡窗口需要起点，与路牌 / 地形块 / 金币管理器同值
    W.SetRunOrigin(game.GetUICanvasSize() * W.Terrain.playerAnchorX)
    local front = script.object.parent:GetScripts()[1]
    front:Invoke('RegisterEntityManager', script, CONFIG)
end

function SetRunSeed(seed, sceneName) W.SetRunSeed(seed, sceneName) end

-- 产出（自产清单）：一次调用里完成"要不要出、要几个、摆在哪"，返回摆放清单（空表 = 这段地形不出石头）
-- 入参 quota = 环境容器给的本次剩余名额（也可能是本块池位数，取小）
-- 入参 placed = 本块「已决定」的实际摆放表（房子先决策，落在里面）
-- 纯函数、确定性（走坐标哈希，不用 math.random）
function Produce(x0, x1, summary, quota, placed)
    if quota <= 0 then return {} end
    if W.RunHash(x0, E.seed + 5) > E.spawnChance then return {} end -- 这段地形不出石头
    local count = 1 + math.floor(W.RunHash(x0, E.seed + 6) * E.maxPerChunk)
    if count > quota then count = quota end                         -- 与剩余名额取小

    local out = {}
    local halfW = E.width * 0.5
    local minGap = W.Entities.Ramp.rockMinGap
    -- 左/中/右三段的候选跳台位置都避让：块缝两侧的跳台也不会和石头贴在一起。
    -- 与跳台管理器共用 WorldConfig.RampSlots，避免两处哈希种子漂移导致避让漏掉某个跳台。
    local chunkW = x1 - x0
    local rampXs = {}
    local function addSlots(a, b)
        local xs = W.RampSlots(a, b)
        for i = 1, #xs do rampXs[#rampXs + 1] = xs[i] end
    end
    addSlots(x0 - chunkW, x0)
    addSlots(x0, x1)
    addSlots(x1, x1 + chunkW)

    local x = math.max(x0, E.safeX) + halfW + W.RunHash(x0, E.seed + 1) * E.minSpacing * 0.5
    -- 房子（清净半径）与跳台（rockMinGap）都要避让。两条约束都是「往右顺延」，所以做成收敛循环：
    -- 反复比对直到位置不再变化，收敛后再复验一次 —— 不允许「先躲房子、再躲跳台」各做一遍就算完，
    -- 因为躲跳台的那次顺延可能把位置挪进房子的清净半径（实测过 11px 的反例）。
    local houseXs = W.HouseXsNear(x0 - chunkW, x1 + chunkW, summary.originX)
    local clearH = W.Entities.House.clearRadius

    -- 该位置被哪条约束挡住？返回要顺延到的位置；都不挡 = nil
    local function pushTarget(wx)
        for i = 1, #houseXs do
            if math.abs(wx - houseXs[i]) < clearH then return houseXs[i] + clearH + E.rampNudge end
        end
        for i = 1, #rampXs do
            if math.abs(wx - rampXs[i]) < minGap then return rampXs[i] + minGap + E.rampNudge end
        end
        return nil
    end

    for _ = 1, count do
        local nx = pushTarget(x)
        for _ = 1, 12 do
            if nx == nil then break end
            x = nx
            nx = pushTarget(x)
        end
        if x > x1 - halfW then break end
        if nx ~= nil then
            x = x + E.minSpacing -- 推到块外 / 约束互相顶住：这块石头不产出，也不硬塞
        else
            out[#out + 1] = { worldX = x, offsetY = E.height * E.sinkRatio }
            x = x + E.minSpacing
        end
    end
    return out
end

-- 撞石头：块内播碎石特效 + 通知角色（带接触法线与顶面法线的余弦，由角色判踩顶）
function OnCollide(chunkObj, ctrl, collider, data, cx, cy, topCos)
    local chunk = chunkObj:GetScripts()[1]
    chunk:Invoke('PlayChunkEffect', 'rock_fx', cx, cy + 20)
    local ch = W.GetScript(chunkObj.parent:GetChild('Character'), 'FrontLayer/Character')
    ch:Invoke('OnEntityInteract', 'hit_rock', data, topCos, E.fallDeg)
end

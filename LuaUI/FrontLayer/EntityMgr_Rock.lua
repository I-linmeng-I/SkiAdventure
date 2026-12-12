-- 石头实体管理器（挂在 FrontRoot/Mgr_Rock 空容器上）
-- 契约见 TerrainChunk.lua：Produce / Render / OnCollide 必须是裸全局函数。
-- 石头是一次性实体：TerrainChunk 先隐藏控件再回调 OnCollide，天然防重复触发。

local W = require('WorldConfig')
local E = W.Entities.Rock

local CONFIG = {
    id = E.id,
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
}

function OnInit()
    local front = script.object.parent:GetScripts()[1]
    local selfHandle = script.object:GetScripts()[1]
    front:Invoke('RegisterEntityManager', selfHandle, CONFIG)
end

-- 产出（自产清单）：一次调用里完成"要不要出、要几个、摆在哪"，返回摆放清单（空表 = 这段地形不出石头）
-- 入参 quota = 环境容器给的本次剩余名额（也可能是本块池位数，取小）；纯函数、确定性（走坐标哈希，不用 math.random）
function Produce(x0, x1, summary, quota)
    if quota <= 0 then return {} end
    if W.Hash(x0, E.seed + 5) > E.spawnChance then return {} end -- 这段地形不出石头
    local count = 1 + math.floor(W.Hash(x0, E.seed + 6) * E.maxPerChunk)
    if count > quota then count = quota end -- 与剩余名额取小

    local out = {}
    local halfW = E.width * 0.5
    local ramp = W.Entities.Ramp
    -- 本块跳台坐标：与跳台管理器共用 WorldConfig.RampSlots，避免两处哈希种子漂移导致避让漏掉某个跳台
    local rampXs = W.RampSlots(x0, x1)

    local x = math.max(x0, E.safeX) + halfW + W.Hash(x0, E.seed + 1) * E.minSpacing * 0.5
    for _ = 1, count do
        -- 若当前位置落在跳台安全区内，顺延到跳台右侧空地再放置
        for i = 1, #rampXs do
            local guard = ramp.width * 0.5 + halfW + E.rampGuard
            if math.abs(x - rampXs[i]) < guard then
                x = rampXs[i] + guard + E.rampNudge
            end
        end
        if x > x1 - halfW then break end
        out[#out + 1] = { worldX = x, offsetY = E.height * E.sinkRatio }
        x = x + E.minSpacing
    end
    return out
end

-- 深灰底白字占位
function Render(ctrl, collider, item, localX, localY, slopeDeg)
    local bg, fg = E.bgColor, E.fontColor
    ctrl.text = '石头'
    ctrl.fontSize = 20
    ctrl.bgColor = Color.FromRGBA(bg[1], bg[2], bg[3], bg[4])
    ctrl.fontColor = Color.FromRGBA(fg[1], fg[2], fg[3], fg[4])
    ctrl.horizontalAlignment = Enum.TextHorizontalAlignment.Middle
    ctrl.verticalAlignment = Enum.TextVerticalAlignment.Middle
    ctrl:SetVisible(true)
end

-- 撞石头：块内播碎石特效 + 通知角色摔倒
function OnCollide(chunkObj, ctrl, collider, data, cx, cy)
    local chunk = chunkObj:GetScripts()[1]
    chunk:Invoke('PlayChunkEffect', 'rock_fx', cx, cy + 20)
    local ch = chunkObj.parent:GetChild('Character'):GetScriptByPath('FrontLayer/Character')
    ch:Invoke('OnEntityInteract', 'hit_rock', data)
end

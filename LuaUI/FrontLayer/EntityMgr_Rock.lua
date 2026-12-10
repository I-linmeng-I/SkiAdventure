-- 石头实体管理器（挂在 FrontRoot/Mgr_Rock 空容器上）
-- 契约见 TerrainChunk.lua：Produce / Render / OnCollide 必须是裸全局函数。
-- 石头是一次性实体：TerrainChunk 先隐藏控件再回调 OnCollide，天然防重复触发。

local W = require('WorldConfig')
local E = W.Entities.Rock

local SAFE_X = 420 -- 出生点前 420px 不生成
local SEED = 21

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
    local parentCtl = script.object.parent
    local front = parentCtl and parentCtl:GetScripts()[1]
    if front == nil then
        print('[ROCK] 未找到 FrontRoot 脚本，石头不生效')
        return
    end
    local selfHandle = script.object:GetScripts()[1] or script
    front:Invoke('RegisterEntityManager', selfHandle, CONFIG)
end

-- 产出（自产清单）：一次调用里完成"要不要出、要几个、摆在哪"，返回摆放清单（空表 = 这段地形不出石头）
-- 入参 quota = 环境容器给的本次剩余名额（也可能是本块池位数，取小）；纯函数、确定性（走坐标哈希，不用 math.random）
function Produce(x0, x1, summary, quota)
    if quota == nil or quota <= 0 then return {} end
    if W.Hash(x0, SEED + 5) > E.spawnChance then return {} end -- 这段地形不出石头
    local count = 1 + math.floor(W.Hash(x0, SEED + 6) * E.maxPerChunk)
    if count > quota then count = quota end -- 与剩余名额取小

    local out = {}
    local halfW = E.width * 0.5
    local ramp = W.Entities.Ramp
    -- 复算本块跳台坐标，避免石头与跳台重叠
    local rampXs = {}
    local rCount = 1 + math.floor(W.Hash(x0, 11) * 2)
    local rx = math.max(x0, 300) + ramp.width * 0.5 + W.Hash(x0, 12) * ramp.minSpacing * 0.5
    for _ = 1, rCount do
        if rx > x1 - ramp.width * 0.5 then break end
        rampXs[#rampXs + 1] = rx
        rx = rx + ramp.minSpacing
    end

    local x = math.max(x0, SAFE_X) + halfW + W.Hash(x0, SEED + 1) * E.minSpacing * 0.5
    for _ = 1, count do
        -- 若当前位置落在跳台安全区内，顺延到跳台右侧空地再放置
        for i = 1, #rampXs do
            local guard = ramp.width * 0.5 + halfW + 140
            if math.abs(x - rampXs[i]) < guard then
                x = rampXs[i] + guard + 40
            end
        end
        if x > x1 - halfW then break end
        out[#out + 1] = { worldX = x, offsetY = E.height * 0.45 }
        x = x + E.minSpacing
    end
    return out
end

-- 深灰底白字占位
function Render(ctrl, collider, item, localX, localY, slopeDeg)
    if ctrl == nil then return end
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
    if chunk ~= nil then
        chunk:Invoke('PlayChunkEffect', 'rock_fx', cx, cy + 20)
    end
    local charCtl = chunkObj.parent and chunkObj.parent:GetChild('Character')
    local ch = charCtl and charCtl:GetScripts()[1]
    if ch ~= nil then
        ch:Invoke('OnEntityInteract', 'hit_rock', data)
    end
end

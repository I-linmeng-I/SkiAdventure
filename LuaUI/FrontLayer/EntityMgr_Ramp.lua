-- 跳台实体管理器（挂在 FrontRoot/Mgr_Ramp 空容器上）
-- 契约见 TerrainChunk.lua：Generate / Render 必须是裸全局函数（Invoke 按函数名查找）。
-- 跳台的支撑力方向改写由 TerrainChunk.CheckSAT + FrontRoot 持续处理，这里不需要 OnCollide。

local W = require('WorldConfig')
local E = W.Entities.Ramp

local SAFE_X = 300 -- 出生点前 300px 不生成，避免开局撞台
local SEED = 11

local CONFIG = {
    id = E.id,
    maxPerChunk = E.maxPerChunk,
    hasCollider = true,
    isRamp = true,
    oneShot = false,
    isEffect = false,
    width = E.width,
    height = E.height,
    tiltUpDeg = E.tiltUpDeg,
    minSpacing = E.minSpacing,
}

function OnInit()
    local parentCtl = script.object.parent
    local front = parentCtl and parentCtl:GetScripts()[1]
    if front == nil then
        print('[RAMP] 未找到 FrontRoot 脚本，跳台不生效')
        return
    end
    local selfHandle = script.object:GetScripts()[1] or script
    front:Invoke('RegisterEntityManager', selfHandle, CONFIG)
end

-- 每块确定性生成 1~2 个跳台，间距 >= minSpacing
function Generate(x0, x1, summary)
    local out = {}
    local halfW = E.width * 0.5
    local count = 1 + math.floor(W.Hash(x0, SEED) * 2)
    local x = math.max(x0, SAFE_X) + halfW + W.Hash(x0, SEED + 1) * E.minSpacing * 0.5
    for _ = 1, count do
        if x > x1 - halfW then break end
        out[#out + 1] = { worldX = x, offsetY = E.height * 0.5 }
        x = x + E.minSpacing
    end
    return out
end

-- 黄橙底黑字占位
function Render(ctrl, collider, item, localX, localY, slopeDeg)
    if ctrl == nil then return end
    local bg, fg = E.bgColor, E.fontColor
    ctrl.text = '跳台'
    ctrl.fontSize = 20
    ctrl.bgColor = Color.FromRGBA(bg[1], bg[2], bg[3], bg[4])
    ctrl.fontColor = Color.FromRGBA(fg[1], fg[2], fg[3], fg[4])
    ctrl.horizontalAlignment = Enum.TextHorizontalAlignment.Middle
    ctrl.verticalAlignment = Enum.TextVerticalAlignment.Middle
    ctrl:SetVisible(true)
end

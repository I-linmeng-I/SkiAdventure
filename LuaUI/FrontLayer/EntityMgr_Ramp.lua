-- 跳台实体管理器（挂在 FrontRoot/Mgr_Ramp 空容器上）
-- 契约见 TerrainChunk.lua：Produce / Render 必须是裸全局函数（Invoke 按函数名查找）。
-- 跳台的支撑力方向改写由 TerrainChunk.CheckSAT + FrontRoot 持续处理，这里不需要 OnCollide。

local W = require('WorldConfig')
local E = W.Entities.Ramp

local CONFIG = {
    id = E.id,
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
}

function OnInit()
    local front = script.object.parent:GetScripts()[1]
    local selfHandle = script.object:GetScripts()[1]
    front:Invoke('RegisterEntityManager', selfHandle, CONFIG)
end

-- 产出（自产清单）：一次调用里完成"要不要出、要几个、摆在哪"，返回摆放清单（空表 = 这段地形不出跳台）
-- 入参 quota = 环境容器给的本次剩余名额（也可能是本块池位数，取小）
function Produce(x0, x1, summary, quota)
    if quota <= 0 then return {} end
    local xs = W.RampSlots(x0, x1)
    local out = {}
    for i = 1, math.min(#xs, quota) do
        out[#out + 1] = { worldX = xs[i], offsetY = E.height * 0.5 }
    end
    return out
end

-- 黄橙底黑字占位
function Render(ctrl, collider, item, localX, localY, slopeDeg)
    local bg, fg = E.bgColor, E.fontColor
    ctrl.text = '跳台'
    ctrl.fontSize = 20
    ctrl.bgColor = Color.FromRGBA(bg[1], bg[2], bg[3], bg[4])
    ctrl.fontColor = Color.FromRGBA(fg[1], fg[2], fg[3], fg[4])
    ctrl.horizontalAlignment = Enum.TextHorizontalAlignment.Middle
    ctrl.verticalAlignment = Enum.TextVerticalAlignment.Middle
    ctrl:SetVisible(true)
end

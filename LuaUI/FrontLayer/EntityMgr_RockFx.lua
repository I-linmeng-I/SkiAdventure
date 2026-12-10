-- 碎石一次性特效管理器（挂在 FrontRoot/Mgr_RockFx 空容器上）
-- 契约见 TerrainChunk.lua：Produce / Render 必须是裸全局函数。
-- 无碰撞箱，只由石头 OnCollide 调 TerrainChunk.PlayChunkEffect 复用池内第 1 个控件播放。

local W = require('WorldConfig')
local E = W.Entities.RockFx

local CONFIG = {
    id = E.id,
    maxPerChunk = E.maxPerChunk,
    hasCollider = false,
    isRamp = false,
    oneShot = false,
    isEffect = true,
    width = E.width,
    height = E.height,
    duration = E.duration,
}

function OnInit()
    local parentCtl = script.object.parent
    local front = parentCtl and parentCtl:GetScripts()[1]
    if front == nil then
        print('[ROCKFX] 未找到 FrontRoot 脚本，碎石特效不生效')
        return
    end
    local selfHandle = script.object:GetScripts()[1] or script
    front:Invoke('RegisterEntityManager', selfHandle, CONFIG)
end

-- 不随地形生成，只由碰撞回调触发（产出恒为空表）
function Produce(x0, x1, summary, quota)
    return {}
end

-- 亮橙底白字占位
function Render(ctrl, collider, item, localX, localY, slopeDeg)
    if ctrl == nil then return end
    local bg, fg = E.bgColor, E.fontColor
    ctrl.text = '碎石!'
    ctrl.fontSize = 22
    ctrl.bgColor = Color.FromRGBA(bg[1], bg[2], bg[3], bg[4])
    ctrl.fontColor = Color.FromRGBA(fg[1], fg[2], fg[3], fg[4])
    ctrl.horizontalAlignment = Enum.TextHorizontalAlignment.Middle
    ctrl.verticalAlignment = Enum.TextVerticalAlignment.Middle
    ctrl:SetVisible(true)
    print(string.format('[ROCKFX] 播放碎石特效 local=(%.0f,%.0f) dur=%.2fs', localX or 0, localY or 0, E.duration))
end

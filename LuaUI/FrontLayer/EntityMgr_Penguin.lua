-- 野生企鹅坐骑管理器（挂在 FrontRoot/Mgr_Penguin 空容器上）
-- 动态实体（isDynamic = true）：注册给 FrontRoot 动态坐骑池，直接挂在 FrontRoot 下运行，
-- 与角色共用物理步进函数，贴坡自主往前跑并直接穿过所有固定实体（跳台/石头/房屋）。
-- 骑乘参数见 WorldConfig.Mounts.Penguin；野生巡航参数见 WorldConfig.Entities.Penguin.wild。

local W = require('WorldConfig')
local E = W.Entities.Penguin
local WILD = E.wild

local CONFIG = {
    id = E.id,
    isDynamic = true,
    hasCollider = true,
    oneShot = true,
    maxActive = E.maxActive,
    globalMax = E.globalMax,
    mountBit = E.mountBit,
    minSpacing = E.minSpacing,
    maxSpacing = E.maxSpacing,
    firstSpawnX = E.firstSpawnX,
    width = E.width,
    height = E.height,
    offsetY = E.height * 0.5,
    -- 野生巡航运动参数（区别于骑乘加速度 Mounts.Penguin.rideAccelX）
    wild = WILD,
}

function OnInit()
    local parentCtl = script.object.parent
    local front = parentCtl and parentCtl:GetScripts()[1]
    if front == nil then
        print('[PENGUIN] 未找到 FrontRoot 脚本，企鹅不生效')
        return
    end
    local selfHandle = script.object:GetScripts()[1] or script
    front:Invoke('RegisterEntityManager', selfHandle, CONFIG)
end

-- 天蓝底白字占位（由 FrontRoot 动态池激活时调用）
function Render(ctrl, collider, item, localX, localY, slopeDeg)
    if ctrl == nil then return end
    local bg, fg = E.bgColor, E.fontColor
    ctrl.text = '企鹅'
    ctrl.fontSize = 20
    ctrl.bgColor = Color.FromRGBA(bg[1], bg[2], bg[3], bg[4])
    ctrl.fontColor = Color.FromRGBA(fg[1], fg[2], fg[3], fg[4])
    ctrl.horizontalAlignment = Enum.TextHorizontalAlignment.Middle
    ctrl.verticalAlignment = Enum.TextVerticalAlignment.Middle
    ctrl:SetVisible(true)
end

-- 捡企鹅：通知角色换上坐骑（rootObj = FrontRoot 控件）
function OnCollide(rootObj, ctrl, collider, data, cx, cy)
    local charCtl = rootObj and rootObj:GetChild('Character')
    local ch = charCtl and charCtl:GetScripts()[1]
    if ch ~= nil then
        ch:Invoke('OnEntityInteract', 'pickup_penguin', data)
    end
end

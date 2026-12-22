-- 野生企鹅坐骑管理器（挂在 FrontRoot/Mgr_Penguin 空容器上）
-- 动态实体（isDynamic = true）：注册给 FrontRoot 动态坐骑池，直接挂在 FrontRoot 下运行，
-- 与角色共用物理步进函数，贴坡自主往前跑并直接穿过所有固定实体（跳台/石头/房屋）。
-- 骑乘参数见 WorldConfig.Mounts.Penguin；野生巡航参数见 WorldConfig.Entities.Penguin.wild。

local W = require('WorldConfig')
local E = W.Entities.Penguin
local WILD = E.wild

local CONFIG = {
    id = E.id,
    renderLayer = E.renderLayer,
    visual = E.visual, -- 外观来源（两态：像素帧 / 控件帧；企鹅是单帧控件帧）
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
    local front = script.object.parent:GetScripts()[1]
    front:Invoke('RegisterEntityManager', script, CONFIG)
end

function SetRunSeed(seed, sceneName) W.SetRunSeed(seed, sceneName) end

-- 捡企鹅：只负责告诉角色「骑上的是哪种坐骑」（位号来自坐骑表配置，换坐骑不用改这里）
-- 角色那边统一走「获得坐骑」入口：登记坐骑 + 按该坐骑配置加一脚冲刺
function OnCollide(rootObj, ctrl, collider, data, cx, cy)
    local ch = W.GetScript(rootObj:GetChild('Character'), 'FrontLayer/Character')
    ch:Invoke('OnEntityInteract', 'pickup_mount', E.mountBit)
end

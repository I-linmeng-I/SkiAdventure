-- 碎石一次性特效管理器（挂在 FrontRoot/Mgr_RockFx 空容器上）
-- 契约见 TerrainChunk.lua：Produce 必须是裸全局函数。
-- 外观不在这里画：由 WorldConfig.Entities.RockFx.anim 指向的外观数据统一驱动。
-- 无碰撞箱，只由石头 OnCollide 调 TerrainChunk.PlayChunkEffect 复用池内第 1 个控件播放。

local W = require('WorldConfig')
local E = W.Entities.RockFx

local CONFIG = {
    id = E.id,
    anim = E.anim, -- 外观数据键（AnimBaked.lua 里的项）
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
    local front = script.object.parent:GetScripts()[1]
    local selfHandle = script.object:GetScripts()[1]
    front:Invoke('RegisterEntityManager', selfHandle, CONFIG)
end

-- 不随地形生成，只由碰撞回调触发（产出恒为空表）
function Produce(x0, x1, summary, quota)
    return {}
end


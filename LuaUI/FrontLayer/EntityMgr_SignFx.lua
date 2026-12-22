-- 撞路牌一次性特效管理器（挂在 FrontRoot/Mgr_SignFx 空容器上）
-- 契约见 TerrainChunk.lua：Produce 必须是裸全局函数。
-- 与碎石特效 rock_fx 是两套独立特效（独立配置 / 独立管理器 / 独立模板槽位）；
-- 当前 SignFx1..5 暂用石头模板占位，美术交付后只替换场景表 templates 里的 SignFx1..5。
-- 外观由 WorldConfig.Entities.SignFx.visual 的控件帧序列驱动（一帧一个模板，开局烘焙一次）。
-- 无碰撞箱，只由路牌 OnCollide 调 TerrainChunk.PlayChunkEffect 复用池内第 1 个控件播放。

local W = require('WorldConfig')
local E = W.Entities.SignFx

local CONFIG = {
    id = E.id,
    renderLayer = E.renderLayer,
    visual = E.visual, -- 外观来源（控件帧序列：一帧一个模板，见 技术文档/动画呈现.md 五）
    maxPerChunk = E.maxPerChunk,
    hasCollider = false,
    isRamp = false,
    oneShot = false,
    isEffect = E.isEffect,
    width = E.width,
    height = E.height,
    duration = E.duration,
}

function OnInit()
    local front = script.object.parent:GetScripts()[1]
    front:Invoke('RegisterEntityManager', script, CONFIG)
end

function SetRunSeed(seed) W.SetRunSeed(seed) end

-- 不随地形生成，只由碰撞回调触发（产出恒为空表）
function Produce(x0, x1, summary, quota)
    return {}
end

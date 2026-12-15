-- 跳台实体管理器（挂在 FrontRoot/Mgr_Ramp 空容器上）
-- 契约见 TerrainChunk.lua：Produce 必须是裸全局函数（Invoke 按函数名查找）。
-- 外观不在这里画：由 WorldConfig.Entities.Ramp.anim 指向的外观数据统一驱动。
-- 跳台的支撑力方向改写由 TerrainChunk.CheckSAT + FrontRoot 持续处理，这里不需要 OnCollide。

local W = require('WorldConfig')
local E = W.Entities.Ramp

local CONFIG = {
    id = E.id,
    anim = E.anim,         -- 外观数据键（AnimBaked.lua 里的项），实体池按它建像素槽位
    template = E.template, -- 客户端控件模板索引（美术手动摆放；与 anim 互斥）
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
    batch = 1, -- 生成批次：回绕首帧算第一批
}

function OnInit()
    local front = script.object.parent:GetScripts()[1]
    front:Invoke('RegisterEntityManager', script, CONFIG)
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

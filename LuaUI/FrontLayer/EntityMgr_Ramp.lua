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
    batch = 2, -- 生成批次：跳台在第二批（能看见第一批石头/告示板的已决定表，用来避让）
}

function OnInit()
    local front = script.object.parent:GetScripts()[1]
    front:Invoke('RegisterEntityManager', script, CONFIG)
end

-- 与已决定实体的间距检查：石头用「最小中心距」，告示板用「跳台宽 + 对方碰撞宽」的一半（不重叠）。
local function clearOf(x, rec, minGap)
    if rec == nil then return true end
    local need = minGap or (E.width + rec.w) * 0.5
    for i = 1, #rec.items do
        if math.abs(x - rec.items[i].worldX) < need then return false end
    end
    return true
end

-- 产出（自产清单）：一次调用里完成"要不要出、要几个、摆在哪"，返回摆放清单（空表 = 这段地形不出跳台）
-- 入参 quota = 环境容器给的本次剩余名额（也可能是本块池位数，取小）
-- 入参 placed = 本块「已决定」的实际摆放表（第一批的石头/告示板已在里面）
function Produce(x0, x1, summary, quota, placed)
    if quota <= 0 then return {} end
    local xs = W.RampSlots(x0, x1) -- 候选位置已按陡坡过滤（见 WorldConfig.RampSlots）
    local out = {}
    for i = 1, #xs do
        if #out >= quota then break end
        local x = xs[i]
        -- 石头前后都要留 rockMinGap 的最小中心距；告示板按半宽之和判不重叠
        if clearOf(x, placed and placed.rock, E.rockMinGap) and clearOf(x, placed and placed.sign) then
            out[#out + 1] = { worldX = x, offsetY = E.height * 0.5 }
        end
    end
    return out
end

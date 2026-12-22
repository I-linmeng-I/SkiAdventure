-- 云实体管理器（挂在 FrontRoot/Mgr_Cloud 空容器上）
-- 契约见 TerrainChunk.lua：Produce 必须是裸全局函数（Invoke 按函数名查找）。
-- 外观模板根控件的实际宽高就是云的基准碰撞箱宽高（不在配置里手填）；长短靠横向拉伸。
-- 云只挡顶面：左右和下方穿过不回调 OnCollide；踩住判定与支撑在 FrontRoot.stepBody / TerrainChunk.CheckSAT。

local W = require('WorldConfig')
local E = W.Entities.Cloud

local CONFIG = {
    id = E.id,
    renderLayer = E.renderLayer,
    visual = E.visual, -- 外观来源（控件帧：云模板根控件）
    maxPerChunk = E.maxPerChunk,
    globalMax = E.globalMax,
    spawnChance = E.spawnChance,
    hasCollider = true,
    isCloud = true,
    oneShot = false,
    isEffect = false,
    upright = E.upright,
    sizeFromTemplate = E.sizeFromTemplate, -- 基准宽高从模板根控件实际宽高读取
    batch = E.batch,
}

function OnInit()
    -- Produce 里用 HeightAt 算云底净空与云心高度：里程缓坡窗口需要起点，与其它管理器同值
    W.SetRunOrigin(game.GetUICanvasSize() * W.Terrain.playerAnchorX)
    local front = script.object.parent:GetScripts()[1]
    front:Invoke('RegisterEntityManager', script, CONFIG)
end

function SetRunSeed(seed, sceneName) W.SetRunSeed(seed, sceneName) end

-- 产出（自产清单）：一块地形一次决策 —— 出几朵、每朵多长、摆在哪、离地多高。
-- 入参 ctx = { baseW, baseH }：模板根控件实际宽高（TerrainChunk 建池时读取缓存后传入）。
function Produce(x0, x1, summary, quota, placed, ctx)
    if quota <= 0 then return {} end
    if math.random() > E.spawnChance then return {} end

    local baseW, baseH = ctx.baseW, ctx.baseH
    local want = E.countMin + math.floor(math.random() * (E.countMax - E.countMin + 1))
    if want > quota then want = quota end

    local out = {}
    local leftLimit = math.max(x0 + E.edgeMargin, E.safeX)
    local rightLimit = x1 - E.edgeMargin
    for _ = 1, want do
        local placedOne = false
        for _ = 1, 8 do
            local scale = E.stretchMin + math.random() * (E.stretchMax - E.stretchMin)
            local width = baseW * scale
            local halfW = width * 0.5
            local lo, hi = leftLimit + halfW, rightLimit - halfW
            if lo <= hi then
                local cx = lo + math.random() * (hi - lo)
                local overlap = false
                for i = 1, #out do
                    local o = out[i]
                    if math.abs(cx - o.worldX) < halfW + o.width * 0.5 + E.minGap then
                        overlap = true
                        break
                    end
                end
                if not overlap then
                    -- 云水平不旋转；覆盖范围内最高地面在左端（地形严格单调下降）。
                    -- 云底面 = 最高地面 + 随机净空；云心再往上抬半个云高。
                    local maxGround = W.HeightAt(cx - halfW)
                    local clearance = E.clearanceMin + math.random() * (E.clearanceMax - E.clearanceMin)
                    local centerY = maxGround + clearance + baseH * 0.5
                    out[#out + 1] = {
                        worldX = cx,
                        offsetY = centerY - W.HeightAt(cx),
                        scaleX = scale,
                        width = width,
                        height = baseH,
                    }
                    placedOne = true
                    break
                end
            end
        end
        if not placedOne then break end
    end
    return out
end

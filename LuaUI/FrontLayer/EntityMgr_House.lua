-- 房子实体管理器（挂在 FrontRoot/Mgr_House 空容器上）
-- 契约见 TerrainChunk.lua：Produce 必须是裸全局函数（Invoke 按函数名查找）。
-- 房子画在最前（渲染层 HOUSE，坐骑层之后建池）：控件不在块里，由 FrontRoot 的前置静态池直接建在 FrontRoot 下
-- （块容器在编辑器里排在角色/坐骑之下，跨容器层级运行时改不了）⇒ 本脚本负责「要不要出、出在哪」和碰撞事件。
-- 房子不挡角色也不挡坐骑（两者穿过去）：碰撞箱只做一次性触发事件，撞上后按概率获得雪橇车。
-- 选址是纯函数 WorldConfig.HouseSlots（概率闸门 + 缓坡 + 避让路牌）；
-- 石头 / 跳台 / 金币也按它避让 ⇒ 邻块算出的位置一致，清净半径跨块缝也严格成立。

local W = require('WorldConfig')
local E = W.Entities.House

local CONFIG = {
    id = E.id,
    renderLayer = E.renderLayer,
    frontLayer = true, -- 前置静态池：控件直属 FrontRoot（建池与每帧摆位都归 FrontRoot）
    visual = E.visual, -- 外观来源（控件帧：单帧模板；美术手动摆放，房子不做像素拟合）
    maxPerChunk = E.maxPerChunk,
    globalMax = E.globalMax,
    maxActive = E.maxActive,
    hasCollider = true, -- 前置池按 width×height 建不可见碰撞箱，每栋房只回调一次 OnCollide
    oneShot = false,
    isEffect = false,
    upright = true, -- 世界竖直摆放：房子不贴坡旋转
    width = E.width,
    height = E.height,
    batch = 1, -- 最先决策：房子先占下一块空地，后面的石头 / 跳台 / 金币再来避让（树不避让）
}

function OnInit()
    -- HouseSlots 里查地表坡度与路牌位置：里程缓坡窗口需要起点，与路牌 / 地形块 / 其它管理器同值
    W.SetRunOrigin(game.GetUICanvasSize() * W.Terrain.playerAnchorX)
    local front = script.object.parent:GetScripts()[1]
    front:Invoke('RegisterEntityManager', script, CONFIG)
end

function SetRunSeed(seed, sceneName) W.SetRunSeed(seed, sceneName) end

-- 产出（自产清单）：位置全部来自 W.HouseSlots，返回空表 = 这段地形不出房子
-- 入参 quota = 环境容器给的本次剩余名额；房子是第一批，此时别的实体都还没决策（不用看 placed）
function Produce(x0, x1, summary, quota)
    if quota <= 0 then return {} end
    local xs = W.HouseSlots(x0, x1, summary.originX)
    local out = {}
    for i = 1, #xs do
        if #out >= quota then break end
        out[#out + 1] = { worldX = xs[i], offsetY = E.height * 0.5 - E.sinkPx }
    end
    return out
end

-- 撞木屋（FrontRoot 前置池每栋只回调一次）：已有雪橇车不判定；没有才按概率获得
function OnCollide(rootObj, ctrl, collider, data, cx, cy)
    local ch = W.GetScript(rootObj:GetChild('Character'), 'FrontLayer/Character')
    local bit = W.Mounts.Sled.bit
    if ch:Invoke('HasMount', bit) then
        print(string.format('[HOUSE] 撞木屋 → 已有雪橇车，不判定 x=%.0f', data.worldX))
        return
    end
    local chance = E.sledChance
    if math.random() < chance then
        print(string.format('[HOUSE] 撞木屋 → 判定雪橇车（概率 %.2f）= 获得 x=%.0f', chance, data.worldX))
        ch:Invoke('OnEntityInteract', 'pickup_mount', bit)
    else
        print(string.format('[HOUSE] 撞木屋 → 判定雪橇车（概率 %.2f）= 未获得 x=%.0f', chance, data.worldX))
    end
end

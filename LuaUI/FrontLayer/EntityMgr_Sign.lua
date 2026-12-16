-- 里程路牌实体管理器（挂在 FrontRoot/Mgr_Sign 空容器上）
-- 契约见 TerrainChunk.lua：Produce / OnCollide 必须是裸全局函数。
-- 位置只由里程表算出（不吃概率、不吃坐标哈希）；撞后牌子常驻，只让碰撞失效（hitOnce）。

local W = require('WorldConfig')
local E = W.Entities.Sign
local PX = W.Distance.pxPerMeter

local CONFIG = {
    id = E.id,
    template = E.template, -- 客户端控件模板索引（美术手摆；路牌没有 anim 拟合路径）
    maxPerChunk = 1,       -- OnInit 里按屏宽与最小里程间隔重算
    hasCollider = true,
    isRamp = false,
    upright = true,        -- 世界竖直：牌面高度恒定，站地面永远从下面滑过（碰撞只发生在牌面高度）
    behindTerrain = true,  -- 置底：整块牌子画在列池下面，立柱伸到地表以下的部分被雪挡住
    oneShot = false,       -- 撞不碎：牌子常驻
    hitOnce = true,        -- 一面牌子只触发一次受击
    isEffect = false,
    width = E.width,
    height = E.height,
    textPath = E.textPath,
    batch = 1, -- 生成批次：与石头同批（跳台在第二批次，会看这条已决定表避让）
}

function OnInit()
    -- 配置里没有模板索引 = 美术还没交付：不登记，整局不生成路牌（登记了会走 anim 路径把建池搞崩）
    if E.template == nil then
        print('[SIGN] Entities.Sign.template 未填，路牌不生成')
        return
    end
    -- 单块池位数 = 一块宽里最多能落几个牌子：按相邻里程点的最小间隔推，不手写数字
    local minGapM = W.Miles.tailStep
    for i = 1, #W.Miles.head + 1 do
        local gap = W.MileAt(i + 1) - W.MileAt(i)
        if gap < minGapM then minGapM = gap end
    end
    CONFIG.maxPerChunk = math.ceil(game.GetUICanvasSize() / (minGapM * PX)) + 1

    local front = script.object.parent:GetScripts()[1]
    front:Invoke('RegisterEntityManager', script, CONFIG)
end

-- 产出：本块区间覆盖了哪几个里程点就产哪几个（半开区间 ⇒ 压在块边界上的牌子只归一个块）
-- 里程点可能正好压在块边界上，而「块只负责自己范围内的遮挡」：牌子（含立柱约 ±75）必须整块留在本块里，
-- 否则伸到相邻块地盘的那截只能被下层地形遮 ⇒ 柱子会露出来。这里夹紧到本块内侧，区间判定仍用原值。
function Produce(x0, x1, summary, quota)
    local origin = summary.originX
    local out = {}
    local margin = E.width * 0.5 + 5 -- 半块牌子 + 余量
    local i = W.FirstMileIndexAtOrAbove((x0 - origin) / PX)
    while #out < quota do
        local mile = W.MileAt(i)
        local worldX = origin + mile * PX
        if worldX >= x1 then break end
        if worldX < x0 + margin then worldX = x0 + margin end
        if worldX > x1 - margin then worldX = x1 - margin end
        out[#out + 1] = { worldX = worldX, offsetY = E.centerHeight, text = tostring(mile) .. 'm' }
        i = i + 1
    end
    return out
end

-- 撞路牌：牌面位置播一次受击特效 + 通知角色（牌子不隐藏、不还名额，由 hitOnce 关掉它的碰撞）
function OnCollide(chunkObj, ctrl, collider, data, cx, cy, topCos)
    local chunk = chunkObj:GetScripts()[1]
    chunk:Invoke('PlayChunkEffect', 'rock_fx', cx, cy)
    local ch = W.GetScript(chunkObj.parent:GetChild('Character'), 'FrontLayer/Character')
    ch:Invoke('OnEntityInteract', 'hit_sign', data, topCos)
end

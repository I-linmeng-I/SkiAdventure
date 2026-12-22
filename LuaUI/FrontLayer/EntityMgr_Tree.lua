-- 树实体管理器（挂在 FrontRoot/Mgr_Tree 空容器上）
-- 契约见 TerrainChunk.lua：产出函数必须是裸全局函数（Invoke 按函数名查找）。
-- 一个管理器注册两个池：A 池只建 visual、B 池只建 visual2，每池 maxPerChunk 个槽位。
-- 两个池共用同一套分层抖动生成；每个候选点用哈希决定进 A 池还是 B 池（各 50%）。
-- 每棵树按世界坐标哈希在 scaleMin~scaleMax 间随机缩放（同一位置回绕/重开尺寸稳定）；
-- 纵向位置按缩放补偿，保持树干底部埋深一致；另保留上下浮动（offsetY）。
-- 允许重叠；除陡坡外不设间距 / 避让 / 出生点保护。

local W = require('WorldConfig')
local E = W.Entities.Tree

local function makeConfig(id, visual, produce)
    return {
        id = id,
        renderLayer = E.renderLayer,
        visual = visual,
        produce = produce, -- TerrainChunk 按这个函数名取产出清单
        maxPerChunk = E.maxPerChunk,
        hasCollider = false,
        oneShot = false,
        isEffect = false,
        upright = true, -- 世界竖直摆放：不贴坡旋转
        width = E.width,
        height = E.height,
        batch = 2,        -- 排在房子之后（树本身不参与房子的清净判定，只是同批次的普通实体）
        iceParent = true, -- 控件挂到 IceChunkN（与冰同容器），层级由容器先后定
    }
end

local CONFIG_A = makeConfig(E.idA, E.visual, 'ProduceA')
local CONFIG_B = makeConfig(E.idB, E.visual2, 'ProduceB')

function OnInit()
    -- 本脚本查地表坡度（陡坡过滤）：里程缓坡窗口需要起点，与路牌 / 地形块 / 金币管理器同值
    W.SetRunOrigin(game.GetUICanvasSize() * W.Terrain.playerAnchorX)
    local front = script.object.parent:GetScripts()[1]
    front:Invoke('RegisterEntityManager', script, CONFIG_A)
    front:Invoke('RegisterEntityManager', script, CONFIG_B)
end

function SetRunSeed(seed, sceneName) W.SetRunSeed(seed, sceneName) end

-- 候选点及左右树宽边缘都不超过陡坡阈值才算可种
local function slopeOk(x)
    local halfW = E.width * 0.5
    for i = 0, 2 do
        local wx = x - halfW + halfW * i
        if W.SlopeDegAt(wx) > E.maxSlopeDeg then
            return false
        end
    end
    return true
end

-- 两个池的共用生成函数：同样的 x0 / 配额 ⇒ 同样的候选点与分流结果。
-- 哈希分流保证每个候选点恰好进一个池；A / B 两次调用各拿到自己那一半。
local function produceFor(x0, x1, quota, isA)
    if quota <= 0 then return {} end

    -- 开局固定布局：首屏树来自公共配置里的显式摆放，保证开始界面一定看得到树
    if W.IsOpeningLayout() then
        local out = W.OpeningTreeSlots(x0, x1, isA)
        while #out > quota do
            out[#out] = nil
        end
        return out
    end

    local count = E.countMin + math.floor(W.RunHash(x0, E.seed) * (E.countMax - E.countMin + 1))
    if count > quota then count = quota end

    local chunkW = x1 - x0
    local out = {}
    local valid = 0 -- 本块第几个有效候选点（两个池按同样顺序数，保证高度交替对齐）
    for i = 1, count do
        local left = x0 + (i - 1) * chunkW / count
        local right = x0 + i * chunkW / count

        -- 每条竖带里用哈希取一点；陡坡就在同一带内换哈希重抽，抽不到就空着
        local x = nil
        for attempt = 1, 8 do
            local h = W.RunHash(x0 + i * 7919 + attempt * 104729, E.seed)
            local cx = left + h * (right - left)
            if slopeOk(cx) then
                x = cx
                break
            end
        end

        if x ~= nil then
            valid = valid + 1
            local routeA = W.RunHash(x, E.seed + 101) < 0.5
            if routeA == isA then
                -- 相邻有效候选点交替上浮 / 下沉；基准埋深 > 浮动幅度 ⇒ 最高的一棵也不露根
                local delta = W.RunHash(x0 + valid * 7919, E.seed + 202) * E.floatPx
                if valid % 2 == 0 then delta = -delta end
                -- 按世界坐标哈希定缩放（同一位置尺寸稳定）；offsetY 按缩放补偿，保持树底埋深一致
                local scale = E.scaleMin + W.RunHash(x, E.seed + 303) * (E.scaleMax - E.scaleMin)
                out[#out + 1] = {
                    worldX = x,
                    offsetY = E.height * scale * 0.5 - E.sinkPx + delta,
                    scale = scale,
                }
            end
        end
    end
    return out
end

function ProduceA(x0, x1, summary, quota)
    return produceFor(x0, x1, quota, true)
end

function ProduceB(x0, x1, summary, quota)
    return produceFor(x0, x1, quota, false)
end

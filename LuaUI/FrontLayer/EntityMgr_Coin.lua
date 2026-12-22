-- 金币实体管理器（挂在 FrontRoot/Mgr_Coin 空容器上）
-- 契约见 TerrainChunk.lua：Produce / OnCollide 必须是裸全局函数（Invoke 按函数名查找）。
-- 外观不在这里画：由 WorldConfig.Entities.Coin.visual 指定的外观统一驱动（两态：像素帧 / 控件帧）。
-- 金币是一次性实体：TerrainChunk 先隐藏控件再回调 OnCollide，天然防重复触发。
-- 摆放走「统一概率」，一块地形只抽一次：
--   ① 这块出几组（spawnChance + groupsMin/Max）
--   ② 每组几颗（countMin/Max，只用于贴地串）
--   ③ 每组位置：块内完全随机，组与组之间按整段跨度留 segmentGapMeters（60 米）
--   ④ 逐组拿「贴地串跨度」比本块石头/跳台：重合就整组按最近的障碍物转成弧/轨迹（一组只转一种）
--   ⑤ 弧/轨迹的颗数就是这一组的颗数（补到 obstacleMinCount，即 7–10 颗），间距固定 E.gap；
--      本趟池额度不够 ⇒ 整组放弃（不占额度、不记录）
-- 间距全局只有一个来源：E.gap。贴地串、石头弧、跳台轨迹相邻两颗的横向距离都严格等于它。
-- 石头弧的弧顶由石头碰撞箱推出来，跳台轨迹由台面/真实起跳参数推出来，两者都不写死高度。

local W = require('WorldConfig')
local E = W.Entities.Coin
local P = W.Physics
local PX = W.Distance.pxPerMeter

local CONFIG = {
    id = E.id,
    renderLayer = E.renderLayer,
    visual = E.visual, -- 外观来源（两态：像素帧 / 控件帧）
    maxPerChunk = E.maxPerChunk,
    globalMax = E.globalMax,
    spawnChance = E.spawnChance,
    hasCollider = true,
    isRamp = false,
    oneShot = true,
    isEffect = false,
    width = E.width,
    height = E.height,
    batch = 4, -- 生成批次：金币最后算（要看见房子、石头/告示板与跳台的已决定表）
}

function OnInit()
    -- 本脚本在 Produce 里查地表高度（跳台金币线）：里程缓坡窗口需要起点，与路牌 / 地形块同值
    W.SetRunOrigin(game.GetUICanvasSize() * W.Terrain.playerAnchorX)
    local front = script.object.parent:GetScripts()[1]
    front:Invoke('RegisterEntityManager', script, CONFIG)
end

function SetRunSeed(seed, sceneName) W.SetRunSeed(seed, sceneName) end

-- 贴地高度：0.5 = 外观底面正好落在地表线上（地形块会按每颗自己的 x 查高度）
local function groundOffset()
    return E.height * E.groundRatio
end

-- ===== 摆放用的「已占位置」清单 =====
-- 来源：本块「实际摆放表」（石头 / 告示板 / 跳台）+ 本趟已经排好的金币。
-- 判定是二维的：横向比「各自半宽之和」、高度比「各自半高之和」。
-- 自己所属的石头 / 跳台用 kind + x 精确跳过（金币本来就要贴着自己的障碍物排）。

local function collectOccupied(placed)
    local occupied = {}
    for kind, rec in pairs(placed) do
        if kind ~= 'cloud' then -- 云在高空且自带云上金币；地面金币不按云做二维避让
            for i = 1, #rec.items do
                occupied[#occupied + 1] = {
                    kind = kind,
                    x = rec.items[i].worldX,
                    y = rec.items[i].offsetY,
                    w = rec.w,
                    h = rec.h,
                }
            end
        end
    end
    return occupied
end

local function isClear(occupied, wx, wy, skipKind, skipX)
    local halfW, halfH = E.width * 0.5, E.height * 0.5
    for i = 1, #occupied do
        local o = occupied[i]
        if not (skipKind ~= nil and o.kind == skipKind and o.x == skipX)
            and math.abs(wx - o.x) < halfW + o.w * 0.5
            and math.abs(wy - o.y) < halfH + o.h * 0.5 then
            return false
        end
    end
    return true
end

local function pushCoin(out, occupied, wx, offsetY)
    out[#out + 1] = { worldX = wx, offsetY = offsetY }
    occupied[#occupied + 1] = { kind = 'coin', x = wx, y = offsetY, w = E.width, h = E.height }
end

-- ===== 段与段的最小间隔 =====
-- 单位是米，按项目唯一换算口（Distance.pxPerMeter）换成 px；比较口径是「上一段最后一颗到下一段第一颗」。
local SEG_GAP = E.segmentGapMeters * PX

local function spanOk(segments, sx, ex)
    for i = 1, #segments do
        local s = segments[i]
        if not (ex + SEG_GAP <= s.sx or sx >= s.ex + SEG_GAP) then return false end
    end
    return true
end

-- 这一组贴地串的跨度穿过了哪些石头/跳台？返回离组中心最近的那个（一组只转一种形态）。
local function nearestObstacle(rocks, ramps, gx, spanW)
    local coinHalf = E.width * 0.5
    local sx, ex = gx - coinHalf, gx + spanW + coinHalf
    local center = (sx + ex) * 0.5
    local bestKind, best, bestDist

    local function consider(kind, item, half)
        local osx = item.worldX - half - coinHalf
        local oex = item.worldX + half + coinHalf
        if ex >= osx and sx <= oex then
            local d = math.abs(item.worldX - center)
            if bestDist == nil or d < bestDist then
                bestKind, best, bestDist = kind, item, d
            end
        end
    end

    for i = 1, #ramps do consider('ramp', ramps[i], W.Entities.Ramp.width * 0.5) end
    for i = 1, #rocks do consider('rock', rocks[i], W.Entities.Rock.width * 0.5) end
    return bestKind, best
end

-- 跳台轨迹：把「台前贴地 → 台面 → 离台弹道」当成一条连续路径，沿 x 每隔 E.gap 放一颗。
-- 颗数就是这一组的颗数（7–10，见 Produce），间距固定 E.gap ⇒ 三段天然同距，衔接点也不会被跳过。
-- 起点是台子左端之前随机 1–2 颗；往后铺到颗数用完为止——弹道按抛物线算，能飞多高就多高，
-- 不要求落回地面，半空中铺完就停。
local function buildRampTrail(ramp, count, x0, limitX)
    local R = W.Entities.Ramp
    local halfW, halfH = R.width * 0.5, R.height * 0.5
    local coinHalf = E.width * 0.5
    local rotDeg = R.tiltUpDeg - W.SlopeDegAt(ramp.worldX)
    local si, co = math.sin(math.rad(rotDeg)), math.cos(math.rad(rotDeg))
    local tan = si / co

    local topCx = ramp.worldX + halfH * si
    local topCy = W.HeightAt(ramp.worldX) + halfH + halfH * co -- 台面（顶面）中心的世界高度
    local leftX = topCx - halfW * co
    local rightX = topCx + halfW * co
    local lipY = topCy + halfW * si -- 台沿顶面（离台点）的世界高度

    local vx = P.baseMaxSpeedX + P.rampLaunchVx
    local vy0 = math.max(vx * tan, P.rampLaunchMinVy)
    local lipOffset = lipY - W.HeightAt(rightX)

    local approach = E.approachMin + math.floor(math.random() * (E.approachMax - E.approachMin + 1))
    local startX = leftX - approach * E.gap
    local endX = startX + (count - 1) * E.gap
    if startX < x0 + coinHalf or endX > limitX then return nil end -- 整段放不下本块就不生成

    -- 同一 x 处的离地高度：台前贴地 / 台面贴板 / 离台弹道，三段在同一条路径上连续
    local function yAt(x)
        if x < leftX then return groundOffset() end
        if x <= rightX then
            local y = topCy + (x - topCx) * tan + coinHalf - W.HeightAt(x)
            if y < groundOffset() then y = groundOffset() end -- 台子左端被雪埋住的那截落回地面
            return y
        end
        local t = (x - rightX) / vx
        local y = lipOffset + coinHalf + vy0 * t + 0.5 * P.gravity * t * t
        if y < groundOffset() then y = groundOffset() end -- 弹道钻进雪面的极少情况贴着雪面
        return y
    end

    local pts = {}
    for i = 0, count - 1 do
        local x = startX + i * E.gap
        pts[#pts + 1] = { x, yAt(x) }
    end
    return pts
end

-- 石头弧：整个弧在「坡面坐标系」里画 —— 原点取石头处的地表点，+u 沿坡向下，+w 是**坡面法线**方向。
-- 碰撞箱是**随坡旋转的斜矩形**（显形时 rotDeg = -坡度，视觉与碰撞体同角度）：它的中心在
-- (u = -埋深·sin, w = 埋深·cos)，顶面中心再沿法线抬 rockHalfH。
-- 弧顶 = 旋转后箱顶面中心 + 法线方向固定距离 apexD（只有碰撞箱能改它）⇒ 峰在石头的法线方向上，弧相对石头居中。
-- 曲率也是固定的：k = 平地弧顶高度 ÷ arcHalfWidth²，与坡度、颗数都无关。
-- 金币沿坡每 E.gap 一颗；弧外的那些金币（w 会落到地面以下）改为贴本坡地表，沿坡向左右延展。
-- 埋雪、插进碰撞箱、越出本块 ⇒ 整组放弃（不做“整体抬弧”，那会改掉弧顶距离与曲率）。
local function buildRockArc(rock, count, x0, limitX)
    local R = W.Entities.Rock
    local coinHalfW, coinHalfH = E.width * 0.5, E.height * 0.5
    local rockHalfW, rockHalfH = R.width * 0.5, R.height * 0.5
    local ground = groundOffset()

    local rx = rock.worldX
    local th = math.rad(W.SlopeDegAt(rx))
    local ct, st = math.cos(th), math.sin(th)
    local baseY = W.HeightAt(rx)

    -- 旋转后碰撞箱在坡面坐标里的中心（埋深 = 石头中心离地表的高度）
    local uBox, wBox = -rock.offsetY * st, rock.offsetY * ct
    local apexD = coinHalfH * (1 + E.arcClearRatio) -- 箱顶面 → 弧顶金币的固定法线距离（只跟碰撞箱有关）
    -- 弧的对称轴过「旋转后箱顶面中心」：u 与箱心相同，w 加半高与 apexD
    local uA, wA = uBox, wBox + rockHalfH + apexD
    -- 固定曲率：平地上弧顶离地 (埋深 + 半高 + apexD)，在 arcHalfWidth 处落回地面
    local k = (rock.offsetY + rockHalfH + apexD) / (E.arcHalfWidth * E.arcHalfWidth)

    local pts = {}
    -- 弧顶永远放一颗（s=0），其余按 46px 向两侧交替展开：奇数颗左右对称，偶数颗下坡侧多一颗
    local sList, j = { 0 }, 1
    while #sList < count do
        sList[#sList + 1] = j
        if #sList < count then sList[#sList + 1] = -j end
        j = j + 1
    end
    for i = 1, #sList do
        local s = sList[i] * E.gap
        local u = uA + s
        local w = wA - k * s * s
        local wx, wy
        if w > 0 then
            wx = rx + u * ct + w * st
            wy = baseY - u * st + w * ct
        else
            wx = rx + u * ct -- 弧外：沿坡面继续往左右延展（贴本地地表）
            wy = W.HeightAt(wx) + ground
        end
        if wx < x0 + coinHalfW or wx > limitX then return nil end -- 越出本块 ⇒ 放弃
        local cu = (wx - rx) * ct - (wy - baseY) * st             -- 该颗在坡面坐标里的位置
        local cw = (wx - rx) * st + (wy - baseY) * ct
        if math.abs(cu - uBox) < rockHalfW and math.abs(cw - wBox) < rockHalfH then
            return nil -- 金币中心落进旋转后的碰撞箱 ⇒ 放弃
        end
        local off = wy - W.HeightAt(wx)
        if off < ground then return nil end -- 埋进雪面 ⇒ 放弃
        pts[#pts + 1] = { wx, off }
    end
    return pts
end

-- 整段点列是否都不压别的实体（被挡住 ⇒ 整组不生成）
-- 房子额外按「清净半径」判：房子是背景大件，金币不许进它周围那一圈（横向中心距）
local function layoutClear(occupied, pts, skipKind, skipX, houseXs)
    local clear = W.Entities.House.clearRadius
    for i = 1, #pts do
        if not isClear(occupied, pts[i][1], pts[i][2], skipKind, skipX) then return false end
        for h = 1, #houseXs do
            if math.abs(pts[i][1] - houseXs[h]) < clear then return false end
        end
    end
    return true
end

-- 产出（自产清单）：一块地形只抽一次概率 —— 组数 → 每组颗数 → 随机位置（段间 60 米）→ 重合转形态。
-- 入参 quota = 环境容器给的本次剩余名额（总池与块池取小，已扣掉本趟已排掉的）。
-- 入参 placed = 本块「已决定」的实际摆放表（只读，结构 { kind = { w, h, items } }）。
function Produce(x0, x1, summary, quota, placed)
    if quota <= 0 then return {} end

    local out = {}
    local occupied = collectOccupied(placed)

    -- 云上金币：逐朵云独立掷概率（不中 = 整朵没有；中了 = 按 gap 沿云顶整排铺满，额度不够整排放弃）
    local clouds = placed.cloud and placed.cloud.items or {}
    for i = 1, #clouds do
        local c = clouds[i]
        if math.random() <= E.cloudChance then
            local count = math.floor(c.width / E.gap)
            if count < 1 then count = 1 end
            if #out + count <= quota then
                local topY = W.HeightAt(c.worldX) + c.offsetY + c.height * 0.5
                local startX = c.worldX - (count - 1) * E.gap * 0.5
                for k = 0, count - 1 do
                    local wx = startX + k * E.gap
                    pushCoin(out, occupied, wx, topY + E.height * E.groundRatio - W.HeightAt(wx))
                end
            end
        end
    end

    if math.random() > E.spawnChance then return out end -- 地面金币没抽中：云上金币照常保留

    local groups = E.groupsMin + math.floor(math.random() * (E.groupsMax - E.groupsMin + 1))
    local rocks = placed.rock and placed.rock.items or {}
    local ramps = placed.ramp and placed.ramp.items or {}
    local chunkW = x1 - x0
    local houses = W.HouseXsNear(x0 - chunkW, x1 + chunkW, summary.originX)

    local segments = {}
    local limitX = x1 - E.width * 0.5
    local leftBound = math.max(x0, E.safeX) + E.width * 0.5

    for _ = 1, groups do
        local n = E.countMin + math.floor(math.random() * (E.countMax - E.countMin + 1))
        local spanW = (n - 1) * E.gap
        if leftBound + spanW > limitX then break end -- 这一段连一组贴地串都放不下

        for _ = 1, 8 do
            local gx = leftBound + math.random() * (limitX - spanW - leftBound)
            local kind, item = nearestObstacle(rocks, ramps, gx, spanW)

            local pts, skipKind, skipX
            if kind == nil then
                pts = {}
                for i = 0, n - 1 do pts[#pts + 1] = { gx + i * E.gap, groundOffset() } end
            elseif kind == 'rock' then
                pts = buildRockArc(item, math.max(n, E.obstacleMinCount), x0, limitX)
                skipKind, skipX = 'rock', item.worldX
            else
                pts = buildRampTrail(item, math.max(n, E.obstacleMinCount), x0, limitX)
                skipKind, skipX = 'ramp', item.worldX
            end

            if pts == nil then
                -- 这一段在这个位置放不下（贴块缝），换个位置重试
            elseif #out + #pts > quota then
                -- 池额度不够这一段（含补足到下限后的颗数）⇒ 整组放弃：不占额度、不记录，后面的组照常
                break
            elseif not layoutClear(occupied, pts, skipKind, skipX, houses) then
                -- 被别的实体（或房子周围那一圈）挡住，换个位置重试
            else
                local sx, ex = pts[1][1], pts[1][1]
                for i = 2, #pts do
                    if pts[i][1] < sx then sx = pts[i][1] end
                    if pts[i][1] > ex then ex = pts[i][1] end
                end
                if spanOk(segments, sx, ex) then
                    for i = 1, #pts do pushCoin(out, occupied, pts[i][1], pts[i][2]) end
                    segments[#segments + 1] = { sx = sx, ex = ex }
                    break
                end
            end
        end
    end
    return out
end

-- 拾取：只做两件事 —— 把「吃到金币」扔进瞬变事件通道（读后清空，不会漏）+ 打一行日志。
-- 计数真相在环境侧，金币管理器自己不攒数值。
function OnCollide(chunkObj, ctrl, collider, data, cx, cy, topCos)
    local front = script.object.parent:GetScripts()[1]
    front:Invoke('PushTransientEvent', 'pick_coin', 1)
    print(string.format('[COIN] 拾取 worldX=%.0f', data.worldX))
end

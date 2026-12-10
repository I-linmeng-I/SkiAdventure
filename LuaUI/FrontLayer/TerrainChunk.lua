-- 地形块（同一脚本挂在 TerrainChunk1/2/3 上，各自独立沙箱）。
-- 直属控件数组：列矩形池 + 每个实体管理器的视觉 / 碰撞箱池，全部直接挂在块控件下，不套中间子容器。
-- 坐标口径：列与实体的局部 y 都存「世界绝对高度」h(x)（向下为负）；x 相对块中心。
-- ⚠️ Fit / CheckSAT / PlayChunkEffect 必须是裸全局函数 —— Invoke 按函数名查找，写成 local 找不到。

local W = require('WorldConfig')

local T = W.Terrain
local P = W.Physics
local TPL = W.Templates

local HeightAt = W.HeightAt
local SlopeDegAt = W.SlopeDegAt
local SurfaceNormalAt = W.SurfaceNormalAt
local SatHit = W.SatHit
local BuildOBB = W.BuildOBB

local OFFSCREEN = 1e6 -- 建池期列的临时 y：远在画外，首次回填后才有真值

-- ===== 状态 =====
local chunkW = 1600
local colW = T.colWidth
local colLen = T.colLen
local left = -800
local colPool, colCount, colCursor = {}, 0, 0

local entityPools = {}    -- mgrId -> { mgrId, mgrHandle, cfg, max, w, h, hasCollider, oneShot, isRamp, isFx, duration, visual, collider }
local entityPoolList = {} -- 建池 / 回填的遍历顺序
local jobs = {}           -- 分帧建控任务 { pool, slot, kind = 'v' | 'c' }
local jobCursor = 0
local bootPhase = 'cols'  -- cols → fetch → ents → done
local failStreak = 0

local ready = false
local pendingX0 = nil
local fitStage = nil -- nil | 'cols' | 'ents'
local fitX0, fitCursor = 0, 0
local summary = nil
local pending = {}        -- 本次回填的待显形清单（按世界 x 排序）：{ pool, slot, item, worldX }
local pendingCursor = 1   -- 下一个待兑现的清单项下标
local poolUsed = {}       -- mgrId -> 本次用到的最大池位（收尾时隐藏多余槽位）
local liveList = {}       -- 本块当前"已显形且已记入数量黑板"的实体（回绕丢弃时逐个归还）
local prepStage = nil     -- nil | 'summary'：上一段还在屏幕上时，分帧预计算下一段地形摘要
local prepAcc = nil       -- 预计算累加器
local prepCursor = 0      -- 预计算进度（列下标）
local nextSummary = nil   -- 预计算好、等下一次回绕直接用
local activeEntities = {} -- 已显形且带碰撞箱的实体条目
local effects = {}        -- 一次性特效倒计时 { ctrl, t }
local parentScript = nil

local function getParent()
    if parentScript ~= nil then return parentScript end
    local ok, handles = pcall(script.object.parent.GetScripts, script.object.parent)
    if ok and handles ~= nil and handles[1] ~= nil then parentScript = handles[1] end
    return parentScript
end

-- ===== 本块地形摘要（不进黑板：自己算、自己存自己的变量里）=====
-- 采样点与真正铺列时完全一致（同列宽、同列中心），保证"决策时看的地形"就是"实际铺出来的地形"
local FLAT_DEG = 14 -- 坡度 <= 14° 视为缓地，累进"平坦段列表"（给木屋 / 营地等实体选址用）
local CHUNK_N = #W.Terrain.chunks -- 回绕一圈的块数（块的下一段区间 = 本段起点 + CHUNK_N × 一块宽）

local function newSummary(x0)
    return { x0 = x0, x1 = x0 + chunkW, avgSlopeDeg = 0, maxSlopeDeg = 0, maxSlopeX = x0, flat = {}, sum = 0, n = 0 }
end

local function sampleInto(s, i0, i1)
    for i = i0, i1 do
        local wx = s.x0 + (i - 0.5) * colW
        local deg = SlopeDegAt(wx)
        s.sum = s.sum + deg
        s.n = s.n + 1
        if deg > s.maxSlopeDeg then
            s.maxSlopeDeg = deg
            s.maxSlopeX = wx
        end
        if deg <= FLAT_DEG then
            local last = s.flat[#s.flat]
            if last ~= nil and (wx - last[2]) <= colW * 1.5 then
                last[2] = wx
            else
                s.flat[#s.flat + 1] = { wx, wx }
            end
        end
    end
    return s
end

local function finalizeSummary(s)
    s.avgSlopeDeg = s.sum / math.max(s.n, 1)
    return s
end

-- 空闲帧：继续预计算"下一段"的摘要（每帧一小批，摊掉一次性压力）
local function stepPrep()
    if prepStage ~= 'summary' then return end
    local n = 0
    while prepCursor < colCount and n < T.fitColBatch do
        prepCursor = prepCursor + 1
        sampleInto(prepAcc, prepCursor, prepCursor)
        n = n + 1
    end
    if prepCursor < colCount then return end
    nextSummary = finalizeSummary(prepAcc)
    prepStage = nil
    print(string.format('[CHUNK:%s] 下一段摘要就绪 x0=%.0f 均值=%.1f° 最陡=%.1f°', script.object.name, nextSummary.x0,
        nextSummary.avgSlopeDeg, nextSummary.maxSlopeDeg))
end

local function startPrep(x0)
    prepAcc = newSummary(x0)
    prepCursor = 0
    prepStage = 'summary'
    script:EnableUpdate(true)
end

-- 按固定函数名调用管理器 / 主控脚本（未挂 / 报错一律当没有，不打断整块）
-- ⚠️ 必须把**全部返回值**透出去：主控的有些查询是"一次回好几个值"的，只透第一个会让后面全变 nil
local function callScript(s, name, ...)
    if s == nil then return nil end
    local ok, a, b, c, d, e = pcall(s.Invoke, s, name, ...)
    if not ok then return nil end
    return a, b, c, d, e
end

-- 注册表条目归一化：FrontRoot 登记格式 { id, handle, config }，同时兼容平铺写法
local function normalize(e, key)
    local cfg = e.config or e.cfg or e
    local id = cfg.id or e.id
    local isFx = (e.isFx == true) or (cfg.isEffect == true) or id == 'rock_fx'
    local p = {
        mgrId = e.mgrId or id or (type(key) == 'string' and key or nil),
        mgrHandle = e.mgrHandle or e.handle or e.script,
        cfg = cfg,
        max = e.maxPerChunk or cfg.maxPerChunk or 1,
        w = e.width or cfg.width or 64,
        h = e.height or cfg.height or 48,
        isFx = isFx,
        duration = e.duration or cfg.duration or 0.45,
    }
    p.hasCollider = e.hasCollider
    if p.hasCollider == nil then p.hasCollider = cfg.hasCollider end
    if p.hasCollider == nil then p.hasCollider = not isFx end
    p.oneShot = e.oneShot
    if p.oneShot == nil then p.oneShot = cfg.oneShot end
    if p.oneShot == nil then p.oneShot = (id == 'rock' or id == 'penguin') end
    p.isRamp = e.isRamp
    if p.isRamp == nil then p.isRamp = cfg.isRamp end
    if p.isRamp == nil then p.isRamp = (id == 'ramp') end
    p.visual, p.collider = {}, {}
    return p
end

local function fetchRegistry()
    entityPools, entityPoolList, jobs, jobCursor = {}, {}, {}, 0
    local reg = callScript(getParent(), 'GetEntityRegistry')
    if type(reg) ~= 'table' then
        print('[TERRAIN] 未取到实体注册表：只填地形')
        return
    end
    for key, e in pairs(reg) do
        if type(e) == 'table' then
            local cfg = e.config or e.cfg or e
            -- 动态实体（如野生坐骑）直挂 FrontRoot 对象池，地形块只管静态实体与块内特效
            if cfg.isDynamic ~= true then
                local p = normalize(e, key)
                if p.mgrId ~= nil and p.max > 0 then
                    entityPools[p.mgrId] = p
                    entityPoolList[#entityPoolList + 1] = p
                    for i = 1, p.max do
                        jobs[#jobs + 1] = { pool = p, slot = i, kind = 'v' }
                        if p.hasCollider then jobs[#jobs + 1] = { pool = p, slot = i, kind = 'c' } end
                    end
                end
            end
        end
    end
    if #entityPoolList == 0 then print('[TERRAIN] 注册表为空：只填地形') end
end

local function setupColumn(c, i)
    c:SetActive(true)
    c:SetPivot(0.5, 1)      -- 顶边：anchoredPositionY 就是地表高度
    c.sizeDeltaX = colW + 0.5 -- 多 0.5px 防列间缝
    c.sizeDeltaY = colLen   -- 向下拉固定长度（建池时定死）
    c.anchoredPositionX = left + (i - 0.5) * colW
    c.anchoredPositionY = OFFSCREEN
    c:SetVisible(true)
end

local function spawnColumns()
    local n = 0
    while colCursor < colCount and n < T.spawnBatch do
        local ok, c = pcall(game.InstantiateClientUIControl, TPL.Rect, script.object)
        if not ok or c == nil then
            failStreak = failStreak + 1
            if failStreak == T.failWarn then
                print(string.format('[TERRAIN] 建列连续失败 %d 次（模板 %d，已建 %d/%d）',
                    failStreak, TPL.Rect, colCursor, colCount))
            end
            return false
        end
        failStreak = 0
        colCursor = colCursor + 1
        colPool[colCursor] = c
        setupColumn(c, colCursor)
        n = n + 1
    end
    return colCursor >= colCount
end

local function spawnEntities()
    local n = 0
    while jobCursor < #jobs and n < T.entitySpawnBatch do
        local j = jobs[jobCursor + 1]
        local tpl = TPL.BoxText
        if j.kind == 'c' then tpl = TPL.Collider end
        local ok, c = pcall(game.InstantiateClientUIControl, tpl, script.object)
        if not ok or c == nil then
            failStreak = failStreak + 1
            if failStreak == T.failWarn then
                print(string.format('[TERRAIN] 建实体控件连续失败 %d 次（模板 %d，已建 %d/%d）',
                    failStreak, tpl, jobCursor, #jobs))
            end
            return false
        end
        failStreak = 0
        jobCursor = jobCursor + 1
        c:SetActive(true)
        c.sizeDeltaX = j.pool.w
        c.sizeDeltaY = j.pool.h
        c:SetVisible(false) -- 开局全部隐藏，回填时再显形
        if j.kind == 'v' then
            j.pool.visual[j.slot] = c
        else
            j.pool.collider[j.slot] = c
        end
        n = n + 1
    end
    return jobCursor >= #jobs
end

-- 摆放单个实体：块内查地表高度 → 移动视觉 / 碰撞箱 → 交管理器 Render 显形
local function placeEntity(p, slot, item)
    local wx = item.worldX
    if wx < fitX0 or wx > fitX0 + chunkW then return false end

    local groundY = HeightAt(wx)
    local slopeDeg = SlopeDegAt(wx)
    local localX = wx - (fitX0 + chunkW * 0.5)
    local localY = groundY + (item.offsetY or 0)

    -- 旋转角：逆时针为正；跳台相对地表上扬，其它实体贴地
    local rotDeg = item.rotDeg
    if rotDeg == nil then
        if p.isRamp then
            rotDeg = (p.cfg.tiltUpDeg or 0) - slopeDeg
        elseif p.isFx then
            rotDeg = 0
        else
            rotDeg = -slopeDeg
        end
    end

    local halfW = (item.width or p.w) * 0.5
    local halfH = (item.height or p.h) * 0.5
    local ctrl = p.visual[slot]
    local coll = p.collider[slot]

    if ctrl ~= nil then
        ctrl.sizeDeltaX = halfW * 2
        ctrl.sizeDeltaY = halfH * 2
        ctrl.anchoredPositionX = localX
        ctrl.anchoredPositionY = localY
        ctrl.localRotationZ = rotDeg
        ctrl:SetVisible(true)
    end
    if coll ~= nil then
        coll.sizeDeltaX = halfW * 2
        coll.sizeDeltaY = halfH * 2
        coll.anchoredPositionX = localX
        coll.anchoredPositionY = localY
        coll.localRotationZ = rotDeg
        coll:SetVisible(true)
    end
    callScript(p.mgrHandle, 'Render', ctrl, coll, item, localX, localY, slopeDeg)

    if p.hasCollider then
        local live = { pool = p, id = p.mgrId, slot = slot, released = false }
        liveList[#liveList + 1] = live
        activeEntities[#activeEntities + 1] = {
            mgrId = p.mgrId,
            mgrHandle = p.mgrHandle,
            ctrl = ctrl,
            collider = coll,
            data = item,
            active = true,
            cx = localX,
            cy = localY,
            halfW = halfW,
            halfH = halfH,
            rotDeg = rotDeg,
            isRamp = p.isRamp,
            oneShot = p.oneShot,
            live = live,
        }
    else
        liveList[#liveList + 1] = { pool = p, id = p.mgrId, slot = slot, released = false }
    end
    return true
end

-- ===== 数量黑板：占 / 还名额（环境容器统一记账）=====
local function claimOne(id)
    return callScript(getParent(), 'ClaimEntity', id)
end

local function releaseOne(id)
    callScript(getParent(), 'ReleaseEntity', id)
end

-- 某控件是不是块内一次性特效正在播的那一个（回填收尾时别抢它的显隐）
local function playingControl(ctrl)
    if ctrl == nil then return false end
    for i = 1, #effects do
        if effects[i].ctrl == ctrl then return true end
    end
    return false
end

-- 回绕帧的"决策一次"：批量查名额 → 逐品种一次自产（要不要、要几个、摆在哪）→ 批量占名额
-- 只登记"哪种实体 / 第几个池位 / 世界 x"，一个控件都不动；名额在这个决策帧就地预留
local function decideEntities()
    pending, pendingCursor, poolUsed = {}, 1, {}
    local front = getParent()

    -- ① 批量查：一次问清所有品种还剩几个名额（写口都在环境容器，回一张"品种标识 → 剩余"的表）
    local quotas = callScript(front, 'QueryQuotas')
    if type(quotas) ~= 'table' then quotas = {} end

    -- ② 逐品种自产：每个品种一次调用，概率、附加检测、位置全在这一调用里完成
    local wants, produced = {}, {}
    for k = 1, #entityPoolList do
        local p = entityPoolList[k]
        if not p.isFx then
            local left = quotas[p.mgrId]
            if left == nil then left = 1e9 end
            if left > p.max then left = p.max end -- 同时受"本块池位数"约束
            if left > 0 then
                local list = callScript(p.mgrHandle, 'Produce', fitX0, fitX0 + chunkW, summary, left)
                if type(list) == 'table' and #list > 0 then
                    local n = #list
                    if n > left then n = left end
                    wants[#wants + 1] = { id = p.mgrId, n = n }
                    produced[#produced + 1] = { pool = p, items = list, n = n }
                end
            end
        end
    end

    -- ③ 批量占：一次把"想放清单"报给环境容器，拿回"实际给到"的数量（超上限的在这里被裁掉）
    local granted = callScript(front, 'ReserveCounts', wants)
    if type(granted) ~= 'table' then granted = {} end

    for i = 1, #produced do
        local g = granted[i] or 0
        if g > produced[i].n then g = produced[i].n end
        local items = produced[i].items
        for j = 1, g do
            local item = items[j]
            if type(item) == 'table' and item.worldX ~= nil then
                pending[#pending + 1] = { pool = produced[i].pool, slot = j, item = item, worldX = item.worldX }
            end
        end
    end
    table.sort(pending, function(a, b) return a.worldX < b.worldX end)
end

-- 按世界 x 兑现：把落进"本帧已铺好的地形区间"的清单项逐个摆放显形
local function materializeUpTo(worldRight)
    while pendingCursor <= #pending and pending[pendingCursor].worldX <= worldRight do
        local it = pending[pendingCursor]
        pendingCursor = pendingCursor + 1
        if placeEntity(it.pool, it.slot, it.item) then
            if it.slot > (poolUsed[it.pool.mgrId] or 0) then poolUsed[it.pool.mgrId] = it.slot end
        else
            releaseOne(it.pool.mgrId) -- 越界没摆成 ⇒ 退还预留的名额
        end
    end
end

-- 释放本块当前在场的所有实体（回绕丢弃上一轮时调用：先隐藏归还，再决策新的一段）
-- 归还走批量口（同品种合并成一条），一块几十份也只一次跨脚本调用
local function releaseLive()
    local counts, indexOf = {}, {}
    for i = 1, #liveList do
        local live = liveList[i]
        if not live.released then
            live.released = true
            local idx = indexOf[live.id]
            if idx == nil then
                idx = #counts + 1
                indexOf[live.id] = idx
                counts[idx] = { id = live.id, n = 0 }
            end
            counts[idx].n = counts[idx].n + 1
        end
        local p = live.pool
        if p.visual[live.slot] ~= nil then p.visual[live.slot]:SetVisible(false) end
        if p.collider[live.slot] ~= nil then p.collider[live.slot]:SetVisible(false) end
    end
    if #counts > 0 then callScript(getParent(), 'ReleaseCounts', counts) end
    liveList = {}
    activeEntities = {}
end

-- 收尾：清单里没兑现的（越界等）退还预留名额；每类实体多余槽位隐藏
local function finishFit()
    local front = getParent()
    local counts, indexOf = {}, {}
    while pendingCursor <= #pending do
        local id = pending[pendingCursor].pool.mgrId
        pendingCursor = pendingCursor + 1
        local idx = indexOf[id]
        if idx == nil then
            idx = #counts + 1
            indexOf[id] = idx
            counts[idx] = { id = id, n = 0 }
        end
        counts[idx].n = counts[idx].n + 1
    end
    if #counts > 0 then callScript(front, 'ReleaseCounts', counts) end
    pending = {}
    for k = 1, #entityPoolList do
        local p = entityPoolList[k]
        local used = poolUsed[p.mgrId] or 0
        for i = used + 1, p.max do
            if p.isFx and playingControl(p.visual[i]) then
                -- 块内一次性特效正在播，别抢它的显隐
            else
                if p.visual[i] ~= nil then p.visual[i]:SetVisible(false) end
                if p.collider[i] ~= nil then p.collider[i]:SetVisible(false) end
            end
        end
    end
    fitStage = nil
end

-- ===== 本帧回填列数：自适应 =====
-- 思路（大白话）：这块还没进屏，就算它还有多少秒才进屏、我还剩多少列没铺，
-- 两者一除就是"每帧至少要铺几列"，再夹在最低档（12 列 = 24px 宽，防单帧毛刺）与最高档（80 列）之间。
-- 冻结束期（玩家看不到画面）直接用启动档全速铺，尽快就绪。
local lastBatch = 0

local function computeFitBatch(dt)
    local front = getParent()
    local frozen, vx, viewLeft, viewRight, camScale = callScript(front, 'QueryFitBudget')
    if frozen == nil then return T.fitColBatch end -- 主控还没就绪 ⇒ 用兜底档
    if frozen then return T.fitBootBatch end

    local colsLeft = colCount - fitCursor
    if colsLeft <= 0 then return T.fitMinBatch end

    -- 本块左缘离"视野右缘"还有多远：正 = 还在屏幕右侧之外（有时间慢慢铺）；<= 0 = 已经/即将进屏，全速
    -- 再多留半块安全余量（fitLeadRatio）：目标是"这块露出来一半之前就铺完"
    local gap = fitX0 - (viewRight or 0) + chunkW * (T.fitLeadRatio or 0.5)
    if gap <= 0 then return T.fitMaxBatch end

    local speed = vx or 0
    if speed < 1 then speed = 1 end
    local step = dt or 0.0167
    if step < 1e-4 then step = 1e-4 end
    local frames = (gap / speed) / step -- 还有多少帧才轮到它露出来
    if frames < 1 then frames = 1 end

    local batch = math.ceil(colsLeft / frames)
    if batch < T.fitMinBatch then batch = T.fitMinBatch end
    if batch > T.fitMaxBatch then batch = T.fitMaxBatch end
    return batch
end

local function fitColumns(dt)
    local batch = computeFitBatch(dt)
    if batch ~= lastBatch then
        local front = getParent()
        local _, vx, _, viewRight, camScale = callScript(front, 'QueryFitBudget')
        local gap = (fitX0 - (viewRight or 0)) + chunkW * (T.fitLeadRatio or 0.5)
        if lastBatch == 0 then
            print(string.format('[CHUNK:%s] 回填档位 每帧 %d 列（vx=%.0f 缩放=%.2f 余量=%.0fpx）', script.object.name,
                batch, vx or 0, camScale or 1, gap))
        else
            print(string.format('[CHUNK:%s] 回填变速 %d -> %d 列/帧（vx=%.0f 缩放=%.2f 余量=%.0fpx）',
                script.object.name, lastBatch, batch, vx or 0, camScale or 1, gap))
        end
        lastBatch = batch
    end

    local n = 0
    while fitCursor < colCount and n < batch do
        fitCursor = fitCursor + 1
        colPool[fitCursor].anchoredPositionY = HeightAt(fitX0 + (fitCursor - 0.5) * colW)
        n = n + 1
    end

    -- 同一帧里：本帧铺好的这部分地形上，凡清单里有实体落在这个 x 区间就当场兑现显形
    -- （先列后实体 ⇒ 地形与实体同批出现，不会出现"地形出了、实体隔几帧才蹦出来"）
    local before = pendingCursor
    materializeUpTo(fitX0 + fitCursor * colW)
    if pendingCursor > before then
        print(string.format('[CHUNK:%s] 同帧兑现：本帧列 %d~%d（x %.0f~%.0f）内实体 %d 项',
            script.object.name, fitCursor - n + 1, fitCursor, fitX0, fitX0 + fitCursor * colW, pendingCursor - before))
    end
    if fitCursor < colCount then return end
    finishFit()
end

local function beginFit(x0)
    -- ① 先把上一轮的实体全部隐藏并归还名额（先回收再生成：避免自己上一轮的残留占着名额）
    releaseLive()
    prepStage = nil -- 上一段的预计算若还没跑完（正常不会）就丢弃重来
    -- ② 取本段摘要：上一段在屏时分帧预计算好的直接用；没有（首填）就当场一次性算
    if nextSummary ~= nil and nextSummary.x0 == x0 then
        summary = nextSummary
    else
        summary = finalizeSummary(sampleInto(newSummary(x0), 1, colCount))
    end
    nextSummary = nil
    fitX0 = x0
    fitCursor = 0
    lastBatch = 0 -- 新一段回填：档位重新起算（首帧会把档位打出来）
    -- ③ 决策一次：名额闸门 → 投放决策 → 位置生成 ⇒ 待显形清单（只登记，不显形、不动控件）
    local t0 = os.clock()
    decideEntities()
    local costMs = (os.clock() - t0) * 1000
    print(string.format('[CHUNK:%s] 回绕决策 x0=%.0f 品种=%d 清单=%d 项 耗时=%.2fms', script.object.name, x0,
        #entityPoolList, #pending, costMs))
    -- ④ 立刻开始预计算"再下一段"的摘要，摊到后面的空闲帧
    startPrep(x0 + CHUNK_N * chunkW)
    fitStage = 'cols'
    script:EnableUpdate(true)
end

local function reportReady()
    callScript(getParent(), 'ReportPoolReady', script.object.name)
end

local function updateEffects(dt)
    for i = #effects, 1, -1 do
        local fx = effects[i]
        fx.t = fx.t - dt
        if fx.t <= 0 then
            if fx.ctrl ~= nil then fx.ctrl:SetVisible(false) end
            if fx.id ~= nil then releaseOne(fx.id) end -- 特效播完 = 离场，还一份
            table.remove(effects, i)
        end
    end
end

-- ===== 对外全局函数 =====

-- 回填：x0 = 本块左边缘的世界 x；建池未完成时先记下，建满后自动回填
function Fit(x0)
    if ready then
        beginFit(x0)
    else
        pendingX0 = x0
    end
end

-- 统一碰撞：4 顶点多边形（FrontRoot 坐标）vs 地表 + 本块已显形实体 OBB
function CheckSAT(p1x, p1y, p2x, p2y, p3x, p3y, p4x, p4y, playerWorldX, extraY, prevGrounded)
    local ox = script.object.anchoredPositionX
    local oy = script.object.anchoredPositionY
    local poly = { p1x - ox, p1y - oy, p2x - ox, p2y - oy, p3x - ox, p3y - oy, p4x - ox, p4y - oy }

    -- ① 地面：滞回容差 + extraY 上限，法线取地表法线
    local groundY = HeightAt(playerWorldX)
    local tol = P.groundEnterTol
    if prevGrounded then tol = P.groundLeaveTol end
    local minCharY = math.min(poly[2], poly[4], poly[6], poly[8])
    local hitGround = minCharY <= groundY + tol and extraY <= tol
    local supNx, supNy = SurfaceNormalAt(playerWorldX)
    local hitRamp, rampTopOffsetY = false, 0

    -- 角色水平中心与半宽（粗筛用）
    local charCx, minX, maxX = 0, poly[1], poly[1]
    for i = 1, 8, 2 do
        charCx = charCx + poly[i] * 0.25
        if poly[i] < minX then minX = poly[i] end
        if poly[i] > maxX then maxX = poly[i] end
    end
    local charHalfW = (maxX - minX) * 0.5

    -- ② 实体碰撞箱：水平包围盒粗筛 → 共用 2D SAT
    for i = 1, #activeEntities do
        local e = activeEntities[i]
        if e.active and math.abs(charCx - e.cx) <= e.halfW + charHalfW then
            local obb, co, si = BuildOBB(e.cx, e.cy, e.halfW, e.halfH, e.rotDeg)
            if SatHit(poly, obb) then
                if e.isRamp then
                    -- 跳台：持续改写支撑力方向，并给出板面顶边相对地表的抬升
                    hitRamp = true
                    local topX, topY = e.cx + e.halfH * si, e.cy + e.halfH * co
                    local off
                    if math.abs(co) > 1e-6 then
                        off = topY + (charCx - topX) * (si / co) - groundY
                    else
                        off = topY - groundY
                    end
                    if off < 0 then off = 0 end
                    if off >= rampTopOffsetY then
                        rampTopOffsetY = off
                        supNx, supNy = -si, co
                    end
                    callScript(e.mgrHandle, 'OnCollide', script.object, e.ctrl, e.collider, e.data, e.cx, e.cy)
                elseif e.oneShot then
                    -- 一次性实体：先失效再回调 ⇒ 天然防重复触发
                    e.active = false
                    if e.ctrl ~= nil then e.ctrl:SetVisible(false) end
                    if e.collider ~= nil then e.collider:SetVisible(false) end
                    if e.live ~= nil and not e.live.released then
                        e.live.released = true -- 撞掉 = 离场，还一份名额
                        releaseOne(e.mgrId)
                    end
                    callScript(e.mgrHandle, 'OnCollide', script.object, e.ctrl, e.collider, e.data, e.cx, e.cy)
                end
            end
        end
    end

    return hitGround, hitRamp, supNx, supNy, rampTopOffsetY
end

-- 块内一次性特效：复用该管理器池的第 1 个控件，播完自动隐藏
function PlayChunkEffect(fxId, localX, localY)
    local p = entityPools[fxId]
    if p == nil then return end
    local ctrl = p.visual[1]
    if ctrl == nil then return end

    ctrl.anchoredPositionX = localX
    ctrl.anchoredPositionY = localY
    ctrl.localRotationZ = 0
    ctrl:SetVisible(true)
    callScript(p.mgrHandle, 'Render', ctrl, nil, { fxId = fxId }, localX, localY, 0)

    local t = p.duration
    local found = false
    for i = 1, #effects do
        if effects[i].ctrl == ctrl then
            effects[i].t = t
            found = true
            break
        end
    end
    if not found then
        effects[#effects + 1] = { ctrl = ctrl, t = t, id = p.mgrId }
        claimOne(p.mgrId) -- 特效显形也记一份（上限表里没列它的上限 ⇒ 不受限）
    end
    script:EnableUpdate(true)
end

-- ===== 生命周期 =====

function OnInit()
    local ok, w = pcall(game.GetUICanvasSize)
    if ok and type(w) == 'number' and w > 0 then chunkW = w end

    colW, colLen = T.colWidth, T.colLen
    left = -chunkW * 0.5
    colCount = math.ceil(chunkW / colW)
    colPool, colCursor = {}, 0

    entityPools, entityPoolList, jobs, jobCursor = {}, {}, {}, 0
    bootPhase, failStreak = 'cols', 0
    ready, pendingX0, fitStage = false, nil, nil
    activeEntities, effects = {}, {}
    summary = nil
    pending, pendingCursor, poolUsed = {}, 1, {}
    liveList = {}
    prepStage, prepAcc, prepCursor, nextSummary = nil, nil, 0, nil
    lastBatch = 0

    script:EnableUpdate(true)
end

function OnUpdate(dt)
    updateEffects(dt)

    if bootPhase == 'cols' then
        if not spawnColumns() then return end
        bootPhase = 'fetch'
    end
    if bootPhase == 'fetch' then
        fetchRegistry()
        bootPhase = 'ents'
    end
    if bootPhase == 'ents' then
        if not spawnEntities() then return end
        bootPhase = 'done'
        ready = true
        reportReady()
        if pendingX0 ~= nil then
            local x0 = pendingX0
            pendingX0 = nil
            beginFit(x0)
            return
        end
    end

    if fitStage == 'cols' then fitColumns(dt) end
    if prepStage == 'summary' then stepPrep() end

    -- 稳态：无回填、无预计算、无特效在播 ⇒ 关更新（Fit / PlayChunkEffect 会重新打开）
    if fitStage == nil and prepStage == nil and #effects == 0 then script:EnableUpdate(false) end
end

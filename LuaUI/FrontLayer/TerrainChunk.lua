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
local slopeSum, slopeN, maxSlopeDeg, maxSlopeX = 0, 0, 0, 0
local summary = nil
local activeEntities = {} -- 已显形且带碰撞箱的实体条目
local effects = {}        -- 一次性特效倒计时 { ctrl, t }
local parentScript = nil

local function getParent()
    if parentScript ~= nil then return parentScript end
    local ok, handles = pcall(script.object.parent.GetScripts, script.object.parent)
    if ok and handles ~= nil and handles[1] ~= nil then parentScript = handles[1] end
    return parentScript
end

-- 按固定函数名调用管理器脚本（未挂 / 报错一律当没有，不打断整块）
local function callScript(s, name, ...)
    if s == nil then return nil end
    local ok, r = pcall(s.Invoke, s, name, ...)
    if not ok then return nil end
    return r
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
        }
    end
    return true
end

local function fitColumns()
    local n = 0
    while fitCursor < colCount and n < T.fitColBatch do
        fitCursor = fitCursor + 1
        local wx = fitX0 + (fitCursor - 0.5) * colW
        colPool[fitCursor].anchoredPositionY = HeightAt(wx)
        local deg = SlopeDegAt(wx)
        slopeSum = slopeSum + deg
        slopeN = slopeN + 1
        if deg > maxSlopeDeg then
            maxSlopeDeg = deg
            maxSlopeX = wx
        end
        n = n + 1
    end
    if fitCursor < colCount then return end

    summary.avgSlopeDeg = slopeSum / math.max(slopeN, 1)
    summary.maxSlopeDeg = maxSlopeDeg
    summary.maxSlopeX = maxSlopeX
    fitStage = 'ents'
end

local function fitEntities()
    activeEntities = {}
    for k = 1, #entityPoolList do
        local p = entityPoolList[k]
        local list = callScript(p.mgrHandle, 'Generate', fitX0, fitX0 + chunkW, summary)
        local used = 0
        if type(list) == 'table' then
            for i = 1, #list do
                local item = list[i]
                if type(item) == 'table' and item.worldX ~= nil and used < p.max then
                    if placeEntity(p, used + 1, item) then used = used + 1 end
                end
            end
        end
        for i = used + 1, p.max do -- 多余池控件全部隐藏
            if p.visual[i] ~= nil then p.visual[i]:SetVisible(false) end
            if p.collider[i] ~= nil then p.collider[i]:SetVisible(false) end
        end
    end
    fitStage = nil
end

local function beginFit(x0)
    fitX0 = x0
    fitCursor = 0
    slopeSum, slopeN, maxSlopeDeg, maxSlopeX = 0, 0, 0, 0
    summary = { x0 = x0, x1 = x0 + chunkW, avgSlopeDeg = 0, maxSlopeDeg = 0, maxSlopeX = x0 }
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
    if not found then effects[#effects + 1] = { ctrl = ctrl, t = t } end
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
    if fitStage == 'ents' then fitEntities() end

    -- 稳态：无回填、无特效在播 ⇒ 关更新（Fit / PlayChunkEffect 会重新打开）
    if fitStage == nil and #effects == 0 then script:EnableUpdate(false) end
end

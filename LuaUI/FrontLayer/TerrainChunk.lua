-- 地形块（同一脚本挂在 TerrainChunk1/2/3 上，各自独立沙箱）。
-- 直属控件数组：列矩形池（冰层）+ 雪身池 + 雪缘池 + 每个实体管理器的视觉 / 碰撞箱池，
-- 全部直接挂在块控件下，不套中间子容器；建池顺序 = 冰 → 雪身 → 雪缘 → 实体 ⇒ 雪盖冰、实体盖雪。
-- 坐标口径：列与实体的局部 y 都存「世界绝对高度」h(x)（向下为负）；x 相对块中心。
-- ⚠️ Fit / CheckSAT / PlayChunkEffect 必须是裸全局函数 —— Invoke 按函数名查找，写成 local 找不到。

local W = require('WorldConfig')
local PixelView = require('PixelView')
local APPB = require('AnimBaked')

local T = W.Terrain
local P = W.Physics
local TPL = W.Templates

local HeightAt = W.HeightAt
local SlopeDegAt = W.SlopeDegAt
local SurfaceNormalAt = W.SurfaceNormalAt
local SatHit = W.SatHit
local BuildOBB = W.BuildOBB

local OFFSCREEN = 1e6 -- 建池期列的临时 y：远在画外，首次回填后才有真值

local function parseColor(hex)
    return Color.FromRGBA(tonumber(string.sub(hex, 1, 2), 16), tonumber(string.sub(hex, 3, 4), 16),
        tonumber(string.sub(hex, 5, 6), 16), tonumber(string.sub(hex, 7, 8), 16))
end

local SNOW_COLOR = parseColor(T.snowColor)
local ICE_COLOR = parseColor(T.iceColor)
local SNOW_DEPTH = T.snowDepth
local SNOW_RIM_DEPTH = T.snowRimDepth
local SNOW_LIFT = T.snowLift

-- ===== 状态 =====
local chunkW = 1600
local colW = T.colWidth
local colLen = T.colLen
local left = -800
local colPool, colCount, colCursor = {}, 0, 0
local snowBody, snowRim, snowCursor = {}, {}, 0 -- 雪身 / 雪缘两套池，与冰层列一一对应

local entityPools = {}    -- mgrId -> { mgrId, mgrHandle, cfg, anim, template, max, w, h, hasCollider, oneShot, isRamp, isFx, duration, visual, views, collider }
local entityPoolList = {} -- 建池 / 回填的遍历顺序
local jobs = {}           -- 分帧建控任务 { pool, slot, kind = 'v' | 'c' }
local jobCursor = 0
local viewJobs = {}       -- 待建像素槽位的 View 列表（每个视觉池位一个）
local viewCursor = 0
local bootPhase = 'cols'  -- cols → fetch → ents → views → done

local ready = false
local pendingX0 = nil
local fitStage = nil -- nil | 'cols' | 'ents'
local fitX0, fitCursor = 0, 0
local summary = nil
-- 待显形清单按「生成批次」各存一份：同一品种只属于一个批次（见各实体配置里的 batch），
-- 每批各留一个游标 —— 后一批晚一帧才产出，共用游标会把「已经兑现过的那段 x」里新补的项静默丢掉。
-- 三批：① 石头 + 告示板（谁都不依赖） ② 跳台（避开①） ③ 金币（避开①并找真跳台/真石头）
local BATCH_N = 3
local pendingByBatch = { {}, {}, {} }
local cursorByBatch = { 1, 1, 1 }
local batchDone = { false, false, false }

-- 本块「实际摆放表」：决策那一刻就登记（占完名额才算数），兑现显形时给显形份数打勾。
-- 两个状态分开记：生成决策只能看「已决定」（显形要几十帧后才发生），查询画面看「已显形」。
-- 结构：kind -> { id, w, h, items = { item... } }
local placedByKind = {}
local shownByKind = {} -- kind -> 已显形份数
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
    if parentScript == nil then parentScript = W.GetScript(script.object.parent, 'FrontLayer/FrontRoot') end
    return parentScript
end

-- ===== 本块地形摘要（不进黑板：自己算、自己存自己的变量里）=====
-- 采样点与真正铺列时完全一致（同列宽、同列中心），保证"决策时看的地形"就是"实际铺出来的地形"
local FLAT_DEG = 14               -- 坡度 <= 14° 视为缓地，累进"平坦段列表"（给木屋 / 营地等实体选址用）
local CHUNK_N = #W.Terrain.chunks -- 回绕一圈的块数（块的下一段区间 = 本段起点 + CHUNK_N × 一块宽）

local function newSummary(x0)
    return {
        x0 = x0,
        x1 = x0 + chunkW,
        originX = chunkW * T.playerAnchorX, -- 跑图起点世界 x：按里程算位置的实体（路牌）以它为原点
        avgSlopeDeg = 0,
        maxSlopeDeg = 0,
        maxSlopeX = x0,
        flat = {},
        sum = 0,
        n = 0,
    }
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

-- 按固定函数名调用管理器 / 主控脚本
-- ⚠️ 必须把**全部返回值**透出去：主控的有些查询是"一次回好几个值"的，只透第一个会让后面全变 nil
local function callScript(s, name, ...)
    return s:Invoke(name, ...)
end

-- 注册表条目由 FrontRoot.RegisterEntityManager 唯一决定：{ id, handle, config }
-- config 是各品种管理器 OnInit 里构造的 CONFIG，字段齐全，这里只做形状映射
local function normalize(e)
    local cfg = e.config
    return {
        mgrId = cfg.id,
        mgrHandle = e.handle,
        cfg = cfg,
        anim = cfg.anim,
        template = cfg.template, -- 美术手动摆好的客户端控件模板索引（与 anim 互斥）
        max = cfg.maxPerChunk,
        w = cfg.width,
        h = cfg.height,
        isFx = cfg.isEffect,
        duration = cfg.duration,
        hasCollider = cfg.hasCollider,
        oneShot = cfg.oneShot,
        hitOnce = cfg.hitOnce,   -- 撞一次就失效但留在场上（路牌）
        upright = cfg.upright,   -- 世界竖直摆放：不贴坡旋转（牌面高度恒定，地面滑行永远从下面过）
        behindTerrain = cfg.behindTerrain, -- 置底：让列池盖住它（路牌伸到地表以下的立柱被雪挡住）
        textPath = cfg.textPath, -- 模板实体显形时要写一次文字的子控件路径
        isRamp = cfg.isRamp,
        batch = cfg.batch or 1, -- 生成批次：缺省第一批（石头/告示板=1，跳台=2，金币=3）
        visual = {},
        views = {},
        collider = {},
    }
end

local function fetchRegistry()
    entityPools, entityPoolList, jobs, jobCursor = {}, {}, {}, 0
    viewJobs, viewCursor = {}, 0
    local reg = callScript(getParent(), 'GetEntityRegistry')
    for _, e in pairs(reg) do
        -- 动态实体（如野生坐骑）直挂 FrontRoot 对象池，地形块只管静态实体与块内特效
        if e.config.isDynamic ~= true then
            local p = normalize(e)
            entityPools[p.mgrId] = p
            entityPoolList[#entityPoolList + 1] = p
            for i = 1, p.max do
                jobs[#jobs + 1] = { pool = p, slot = i, kind = 'v' }
                if p.hasCollider then jobs[#jobs + 1] = { pool = p, slot = i, kind = 'c' } end
            end
        end
    end
end

local function setupColumn(c, i)
    c:SetActive(true)
    c:SetPivot(0.5, 1)        -- 顶边：anchoredPositionY 就是地表高度
    c.sizeDeltaX = colW + 0.5 -- 多 0.5px 防列间缝
    c.sizeDeltaY = colLen     -- 向下拉固定长度（建池时定死）
    c.anchoredPositionX = left + (i - 0.5) * colW
    c.anchoredPositionY = OFFSCREEN
    c.imageColor = ICE_COLOR  -- 冰层颜色由配置决定（对齐官方截图，不依赖模板自带色）
    c:SetVisible(true)
end

local function spawnColumns()
    local n = 0
    while colCursor < colCount and n < T.spawnBatch do
        local c = game.InstantiateClientUIControl(TPL.Rect, script.object)
        colCursor = colCursor + 1
        colPool[colCursor] = c
        setupColumn(c, colCursor)
        n = n + 1
    end
    return colCursor >= colCount
end

-- 雪身：轴向列矩形，竖直渐变，覆盖本列。
-- 宽度正好一列：贴图是项目自己的 assets/snow-gradient.png —— 左右不留透明边，
-- 所以相邻两条可以严丝合缝地拼（同一容器内共享边，光栅化不会双重覆盖）。
local function setupSnowBody(c, i)
    c:SetActive(true)
    c:SetPivot(0.5, 1) -- 顶边：anchoredPositionY = 本列地表高度
    c.sizeDeltaX = colW
    c.sizeDeltaY = SNOW_DEPTH -- 回填时按坡度补偿（÷cosθ），保证法向厚度恒定
    c.anchoredPositionX = left + (i - 0.5) * colW
    c.anchoredPositionY = OFFSCREEN
    c:SetImage(Enum.ImageSource.StaticReference, TPL.SnowGradient)
    c.imageColor = SNOW_COLOR
    c:SetVisible(true)
end

-- 雪缘：pivot 取右上角 = 本列右上角，顶边从这里往左上走、落到左邻列的右上角。
-- 旋转后这条顶边就是相邻两列顶点的连线（差商），天然比阶梯平滑；宽度回填时写弦长 ×1.16（同雪身，盖住图元透明边）。
local function setupSnowRim(c, i)
    c:SetActive(true)
    c:SetPivot(1, 1)
    c.sizeDeltaX = colW
    c.sizeDeltaY = SNOW_RIM_DEPTH
    c.anchoredPositionX = left + i * colW -- 本列右边缘
    c.anchoredPositionY = OFFSCREEN
    c:SetImage(Enum.ImageSource.StaticReference, TPL.SnowGradient)
    c.imageColor = SNOW_COLOR
    c:SetVisible(true)
end

local function spawnSnow()
    local n = 0
    while snowCursor < colCount and n < T.spawnBatch do
        snowCursor = snowCursor + 1
        local b = game.InstantiateClientUIControl(TPL.Rect, script.object)
        local r = game.InstantiateClientUIControl(TPL.Rect, script.object)
        snowBody[snowCursor] = b
        snowRim[snowCursor] = r
        setupSnowBody(b, snowCursor)
        setupSnowRim(r, snowCursor)
        n = n + 1
    end
    return snowCursor >= colCount
end

local function spawnEntities()
    local n = 0
    while jobCursor < #jobs and n < T.entitySpawnBatch do
        local j = jobs[jobCursor + 1]
        jobCursor = jobCursor + 1
        local pool = j.pool
        if j.kind == 'v' and pool.template ~= nil then
            -- 手动摆放的单帧外观：模板实例的根容器直接当视觉池位，不再额外建透明容器。
            -- 模板根是容器、尺寸 = 碰撞宽高、pivot 居中（美术侧约定）；这里只建实例，
            -- 不写尺寸 / pivot / 子控件。也不建 PixelView ⇒ 模板实体没有任何 update 注册项。
            local c = game.InstantiateClientUIControl(pool.template, script.object)
            c:SetActive(true)
            c:SetVisible(false) -- 开局全部隐藏，回填时再显形
            pool.visual[j.slot] = c
        else
            local c = game.InstantiateClientUIControl(TPL.Collider, script.object)
            c:SetActive(true)
            c.sizeDeltaX = pool.w
            c.sizeDeltaY = pool.h
            c:SetVisible(false) -- 开局全部隐藏，回填时再显形
            if j.kind == 'v' then
                -- 视觉 = 透明容器 + 该外观的像素槽位（与角色容器同构）
                pool.visual[j.slot] = c
                local view = PixelView.new(c, APPB[pool.anim], 0, -pool.h * 0.5)
                pool.views[j.slot] = view
                viewJobs[#viewJobs + 1] = view
            else
                pool.collider[j.slot] = c
            end
        end
        -- 声明 behindTerrain 的品种（路牌）置底：列池画在它上面，伸到地表以下的立柱被雪挡住
        if j.kind == 'v' and pool.behindTerrain then pool.visual[j.slot]:SetAsFirstSibling() end
        n = n + 1
    end
    return jobCursor >= #jobs
end

-- 建像素槽位：每个视觉池位一套矩形子控件，与列池 / 实体池一样分帧建
local function spawnViews()
    local budget = T.viewSpawnBatch
    while budget > 0 and viewCursor < #viewJobs do
        local v = viewJobs[viewCursor + 1]
        local before = v.built
        v:step(budget)
        budget = budget - (v.built - before)
        if v:builtAll() then
            v:apply() -- 建满即铺一次像素（此后静态外观不再有任何写入）
            viewCursor = viewCursor + 1
        end
    end
    return viewCursor >= #viewJobs
end

-- 摆放单个实体：块内查地表高度 → 移动视觉 / 碰撞箱 → 显形（像素内容在池位建好时已铺好，这里不写任何像素）
local function placeEntity(p, slot, item)
    local wx = item.worldX
    if wx < fitX0 or wx > fitX0 + chunkW then return false end

    local groundY = HeightAt(wx)
    local slopeDeg = SlopeDegAt(wx)
    local localX = wx - (fitX0 + chunkW * 0.5)
    local localY = groundY + item.offsetY

    -- 旋转角：逆时针为正；跳台相对地表上扬，特效不转，其它实体贴地
    local rotDeg = -slopeDeg
    if p.isRamp then
        rotDeg = p.cfg.tiltUpDeg - slopeDeg
    elseif p.isFx then
        rotDeg = 0
    elseif p.upright then
        rotDeg = 0 -- 世界竖直：牌面高度恒定，任何坡度都能从牌面下方滑过
    end

    local halfW = p.w * 0.5
    local halfH = p.h * 0.5
    local ctrl = p.visual[slot]
    local coll = p.collider[slot]

    -- 模板实体：尺寸 / pivot 由模板自己定，运行期不写
    if p.template == nil then
        ctrl.sizeDeltaX = halfW * 2
        ctrl.sizeDeltaY = halfH * 2
    end
    ctrl.anchoredPositionX = localX
    ctrl.anchoredPositionY = localY
    ctrl.localRotationZ = rotDeg
    ctrl:SetVisible(true)
    -- 模板里若有文字控件（路牌的里程数字），显形时按本项数据写一次
    if p.textPath ~= nil then ctrl:FindChild(p.textPath).text = item.text end

    if coll ~= nil then
        coll.sizeDeltaX = halfW * 2
        coll.sizeDeltaY = halfH * 2
        coll.anchoredPositionX = localX
        coll.anchoredPositionY = localY
        coll.localRotationZ = rotDeg
        coll:SetVisible(true)
    end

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
            hitOnce = p.hitOnce,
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
    for i = 1, #effects do
        if effects[i].ctrl == ctrl then return true end
    end
    return false
end

-- 往「实际摆放表」里登记一份：决策帧登记（只记真正拿到名额的），显形时另外累加份数。
-- 同批次里排在后面的品种能立刻看到前面登记的东西（互斥规则靠这个顺序生效：只能「后避先」）。
local function registerPlaced(p, item)
    local rec = placedByKind[p.mgrId]
    if rec == nil then
        rec = { id = p.mgrId, w = p.w, h = p.h, items = {} }
        placedByKind[p.mgrId] = rec
    end
    rec.items[#rec.items + 1] = item
end

-- 回绕帧的"决策一次"：批量查名额 → 逐品种一次自产（要不要、要几个、摆在哪）→ 批量占名额
-- 只登记"哪种实体 / 第几个池位 / 世界 x"，一个控件都不动；名额在这个决策帧就地预留。
-- 按批次执行：每批各查一次名额、各占一次，清单也只进本批那一份（每批各自一个游标）。
-- ⚠️ 一个品种只能属于一个批次：池位号就是"本批清单里的第几项"，同品种拆两批会互相抢控件。
local function decideEntities(batchIdx)
    local t0 = os.clock()
    local front = getParent()

    -- ① 批量查：一次问清所有品种还剩几个名额（写口都在环境容器，回一张"品种标识 → 剩余"的表）
    local quotas = callScript(front, 'QueryQuotas')

    -- ② 逐品种自产：每个品种一次调用，概率、附加检测、位置全在这一调用里完成
    --    第 5 个参数是本块「已决定」的实际摆放表（只读）：金币靠它找真跳台、避让已占位置
    local wants, produced = {}, {}
    for k = 1, #entityPoolList do
        local p = entityPoolList[k]
        if not p.isFx and p.batch == batchIdx then
            local left = quotas[p.mgrId]
            if left > p.max then left = p.max end -- 同时受"本块池位数"约束
            if left > 0 then
                local list = callScript(p.mgrHandle, 'Produce', fitX0, fitX0 + chunkW, summary, left, placedByKind)
                if #list > 0 then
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

    local list = pendingByBatch[batchIdx]
    for i = 1, #produced do
        local g = granted[i]
        if g > produced[i].n then g = produced[i].n end
        local items = produced[i].items
        for j = 1, g do
            local item = items[j]
            list[#list + 1] = { pool = produced[i].pool, slot = j, item = item, worldX = item.worldX }
            registerPlaced(produced[i].pool, item) -- 拿到名额才算"实际会摆"，立刻进表
        end
    end
    table.sort(list, function(a, b) return a.worldX < b.worldX end)
    print(string.format('[CHUNK:%s] 回绕决策 批次%d x0=%.0f 品种=%d 清单=%d 项 耗时=%.2fms', script.object.name,
        batchIdx, fitX0, #produced, #list, (os.clock() - t0) * 1000))
end

-- 按世界 x 兑现：把落进"本帧已铺好的地形区间"的清单项逐个摆放显形
local function materializeUpTo(worldRight)
    local placed = 0
    for b = 1, BATCH_N do
        local list = pendingByBatch[b]
        local c = cursorByBatch[b]
        while c <= #list and list[c].worldX <= worldRight do
            local it = list[c]
            c = c + 1
            if placeEntity(it.pool, it.slot, it.item) then
                if it.slot > (poolUsed[it.pool.mgrId] or 0) then poolUsed[it.pool.mgrId] = it.slot end
                shownByKind[it.pool.mgrId] = (shownByKind[it.pool.mgrId] or 0) + 1
                placed = placed + 1
            else
                releaseOne(it.pool.mgrId) -- 越界没摆成 ⇒ 退还预留的名额
            end
        end
        cursorByBatch[b] = c
    end
    return placed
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
        p.visual[live.slot]:SetVisible(false)
        if p.collider[live.slot] ~= nil then p.collider[live.slot]:SetVisible(false) end -- 无碰撞箱品种没有碰撞槽
    end
    if #counts > 0 then callScript(getParent(), 'ReleaseCounts', counts) end
    liveList = {}
    activeEntities = {}
end

-- 收尾：清单里没兑现的（越界等）退还预留名额；每类实体多余槽位隐藏
local function finishFit()
    local front = getParent()
    local counts, indexOf = {}, {}
    for b = 1, BATCH_N do
        local list = pendingByBatch[b]
        local c = cursorByBatch[b]
        while c <= #list do
            local id = list[c].pool.mgrId
            c = c + 1
            local idx = indexOf[id]
            if idx == nil then
                idx = #counts + 1
                indexOf[id] = idx
                counts[idx] = { id = id, n = 0 }
            end
            counts[idx].n = counts[idx].n + 1
        end
        cursorByBatch[b] = c
    end
    if #counts > 0 then callScript(front, 'ReleaseCounts', counts) end
    pendingByBatch, cursorByBatch = { {}, {}, {} }, { 1, 1, 1 }
    for k = 1, #entityPoolList do
        local p = entityPoolList[k]
        local used = poolUsed[p.mgrId] or 0
        for i = used + 1, p.max do
            if p.isFx and playingControl(p.visual[i]) then
                -- 块内一次性特效正在播，别抢它的显隐
            else
                p.visual[i]:SetVisible(false)
                if p.collider[i] ~= nil then p.collider[i]:SetVisible(false) end -- 无碰撞箱品种（特效）没有碰撞槽
            end
        end
    end
    fitStage = nil

    -- 打一行「实际摆放表」：决定份数 / 已显形份数（两态应当相等，除非有项越界没摆成）
    local kinds = {}
    for kind in pairs(placedByKind) do kinds[#kinds + 1] = kind end
    table.sort(kinds)
    local parts = {}
    for i = 1, #kinds do
        local kind = kinds[i]
        parts[#parts + 1] = string.format('%s=%d/%d', kind, #placedByKind[kind].items, shownByKind[kind] or 0)
    end
    print(string.format('[CHUNK:%s] 实际摆放表 x0=%.0f 品种=%d 决定/显形: %s', script.object.name, fitX0,
        #kinds, table.concat(parts, ' ')))
end

-- ===== 本帧回填列数：自适应 =====
-- 思路（大白话）：这块还没进屏，就算它还有多少秒才进屏、我还剩多少列没铺，
-- 两者一除就是"每帧至少要铺几列"，再夹在最低档（10 列 = 20px 宽，防单帧毛刺）与最高档（120 列）之间。
-- 冻结束期（玩家看不到画面）直接用启动档全速铺，尽快就绪。
local lastBatch = 0

local function computeFitBatch(dt)
    local front = getParent()
    local frozen, vx, _, viewRight, camScale = callScript(front, 'QueryFitBudget')
    if frozen then return T.fitBootBatch end

    local colsLeft = colCount - fitCursor
    if colsLeft <= 0 then return T.fitMinBatch end

    -- 本块左缘离"视野右缘"还有多远：正 = 还在屏幕右侧之外（有时间慢慢铺）；<= 0 = 已经/即将进屏，全速
    -- 再多留半块安全余量（fitLeadRatio）：目标是"这块露出来一半之前就铺完"
    local gap = fitX0 - viewRight + chunkW * T.fitLeadRatio
    if gap <= 0 then return T.fitMaxBatch end

    local speed = vx
    if speed < 1 then speed = 1 end
    local step = dt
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
        local gap = (fitX0 - viewRight) + chunkW * T.fitLeadRatio
        if lastBatch == 0 then
            print(string.format('[CHUNK:%s] 回填档位 每帧 %d 列（vx=%.0f 缩放=%.2f 余量=%.0fpx）', script.object.name,
                batch, vx, camScale, gap))
        else
            print(string.format('[CHUNK:%s] 回填变速 %d -> %d 列/帧（vx=%.0f 缩放=%.2f 余量=%.0fpx）',
                script.object.name, lastBatch, batch, vx, camScale, gap))
        end
        lastBatch = batch
    end

    local n = 0
    while fitCursor < colCount and n < batch do
        fitCursor = fitCursor + 1
        local cx = fitX0 + (fitCursor - 0.5) * colW
        local h = HeightAt(cx)
        -- 雪缘顶边 = 左邻列右上角 → 本列右上角，两端高度差就是两个列心的 h 差
        local dh = HeightAt(cx - colW) - h -- > 0 = 下坡
        local deg = math.deg(math.atan(dh / colW))
        colPool[fitCursor].anchoredPositionY = h
        local body = snowBody[fitCursor]
        body.anchoredPositionY = h + SNOW_LIFT
        body.sizeDeltaY = SNOW_DEPTH / math.cos(math.rad(deg)) -- 按坡度补偿 ⇒ 法向厚度恒定
        local rim = snowRim[fitCursor]
        rim.anchoredPositionY = h + SNOW_LIFT
        rim.localRotationZ = -deg
        -- 弦长 + 1px：让相邻雪缘在共角处互相越界盖住（顶边是不透明白，重叠不会叠亮）
        rim.sizeDeltaX = math.sqrt(colW * colW + dh * dh) + 1
        n = n + 1
    end

    -- 同一帧里：本帧铺好的这部分地形上，凡清单里有实体落在这个 x 区间就当场兑现显形
    -- （先列后实体 ⇒ 地形与实体同批出现，不会出现"地形出了、实体隔几帧才蹦出来"）
    local placed = materializeUpTo(fitX0 + fitCursor * colW)
    if placed > 0 then
        print(string.format('[CHUNK:%s] 同帧兑现：本帧列 %d~%d（x %.0f~%.0f）内实体 %d 项',
            script.object.name, fitCursor - n + 1, fitCursor, fitX0, fitX0 + fitCursor * colW, placed))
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
    -- ③ 决策第一批（石头 / 告示板）：名额闸门 → 投放决策 → 位置生成 ⇒ 待显形清单（只登记，不显形、不动控件）
    --    第二、三批留到后面的帧、铺列之前再算（见 OnUpdate），既摊开决策成本，也让后一批看见前一批的已决定表
    pendingByBatch, cursorByBatch, batchDone = { {}, {}, {} }, { 1, 1, 1 }, { true, false, false }
    placedByKind, shownByKind = {}, {}
    poolUsed = {}
    decideEntities(1)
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
            fx.ctrl:SetVisible(false)
            releaseOne(fx.id) -- 特效播完 = 离场，还一份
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
                elseif e.oneShot or e.hitOnce then
                    -- 一次性实体 / 撞一次就失效的实体：先失效再回调 ⇒ 天然防重复触发
                    e.active = false
                    if e.oneShot then
                        e.ctrl:SetVisible(false)
                        e.collider:SetVisible(false)
                        if not e.live.released then
                            e.live.released = true -- 撞掉 = 离场，还一份名额
                            releaseOne(e.mgrId)
                        end
                    end
                    -- 接触法线 vs 本实体顶面法线（用实体自身旋转，坡上实体是贴坡旋转的）：余弦交给角色判踩顶
                    local nx, ny = W.SatNormal(poly, obb)
                    local topCos = nx * -si + ny * co
                    callScript(e.mgrHandle, 'OnCollide', script.object, e.ctrl, e.collider, e.data, e.cx, e.cy, topCos)
                end
            end
        end
    end

    return hitGround, hitRamp, supNx, supNy, rampTopOffsetY
end

-- 块内一次性特效：复用该管理器池的第 1 个控件，播完自动隐藏
function PlayChunkEffect(fxId, localX, localY)
    local p = entityPools[fxId]
    local ctrl = p.visual[1]

    ctrl.anchoredPositionX = localX
    ctrl.anchoredPositionY = localY
    ctrl.localRotationZ = 0
    ctrl:SetVisible(true)

    print(string.format('[ROCKFX] 播放碎石特效 local=(%.0f,%.0f) dur=%.2fs', localX, localY, p.duration))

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

-- 只读查询本块「实际摆放表」：kind -> { decided = 决策份数, shown = 已显形份数 }
-- 给调试与以后跨块规则用；写口仍只在本脚本内部（决策登记 / 显形累加）。
function GetPlacedCounts()
    local out = {}
    for kind, rec in pairs(placedByKind) do
        out[kind] = { decided = #rec.items, shown = shownByKind[kind] or 0 }
    end
    return out
end

function OnInit()
    chunkW = game.GetUICanvasSize()
    -- 里程缓坡窗口以跑图起点为原点，必须和路牌用同一个值（本脚本是独立沙箱，各设各的）
    W.SetRunOrigin(chunkW * T.playerAnchorX)

    colW, colLen = T.colWidth, T.colLen
    left = -chunkW * 0.5
    colCount = math.ceil(chunkW / colW)
    colPool, colCursor = {}, 0
    snowBody, snowRim, snowCursor = {}, {}, 0

    entityPools, entityPoolList, jobs, jobCursor = {}, {}, {}, 0
    viewJobs, viewCursor = {}, 0
    bootPhase = 'cols'
    ready, pendingX0, fitStage = false, nil, nil
    activeEntities, effects = {}, {}
    summary = nil
    pendingByBatch, cursorByBatch, batchDone, poolUsed = { {}, {}, {} }, { 1, 1, 1 }, { false, false, false }, {}
    placedByKind, shownByKind = {}, {}
    liveList = {}
    prepStage, prepAcc, prepCursor, nextSummary = nil, nil, 0, nil
    lastBatch = 0

    script:EnableUpdate(true)
end

function OnUpdate(dt)
    updateEffects(dt)

    if bootPhase == 'cols' then
        if not spawnColumns() then return end
        bootPhase = 'snow'
    end
    if bootPhase == 'snow' then
        if not spawnSnow() then return end
        bootPhase = 'fetch'
    end
    if bootPhase == 'fetch' then
        fetchRegistry()
        bootPhase = 'ents'
    end
    if bootPhase == 'ents' then
        if not spawnEntities() then return end
        bootPhase = 'views'
    end
    if bootPhase == 'views' then
        if not spawnViews() then return end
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

    if fitStage == 'cols' then
        -- 第二/三批决策：回绕帧只算第一批，之后每帧在「铺列之前」补一批 —— 此时本段一列都还没兑现，不会漏项
        if not batchDone[2] then
            batchDone[2] = true
            decideEntities(2)
        elseif not batchDone[3] then
            batchDone[3] = true
            decideEntities(3)
        end
        fitColumns(dt)
    end
    if prepStage == 'summary' then stepPrep() end

    -- 稳态：无回填、无预计算、无特效在播 ⇒ 关更新（Fit / PlayChunkEffect 会重新打开）
    if fitStage == nil and prepStage == nil and #effects == 0 then script:EnableUpdate(false) end
end

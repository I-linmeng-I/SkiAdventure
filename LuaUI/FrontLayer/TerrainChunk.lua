-- 地形块（同一脚本挂在 TerrainChunk1/2/3 上，各自独立沙箱）。
-- 直属控件数组：雪板池 + 每个实体管理器的视觉 / 碰撞箱池，全部直接挂在块控件下，不套中间子容器；
-- 冰层池挂在 IceChunkN（与块同级的专用冰层容器，不挂脚本）下 ⇒ 跨块覆盖顺序由容器先后定死，不再受建池先后影响。
-- 建池顺序 = 雪板 → 实体 ⇒ 实体盖地形。
-- 板沿切线摆、尺寸恒定：回填每列只写 anchoredPositionY 与 localRotationZ 两个字段。
-- 坐标口径：板与实体的局部 y 都存「世界绝对高度」h(x)（向下为负）；x 相对块中心。
-- ⚠️ Fit / CheckSAT / PlayChunkEffect 必须是裸全局函数 —— Invoke 按函数名查找，写成 local 找不到。

local W = require('WorldConfig')
local PixelView = require('Anim/PixelView')
local PixelDefs = require('Anim/PixelDefs')

local T = W.Terrain
local P = W.Physics
local TPL = W.Templates

local HeightAt = W.HeightAt
local SlopeDegAt = W.SlopeDegAt
local SurfaceNormalAt = W.SurfaceNormalAt
local SatHit = W.SatHit
local BuildOBB = W.BuildOBB

local OFFSCREEN = 1e6 -- 建池期板的临时 y：远在画外，首次回填后才有真值

local function parseColor(hex)
    return Color.FromRGBA(tonumber(string.sub(hex, 1, 2), 16), tonumber(string.sub(hex, 3, 4), 16),
        tonumber(string.sub(hex, 5, 6), 16), tonumber(string.sub(hex, 7, 8), 16))
end

-- 按路径或控件名查找模板里的文本控件：先按相对根的路径找，找不到再在整棵模板子树里递归按名找
-- （模板可以根下直接挂控件，也可以根→容器→控件；找不到返回 nil，由调用方报错）
local function findTextControl(node, path)
    local direct = node:FindChild(path)
    if direct ~= nil then return direct end
    local kids = node:GetChildren()
    for i = 1, #kids do
        local hit = findTextControl(kids[i], path)
        if hit ~= nil then return hit end
    end
    return nil
end

local BOARD_W = T.boardWidth         -- 板宽（切向）：所有列完全相同
local RIM_THICKNESS = T.rimThickness -- 雪缘层厚度（法向）：所有列完全相同
local ICE_DEPTH = T.iceDepth         -- 冰层向下拉长长度（竖直）：所有矩形相同
local ICE_MAX_DIST = T.iceMaxDist    -- 冰层顶边到雪面的最大竖直距离
local ICE_MAX_GAP = T.iceMaxGap      -- 允许在雪缘底边之下露出的冰色深度（px）
-- 雪缘层颜色：来自当前场景 terrain.rimColor（乘色：最终颜色 = 图 × 该色，图本身须为中性白）
local RIM_COLOR = parseColor(T.rimColor)
local ICE_COLOR = parseColor(T.iceColor)
local SNOW_COL_W = T.snowColWidth             -- 雪身列宽（水平步进）
local SNOW_WIDTH_OVERLAP = T.snowWidthOverlap -- 雪身宽度 = 列宽 + 这个数（px）
local SNOW_SINK = T.snowSink                  -- 雪身渐变起点相对雪缘底边再往下多少 px
local SNOW_DEPTH = T.snowDepth                -- 雪身渐变厚度（px，垂直于雪面的真实法向厚度）
local SNOW_COLOR = parseColor(T.snowColor)
local SNOW_FADE_ROW = 10 / 64                 -- 渐变图从第 10 行（0 起）开始变淡，前 10 行全白
-- 雪身底边真实等距曲线查表：地形严格单调下降，圆下包络最小值只落在右侧 u ∈ [X, X + R]，
-- 按 2 列步长预存 sqrt(R² - d²)，回填时纯查表加减，零 sqrt / 零重复 HeightAt。
local BODY_R = RIM_THICKNESS + SNOW_SINK + SNOW_DEPTH
local BODY_ARC_STEP = 2
local BODY_ARC_MAX_I = math.floor(BODY_R / SNOW_COL_W)
local BODY_ARC_DY = {}
for di = 0, BODY_ARC_MAX_I, BODY_ARC_STEP do
    local d = di * SNOW_COL_W
    BODY_ARC_DY[di] = math.sqrt(BODY_R * BODY_R - d * d)
end

-- ===== 状态 =====
local chunkW = 1600
local colW = T.colWidth
local left = -800
local colPool, colCount, colCursor = {}, 0, 0
local bodyPool, bodyCount, bodyCursor = {}, 0, 0
local icePool, iceCount, iceCursor = {}, 0, 0
local iceUsed = 0         -- 本段实际用到的冰层矩形数（收尾时隐藏多余槽位）
local iceCtl = nil        -- 本块的冰层专用容器 IceChunkN（OnInit 按名字取；位置由 FrontRoot 每帧写）

local entityPools = {}    -- mgrId -> { mgrId, mgrHandle, cfg, source, ctlDef, max, w, h, hasCollider, oneShot, isRamp, isFx, duration, renderLayer, visual, views, collider }
local entityPoolList = {} -- 建池 / 回填的遍历顺序
local registryFetched = false
local jobs = {}           -- 当前渲染层的分帧建控任务 { pool, slot, kind = 'v' | 'c' }
local jobCursor = 0
local viewJobs = {}       -- 当前渲染层的待建像素槽位 View 列表
local viewCursor = 0
local buildStage = nil    -- nil | 'ice' | 'rim' | 'body' | 'ents' | 'views'（只在开局按渲染顺序表跑一次）

local ready = false
local pendingX0 = nil
local fitStage = nil -- nil | 'cols' | 'ents'
local fitX0, fitCursor = 0, 0
local fitGen = 0
local initialFit = false
local summary = nil
-- 待显形清单按「生成批次」各存一份：同一品种只属于一个批次（见各实体配置里的 batch），
-- 每批各留一个游标 —— 后一批晚一帧才产出，共用游标会把「已经兑现过的那段 x」里新补的项静默丢掉。
-- 四批：① 房子（最先占空地，谁都还没决策） ② 石头 + 告示板 + 树 + 云（地面实体避开房子；云在高空）
--       ③ 跳台（避开①②） ④ 金币（读①②③的已决定表：含云上金币；避开房子周围那一圈）
-- ⚠️ 新增批次要同步改 BATCH_N 与 newBatchTables 的所有调用点（表长都由它派生）。
local BATCH_N = 4

-- 按批次数建三张表：待显形清单 / 各自游标 / 是否已决策
local function newBatchTables(firstDone)
    local pending, cursor, done = {}, {}, {}
    for b = 1, BATCH_N do
        pending[b] = {}
        cursor[b] = 1
        done[b] = firstDone and b == 1 or false
    end
    return pending, cursor, done
end

local pendingByBatch, cursorByBatch, batchDone = newBatchTables(false)

-- 本块「实际摆放表」：决策那一刻就登记（占完名额才算数），兑现显形时给显形份数打勾。
-- 两个状态分开记：生成决策只能看「已决定」（显形要几十帧后才发生），查询画面看「已显形」。
-- 结构：kind -> { id, w, h, items = { item... } }
local placedByKind = {}
local shownByKind = {}    -- kind -> 已显形份数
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
        source = cfg.visual, -- 外观来源（两态：pixel = 像素帧，ctl = 控件帧；见 技术文档/动画呈现.md 五）
        ctlDef = nil,        -- 控件帧：FrontRoot 烘焙好的帧数据（整池共用一份）
        max = cfg.maxPerChunk,
        w = cfg.width,
        h = cfg.height,
        baseScaleX = 1,
        baseScaleY = 1,
        isFx = cfg.isEffect,
        duration = cfg.duration,
        hasCollider = cfg.hasCollider,
        oneShot = cfg.oneShot,
        hitOnce = cfg.hitOnce,         -- 撞一次就失效但留在场上（路牌）
        upright = cfg.upright,         -- 世界竖直摆放：不贴坡旋转（牌面高度恒定，地面滑行永远从下面过）
        textPath = cfg.textPath,       -- 模板实体显形时要写一次文字的子控件路径
        isRamp = cfg.isRamp,
        isCloud = cfg.isCloud,         -- 云：只挡顶面的一次性支撑平台（不回调 OnCollide）
        sizeFromTemplate = cfg.sizeFromTemplate, -- 基准宽高直接读模板根控件实际宽高（云）
        batch = cfg.batch or 1,        -- 生成批次：缺省第一批（房子=1，石头/告示板/树=2，跳台=3，金币=4）
        frontLayer = cfg.frontLayer,   -- 前置静态实体：控件不在块里，由 FrontRoot 的前置静态池持有并每帧摆位
        renderLayer = cfg.renderLayer, -- 全局渲染顺序表层号（由 FrontRoot 逐层放行建池）
        visual = {},
        views = {},
        collider = {},
    }
end

local function fetchRegistry()
    if registryFetched then return end
    registryFetched = true
    entityPools, entityPoolList = {}, {}
    local reg = callScript(getParent(), 'GetEntityRegistry')
    for _, e in pairs(reg) do
        -- 动态实体（如野生坐骑）直挂 FrontRoot 对象池，地形块只管静态实体与块内特效
        if e.config.isDynamic ~= true then
            local p = normalize(e)
            entityPools[p.mgrId] = p
            entityPoolList[#entityPoolList + 1] = p
        end
    end
end

-- 把属于指定渲染层的静态实体池位加入当前建池任务队列
local function enqueueEntityLayer(layer)
    fetchRegistry()
    jobs, jobCursor = {}, 0
    viewJobs, viewCursor = {}, 0
    for k = 1, #entityPoolList do
        local p = entityPoolList[k]
        -- 前置静态实体（房子）的池位归 FrontRoot 建，块内不建控件
        if p.renderLayer == layer and not p.frontLayer then
            for i = 1, p.max do
                jobs[#jobs + 1] = { pool = p, slot = i, kind = 'v' }
                if p.hasCollider then jobs[#jobs + 1] = { pool = p, slot = i, kind = 'c' } end
            end
        end
    end
end

-- 一块板 = 一列的雪缘层（纯白矩形）。
-- 尺寸恒定（boardWidth × rimThickness），只在建池时写一次；回填只写 y 与旋转角。
-- 相邻板沿切向重叠 4.25 倍（34px 板 / 8px 列距）⇒ 列间没有缝，也永远看不到板的两侧边。
local function setupColumn(c, i)
    c:SetActive(true)
    c:SetPivot(0.5, 1) -- 顶边中点：anchoredPositionY 就是地表高度，旋转也绕这一点
    c.sizeDeltaX = BOARD_W
    c.sizeDeltaY = RIM_THICKNESS
    c.anchoredPositionX = left + (i - 0.5) * colW
    c.anchoredPositionY = OFFSCREEN
    c:SetImage(Enum.ImageSource.StaticReference, TPL.SnowColumn)
    c.imageColor = RIM_COLOR
    c:SetVisible(true)
end

-- 冰层：竖直矩形，pivot 取右上角（贴 h(x) 的那一点）；宽度与位置在回填时动态写。
local function setupIce(c)
    c:SetActive(true)
    c:SetPivot(1, 1)
    c.sizeDeltaX = 1
    c.sizeDeltaY = ICE_DEPTH
    c.anchoredPositionX = 0
    c.anchoredPositionY = OFFSCREEN
    c.imageColor = ICE_COLOR
    c:SetVisible(false)
end

-- 分帧建冰层池（由渲染顺序表 ICE 层触发，只跑一次；控件挂在 IceChunkN 下）
local function spawnIce()
    local n = 0
    while iceCursor < iceCount and n < T.spawnBatch do
        iceCursor = iceCursor + 1
        local c = game.InstantiateClientUIControl(TPL.Rect, iceCtl)
        icePool[iceCursor] = c
        setupIce(c)
        n = n + 1
    end
    return iceCursor >= iceCount
end

-- 分帧建雪缘层池（由渲染顺序表 RIM 层触发，只跑一次）
local function spawnRim()
    local n = 0
    while colCursor < colCount and n < T.spawnBatch do
        colCursor = colCursor + 1
        local c = game.InstantiateClientUIControl(TPL.Rect, script.object)
        colPool[colCursor] = c
        setupColumn(c, colCursor)
        n = n + 1
    end
    return colCursor >= colCount
end

-- 雪身层：竖直渐变板，永远不旋转（半透明渐变沿切线倾斜会凹坑漏缝、凸坑叠色）。
-- 宽度 = 列宽 + 重叠量（贴图左右各 1px 透明，靠越界压住）；高度与位置在回填时动态写。
local function setupBody(c, i)
    c:SetActive(true)
    c:SetPivot(0.5, 1) -- 顶边中点：anchoredPositionY 就是板顶边高度
    c.sizeDeltaX = SNOW_COL_W + SNOW_WIDTH_OVERLAP
    c.sizeDeltaY = SNOW_DEPTH
    c.anchoredPositionX = left + (i - 0.5) * SNOW_COL_W
    c.anchoredPositionY = OFFSCREEN
    c:SetImage(Enum.ImageSource.StaticReference, TPL.SnowGradient)
    c.imageColor = SNOW_COLOR
    c:SetVisible(true)
end

-- 分帧建雪身层池（由渲染顺序表 BODY 层触发，只跑一次）
local function spawnBody()
    local n = 0
    while bodyCursor < bodyCount and n < T.spawnBatch do
        bodyCursor = bodyCursor + 1
        local c = game.InstantiateClientUIControl(TPL.Rect, script.object)
        bodyPool[bodyCursor] = c
        setupBody(c, bodyCursor)
        n = n + 1
    end
    return bodyCursor >= bodyCount
end

local function spawnEntities()
    local n = 0
    while jobCursor < #jobs and n < T.entitySpawnBatch do
        local j = jobs[jobCursor + 1]
        jobCursor = jobCursor + 1
        local pool = j.pool
        -- 树（iceParent）挂到 IceChunkN：与冰同容器，靠容器先后把树放到角色/地形之下；
        -- 其余实体仍挂本块 TerrainChunk（容器内层序不变）。
        local parent = pool.cfg.iceParent and iceCtl or script.object
        local src = pool.source
        if j.kind == 'v' and src.kind == 'ctl' then
            -- 控件帧：第 1 帧模板的根直接当视觉池位，根下的图片控件就是槽位。
            -- 帧数据由 FrontRoot 开局烘焙一次（CtlBake），本池所有槽位共用；
            -- 每个池位都建一个 view：单帧时 update 第一行就返回，零逐帧写入。
            local c = game.InstantiateClientUIControl(src.frames[1], parent)
            c:SetActive(true)
            c:SetVisible(false) -- 开局全部隐藏，回填时再显形
            if pool.sizeFromTemplate and pool.w == nil then
                -- 基准宽高直接读模板根控件实际尺寸（含根自身缩放）；后续拉伸在原尺寸上乘系数
                pool.baseScaleX = c.localScaleX
                pool.baseScaleY = c.localScaleY
                pool.w = c.sizeDeltaX * c.localScaleX
                pool.h = c.sizeDeltaY * c.localScaleY
            end
            if pool.ctlDef == nil then pool.ctlDef = callScript(getParent(), 'GetCtlAnim', pool.mgrId) end
            pool.visual[j.slot] = c
            pool.views[j.slot] = PixelView.newCtl(c, pool.ctlDef)
        else
            local c = game.InstantiateClientUIControl(TPL.Collider, parent)
            c:SetActive(true)
            c.sizeDeltaX = pool.w
            c.sizeDeltaY = pool.h
            c:SetVisible(false) -- 开局全部隐藏，回填时再显形
            if j.kind == 'v' then
                -- 视觉 = 透明容器 + 该外观的像素槽位（与角色容器同构）
                pool.visual[j.slot] = c
                local view = PixelView.new(c, PixelDefs.get(src.anim), 0, -pool.h * 0.5)
                pool.views[j.slot] = view
                viewJobs[#viewJobs + 1] = view
            else
                pool.collider[j.slot] = c
            end
        end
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

    local scaleX = item.scaleX or 1
    local halfW = p.w * 0.5 * scaleX
    local halfH = p.h * 0.5
    local ctrl = p.visual[slot]
    local coll = p.collider[slot]

    -- 控件帧（模板）：尺寸 / pivot 由模板自己定，运行期不写
    if p.source.kind == 'pixel' then
        ctrl.sizeDeltaX = halfW * 2
        ctrl.sizeDeltaY = halfH * 2
    end
    ctrl.anchoredPositionX = localX
    ctrl.anchoredPositionY = localY
    ctrl.localRotationZ = rotDeg
    -- 树等按生成项自带 scale 随机缩放；云只横向拉伸（scaleX，乘在模板根原缩放上）；
    -- 池位复用每次显形都重写，避免残留上一份的尺寸
    if item.scale ~= nil then
        ctrl.localScaleX = item.scale
        ctrl.localScaleY = item.scale
    elseif item.scaleX ~= nil then
        ctrl.localScaleX = p.baseScaleX * item.scaleX
        ctrl.localScaleY = p.baseScaleY
    end
    ctrl:SetVisible(true)
    -- 文本控件（如路牌的里程数字）：按路径或递归按名查找，找不到直接报错
    if p.textPath ~= nil then
        local txt = findTextControl(ctrl, p.textPath)
        if txt == nil then error(string.format('[CHUNK] 模板里找不到文本控件 %s', tostring(p.textPath))) end
        txt.text = item.text
    end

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
            isCloud = p.isCloud,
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
                -- 默认调 Produce；多池共用一个管理器时，配置可用 produce 指定自己的产出函数（如 ProduceA / ProduceB）。
                local produceName = p.cfg.produce or 'Produce'
                local list = callScript(p.mgrHandle, produceName, fitX0, fitX0 + chunkW, summary, left, placedByKind,
                    { baseW = p.w, baseH = p.h })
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
            if it.pool.frontLayer then
                -- 前置静态实体（房子）：控件归 FrontRoot 的前置池（块容器层级改不了），这里只把世界 x 报过去
                if callScript(getParent(), 'PlaceFrontEntity', script.object.name, it.pool.mgrId, it.worldX, it.item.offsetY) then
                    liveList[#liveList + 1] = { pool = it.pool, id = it.pool.mgrId, slot = 0, released = false, front = true }
                    shownByKind[it.pool.mgrId] = (shownByKind[it.pool.mgrId] or 0) + 1
                    placed = placed + 1
                else
                    releaseOne(it.pool.mgrId) -- 前置池位用完 ⇒ 退还预留的名额（池位与全场上限同值，正常不会撞）
                end
            elseif placeEntity(it.pool, it.slot, it.item) then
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
        if live.front then
            callScript(getParent(), 'ClearFrontEntity', script.object.name, live.id)
        else
            p.visual[live.slot]:SetVisible(false)
            if p.collider[live.slot] ~= nil then p.collider[live.slot]:SetVisible(false) end -- 无碰撞箱品种没有碰撞槽
        end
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
    pendingByBatch, cursorByBatch = newBatchTables(false)
    for k = 1, #entityPoolList do
        local p = entityPoolList[k]
        if not p.frontLayer then -- 前置静态实体没有块内控件槽位（池位归 FrontRoot）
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
    end
    fitStage = nil
    if initialFit then
        initialFit = false
        -- 局次由 UI 在 ResetFitProgress 里给（开局第一次建池时 UI 局次是 0，这里也保持 0）。
        local worldRoot = script.object.parent and script.object.parent.parent or nil
        local ui = worldRoot and worldRoot:GetChild('UIRoot') or nil
        if ui ~= nil then
            local handle = W.GetScript(ui, 'UIRoot')
            if handle ~= nil then handle:Invoke('ReportFitDone', fitGen) end
        end
    end
    -- 本段没用到的冰层矩形隐藏
    for i = iceUsed + 1, iceCount do
        icePool[i]:SetVisible(false)
    end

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

local iceRects = {}  -- 本段冰层布局（决策数据）：{ xL, xR, yH }
local iceNext = 1    -- 下一个待落位的冰层矩形下标
local bodyNext = 1   -- 下一个待落位的雪身列下标（列宽与雪缘列宽不同，单独计数）
local bodySurfY = {} -- 本段（含右侧余量 R）地表高度采样表，供雪身底边等距包络查表使用

-- 本段冰层布局：贪心切分。每段同时满足两条约束：
--   1) 段内落差 ≤ ICE_MAX_DIST（冰块顶边到雪面的竖直距离不超过上限，冰色不至于太厚）；
--   2) 段内每一点 x：h(x) - yH ≤ (RIM_THICKNESS-1 + ICE_MAX_GAP) / cosθ(x)
--      （雪缘板等厚度、沿切线摆，上下两条平行边的竖直截距 = 法向厚度 ÷ cosθ；陡坡竖直覆盖更深；
--       超出这层厚度就会在雪缘底边下露出冰色，ICE_MAX_GAP 就是允许露出的那一点深度）。
-- 冰块右端贴 h(xR)（顶边不高于雪面）。
local function buildIceRects(x0)
    iceRects = {}
    local x1 = x0 + chunkW
    local xL = x0
    local limit = RIM_THICKNESS - 1 + ICE_MAX_GAP
    while xL < x1 - 1e-6 do
        local hL = HeightAt(xL)
        local minY = hL - limit / math.cos(math.rad(SlopeDegAt(xL)))
        local xR = xL + colW
        if xR > x1 then xR = x1 end
        while xR < x1 - 1e-6 do
            local nx = xR + colW
            if nx > x1 then nx = x1 end
            local hN = HeightAt(nx)
            local req = hN - limit / math.cos(math.rad(SlopeDegAt(nx)))
            if req > minY then minY = req end
            if hL - hN > ICE_MAX_DIST or hN < minY then break end
            xR = nx
        end
        iceRects[#iceRects + 1] = { xL = xL, xR = xR, yH = HeightAt(xR) }
        xL = xR
    end
end

local function placeIce(r)
    iceUsed = iceUsed + 1
    iceNext = iceNext + 1
    local c = icePool[iceUsed]
    if c == nil then return end
    -- 首段不加 0.5px 越界：越界会盖住相邻块的雪缘白板
    local extra = (r.xL <= fitX0 + 1e-6) and 0 or 0.5
    c.anchoredPositionX = r.xR - (fitX0 + chunkW * 0.5)
    c.anchoredPositionY = r.yH
    c.sizeDeltaX = (r.xR - r.xL) + extra
    c:SetVisible(true)
end

-- 雪缘真实底边包络：覆盖 X 的所有雪缘板（等厚度 RIM_THICKNESS、沿切线摆），取底边最低点。
-- 板旋转 θ 后，底边中点 = (列心 − RIM·sinθ, 地表 − RIM·cosθ)、斜率 −tanθ；
-- 单列近似 h(X) − RIM/cosθ 忽略了底边是斜的、且外伸的邻板会探得更低，弯处最多差 ~4px。
-- 雪身是竖直矩形（顶边水平），必须取包络的最低点才不漏缝。
-- 直接按 HeightAt 算（不读已摆好的控件）⇒ 不依赖回填时序，跨块也连续。
local function rimBottomAt(X)
    local best = nil
    local reach = BOARD_W * 0.5 + RIM_THICKNESS
    local i0 = math.floor((X - reach - fitX0) / colW + 0.5)
    local i1 = math.ceil((X + reach - fitX0) / colW + 0.5)
    for i = i0, i1 do
        local cx = fitX0 + (i - 0.5) * colW
        local h = HeightAt(cx)
        local tanR = (HeightAt(cx - colW) - h) / colW -- 下坡为正
        local cosR = 1 / math.sqrt(1 + tanR * tanR)
        local sinR = tanR * cosR
        local xMid = cx - RIM_THICKNESS * sinR
        local half = BOARD_W * 0.5 * cosR
        if X >= xMid - half and X <= xMid + half then
            local y = h - RIM_THICKNESS * cosR - tanR * (X - xMid)
            if best == nil or y < best then best = y end
        end
    end
    return best
end

-- 雪身真实底边等距曲线：以地表每一点为圆心、总法向厚度 BODY_R 为半径画圆，取下包络。
-- 地形严格单调下降 ⇒ 最小值必在右侧 [col, col + BODY_ARC_MAX_I] 内，直接查表完成。
local function bodyBottomAt(colIdx)
    local best = bodySurfY[colIdx] - BODY_ARC_DY[0]
    for di = BODY_ARC_STEP, BODY_ARC_MAX_I, BODY_ARC_STEP do
        local y = bodySurfY[colIdx + di] - BODY_ARC_DY[di]
        if y < best then best = y end
    end
    return best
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
        -- 板的顶边要贴在该点切线上：角度取相邻两列的高度差（与原来的雪缘同一套差分）
        local dh = HeightAt(cx - colW) - h -- > 0 = 下坡
        local deg = math.deg(math.atan(dh / colW))
        local b = colPool[fitCursor]
        b.anchoredPositionY = h
        b.localRotationZ = -deg
        n = n + 1
    end

    -- 冰层：跟着雪缘的回填前沿逐段落位（右端 ≤ 前沿），保证冰层与雪缘同批出现
    local frontier = fitX0 + fitCursor * colW
    while iceNext <= #iceRects and iceRects[iceNext].xR <= frontier + 1e-6 do
        placeIce(iceRects[iceNext])
    end

    -- 雪身层：竖直板不旋转。顶边严丝合缝贴雪缘真实底边包络，底边对齐总法向厚度 BODY_R 的真实等距曲线，
    -- 使平坡、陡坡、凸包与凹弯中垂直于雪面的渐变带厚度处处严格相等。
    while bodyNext <= bodyCount do
        local cx = fitX0 + (bodyNext - 0.5) * SNOW_COL_W
        if cx > frontier + 1e-6 then break end
        local fadeStart = rimBottomAt(cx) - SNOW_SINK
        local fadeEnd = bodyBottomAt(bodyNext)
        local depth = (fadeStart - fadeEnd) / (1 - SNOW_FADE_ROW)
        local b = bodyPool[bodyNext]
        b.sizeDeltaY = depth
        b.anchoredPositionY = fadeStart + depth * SNOW_FADE_ROW
        bodyNext = bodyNext + 1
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
    -- 冰层复位：隐藏上一段的全部冰层槽位，重新切分本段布局
    bodyNext = 1  -- 雪身列随回填逐列覆盖（池不重建、不隐藏，与雪缘同逻辑）
    for i = 1, bodyCount + BODY_ARC_MAX_I do
        bodySurfY[i] = HeightAt(x0 + (i - 0.5) * SNOW_COL_W)
    end
    iceUsed, iceNext = 0, 1
    for i = 1, iceCount do
        icePool[i]:SetVisible(false)
    end
    buildIceRects(x0)
    -- ③ 决策第一批（房子）：名额闸门 → 投放决策 → 位置生成 ⇒ 待显形清单（只登记，不显形、不动控件）
    --    后面几批留到后面的帧、铺列之前再算（见 OnUpdate），既摊开决策成本，也让后一批看见前一批的已决定表
    pendingByBatch, cursorByBatch, batchDone = newBatchTables(true)
    placedByKind, shownByKind = {}, {}
    poolUsed = {}
    decideEntities(1)
    -- ④ 立刻开始预计算"再下一段"的摘要，摊到后面的空闲帧
    startPrep(x0 + CHUNK_N * chunkW)
    fitStage = 'cols'
    script:EnableUpdate(true)
end

local function updateEffects(dt)
    for i = #effects, 1, -1 do
        local fx = effects[i]
        fx.view:update(dt)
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
        initialFit = true
        pendingX0 = x0
    end
end

-- 统一碰撞：4 顶点多边形（FrontRoot 坐标）vs 地表 + 本块已显形实体 OBB
-- onCloudId：角色当前站着的云标识（= 云的世界 x；nil = 没站在云上）
-- 云候选规则：站在云上只认同一朵；在空中只取「云顶不高于脚底」的最高一朵 ⇒ 不会把旁云云顶当目标
function CheckSAT(p1x, p1y, p2x, p2y, p3x, p3y, p4x, p4y, playerWorldX, extraY, prevGrounded, onCloudId)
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
    local cloudTopY, cloudId = nil, nil
    local footWorldY = groundY + extraY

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
            if e.isCloud then
                -- 云只挡顶面：这里只给候选云顶世界高度与云标识；不跑 SAT、不回调 OnCollide
                -- ⇒ 左右两侧与下方碰撞零回调、零惩罚；是否踩住由 FrontRoot.stepBody 按越过方向/速度/角度判
                local topY = e.cy + e.halfH
                local id = e.data.worldX
                if onCloudId ~= nil then
                    -- 已在云上：只认当前这朵云（离开水平范围就失支撑，不会被旁云云顶吸走）
                    if id == onCloudId then
                        cloudTopY, cloudId = topY, id
                    end
                elseif topY <= footWorldY + 0.5 and (cloudTopY == nil or topY > cloudTopY) then
                    -- 空中：只选不高于脚底的云顶中最高的一朵（低云上方压着高云时不会漏踩低云）
                    cloudTopY, cloudId = topY, id
                end
            else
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
    end

    return hitGround, hitRamp, supNx, supNy, rampTopOffsetY, cloudTopY, cloudId
end

-- 块内一次性特效：复用该管理器池的第 1 个控件，播完自动隐藏
function PlayChunkEffect(fxId, localX, localY)
    local p = entityPools[fxId]
    local ctrl = p.visual[1]
    local view = p.views[1]

    ctrl.anchoredPositionX = localX
    ctrl.anchoredPositionY = localY
    ctrl.localRotationZ = 0
    ctrl:SetVisible(true)
    view:play() -- 回到第 1 帧（全量数据，负责复位上一轮姿态）

    print(string.format('[FX] 播放一次性特效 %s local=(%.0f,%.0f) dur=%.2fs', tostring(fxId), localX, localY,
        p.duration))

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
        effects[#effects + 1] = { ctrl = ctrl, view = view, t = t, id = p.mgrId }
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

-- FrontRoot 渲染顺序表轮到本块某层时调用：开始分帧建该层池（只在开局跑一次）
function BuildRenderPool(layer, key)
    if key == 'ice' then
        -- 冰层容器与 TerrainChunk 同口径：尺寸 = 一屏宽（位置由 FrontRoot 每帧与块同步写）
        iceCtl.sizeDeltaX = chunkW
        buildStage = 'ice'
    elseif key == 'rim' then
        buildStage = 'rim'
    elseif key == 'body' then
        buildStage = 'body'
    else
        enqueueEntityLayer(layer)
        buildStage = 'ents'
    end
    script:EnableUpdate(true)
end

-- 全部渲染层建池完毕后由 FrontRoot 通知：标记就绪并触发首填
function OnAllPoolsReady()
    ready = true
    if pendingX0 ~= nil then
        local x0 = pendingX0
        pendingX0 = nil
        initialFit = true
        beginFit(x0)
    end
end

-- 同步本局随机种子与可选场景切换（与 FrontRoot 保持同一条地形高度曲线与材质参数）
function SetRunSeed(seed, sceneName)
    if sceneName ~= nil and sceneName ~= W.ActiveScene then
        W.SetScene(sceneName)
        T = W.Terrain
        TPL = W.Templates
        BOARD_W = T.boardWidth
        RIM_THICKNESS = T.rimThickness
        ICE_DEPTH = T.iceDepth
        ICE_MAX_DIST = T.iceMaxDist
        ICE_MAX_GAP = T.iceMaxGap
        RIM_COLOR = parseColor(T.rimColor)
        ICE_COLOR = parseColor(T.iceColor)
        SNOW_COL_W = T.snowColWidth
        SNOW_WIDTH_OVERLAP = T.snowWidthOverlap
        SNOW_SINK = T.snowSink
        SNOW_DEPTH = T.snowDepth
        SNOW_COLOR = parseColor(T.snowColor)
        BODY_R = RIM_THICKNESS + SNOW_SINK + SNOW_DEPTH
        BODY_ARC_MAX_I = math.floor(BODY_R / SNOW_COL_W)
        BODY_ARC_DY = {}
        for di = 0, BODY_ARC_MAX_I, BODY_ARC_STEP do
            local d = di * SNOW_COL_W
            BODY_ARC_DY[di] = math.sqrt(BODY_R * BODY_R - d * d)
        end
    end
    W.SetRunSeed(seed)
    nextSummary, prepStage = nil, nil
end

-- 换场景重载时调用（沿用同一张渲染顺序表）：不重建池控件，只重套当前场景的贴图/颜色/帧数据
function ReloadRenderPool(layer, key)
    if key == 'ice' then
        for i = 1, #icePool do
            icePool[i].imageColor = ICE_COLOR
        end
    elseif key == 'rim' then
        for i = 1, #colPool do
            local c = colPool[i]
            c.sizeDeltaX = BOARD_W
            c.sizeDeltaY = RIM_THICKNESS
            c:SetImage(Enum.ImageSource.StaticReference, TPL.SnowColumn)
            c.imageColor = RIM_COLOR
        end
    elseif key == 'body' then
        for i = 1, #bodyPool do
            local c = bodyPool[i]
            c.sizeDeltaX = SNOW_COL_W + SNOW_WIDTH_OVERLAP
            c:SetImage(Enum.ImageSource.StaticReference, TPL.SnowGradient)
            c.imageColor = SNOW_COLOR
        end
    elseif key == 'entity' then
        local front = getParent()
        for k = 1, #entityPoolList do
            local p = entityPoolList[k]
            if p.renderLayer == layer and not p.frontLayer then
                if p.source.kind == 'ctl' then
                    local def = callScript(front, 'GetCtlAnim', p.mgrId)
                    p.ctlDef = def
                    for s = 1, #p.views do
                        p.views[s]:rebindCtl(def)
                    end
                else
                    local def = PixelDefs.get(p.source.anim)
                    for s = 1, #p.views do
                        p.views[s]:rebindPixel(def)
                    end
                end
            end
        end
    end
    callScript(getParent(), 'NextLayer')
end

-- 一局重置：首屏回填要重新上报，旧局未完成的回填不再上报
-- runGen 是 UI 分配的局次，本块记下来，回填完成后原样上报（UI 只认当前局次的上报）
function ResetFitProgress(runGen)
    initialFit = true
    if runGen ~= nil then fitGen = runGen end
end

function OnInit()
    chunkW = game.GetUICanvasSize()
    -- 里程缓坡窗口以跑图起点为原点，必须和路牌用同一个值（本脚本是独立沙箱，各设各的）
    W.SetRunOrigin(chunkW * T.playerAnchorX)

    colW = T.colWidth
    left = -chunkW * 0.5
    colCount = math.ceil(chunkW / colW)
    colPool, colCursor = {}, 0
    bodyCount = math.ceil(chunkW / SNOW_COL_W)
    bodyPool, bodyCursor = {}, 0
    bodyNext = 1
    iceCount = T.iceMaxColumns
    icePool, iceCursor = {}, 0
    iceUsed, iceNext = 0, 1
    iceRects = {}

    entityPools, entityPoolList, registryFetched = {}, {}, false
    jobs, jobCursor = {}, 0
    viewJobs, viewCursor = {}, 0
    buildStage = nil
    ready, pendingX0, fitStage = false, nil, nil
    fitGen, initialFit = 0, false
    activeEntities, effects = {}, {}
    summary = nil
    pendingByBatch, cursorByBatch, batchDone = newBatchTables(false)
    poolUsed = {}
    placedByKind, shownByKind = {}, {}
    liveList = {}
    prepStage, prepAcc, prepCursor, nextSummary = nil, nil, 0, nil
    lastBatch = 0

    -- 本块的冰层专用容器（名字表在 WorldConfig.Terrain.iceChunks，与 chunks 一一对应）
    for i = 1, #T.chunks do
        if T.chunks[i] == script.object.name then iceCtl = script.object.parent:GetChild(T.iceChunks[i]) end
    end

    -- OnInit 只向 FrontRoot 登记本块的地形渲染层（冰层 / 雪缘），不建控件，等主控按顺序表放行
    local front = getParent()
    local RL = W.RenderLayers
    callScript(front, 'RegisterRender', RL.ICE, script, 'ice')
    callScript(front, 'RegisterRender', RL.RIM, script, 'rim')
    callScript(front, 'RegisterRender', RL.BODY, script, 'body')
end

function OnUpdate(dt)
    updateEffects(dt)

    -- 开局按渲染顺序表建池（只在开局跑一次，每层建完调一次无参 NextLayer）
    if buildStage ~= nil then
        if buildStage == 'ice' then
            if not spawnIce() then return end
            buildStage = nil
            script:EnableUpdate(false)
            callScript(getParent(), 'NextLayer')
            return
        elseif buildStage == 'rim' then
            if not spawnRim() then return end
            buildStage = nil
            script:EnableUpdate(false)
            callScript(getParent(), 'NextLayer')
            return
        elseif buildStage == 'body' then
            if not spawnBody() then return end
            buildStage = nil
            script:EnableUpdate(false)
            callScript(getParent(), 'NextLayer')
            return
        elseif buildStage == 'ents' then
            if not spawnEntities() then return end
            buildStage = 'views'
        end
        if buildStage == 'views' then
            if not spawnViews() then return end
            buildStage = nil
            script:EnableUpdate(false)
            callScript(getParent(), 'NextLayer')
            return
        end
    end

    if fitStage == 'cols' then
        -- 后续批次决策：回绕帧只算第一批，之后每帧在「铺列之前」补一批 —— 此时本段一列都还没兑现，不会漏项
        if not batchDone[2] then
            batchDone[2] = true
            decideEntities(2)
        elseif not batchDone[3] then
            batchDone[3] = true
            decideEntities(3)
        elseif not batchDone[4] then
            batchDone[4] = true
            decideEntities(4)
        end
        fitColumns(dt)
    end
    if prepStage == 'summary' then stepPrep() end

    -- 稳态：无回填、无预计算、无特效在播 ⇒ 关更新（Fit / PlayChunkEffect 会重新打开）
    if fitStage == nil and prepStage == nil and #effects == 0 then script:EnableUpdate(false) end
end

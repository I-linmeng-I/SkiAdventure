-- 环境与编排主控（挂在 FrontRoot 容器上）：
-- 环境黑板 + 角色/动态坐骑共用物理步进 stepBody + 高空镜头缩放/上移 + 4 块滚动/回绕 + 动态坐骑直挂对象池。
-- 环境黑板只在内部修改，对外仅暴露只读查询（零表分配多返回值）。
-- ⚠️ 对外函数必须是裸全局函数 —— Invoke 按函数名查找，写成 local 找不到。

local WC = require('WorldConfig')
local P = WC.Physics
local T = WC.Terrain
local CAM = WC.Camera
local TPL = WC.Templates
local HeightAt = WC.HeightAt
local SlopeDegAt = WC.SlopeDegAt
local SurfaceNormalAt = WC.SurfaceNormalAt
local SatHit = WC.SatHit
local BuildOBB = WC.BuildOBB
local CHUNK_N = #T.chunks
local INIT_VX = 360 -- 开局初速（px/s）

-- ===== 环境黑板（仅内部修改）=====
local frozen = true            -- 开局冻结，4 块 + 角色建池报齐后解冻
local timerMin, timerMs = 0, 0 -- 全局双段计时器
local playerBody = {           -- 角色运动体（与动态坐骑共用 stepBody）
    worldX = 0,
    extraY = 0,
    vx = INIT_VX,
    vy = 0,
    grounded = true,
    onRamp = false,
    supportNx = 0,
    supportNy = 1,
    ignoreStatic = false,
}
local scroll = 0               -- 画布中心世界 x
local groundY, slopeDeg = 0, 0 -- 角色脚下地表高度 / 下坡角（正 = 向下）
local altitude = 0             -- 离地高度（>=0）

-- ===== 本帧临时受力（帧末清空）=====
local tempAccels = {}   -- { { ax, ay }, ... }
local tempImpulses = {} -- { { dvx, dvy }, ... }

-- ===== 建池就绪 / 瞬变事件 / 实体注册表 =====
local readyNames = {}
local readyCount = 0
local transientEvents = {}
local registry = {}

-- ===== 环境黑板②：场上实体激活数量 + 每种实体的跨块全局上限 =====
-- 口径 = 此刻真正在场且已激活的份数（含角色骑着的坐骑），不是对象池里建了几个控件。
local entityCount = {}   -- 实体种类标识 -> 当前激活份数
local entityCap = {}     -- 实体种类标识 -> 全局上限（nil = 不限）
local mountRidden = {}   -- 动态坐骑种类标识 -> 角色骑着的那一份是否已在这个计数里（0/1，对账用）
local charMountMask = 0  -- 角色本帧坐骑位掩码（由角色只读查询带回，用来对账"骑着的份还在场"）
local countLogTimer = 0  -- 计数快照日志计时（每 2 秒打一行，便于测试与调试）

-- ===== 动态坐骑直挂对象池（按注册的 isDynamic 管理器分池）=====
-- dynPools[i] = { id, handle, cfg, slots = { { visual, collider, active, body, halfW, halfH, offsetY, rotDeg, cx, cy } }, nextSpawnX, spawnIndex }
local dynPools = {}

-- ===== 4 块调度与镜头状态 =====
local chunkW = 1600
local chunks = {}    -- { { ctl, fit, x0, fitted }, ... }
local surfaceOffset = T.surfaceOffset
local camScale = 1   -- FrontRoot 当前缩放（1 → CAM.minScale）
local camOffsetY = 0 -- FrontRoot 当前上移（0 → CAM.maxOffsetY）
local jumpCd = 0
local charHandle = nil
local lastCharPoly = nil -- 角色本帧 4 顶点 OBB（供动态坐骑 SAT 复用）

-- 取包含世界 x 的当前活跃地形块
local function findChunk(px)
    for i = 1, #chunks do
        local c = chunks[i]
        if px >= c.x0 and px < c.x0 + chunkW then return c end
    end
end

-- 惰性获取角色脚本句柄（父脚本 OnInit 早于子脚本 ⇒ 取到即缓存）
local function getCharacter()
    if charHandle ~= nil then return charHandle end
    local ok, ctl = pcall(script.object.GetChild, script.object, 'Character')
    if not ok or ctl == nil then return nil end
    local ok2, handles = pcall(ctl.GetScripts, ctl)
    if ok2 and handles ~= nil and handles[1] ~= nil then charHandle = handles[1] end
    return charHandle
end

-- 计算当前缩放镜头下的可视世界左右边界
local function getViewBounds()
    local charX = chunkW * T.playerAnchorX
    local frontX = charX * (1 - camScale)
    local inv = 1 / math.max(camScale, 0.25)
    local viewLeft = scroll + (-chunkW * 0.5 - frontX) * inv - 60
    local viewRight = scroll + (chunkW * 0.5 - frontX) * inv + 120
    return viewLeft, viewRight, frontX
end

-- 镜头更新：离地越高 FrontRoot 越缩小且越上移；同步补偿水平偏移，保证角色在屏幕里的 X 坐标恒定
local function updateCamera(dt)
    local t = 0
    if altitude > CAM.altStart then
        t = (altitude - CAM.altStart) / math.max(CAM.altFull - CAM.altStart, 1)
        if t > 1 then t = 1 end
    end
    local targetScale = 1 - (1 - CAM.minScale) * t
    local targetOffY = CAM.maxOffsetY * t
    local rate = targetScale < camScale and CAM.zoomOutLerp or CAM.zoomInLerp
    local alpha = math.min(1, rate * dt)
    camScale = camScale + (targetScale - camScale) * alpha
    camOffsetY = camOffsetY + (targetOffY - camOffsetY) * alpha

    local charX = chunkW * T.playerAnchorX
    script.object.localScaleX = camScale
    script.object.localScaleY = camScale
    -- 设 FrontRoot 锚点在画布中心：角色屏幕 X = frontX + charX * camScale = charX ⇒ frontX = charX * (1 - camScale)
    script.object.anchoredPositionX = charX * (1 - camScale)
    script.object.anchoredPositionY = camOffsetY
end

-- 4 块容器定位 + 惰性取脚本句柄 + 首次 Fit / 随镜头缩放动态判定的越界回绕
local function placeChunks()
    local y = -groundY - playerBody.extraY + surfaceOffset
    local viewLeft = getViewBounds()
    local span = CHUNK_N * chunkW
    for i = 1, #chunks do
        local c = chunks[i]
        c.ctl.anchoredPositionX = c.x0 + chunkW * 0.5 - scroll
        c.ctl.anchoredPositionY = y
        if c.fit == nil then
            local ok, handles = pcall(c.ctl.GetScripts, c.ctl)
            if ok and handles ~= nil then c.fit = handles[1] end
        end
        if c.fitted then
            if c.x0 + chunkW < viewLeft then
                c.x0 = c.x0 + span
                c.fitted = false
                print(string.format('[FRONT] 回绕 -> x0=%d (scale=%.2f)', math.floor(c.x0), camScale))
            end
        elseif c.fit ~= nil and pcall(c.fit.Invoke, c.fit, 'Fit', c.x0) then
            c.fitted = true
        end
    end
end

-- ===== 统一物理步进函数（角色与所有动态野生坐骑共用）=====
-- body: { worldX, extraY, vx, vy, grounded, onRamp, supportNx, supportNy, ignoreStatic }
-- motion: { accelX, minSpeedX, maxSpeedX, slopeBoost, gravity, sumAx, sumAy, dvx, dvy }
-- contact: { hitGround, hitRamp, satNx, satNy, rampTopOffsetY }（动态坐骑 ignoreStatic=true 时传 nil）
-- 返回 landed（本帧是否刚刚落地）, dx（本帧水平位移）
local function stepBody(body, dt, motion, contact)
    local prevGrounded, prevOnRamp = body.grounded, body.onRamp
    local px = body.worldX
    local localSlopeDeg = SlopeDegAt(px)

    local hitGround, hitRamp, satNx, satNy, rampTopOffsetY
    if body.ignoreStatic or contact == nil then
        -- 动态坐骑：直接穿过所有固定实体，仅受地形重力与地表支撑力
        hitGround = body.extraY <= 0 and body.vy <= 0
        hitRamp = false
        satNx, satNy = SurfaceNormalAt(px)
        rampTopOffsetY = 0
    else
        hitGround = contact.hitGround
        hitRamp = contact.hitRamp
        satNx = contact.satNx or 0
        satNy = contact.satNy or 1
        rampTopOffsetY = contact.rampTopOffsetY or 0
    end

    local accelX = motion.accelX or 0
    if hitGround then
        accelX = accelX + (motion.slopeBoost or 0) * math.sin(math.rad(localSlopeDeg))
    end

    body.vx = body.vx + (motion.dvx or 0)
    body.vy = body.vy + (motion.dvy or 0)

    local landed = false
    if hitRamp and body.vy <= P.jumpImpulseVy * 0.5 then
        local tx, ty = satNy, -satNx
        if tx < 0.05 then tx, ty = 1, 0 end
        local tangentVy = body.vx * (ty / tx)
        if tangentVy > body.vy then body.vy = tangentVy end
        body.vy = body.vy + P.rampNormalBoost * dt
        body.extraY = math.max(body.extraY, rampTopOffsetY)
        body.grounded, body.onRamp = true, true
        body.supportNx, body.supportNy = satNx, satNy
        if not prevOnRamp then
            print(string.format('[FRONT] 上跳台 x=%.0f vx=%.0f vy=%.0f', px, body.vx, body.vy))
        end
    elseif hitGround and body.vy <= 0 then
        if not prevGrounded then landed = true end
        body.extraY, body.vy = 0, 0
        body.grounded, body.onRamp = true, false
        body.supportNx, body.supportNy = SurfaceNormalAt(px)
    else
        if prevOnRamp then
            body.vx = body.vx + P.rampLaunchVx
            body.vy = math.max(body.vy, P.rampLaunchMinVy)
            print(string.format('[FRONT] 离跳台飞出 vx=%.0f vy=%.0f extraY=%.0f', body.vx, body.vy, body.extraY))
        end
        local grav = motion.gravity
        if grav == nil then grav = P.gravity end
        body.vy = body.vy + (grav + (motion.sumAy or 0)) * dt
        body.extraY = body.extraY + body.vy * dt
        body.onRamp = false
        body.supportNx, body.supportNy = 0, 0
        if body.extraY <= 0 and body.vy <= 0 then
            body.extraY, body.vy = 0, 0
            if not prevGrounded then landed = true end
            body.grounded = true
            body.supportNx, body.supportNy = SurfaceNormalAt(px)
        else
            body.grounded = false
        end
    end

    body.vx = body.vx + (accelX + (motion.sumAx or 0)) * dt
    local minVx = motion.minSpeedX or 0
    local maxVx = motion.maxSpeedX or 1e9
    if body.vx < minVx then body.vx = minVx end
    if body.vx > maxVx then body.vx = maxVx end
    local dx = body.vx * dt
    body.worldX = body.worldX + dx
    return landed, dx
end

-- 角色一帧物理步进（产出本帧世界基准 scroll / groundY / extraY 与角色 OBB）
local function stepPlayerPhysics(dt)
    local px = playerBody.worldX

    -- ① 角色物理快照：零 GC 多返回值；未就绪用默认矩形兜底
    local rotDeg, mountMask, stunned = 0, 0, false
    local p1x, p1y, p2x, p2y, p3x, p3y, p4x, p4y
    local ch = getCharacter()
    if ch then
        local ok, r, m, s, ax1, ay1, ax2, ay2, ax3, ay3, ax4, ay4 =
            pcall(ch.Invoke, ch, 'QueryCharacterPhysics')
        if ok then
            rotDeg, mountMask, stunned = r, m, s
            p1x, p1y, p2x, p2y, p3x, p3y, p4x, p4y = ax1, ay1, ax2, ay2, ax3, ay3, ax4, ay4
        end
    end
    if p1x == nil then
        local hw, hh = WC.Character.boxW * 0.5, WC.Character.boxH
        p1x, p1y, p2x, p2y, p3x, p3y, p4x, p4y = -hw, 0, -hw, hh, hw, hh, hw, 0
    end
    lastCharPoly = { p1x, p1y, p2x, p2y, p3x, p3y, p4x, p4y }
    charMountMask = mountMask or 0 -- 骑乘对账用：角色此刻骑着哪几种坐骑

    -- ② 活跃块 SAT：着地 / 跳台 / 支撑力方向 / 跳台面抬升
    local hitGround, hitRamp, satNx, satNy, rampTopOffsetY
    local c = findChunk(px)
    if c and c.fit then
        local ok, g, r, nx, ny, ro = pcall(c.fit.Invoke, c.fit, 'CheckSAT',
            p1x, p1y, p2x, p2y, p3x, p3y, p4x, p4y, px, playerBody.extraY, playerBody.grounded)
        if ok then hitGround, hitRamp, satNx, satNy, rampTopOffsetY = g, r, nx, ny, ro end
    end
    if hitGround == nil then
        hitGround = playerBody.extraY <= 0
        hitRamp = false
        satNx, satNy = SurfaceNormalAt(px)
        rampTopOffsetY = 0
    end

    -- ③ 汇总角色运动参数（使用骑乘加速度 rideAccelX，与野生巡航加速度分离）
    local mount = WC.GetBottomMount(mountMask)
    local accelX = P.baseAccelX + (mount and (mount.rideAccelX or mount.accelX) or 0)
    local maxVx = mount and (mount.rideMaxSpeedX or mount.maxSpeedX) or P.baseMaxSpeedX
    if stunned then
        accelX = accelX * 0.5
        maxVx = maxVx * 0.5
    end

    local sumAx, sumAy, dvx, dvy = 0, 0, 0, 0
    for i = 1, #tempAccels do
        sumAx = sumAx + tempAccels[i].ax
        sumAy = sumAy + tempAccels[i].ay
    end
    for i = 1, #tempImpulses do
        dvx = dvx + tempImpulses[i].dvx
        dvy = dvy + tempImpulses[i].dvy
    end

    local landed, dx = stepBody(playerBody, dt, {
        accelX = accelX,
        minSpeedX = P.baseMinSpeedX,
        maxSpeedX = maxVx,
        slopeBoost = P.slopeBoost,
        gravity = P.gravity,
        sumAx = sumAx,
        sumAy = sumAy,
        dvx = dvx,
        dvy = dvy,
    }, {
        hitGround = hitGround,
        hitRamp = hitRamp,
        satNx = satNx,
        satNy = satNy,
        rampTopOffsetY = rampTopOffsetY,
    })
    scroll = scroll + dx

    -- ④ 落地姿势判定（读角色旋转角，与地表倾角比较）
    if landed and ch then
        local r = ((rotDeg + 180) % 360) - 180
        local diff = math.abs(r + slopeDeg)
        if diff > 180 then diff = 360 - diff end
        local result = 'normal'
        if diff > P.crashAngleDeg then
            result = 'crash'
            playerBody.vx = playerBody.vx * P.crashSpeedScale
        end
        print(string.format('[FRONT] 落地=%s rot=%.0f slope=%.0f diff=%.0f vx=%.0f', result, r, slopeDeg, diff,
            playerBody.vx))
        pcall(ch.Invoke, ch, 'OnLandingResult', result)
    end

    tempAccels = {}
    tempImpulses = {}
end

-- ===== 动态坐骑直挂 FrontRoot 对象池：建池 / 刷出 / 同步步进 / 出屏入池 / SAT 拾取 =====

local function ensureDynPoolSlots(pool)
    if pool.built then return end
    local cfg = pool.cfg
    local cap = cfg.maxActive or 4
    local w, h = cfg.width or 66, cfg.height or 54
    for i = 1, cap do
        local okV, vis = pcall(game.InstantiateClientUIControl, TPL.BoxText, script.object)
        local okC, col = true, nil
        if cfg.hasCollider ~= false then
            okC, col = pcall(game.InstantiateClientUIControl, TPL.Collider, script.object)
        end
        if not okV or vis == nil or not okC then return end
        vis:SetActive(true)
        vis.sizeDeltaX = w
        vis.sizeDeltaY = h
        vis:SetVisible(false)
        if col ~= nil then
            col:SetActive(true)
            col.sizeDeltaX = w
            col.sizeDeltaY = h
            col:SetVisible(false)
        end
        pool.slots[i] = {
            visual = vis,
            collider = col,
            active = false,
            halfW = w * 0.5,
            halfH = h * 0.5,
            offsetY = cfg.offsetY or (h * 0.5),
            rotDeg = 0,
            cx = 0,
            cy = 0,
            body = {
                worldX = 0,
                extraY = 0,
                vx = 0,
                vy = 0,
                grounded = true,
                onRamp = false,
                supportNx = 0,
                supportNy = 1,
                ignoreStatic = true,
            },
        }
    end
    pool.built = true
end

local function recycleDynSlot(pool, slot, reason)
    slot.active = false
    if slot.visual ~= nil then slot.visual:SetVisible(false) end
    if slot.collider ~= nil then slot.collider:SetVisible(false) end
    if reason == '被骑乘' then
        -- 被角色骑走：同一份坐骑换了个宿主，仍在场 ⇒ 不还名额，只把这份标记成"骑乘态"
        mountRidden[pool.id] = 1
    elseif reason ~= nil then
        -- 出左屏等真正离场：还一份名额
        ReleaseEntity(pool.id)
    end
    if reason ~= nil then
        print(string.format('[DYN:%s] 入池(%s) x=%.0f', pool.id, reason, slot.body.worldX))
    end
end

local function activateDynSlot(pool, spawnX)
    -- 生成前先问名额：已达上限直接早退（调用方会把游标推到视野外，不会每帧空转重试）
    if EntityQuota(pool.id) <= 0 then
        if WC.Debug.countVerbose then
            print(string.format('[DYN:%s] 名额已满，本次不刷出 x=%.0f', pool.id, spawnX))
        end
        return false
    end
    local slot = nil
    for i = 1, #pool.slots do
        if not pool.slots[i].active then
            slot = pool.slots[i]
            break
        end
    end
    if slot == nil then return false end

    local cfg = pool.cfg
    local wild = cfg.wild or {}
    local b = slot.body
    b.worldX = spawnX
    b.extraY = wild.initExtraY or 0
    b.vx = wild.initVx or 170
    b.vy = 0
    b.grounded = (b.extraY <= 0)
    b.onRamp = false
    b.supportNx, b.supportNy = SurfaceNormalAt(spawnX)
    b.ignoreStatic = true

    slot.active = true
    ClaimEntity(pool.id) -- 真正刷出 → 占一份名额
    local deg = SlopeDegAt(spawnX)
    local localX = spawnX - scroll
    local localY = HeightAt(spawnX) + b.extraY + slot.offsetY - groundY - playerBody.extraY + surfaceOffset
    slot.cx, slot.cy, slot.rotDeg = localX, localY, -deg

    if slot.visual ~= nil then
        slot.visual.anchoredPositionX = localX
        slot.visual.anchoredPositionY = localY
        slot.visual.localRotationZ = slot.rotDeg
        slot.visual:SetVisible(true)
    end
    if slot.collider ~= nil then
        slot.collider.anchoredPositionX = localX
        slot.collider.anchoredPositionY = localY
        slot.collider.localRotationZ = slot.rotDeg
        slot.collider:SetVisible(true)
    end
    if pool.handle ~= nil then
        pcall(pool.handle.Invoke, pool.handle, 'Render', slot.visual, slot.collider, { worldX = spawnX }, localX, localY,
            deg)
    end
    print(string.format('[DYN:%s] 刷出 x=%.0f vx=%.0f', pool.id, spawnX, b.vx))
    return true
end

-- 对账：角色骑着的坐骑仍算在场（骑走不减、被撞掉剥离才 −1）
-- 这一步让"骑乘计数"不依赖具体是哪条代码路径剥的坐骑（撞石头挡伤、未来其它原因都覆盖）
local function reconcileMounts()
    for i = 1, #dynPools do
        local pool = dynPools[i]
        local bit = pool.cfg and pool.cfg.mountBit
        if bit ~= nil then
            local wearing = math.floor(charMountMask / bit) % 2 == 1
            local has = mountRidden[pool.id] or 0
            if wearing and has == 0 then
                -- 不是从场上那份变来的（凭空获得坐骑）→ 补一份
                if ClaimEntity(pool.id) then mountRidden[pool.id] = 1 end
            elseif (not wearing) and has == 1 then
                mountRidden[pool.id] = 0
                ReleaseEntity(pool.id)
            end
        end
    end
end

-- 每帧在角色步进后同步更新所有动态坐骑：刷出 → 共用 stepBody 推进 → 贴合最新地形基准 → 出左屏入池 → SAT 拾取
local function stepDynamicEntities(dt)
    if #dynPools == 0 then return end
    local viewLeft, viewRight = getViewBounds()
    local baseY = -groundY - playerBody.extraY + surfaceOffset

    -- 角色 OBB 水平包围（粗筛用，直接复用 FrontRoot 局部坐标）
    local poly = lastCharPoly
    local charCx, charHalfW = chunkW * T.playerAnchorX, WC.Character.boxW * 0.5
    if poly ~= nil then
        local mnX, mxX = poly[1], poly[1]
        charCx = 0
        for i = 1, 8, 2 do
            charCx = charCx + poly[i] * 0.25
            if poly[i] < mnX then mnX = poly[i] end
            if poly[i] > mxX then mxX = poly[i] end
        end
        charHalfW = (mxX - mnX) * 0.5
    end

    for pIdx = 1, #dynPools do
        local pool = dynPools[pIdx]
        ensureDynPoolSlots(pool)
        if pool.built then
            local cfg = pool.cfg
            local wild = cfg.wild or {}
            local minSp = cfg.minSpacing or 1050
            local maxSp = cfg.maxSpacing or 1650

            -- ① 右侧游标刷出（确定性哈希间距）
            while pool.nextSpawnX <= viewRight do
                if activateDynSlot(pool, pool.nextSpawnX) then
                    pool.spawnIndex = pool.spawnIndex + 1
                    local gap = minSp + WC.Hash(pool.spawnIndex, 71 + pIdx) * (maxSp - minSp)
                    pool.nextSpawnX = pool.nextSpawnX + gap
                else
                    -- 池满则把游标推到视野外，防止每帧空转
                    pool.nextSpawnX = viewRight + minSp * 0.5
                    break
                end
            end

            -- ② 活跃槽位：共用 stepBody → 贴合本帧地形基准 → 出左屏入池 → 角色 SAT 拾取
            local motion = {
                accelX = wild.accelX or 55,
                minSpeedX = wild.minSpeedX or 150,
                maxSpeedX = wild.maxSpeedX or 240,
                slopeBoost = wild.slopeBoost or 160,
                gravity = wild.gravity,
            }
            for sIdx = 1, #pool.slots do
                local s = pool.slots[sIdx]
                if s.active then
                    local b = s.body
                    stepBody(b, dt, motion, nil)
                    if b.worldX < viewLeft - s.halfW * 2 then
                        recycleDynSlot(pool, s, '出左屏')
                    else
                        local deg = SlopeDegAt(b.worldX)
                        local localX = b.worldX - scroll
                        local localY = HeightAt(b.worldX) + b.extraY + s.offsetY + baseY
                        local rotDeg = -deg
                        s.cx, s.cy, s.rotDeg = localX, localY, rotDeg
                        if s.visual ~= nil then
                            s.visual.anchoredPositionX = localX
                            s.visual.anchoredPositionY = localY
                            s.visual.localRotationZ = rotDeg
                        end
                        if s.collider ~= nil then
                            s.collider.anchoredPositionX = localX
                            s.collider.anchoredPositionY = localY
                            s.collider.localRotationZ = rotDeg
                        end

                        -- 角色 vs 动态坐骑 SAT 碰撞（零坐标转换，同在 FrontRoot 局部系）
                        if poly ~= nil and cfg.hasCollider ~= false
                            and math.abs(charCx - localX) <= s.halfW + charHalfW then
                            local obb = BuildOBB(localX, localY, s.halfW, s.halfH, rotDeg)
                            if SatHit(poly, obb) then
                                local hitX = b.worldX
                                recycleDynSlot(pool, s, '被骑乘')
                                if pool.handle ~= nil then
                                    pcall(pool.handle.Invoke, pool.handle, 'OnCollide',
                                        script.object, s.visual, s.collider, { worldX = hitX }, localX, localY)
                                end
                            end
                        end
                    end
                end
            end
        end
    end
end

function OnInit()
    script:EnableUpdate(true)
    local ok, w = pcall(game.GetUICanvasSize)
    if ok and type(w) == 'number' and w > 0 then chunkW = w end
    scroll = 0
    playerBody.worldX = chunkW * T.playerAnchorX
    local n = 0
    for i = 1, CHUNK_N do
        local ctl = script.object:GetChild(T.chunks[i])
        if ctl ~= nil then
            ctl.sizeDeltaX = chunkW
            n = n + 1
            -- 起始覆盖画布中心两侧：x0 = -W, 0, W, 2W
            chunks[n] = { ctl = ctl, fit = nil, x0 = (n - 2) * chunkW, fitted = false }
        end
    end
    if n < CHUNK_N then
        print(string.format('[FRONT] 只找到 %d/%d 个块容器（检查块容器名字）', n, CHUNK_N))
    end
end

function OnUpdate(dt)
    playerBody.worldX = scroll + chunkW * T.playerAnchorX
    if frozen then -- 冻结期间仍要定位 4 块并触发首次 Fit（建池与首填不能等解冻）
        groundY = HeightAt(playerBody.worldX)
        slopeDeg = SlopeDegAt(playerBody.worldX)
        placeChunks()
        return
    end

    dt = math.min(dt, P.maxDt)
    timerMs = timerMs + dt * 1000
    if timerMs >= 60000 then
        timerMin = timerMin + 1
        timerMs = timerMs - 60000
    end
    jumpCd = math.max(0, jumpCd - dt)

    stepPlayerPhysics(dt)

    playerBody.worldX = scroll + chunkW * T.playerAnchorX
    groundY = HeightAt(playerBody.worldX)
    slopeDeg = SlopeDegAt(playerBody.worldX)
    altitude = playerBody.extraY > 0 and playerBody.extraY or 0
    updateCamera(dt)
    placeChunks()
    stepDynamicEntities(dt)
    reconcileMounts()

    countLogTimer = countLogTimer + dt
    if countLogTimer >= 2 then
        countLogTimer = 0
        DumpEntityCounts()
    end
end

-- ===== 对外接口（裸全局函数）=====

-- 本帧临时加速度（帧末清空）
function ApplyAcceleration(ax, ay)
    tempAccels[#tempAccels + 1] = { ax = ax, ay = ay }
end

-- 本帧临时冲量（直接叠加到速度，帧末清空）
function ApplyImpulse(dvx, dvy)
    tempImpulses[#tempImpulses + 1] = { dvx = dvx, dvy = dvy }
end

-- 实体管理器登记（重复 id 直接拒绝；isDynamic=true 分流进 FrontRoot 动态对象池）
function RegisterEntityManager(mgrHandle, config)
    local id = config and config.id
    for i = 1, #registry do
        if registry[i].id == id then
            print('[FRONT] 实体管理器重复登记：' .. tostring(id))
            return
        end
    end
    registry[#registry + 1] = { id = id, handle = mgrHandle, config = config }
    -- 数量黑板初始化：该种类从 0 起步；带 globalMax 的受跨块全局上限约束，没带的 = 不限
    entityCount[id] = 0
    entityCap[id] = config and config.globalMax or nil
    if config and config.isDynamic == true then
        dynPools[#dynPools + 1] = {
            id = id,
            handle = mgrHandle,
            cfg = config,
            slots = {},
            built = false,
            nextSpawnX = config.firstSpawnX or 620,
            spawnIndex = 0,
        }
        print(string.format('[FRONT] 登记动态实体池：%s (cap=%d)', tostring(id), config.maxActive or 4))
    end
end

function GetEntityRegistry()
    return registry
end

-- ===== 数量黑板对外接口（唯一允许外部改环境侧状态的口子）=====
-- 查 / 占 / 还 各有一个"单个"与一个"批量"入口：
--   单个给每帧高频、数量恒为 1 的路径（动态坐骑刷出、撞掉、特效）；
--   批量给回绕帧一次要处理几十个品种的路径（地形块），把跨脚本调用的次数从"几次 × 品种数"压到常数次。

-- 查（单个）：该种类现在还能再出现几份（不限时给一个大数）
function EntityQuota(id)
    local cap = entityCap[id]
    if cap == nil then return 1e9 end
    local left = cap - (entityCount[id] or 0)
    return left > 0 and left or 0
end

-- 查（批量）：一次问一批品种，回一张"品种标识 → 还能再出现几份"的表。
-- 每次都新建一张表返回（绝不把内部表直接递出去），这样"模拟器值拷贝 / 真机传引用"两种语义下行为一致。
function QueryQuotas()
    local out = {}
    for k, v in pairs(entityCount) do
        local cap = entityCap[k]
        if cap == nil then
            out[k] = 1e9
        else
            local left = cap - v
            out[k] = left > 0 and left or 0
        end
    end
    return out
end

-- 占一个名额：实体真正显形 / 刷出时调用；名额满则拒绝（调用方必须就此早退）
function ClaimEntity(id)
    local cap = entityCap[id]
    if cap ~= nil and (entityCount[id] or 0) >= cap then
        if WC.Debug.countVerbose then
            print(string.format('[COUNT] %s 已满 %d/%d，拒绝占用', tostring(id), entityCount[id] or 0, cap))
        end
        return false
    end
    entityCount[id] = (entityCount[id] or 0) + 1
    if WC.Debug.countVerbose then
        print(string.format('[COUNT] %s %d/%s +', tostring(id), entityCount[id], cap and tostring(cap) or '-'))
    end
    return true
end

-- 占（批量）：传一张 {{id, n}, ...} 的"想放清单"，逐项按当时剩余名额裁剪后一次记账，
-- 返回同顺序的"实际给到"数量表（新建表返回，理由同 QueryQuotas）。
function ReserveCounts(list)
    local granted = {}
    if type(list) ~= 'table' then return granted end
    for i = 1, #list do
        local kind = list[i]
        local want = kind and (kind.n or 0) or 0
        if want < 0 then want = 0 end
        local id = kind and kind.id
        local cap = entityCap[id]
        local cur = entityCount[id] or 0
        if cap ~= nil and cur + want > cap then want = cap - cur end
        if want < 0 then want = 0 end
        entityCount[id] = cur + want
        granted[i] = want
        if WC.Debug.countVerbose and want > 0 then
            print(string.format('[COUNT] %s %d/%s 批量 +%d', tostring(id), entityCount[id],
                cap and tostring(cap) or '-', want))
        end
    end
    return granted
end

-- 还一个名额（n 省略即 1）：实体离场时调用（撞掉的一次性实体 / 出左屏入池 / 坐骑被剥离）
function ReleaseEntity(id, n)
    if n == nil then n = 1 end
    local left = (entityCount[id] or 0) - n
    if left < 0 then left = 0 end
    entityCount[id] = left
    if WC.Debug.countVerbose then
        local cap = entityCap[id]
        print(string.format('[COUNT] %s %d/%s -%d', tostring(id), left, cap and tostring(cap) or '-', n))
    end
end

-- 还（批量）：传一张 {{id, n}, ...}（n 省略即 1），一次把多品种的名额还掉（回绕丢弃上一轮时用）
function ReleaseCounts(list)
    if type(list) ~= 'table' then return end
    for i = 1, #list do
        local kind = list[i]
        if kind ~= nil then ReleaseEntity(kind.id, kind.n) end
    end
end

-- 只读查询单个种类：激活份数, 全局上限（零表分配）
function QueryEntityCount(id)
    return entityCount[id] or 0, entityCap[id]
end

-- 只读快照（低频消费者 / 调试用）
function QueryEntitySnapshot()
    local out = {}
    for k, v in pairs(entityCount) do out[k] = v end
    return out
end

-- 打一行计数快照：便于测试与真机调试（键排序，保证可比对）
function DumpEntityCounts()
    local keys = {}
    for k in pairs(entityCount) do keys[#keys + 1] = k end
    table.sort(keys)
    local parts = {}
    for i = 1, #keys do
        local k = keys[i]
        parts[#parts + 1] = string.format('%s=%d/%s', k, entityCount[k] or 0,
            entityCap[k] and tostring(entityCap[k]) or '-')
    end
    print(string.format('[COUNT] x0=%.0f %s', scroll, table.concat(parts, ' ')))
end

-- 汇报建池完成：按名字去重计数，报齐自动解冻
function ReportPoolReady(name)
    if readyNames[name] then return end
    readyNames[name] = true
    readyCount = readyCount + 1
    if readyCount >= WC.ReadyTargetCount then
        frozen = false
        print(string.format('[FRONT] 建池报齐(%d/%d)，自动解冻开始滑行', readyCount, WC.ReadyTargetCount))
    end
end

-- 玩家输入（同步 Invoke 分发）：未冻结 + 在地上 + 冷却结束 → 起跳
function OnPlayerInput(isPressed)
    if frozen or not isPressed then return end
    if not playerBody.grounded or jumpCd > 0 then return end
    jumpCd = P.jumpCooldown
    ApplyImpulse(0, P.jumpImpulseVy)
    playerBody.grounded, playerBody.onRamp = false, false
    playerBody.extraY = math.max(playerBody.extraY, P.groundLeaveTol + 2)
    print(string.format('[FRONT] 起跳 vx=%.0f vy+=%.0f', playerBody.vx, P.jumpImpulseVy))
end

-- 只读查询环境黑板（零表分配）
function QueryEnvState()
    return frozen, playerBody.grounded, slopeDeg, playerBody.vx, playerBody.vy, altitude, playerBody.onRamp, timerMin,
        timerMs
end

-- 只读查询当前视野与速度（供地形块按速度与镜头缩放自适应计算每帧回填列数）
-- 返回：环境是否冻结, 角色当前水平速度, 视野左缘世界 x, 视野右缘世界 x, 当前缩放
function QueryFitBudget()
    local viewLeft, viewRight = getViewBounds()
    return frozen, playerBody.vx, viewLeft, viewRight, camScale
end

function SetEnvFrozen(flag)
    frozen = flag and true or false
end

function PushTransientEvent(evtType, payload)
    transientEvents[#transientEvents + 1] = { type = evtType, data = payload }
end

-- 读后清空：瞬变事件拉取会漏，必须走这条通道
function DrainTransientEvents()
    local out = transientEvents
    transientEvents = {}
    return out
end

-- 统一可传参初始化 / 重置一局状态（后续供全局游戏初始化与重开流程直接调用）
function ResetRunState(params)
    WC.ResetTerrainCache()
    local p = type(params) == 'table' and params or nil
    scroll = (p and p.startScroll) or 0
    playerBody.worldX = scroll + chunkW * T.playerAnchorX
    playerBody.vx = (p and p.initVx) or INIT_VX
    playerBody.vy = 0
    playerBody.extraY = 0
    playerBody.grounded, playerBody.onRamp = true, false
    playerBody.supportNx, playerBody.supportNy = 0, 1
    altitude = 0
    camScale, camOffsetY = 1, 0
    script.object.localScaleX = 1
    script.object.localScaleY = 1
    script.object.anchoredPositionX = 0
    script.object.anchoredPositionY = 0
    timerMin, timerMs = 0, 0
    jumpCd = 0
    tempAccels = {}
    tempImpulses = {}
    transientEvents = {}
    entityCount = {} -- 数量黑板整表清零：重开一局从 0 起算
    mountRidden = {}
    countLogTimer = 0
    groundY = HeightAt(playerBody.worldX)
    slopeDeg = SlopeDegAt(playerBody.worldX)
    for i = 1, #chunks do
        chunks[i].x0 = scroll + (i - 2) * chunkW
        chunks[i].fitted = false
    end
    for i = 1, #dynPools do
        local pool = dynPools[i]
        for s = 1, #pool.slots do
            recycleDynSlot(pool, pool.slots[s], nil)
        end
        pool.nextSpawnX = scroll + (pool.cfg.firstSpawnX or 620)
        pool.spawnIndex = 0
    end
end

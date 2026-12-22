-- 环境与编排主控（挂在 FrontRoot 容器上）：
-- 环境黑板 + 角色/动态坐骑共用物理步进 stepBody + 高空镜头缩放/上移 + 4 块滚动/回绕 + 动态坐骑直挂对象池。
-- 环境黑板只在内部修改，对外仅暴露只读查询（零表分配多返回值）。
-- ⚠️ 对外函数必须是裸全局函数 —— Invoke 按函数名查找，写成 local 找不到。
-- ⚠️ 冻结与局内计时**不归本脚本持有**，真相在上一层 WorldRoot 的 GlobalRoot.lua，这里只是每帧同步的镜像。

local WC = require('WorldConfig')
local PixelView = require('Anim/PixelView')
local PixelDefs = require('Anim/PixelDefs')
local CtlBake = require('Anim/CtlBake')
local P = WC.Physics
local CLOUD = WC.Entities.Cloud
local T = WC.Terrain
local CAM = WC.Camera
local TPL = WC.Templates
local HeightAt = WC.HeightAt
local SlopeDegAt = WC.SlopeDegAt
local SurfaceNormalAt = WC.SurfaceNormalAt
local SatHit = WC.SatHit
local BuildOBB = WC.BuildOBB
local CHUNK_N = #T.chunks

-- ===== 环境黑板（仅内部修改）=====
local playerBody = { -- 角色运动体（与动态坐骑共用 stepBody）
  worldX = 0,
  extraY = 0,
  vx = P.initVx,
  vy = 0,
  grounded = true,
  onRamp = false,
  onCloud = false,
  onCloudId = nil,
  supportNx = 0,
  supportNy = 1,
  forceDeg = 0, -- 合力方向（开局与角色 rotDeg=0 同源；stepBody 每帧覆写）
  ignoreStatic = false,
}
local scroll = 0               -- 画布中心世界 x
local groundY, slopeDeg = 0, 0 -- 角色脚下地表高度 / 下坡角（正 = 向下）
local altitude = 0             -- 离地高度（>=0）

-- ===== 奖励与分数倍率（唯一奖励函数的状态，只有 ApplyReward 能改）=====
local rewardScore = 0
local rewardMultiplier = WC.Reward.initialMultiplier
local rewardDistanceAccum = 0
local rewardLastScroll = 0
local runCoins = 0 -- 本局拾取金币数（由瞬变事件 pick_coin 累加，复位清零）

-- ===== 雪崩（全场 1 份，直挂 FrontRoot 最上层，推进逻辑全在环境主控内）=====
local avalancheCtl = nil
local avalancheX = 0
local avalancheSpeed = WC.Avalanche.speed
local avalancheCaught = false
local avalancheWarned = false
local avalancheWarnTimer = 0

-- 唯一全局奖励函数：所有加分与倍率变更都只走这里；调用方只上报事件事实，不传分数。
-- 距离由函数自己读世界位置算帧差，不接收距离参数。
function ApplyReward(eventName, fact1, fact2)
  local R = WC.Reward

  if eventName == 'distance' then
    local dx = scroll - rewardLastScroll
    rewardLastScroll = scroll
    if dx <= 0 then
      return
    end
    rewardDistanceAccum = rewardDistanceAccum + dx
    local steps = math.floor(rewardDistanceAccum / R.distanceStepPx)
    if steps <= 0 then
      return
    end
    rewardDistanceAccum = rewardDistanceAccum - steps * R.distanceStepPx
    rewardScore = rewardScore + steps * R.distanceBasePoints * rewardMultiplier
    return
  end

  if eventName == 'run_start' then
    rewardScore = 0
    rewardMultiplier = R.initialMultiplier
    rewardDistanceAccum = 0
    rewardLastScroll = scroll
    return
  end

  if eventName == 'crash' then
    rewardMultiplier = R.crashMultiplier
    return
  end

  local base = nil
  if eventName == 'landing' then
    if fact1 < R.landingMinFlips then
      return
    end
    base = R.baseScores.landing
  elseif eventName == 'mount' then
    base = R.baseScores.mount
  elseif eventName == 'coin_group' then
    base = R.baseScores.coin_group
  elseif eventName == 'rock_safe' then
    base = R.baseScores.rock_safe
  else
    return
  end

  rewardScore = rewardScore + base * rewardMultiplier
  rewardMultiplier = math.min(R.maxMultiplier, rewardMultiplier + R.multiplierStep)
end

-- 只读查询：总分、当前倍率、本局拾取金币数（供 UI / 验收读取，不能改状态）
function GetRewardState()
  return rewardScore, rewardMultiplier, runCoins
end

-- ===== 本帧临时受力（帧末清空）=====
local tempAccels = {}   -- { { ax, ay }, ... }
local tempImpulses = {} -- { { dvx, dvy }, ... }

-- ===== 瞬变事件 / 实体注册表 / 全局渲染顺序表 =====
-- 渲染顺序表只在游戏开局跑一次：所有需要建池的脚本 OnInit 只登记，FrontRoot 按层号逐层放行；
-- 每层计数器初值 = CHUNK_N，参与者建完调无参 NextLayer() 减 1，归零启动下一层。
local transientEvents = {}
local registry = {}
local renderBuckets = {} -- layer -> { { handle, key }, ... }
local ctlCache = {}      -- 外观 id -> CtlBake 烘出来的帧数据（一次烘焙，所有池位 / 四个地形块共用）
local renderStarted = false
local renderDone = false
local reloading = false     -- 换场景重载阶段（沿用渲染顺序表逐层重套贴图/帧数据，期间不触发地形 Fit）
local curLayer = 0
local layerRemain = 0
local buildingDyn = false   -- 当前是否轮到 FrontRoot 自己建动态坐骑层（MOUNT）
local buildingFront = false -- 当前是否轮到 FrontRoot 自己建前置静态层（HOUSE 等 frontLayer 实体）
local frontLayers = {}      -- layer -> true：该层的池由 FrontRoot 自己建（控件直属 FrontRoot，压在坐骑之上）

-- ===== 环境黑板②：场上实体激活数量 + 每种实体的跨块全局上限 =====
-- 口径 = 此刻真正在场且已激活的份数（含角色骑着的坐骑），不是对象池里建了几个控件。
local entityCount = {}  -- 实体种类标识 -> 当前激活份数
local entityCap = {}    -- 实体种类标识 -> 全局上限（nil = 不限）
local mountRidden = {}  -- 动态坐骑种类标识 -> 角色骑着的那一份是否已在这个计数里（0/1，对账用）
local charMountMask = 0 -- 角色本帧坐骑位掩码（由角色只读查询带回，用来对账"骑着的份还在场"）
local countLogTimer = 0 -- 计数快照日志计时（每 2 秒打一行，便于测试与调试）

-- ===== 动态坐骑直挂对象池（按注册的 isDynamic 管理器分池）=====
-- dynPools[i] = { id, handle, cfg, slots = { { visual, collider, active, body, halfW, halfH, offsetY, rotDeg, cx, cy } }, nextSpawnX, spawnIndex }
local dynPools = {}

-- ===== 前置静态池（房子等「画在最前」的固定实体：控件直属 FrontRoot，建在坐骑层之后）=====
-- frontPools[i] = { id, handle, cfg, slots = { { visual, view, active, owner, worldX, offsetY } }, built }
-- 为什么不在块里：块容器在编辑器里排在角色/坐骑之下，跨容器层级运行时改不了 ⇒ 只有直属 FrontRoot、
-- 且比坐骑池晚创建的控件才盖得住坐骑。owner = 申请它的块名（回绕时按块名清，池是多块共用的）。
local frontPools = {}

-- ===== 4 块调度与镜头状态 =====
local chunkW = 1600
local chunks = {}                                          -- { { ctl, fit, x0, fitted }, ... }
local surfaceOffset = T.surfaceOffset
local camScale = 1                                         -- FrontRoot 当前缩放（1 → CAM.minScale）
local camOffsetY = 0                                       -- FrontRoot 当前上移（0 → CAM.maxOffsetY）
local camOffsetX = 0                                       -- 开始页横向偏移（让角色与小屋居中；滑行时为 0）
local homeCam = true                                       -- 当前是否停留在开始页居中镜头
local homePanActive = false
local homePanT = 0
local homePanFromX = 0
local jumpCd = 0
local jumpHold = false                                     -- 本次跳跃是否还按着（松手 / 落地 / 重开清掉）
local jumpHoldT = 0                                        -- 按住已持续时长（秒）
local JUMP_HOLD_WINDOW = P.jumpHoldAccel / P.jumpHoldDecay -- 按住推力持续多久（秒）：加速度衰竭到 0 的时刻
local boostAccel = 0                                       -- 本帧落地奖励加速度（px/s²）
local boostT = 0                                           -- 落地奖励窗口剩余时长（秒）
local peakAltY = 0                                         -- 上次落地以来达到的最高离地高度（px，验收 / 调参用）
local charHandle = nil
local lastCharPoly = nil                                   -- 角色本帧 4 顶点 OBB（供动态坐骑 SAT 复用）

-- ===== 全局状态镜像（冻结 / 局内计时）=====
-- 所有权在上一层容器 WorldRoot 的 GlobalRoot.lua：暂停与时间会被无数系统依赖或修改，不能关在环境容器里。
-- 这里只做"每帧同步一次 + 对外转发"，冻结与计时的真相不在本脚本。
local globalHandle = nil
local gFrozen = true             -- 本帧冻结状态（开局冻结，UI 服务表是唯一解冻写者）
local gTimerMin, gTimerMs = 0, 0 -- 本帧局内计时

-- 上层全局脚本句柄：父容器上挂着 GlobalRoot，父脚本 OnInit 早于子脚本 ⇒ 取一次即可
local function getGlobal()
  if globalHandle == nil then globalHandle = WC.GetScript(script.object.parent, 'GlobalLayer/GlobalRoot') end
  return globalHandle
end

local function callGlobal(name, ...)
  return getGlobal():Invoke(name, ...)
end

-- 每帧开头同步一次：本帧所有判定与查询都读这份镜像，避免每处都跨脚本取值
local function syncGlobal()
  gFrozen, gTimerMin, gTimerMs = callGlobal('QueryGlobalState')
end

-- 取包含世界 x 的当前活跃地形块
local function findChunk(px)
  for i = 1, #chunks do
    local c = chunks[i]
    if px >= c.x0 and px < c.x0 + chunkW then return c end
  end
end

-- 惰性获取角色脚本句柄（同一容器上还有 PixelPlayer，所以必须按路径取，不能取 GetScripts()[1]）
local function getCharacter()
  if charHandle == nil then charHandle = WC.GetScript(script.object:GetChild('Character'), 'FrontLayer/Character') end
  return charHandle
end

-- 计算当前缩放镜头下的可视世界左右边界
local function getViewBounds()
  local charX = chunkW * T.playerAnchorX
  local frontX = charX * (1 - camScale) + camOffsetX
  local inv = 1 / math.max(camScale, 0.25)
  local viewLeft = scroll + (-chunkW * 0.5 - frontX) * inv - T.viewMarginLeft
  local viewRight = scroll + (chunkW * 0.5 - frontX) * inv + T.viewMarginRight
  return viewLeft, viewRight, frontX
end

-- 镜头更新：离地越高 FrontRoot 越缩小且越上移；同步补偿水平偏移，保证角色在屏幕里的 X 坐标恒定
-- 开始页到滑行位之间做平滑横向过渡（homePanTime 秒）。
local function updateCamera(dt)
  if homePanActive then
    homePanT = homePanT + dt
    local dur = CAM.homePanTime
    if dur <= 0 or homePanT >= dur then
      camOffsetX = 0
      homePanActive = false
    else
      local u = homePanT / dur
      local s = u * u * (3 - 2 * u)
      camOffsetX = homePanFromX * (1 - s)
    end
  elseif homeCam then
    camOffsetX = chunkW * CAM.homeOffsetX
  end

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
  -- 设 FrontRoot 锚点在画布中心：角色屏幕 X = frontX + charX * camScale = charX + camOffsetX
  script.object.anchoredPositionX = charX * (1 - camScale) + camOffsetX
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
    c.iceCtl.anchoredPositionX = c.ctl.anchoredPositionX
    c.iceCtl.anchoredPositionY = y
    if c.fit == nil then c.fit = WC.GetScript(c.ctl, 'FrontLayer/TerrainChunk') end
    if c.fitted then
      if c.x0 + chunkW < viewLeft then
        c.x0 = c.x0 + span
        c.fitted = false
        print(string.format('[FRONT] 回绕 -> x0=%d (scale=%.2f)', math.floor(c.x0), camScale))
      end
    else
      c.fit:Invoke('Fit', c.x0)
      c.fitted = true
    end
  end
end

-- ===== 转向 / 对齐度 / 唯一惩罚函数（角色与野生坐骑共用同一套，见 技术文档/角色运动与碰撞.md）=====
-- 铁律：全部减速只走 applyPenalty 一条路径；加速度只改速度长度、不改方向。

local function normDeg(d)
  d = d % 360
  if d > 180 then d = d - 360 end
  return d
end

-- 限幅转向：单帧最多转 step 度，不越过目标（偏差不足一个步长时直接到位）
local function turnToward(curDeg, targetDeg, step)
  local diff = normDeg(targetDeg - curDeg)
  if diff > step then diff = step elseif diff < -step then diff = -step end
  return normDeg(curDeg + diff)
end

-- 对齐度 0~1：朝向与合力方向夹角 0° → 1，180° → 0（点积线性映射，不判「是否头着地」）
local function alignOf(curDeg, forceDeg)
  return math.cos(math.rad(normDeg(curDeg - forceDeg))) * 0.5 + 0.5
end

-- 合力方向（只有环境主控能算）：云顶取水平方向 / 跳台取板面切线 / 贴地取坡向 / 空中取当前运动方向
local function forceDegOf(body, hitGround, hitRamp, satNx, satNy, px, hitCloud)
  if hitCloud then return 0 end
  if hitRamp then
    local tx, ty = satNy, -satNx
    if tx < 0.05 then tx, ty = 1, 0 end
    return math.deg(math.atan(ty, tx))
  end
  if hitGround then
    return -SlopeDegAt(px)
  end
  if body.vx * body.vx + body.vy * body.vy > 1 then
    return math.deg(math.atan(body.vy, body.vx))
  end
  return body.forceDeg
end

-- 唯一的碰撞惩罚：按强度等比缩短速度向量（方向不变），强度 1 → 归零
local function applyPenalty(body, strength)
  if strength <= 0 then return end
  local k = 1 - strength
  if k < 0 then k = 0 end
  body.vx, body.vy = body.vx * k, body.vy * k
end

-- 唯一的速度加减入口。fallThreshold 是「超速回落阈值」，只决定两件事：
--   ① 固有加速度到它就不再往上推（保持巡航）；② 速度高于它时按回落速率往下削。
-- 它绝不把速度截断到它上面：跳跃 / 落地奖励都能把速度顶过去，之后自然回落。
-- boost 是落地奖励加速度：不受阈值门控，与回落同时生效（净变化 = boost − 回落速率）。
local function pushSpeed(body, accel, boost, fallThreshold, dt)
  local sp = math.sqrt(body.vx * body.vx + body.vy * body.vy)
  local ux, uy = 1, 0
  if sp > 1e-6 then ux, uy = body.vx / sp, body.vy / sp end

  if accel ~= 0 and not (accel > 0 and sp >= fallThreshold) then
    local ns = sp + accel * dt
    if ns < 0 then ns = 0 end -- 最低速度 0：不做反向加速
    body.vx, body.vy = ux * ns, uy * ns
    sp = ns
  end

  if boost ~= 0 then
    local ns = sp + boost * dt
    if ns < 0 then ns = 0 end
    body.vx, body.vy = ux * ns, uy * ns
    sp = ns
  end

  if sp > fallThreshold then                          -- 超速（坐骑失效 / 落台 / 落地继承 / 落地奖励）：按回落速率慢慢削回阈值
    local ns = sp - P.overSpeedFallRate * dt
    if ns < fallThreshold then ns = fallThreshold end -- 只收敛到阈值，不做任何截断
    body.vx, body.vy = ux * ns, uy * ns
  end
end

-- ===== 统一物理步进函数（角色与所有动态野生坐骑共用）=====
-- body: { worldX, extraY, vx, vy, grounded, onRamp, onCloud, onCloudId, supportNx, supportNy, forceDeg, ignoreStatic }
-- motion: { accelX, boostAccel, fallThreshold, slopeBoost, gravity, sumAx, sumAy, dvx, dvy }
--   调用方负责「是否已对齐」的门控：未转正就把 accelX / slopeBoost 传 0
-- contact: { hitGround, hitRamp, satNx, satNy, rampTopOffsetY, cloudTopY, cloudId, rotDeg }（动态坐骑 ignoreStatic=true 时传 nil）
-- 返回 landed（本帧是否刚刚落地）, dx（本帧水平位移）, landSpeed（触地瞬间的速度长度）, landedOnCloud（是否落在云顶）
local function stepBody(body, dt, motion, contact)
  local landSpeed = 0
  local landedOnCloud = false
  local prevGrounded, prevOnRamp, prevOnCloud = body.grounded, body.onRamp, body.onCloud
  local prevOnCloudId = body.onCloudId
  local px = body.worldX
  local prevWorldY = HeightAt(px) + body.extraY
  local localSlopeDeg = SlopeDegAt(px)

  local hitGround, hitRamp, satNx, satNy, rampTopOffsetY, cloudTopY, cloudId
  if body.ignoreStatic then
    -- 动态坐骑：直接穿过所有固定实体，仅受地形重力与地表支撑力
    hitGround = body.extraY <= 0 and body.vy <= 0
    hitRamp = false
    satNx, satNy = SurfaceNormalAt(px)
    rampTopOffsetY = 0
    cloudTopY = nil
    cloudId = nil
  else
    hitGround = contact.hitGround
    hitRamp = contact.hitRamp
    satNx = contact.satNx
    satNy = contact.satNy
    rampTopOffsetY = contact.rampTopOffsetY
    cloudTopY = contact.cloudTopY
    cloudId = contact.cloudId
  end

  local accelX = motion.accelX
  if hitGround then
    accelX = accelX + motion.slopeBoost * math.sin(math.rad(localSlopeDeg))
  end

  body.vx = body.vx + motion.dvx
  body.vy = body.vy + motion.dvy

  local landed = false
  local inAirBranch = false
  local vyAfterGravity = 0
  if hitRamp and body.vy <= P.jumpImpulseVy * 0.5 then
    local tx, ty = satNy, -satNx
    if tx < 0.05 then tx, ty = 1, 0 end
    local tangentVy = body.vx * (ty / tx)
    if tangentVy > body.vy then body.vy = tangentVy end
    body.vy = body.vy + P.rampNormalBoost * dt
    body.extraY = math.max(body.extraY, rampTopOffsetY)
    body.grounded, body.onRamp, body.onCloud = true, true, false
    body.onCloudId = nil
    body.supportNx, body.supportNy = satNx, satNy
    if not prevOnRamp then
      print(string.format('[FRONT] 上跳台 x=%.0f vx=%.0f vy=%.0f', px, body.vx, body.vy))
    end
  elseif hitGround and body.vy <= 0 then
    if not prevGrounded then
      landed = true
      landSpeed = math.sqrt(body.vx * body.vx + body.vy * body.vy) -- 触地前速度：落地继承用
    end
    body.extraY, body.vy = 0, 0
    body.grounded, body.onRamp, body.onCloud = true, false, false
    body.onCloudId = nil
    body.supportNx, body.supportNy = SurfaceNormalAt(px)
  else
    if prevOnRamp then
      body.vx = body.vx + P.rampLaunchVx
      body.vy = math.max(body.vy, P.rampLaunchMinVy)
      print(string.format('[FRONT] 离跳台飞出 vx=%.0f vy=%.0f extraY=%.0f', body.vx, body.vy, body.extraY))
    end
    local grav = motion.gravity
    body.vy = body.vy + (grav + motion.sumAy) * dt
    body.extraY = body.extraY + body.vy * dt
    vyAfterGravity = body.vy
    inAirBranch = true
    body.onRamp = false
    body.onCloud = false
    body.onCloudId = nil
    body.supportNx, body.supportNy = 0, 0
    if body.extraY <= 0 and body.vy <= 0 then
      if not prevGrounded then
        landed = true
        landSpeed = math.sqrt(body.vx * body.vx + body.vy * body.vy) -- 触地前速度：落地继承用
      end
      body.extraY, body.vy = 0, 0
      body.grounded = true
      body.supportNx, body.supportNy = SurfaceNormalAt(px)
    else
      body.grounded = false
    end
  end

  -- 固有加速度：只改速度长度不改方向；到阈值即停；最低 0；超速按回落速率降回
  pushSpeed(body, accelX + motion.sumAx, motion.boostAccel, motion.fallThreshold, dt)

  local dx = body.vx * dt
  body.worldX = body.worldX + dx

  -- 云顶：单向平台。左右/下方不碰撞；只在「从上方越过云顶」且同时满足
  -- ① 下落竖直速度 ≤ 阈值 ② 角色朝向与云面夹角 ≤ 阈值 时踩住；否则直接穿过（零惩罚）。
  -- 已在云上则必须仍是同一朵云（cloudId == onCloudId）才贴回云顶；不因旁云云顶不同而吸附。
  if inAirBranch and cloudTopY ~= nil and cloudId ~= nil then
    local curWorldY = HeightAt(body.worldX) + body.extraY
    local tiltOk = math.abs(normDeg(contact.rotDeg)) <= CLOUD.landMaxTiltDeg
    local canStand = false
    if prevOnCloud and cloudId == prevOnCloudId and vyAfterGravity <= 0 then
      canStand = true
    elseif vyAfterGravity <= 0 and -vyAfterGravity <= CLOUD.landMaxVy and tiltOk
        and prevWorldY >= cloudTopY - 0.5 and curWorldY <= cloudTopY + 0.5 then
      canStand = true
    end
    if canStand then
      body.extraY = cloudTopY - HeightAt(body.worldX)
      body.vy = 0
      body.grounded, body.onRamp, body.onCloud = true, false, true
      body.onCloudId = cloudId
      body.supportNx, body.supportNy = 0, 1
      if not prevGrounded and not prevOnCloud then
        landed = true
        landedOnCloud = true
        landSpeed = math.sqrt(body.vx * body.vx + vyAfterGravity * vyAfterGravity)
      end
    end
  end

  body.forceDeg = forceDegOf(body, hitGround, hitRamp, satNx, satNy, px, body.onCloud)
  return landed, dx, landSpeed, landedOnCloud
end

-- 角色一帧物理步进（产出本帧世界基准 scroll / groundY / extraY 与角色 OBB）
local function stepPlayerPhysics(dt)
  local px = playerBody.worldX

  -- ① 角色物理快照：零 GC 多返回值
  local ch = getCharacter()
  local rotDeg, mountMask, p1x, p1y, p2x, p2y, p3x, p3y, p4x, p4y =
      ch.Invoke(ch, 'QueryCharacterPhysics')
  lastCharPoly = { p1x, p1y, p2x, p2y, p3x, p3y, p4x, p4y }
  charMountMask = mountMask -- 骑乘对账用：角色此刻骑着哪几种坐骑

  -- ② 活跃块 SAT：着地 / 跳台 / 支撑力方向 / 跳台面抬升 / 云顶世界高度与云标识
  local c = findChunk(px)
  local hitGround, hitRamp, satNx, satNy, rampTopOffsetY, cloudTopY, cloudId = c.fit:Invoke('CheckSAT',
    p1x, p1y, p2x, p2y, p3x, p3y, p4x, p4y, px, playerBody.extraY, playerBody.grounded, playerBody.onCloudId)

  -- ③ 汇总角色运动参数（使用骑乘加速度 rideAccelX，与野生巡航加速度分离）
  --    「未对齐合力方向前不加速」：判定只有这一处（比角色朝向与合力方向），角色自己只做限幅转向
  local mount = WC.GetBottomMount(mountMask)
  local accelX = 0
  local fallThreshold = mount and (mount.rideMaxSpeedX or mount.maxSpeedX) or P.baseMaxSpeedX
  local onCloudSupport = playerBody.onCloud and playerBody.onCloudId ~= nil and cloudId == playerBody.onCloudId
  local forceDeg = forceDegOf(playerBody, hitGround, hitRamp, satNx, satNy, px, onCloudSupport)
  local aligned = math.abs(normDeg(rotDeg - forceDeg)) <= P.alignTolDeg
  if aligned then
    accelX = P.baseAccelX + (mount and (mount.rideAccelX or mount.accelX) or 0)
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

  -- 按住跳跃：从起跳第一帧起叠一个递减的向上加速度，掉到 0 就停。
  -- 最高高度由衰竭自然推出（推力有限 ⇒ 高度有限），不另设速度 / 高度硬上限；只在上升段给推力。
  -- 判上升段要用「叠加本帧冲量之后」的竖直速度：起跳那一帧冲量还没进 body，vy 仍是 0。
  if jumpHold then
    if jumpHoldT >= JUMP_HOLD_WINDOW then
      jumpHold = false
      print(string.format('[FRONT] 按住推力衰竭到 0，离地=%.0f', playerBody.extraY))
    elseif playerBody.vy + dvy > 0 then
      sumAy = sumAy + (P.jumpHoldAccel - P.jumpHoldDecay * jumpHoldT)
    end
  end

  local landed, dx, landSpeed, landedOnCloud = stepBody(playerBody, dt, {
    accelX = accelX,
    boostAccel = boostAccel,
    fallThreshold = fallThreshold,
    slopeBoost = aligned and P.slopeBoost or 0,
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
    cloudTopY = cloudTopY,
    cloudId = cloudId,
    rotDeg = rotDeg,
  })
  scroll = scroll + dx
  if playerBody.extraY > peakAltY then peakAltY = playerBody.extraY end

  -- 距离分先结算，避免同帧落地提升的倍率把这一帧距离分也放大
  ApplyReward('distance')

  -- ④ 落地：先把速度方向转成坡向（继承空中速度），再按点积对齐度一次性削速
  --    只有落地这一下继承；之后由 pushSpeed 的超速回落慢慢降回阈值
  if landed then
    local sp = landSpeed * P.landingInheritScale
    playerBody.vx = sp
    playerBody.vy = 0
    local landForceDeg = landedOnCloud and 0 or forceDeg
    local align = alignOf(rotDeg, landForceDeg)
    local strength = (1 - align) * P.penaltyOnLand
    applyPenalty(playerBody, strength)
    -- ⑤ 落地加速度奖励：在继承速度之上再给一段短时加速度，与超速回落同时生效
    --    （净变化 = 奖励 − 回落）；按落地姿势打折 ⇒ 头着地奖励为 0，不会「摔得越狠被推得越猛」
    boostAccel = P.landingBoostAccel * align
    boostT = P.landingBoostTime
    jumpHold = false
    print(string.format(
      '[FRONT] 落地 rot=%.0f force=%.0f 对齐度=%.2f 惩罚=%.2f vx=%.0f 继承=%.0f 最高=%.0f 奖励=%.0f 窗口=%.2fs',
      normDeg(rotDeg), landForceDeg, align, strength, playerBody.vx, sp, peakAltY, boostAccel, boostT))
    peakAltY = 0
    local flips = ch:Invoke('OnLandingResult', 'land')
    ApplyReward('landing', flips)
  end

  tempAccels = {}
  tempImpulses = {}
  -- 落地奖励窗口倒计时：窗口结束后只剩超速回落
  if boostT > 0 then
    boostT = boostT - dt
    if boostT <= 0 then
      boostAccel = 0
      print(string.format('[FRONT] 落地奖励结束 vx=%.0f（之后按回落速率 %.0f/s 降回阈值）', playerBody.vx,
        P.overSpeedFallRate))
    end
  end
end

-- ===== 动态坐骑直挂 FrontRoot 对象池：建池 / 刷出 / 同步步进 / 出屏入池 / SAT 拾取 =====

-- 动态坐骑池位：每次调用建一个槽位（视觉容器 + 该外观的像素槽位），摊到多帧
local function ensureDynPoolSlots(pool)
  if pool.built then return end
  local cfg = pool.cfg
  local i = #pool.slots + 1
  if i > cfg.maxActive then
    pool.built = true
    return
  end
  local w, h = cfg.width, cfg.height
  local col = nil
  if cfg.hasCollider then col = game.InstantiateClientUIControl(TPL.Collider, script.object) end
  local vis, view
  local src = cfg.visual
  if src.kind == 'ctl' then
    -- 控件帧：第 1 帧模板的根直接当视觉池位；帧数据由本层开工时烘焙好的缓存给出
    vis = game.InstantiateClientUIControl(src.frames[1], script.object)
    vis:SetActive(true)
    vis:SetVisible(false)
    view = PixelView.newCtl(vis, ctlCache[cfg.id])
  else
    vis = game.InstantiateClientUIControl(TPL.Collider, script.object)
    vis:SetActive(true)
    vis.sizeDeltaX = w
    vis.sizeDeltaY = h
    vis:SetVisible(false)
    view = PixelView.new(vis, PixelDefs.get(src.anim), 0, -h * 0.5)
  end
  if col ~= nil then
    col:SetActive(true)
    col.sizeDeltaX = w
    col.sizeDeltaY = h
    col:SetVisible(false)
  end
  pool.slots[i] = {
    visual = vis,
    view = view,
    collider = col,
    active = false,
    halfW = w * 0.5,
    halfH = h * 0.5,
    offsetY = cfg.offsetY,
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
      forceDeg = 0,
      ignoreStatic = true,
    },
  }
end

local function recycleDynSlot(pool, slot, reason)
  slot.active = false
  slot.visual:SetVisible(false)
  if slot.collider ~= nil then slot.collider:SetVisible(false) end -- 无碰撞箱的品种没有碰撞槽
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
  local wild = cfg.wild
  local b = slot.body
  b.worldX = spawnX
  b.extraY = wild.initExtraY
  b.vx = wild.initVx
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

  slot.visual.anchoredPositionX = localX
  slot.visual.anchoredPositionY = localY
  slot.visual.localRotationZ = slot.rotDeg
  slot.visual:SetVisible(true)
  if slot.collider ~= nil then
    slot.collider.anchoredPositionX = localX
    slot.collider.anchoredPositionY = localY
    slot.collider.localRotationZ = slot.rotDeg
    slot.collider:SetVisible(true)
  end
  print(string.format('[DYN:%s] 刷出 x=%.0f vx=%.0f', pool.id, spawnX, b.vx))
  return true
end

-- 对账：角色骑着的坐骑仍算在场（骑走不减、被撞掉剥离才 −1）
-- 这一步让"骑乘计数"不依赖具体是哪条代码路径剥的坐骑（撞石头挡伤、未来其它原因都覆盖）
local function reconcileMounts()
  for i = 1, #dynPools do
    local pool = dynPools[i]
    local bit = pool.cfg.mountBit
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

-- 动态坐骑的像素槽位分帧建（独立一份预算，常量值与块内实体相同）
local function buildDynViews(budget)
  for pIdx = 1, #dynPools do
    local slots = dynPools[pIdx].slots
    for sIdx = 1, #slots do
      local v = slots[sIdx].view
      if v ~= nil and not v:builtAll() then
        local before = v.built
        v:step(budget)
        budget = budget - (v.built - before)
        if v:builtAll() then v:apply() end
        if budget <= 0 then return 0 end
      end
    end
  end
  return budget
end

-- 每帧在角色步进后同步更新所有动态坐骑：刷出 → 共用 stepBody 推进 → 贴合最新地形基准 → 出左屏入池 → SAT 拾取
local function stepDynamicEntities(dt)
  if #dynPools == 0 then return end
  local viewLeft, viewRight = getViewBounds()
  local baseY = -groundY - playerBody.extraY + surfaceOffset
  buildDynViews(T.viewSpawnBatch)

  -- 角色 OBB 水平包围（粗筛用，直接复用 FrontRoot 局部坐标）
  local poly = lastCharPoly
  local charCx, mnX, mxX = 0, poly[1], poly[1]
  for i = 1, 8, 2 do
    charCx = charCx + poly[i] * 0.25
    if poly[i] < mnX then mnX = poly[i] end
    if poly[i] > mxX then mxX = poly[i] end
  end
  local charHalfW = (mxX - mnX) * 0.5

  for pIdx = 1, #dynPools do
    local pool = dynPools[pIdx]
    ensureDynPoolSlots(pool)
    if pool.built then
      local cfg = pool.cfg
      local wild = cfg.wild
      local minSp = cfg.minSpacing
      local maxSp = cfg.maxSpacing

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
      --    野生坐骑与角色完全同源：限幅转向 + 对齐门槛（未转正不加速），上限取角色基础速 × 系数
      local wildMaxSp = P.baseMaxSpeedX * P.wildSpeedRatio
      local wildAccelX = wild.accelX
      local wildBoost = wild.slopeBoost
      local turnStep = P.turnDegPerSec * dt
      local motionGo = {
        accelX = wildAccelX,
        boostAccel = 0,
        fallThreshold = wildMaxSp,
        slopeBoost = wildBoost,
        gravity = wild.gravity,
        sumAx = 0,
        sumAy = 0,
        dvx = 0,
        dvy = 0,
      }
      local motionStop = {
        accelX = 0,
        boostAccel = 0,
        fallThreshold = wildMaxSp,
        slopeBoost = 0,
        gravity = wild.gravity,
        sumAx = 0,
        sumAy = 0,
        dvx = 0,
        dvy = 0,
      }
      for sIdx = 1, #pool.slots do
        local s = pool.slots[sIdx]
        if s.active then
          local b = s.body
          -- 自己的真实朝向：朝合力方向限幅转向，未对齐先不加速
          local bHitG = b.extraY <= 0 and b.vy <= 0
          local fDeg = forceDegOf(b, bHitG, false, b.supportNx, b.supportNy, b.worldX)
          s.rotDeg = turnToward(s.rotDeg, fDeg, turnStep)
          local aligned = math.abs(normDeg(fDeg - s.rotDeg)) <= P.alignTolDeg
          stepBody(b, dt, aligned and motionGo or motionStop, nil)
          if b.worldX < viewLeft - s.halfW * 2 then
            recycleDynSlot(pool, s, '出左屏')
          else
            local localX = b.worldX - scroll
            local localY = HeightAt(b.worldX) + b.extraY + s.offsetY + baseY
            local rotDeg = s.rotDeg -- 渲染直接用自己朝向，不再另算贴坡角
            s.cx, s.cy = localX, localY
            s.visual.anchoredPositionX = localX
            s.visual.anchoredPositionY = localY
            s.visual.localRotationZ = rotDeg
            s.view:update(dt) -- 控件帧单帧时第一行就返回（零写入）
            if s.collider ~= nil then
              s.collider.anchoredPositionX = localX
              s.collider.anchoredPositionY = localY
              s.collider.localRotationZ = rotDeg
            end

            -- 角色 vs 动态坐骑 SAT 碰撞（零坐标转换，同在 FrontRoot 局部系）
            if cfg.hasCollider
                and math.abs(charCx - localX) <= s.halfW + charHalfW then
              local obb = BuildOBB(localX, localY, s.halfW, s.halfH, rotDeg)
              if SatHit(poly, obb) then
                local hitX = b.worldX
                recycleDynSlot(pool, s, '被骑乘')
                pool.handle:Invoke('OnCollide',
                  script.object, s.visual, s.collider, { worldX = hitX }, localX, localY)
              end
            end
          end
        end
      end
    end
  end
end

-- ===== 前置静态池（房子等画在最前的固定实体）：建槽 / 摆位 / 每帧同步 =====

-- 前置池槽位：第 1 帧模板的根直接当视觉池位（控件帧，同动态坐骑池）；像素帧路径保留兼容。
-- 帧数据由本层开工时（bakeCtlLayer）烘好缓存在 ctlCache，这里按外观 id 取用。
local function ensureFrontPoolSlot(pool)
  if pool.built then return end
  local cfg = pool.cfg
  local i = #pool.slots + 1
  if i > cfg.maxActive then
    pool.built = true
    return
  end
  local vis, view
  local src = cfg.visual
  if src.kind == 'ctl' then
    vis = game.InstantiateClientUIControl(src.frames[1], script.object)
    vis:SetActive(true)
    vis:SetVisible(false)
    view = PixelView.newCtl(vis, ctlCache[cfg.id])
  else
    vis = game.InstantiateClientUIControl(TPL.Collider, script.object)
    vis:SetActive(true)
    vis.sizeDeltaX = cfg.width
    vis.sizeDeltaY = cfg.height
    vis:SetVisible(false)
    view = PixelView.new(vis, APPB[src.anim], 0, -cfg.height * 0.5)
  end
  local col = nil
  if cfg.hasCollider then
    col = game.InstantiateClientUIControl(TPL.Collider, script.object)
    col:SetActive(true)
    col.sizeDeltaX = cfg.width
    col.sizeDeltaY = cfg.height
    col:SetVisible(false)
  end
  pool.slots[i] = {
    visual = vis,
    view = view,
    collider = col,
    active = false,
    triggered = false,
    owner = nil,
    worldX = 0,
    offsetY = cfg.height * 0.5,
    halfW = cfg.width * 0.5,
    halfH = cfg.height * 0.5,
  }
end

-- 把槽位贴到当前滚动/镜头：与地形块同一帧写（世界 x 减 scroll；y 用同一份 baseY），高速滚动也不落后一帧
local function syncFrontSlot(pool, slot)
  local x = slot.worldX - scroll
  local y = HeightAt(slot.worldX) - groundY - playerBody.extraY + surfaceOffset + slot.offsetY
  local rot = pool.cfg.upright == true and 0 or -SlopeDegAt(slot.worldX)
  slot.visual.anchoredPositionX = x
  slot.visual.anchoredPositionY = y
  slot.visual.localRotationZ = rot
  if slot.collider ~= nil then
    slot.collider.anchoredPositionX = x
    slot.collider.anchoredPositionY = y
    slot.collider.localRotationZ = rot
  end
  return x, y, rot
end

-- 每帧同步全部在场的前置静态实体（数量很小：默认同屏最多 1 栋），并对带碰撞箱的做一次性触发判定
local function stepFrontEntities()
  local poly = lastCharPoly
  local charCx, mnX, mxX = 0, poly[1], poly[1]
  for i = 1, 8, 2 do
    charCx = charCx + poly[i] * 0.25
    if poly[i] < mnX then mnX = poly[i] end
    if poly[i] > mxX then mxX = poly[i] end
  end
  local charHalfW = (mxX - mnX) * 0.5
  for pIdx = 1, #frontPools do
    local pool = frontPools[pIdx]
    local slots = pool.slots
    for sIdx = 1, #slots do
      local slot = slots[sIdx]
      if slot.active then
        local localX, localY, rot = syncFrontSlot(pool, slot)
        if slot.collider ~= nil and not slot.triggered
            and math.abs(charCx - localX) <= slot.halfW + charHalfW then
          local obb = BuildOBB(localX, localY, slot.halfW, slot.halfH, rot)
          if SatHit(poly, obb) then
            slot.triggered = true -- 每栋房只触发一次（穿过期间不重复判定）
            pool.handle:Invoke('OnCollide', script.object, slot.visual, slot.collider, { worldX = slot.worldX },
              localX, localY)
          end
        end
      end
    end
  end
end

-- 前置静态实体：块决策时把世界 x 报过来（控件由本池持有，块内不建控件）；owner = 块名，回绕时按块名清
function PlaceFrontEntity(owner, id, worldX, offsetY)
  for i = 1, #frontPools do
    local pool = frontPools[i]
    if pool.id == id then
      for s = 1, #pool.slots do
        local slot = pool.slots[s]
        if not slot.active then
          slot.active, slot.owner, slot.triggered = true, owner, false
          slot.worldX, slot.offsetY = worldX, offsetY
          syncFrontSlot(pool, slot) -- 当场定位再显形：避免显形后隔一帧才归位
          slot.visual:SetVisible(true)
          print(string.format('[FRONT] 前置实体摆放 %s x=%.0f y=%.0f（块 %s）', id,
            slot.visual.anchoredPositionX, slot.visual.anchoredPositionY, owner))
          return true
        end
      end
      return false -- 槽位用完：调用方退还名额（槽位数与全场上限同值，正常不会撞）
    end
  end
  return false
end

-- 回绕清场：只清本块自己摆的那几份（池是多块共用的）
function ClearFrontEntity(owner, id)
  for i = 1, #frontPools do
    local pool = frontPools[i]
    if pool.id == id then
      for s = 1, #pool.slots do
        local slot = pool.slots[s]
        if slot.active and slot.owner == owner then
          slot.active, slot.owner, slot.triggered = false, nil, false
          slot.visual:SetVisible(false)
          print(string.format('[FRONT] 前置实体回收 %s（块 %s）', id, owner))
        end
      end
    end
  end
end

-- ===== 全局渲染顺序表推进（只在开局跑一次）=====

-- 控件帧：渲染表轮到某层时，把该层要用的控件帧动画各烘一次。
-- CtlBake 会临时实例化每帧模板、按控件名读 8 个字段、生成纯数字帧表，读完销毁临时控件；
-- 结果按外观 id 缓存在 FrontRoot，四个地形块与所有池位共用同一份（100 个特效实例也只烘一次）。
local function bakeCtlLayer(layer, force)
  for i = 1, #registry do
    local cfg = registry[i].config
    local src = cfg.visual
    if cfg.renderLayer == layer and src ~= nil and src.kind == 'ctl' and (force or ctlCache[cfg.id] == nil) then
      ctlCache[cfg.id] = CtlBake.bake(script.object, src, cfg.duration)
      print(string.format('[CTLBAKE] %s：%d 帧 → %d 槽位', tostring(cfg.id), #src.frames,
        ctlCache[cfg.id].slots))
    end
  end
end

-- 换场景重载时把 FrontRoot 自己持有的动态坐骑池/前置静态池重套新帧数据（不重建控件）
local function rebindPoolViews(pools)
  for pIdx = 1, #pools do
    local pool = pools[pIdx]
    local cfg = pool.cfg
    local src = cfg.visual
    for sIdx = 1, #pool.slots do
      local v = pool.slots[sIdx].view
      if v ~= nil then
        if src.kind == 'ctl' then
          v:rebindCtl(ctlCache[cfg.id])
        else
          v:rebindPixel(PixelDefs.get(src.anim))
        end
      end
    end
  end
end

-- 把雪崩控件摆到当前前沿世界坐标（贴该处地表高度，自动继承高空镜头缩放与上移）
local function placeAvalanche()
  if avalancheCtl == nil or avalancheCtl.alive == false then return end
  local AV = WC.Avalanche
  local localX = avalancheX - scroll
  local localY = HeightAt(avalancheX) + AV.offsetY - groundY - playerBody.extraY + surfaceOffset
  avalancheCtl.anchoredPositionX = localX
  avalancheCtl.anchoredPositionY = localY
end

local function publishAvalancheEvent(event, payload)
  local board = WC.GetScript(script.object.parent, 'GlobalLayer/GlobalEventBoard')
  if board ~= nil and board.Invoke ~= nil then
    board:Invoke('Publish', event, payload)
  end
end

local function resetAvalanche()
  local AV = WC.Avalanche
  local wasWarned = avalancheWarned
  avalancheX = playerBody.worldX - AV.startDistanceMeters * WC.Distance.pxPerMeter
  avalancheSpeed = AV.speed
  avalancheCaught = false
  avalancheWarned = false
  avalancheWarnTimer = 0
  if avalancheCtl ~= nil and avalancheCtl.alive ~= false then
    avalancheCtl:SetVisible(true)
    placeAvalanche()
  end
  if wasWarned then
    publishAvalancheEvent('avalanche_near', { level = 0, distance = AV.startDistanceMeters })
  end
end

local function stepAvalanche(dt)
  local AV = WC.Avalanche
  avalancheSpeed = avalancheSpeed + AV.accel * dt
  avalancheX = avalancheX + avalancheSpeed * dt
  placeAvalanche()
  if avalancheCaught then return end

  local distPx = playerBody.worldX - (avalancheX + AV.catchOffsetPx)
  if distPx <= 0 then
    avalancheCaught = true
    publishAvalancheEvent('avalanche_caught', { reason = 'avalanche', finalScore = rewardScore })
    return
  end

  local distMeters = distPx / WC.Distance.pxPerMeter
  local near = distMeters <= AV.warnDistanceMeters
  if near ~= avalancheWarned then
    avalancheWarned = near
    avalancheWarnTimer = 0
    publishAvalancheEvent('avalanche_near', { level = near and 1 or 0, distance = distMeters })
  elseif near then
    avalancheWarnTimer = avalancheWarnTimer + dt
    if avalancheWarnTimer >= AV.pollInterval then
      avalancheWarnTimer = 0
      publishAvalancheEvent('avalanche_near', { level = 1, distance = distMeters })
    end
  end
end

-- 消费瞬变事件通道：目前接收拾取金币
local function drainCoins()
  if #transientEvents == 0 then return end
  local events = transientEvents
  transientEvents = {}
  for i = 1, #events do
    local evt = events[i]
    if evt.type == 'pick_coin' then
      runCoins = runCoins + (evt.data or 1)
    end
  end
end

-- 启动下一层（跳过空桶）；建池与换场景重载共用同一张 renderBuckets 顺序表
local function startNextLayer()
  while curLayer < WC.RenderLayerCount do
    curLayer = curLayer + 1
    local bucket = renderBuckets[curLayer]
    if bucket ~= nil and #bucket > 0 then
      layerRemain = CHUNK_N
      bakeCtlLayer(curLayer, reloading) -- 控件帧动画在开建/重载这一层之前烘一次（阅后即焚），之后全池共用
      if reloading then
        print(string.format('[FRONT] 重载顺序表 → 启动第 %d 层（参与者 %d）', curLayer, #bucket))
        if curLayer == WC.RenderLayers.MOUNT then
          rebindPoolViews(dynPools)
          for _ = 1, CHUNK_N do NextLayer() end
        elseif frontLayers[curLayer] then
          rebindPoolViews(frontPools)
          for _ = 1, CHUNK_N do NextLayer() end
        elseif curLayer == WC.RenderLayers.AVALANCHE then
          if avalancheCtl ~= nil and avalancheCtl.alive ~= false then
            game.DestroyClientUIControl(avalancheCtl)
          end
          avalancheCtl = game.InstantiateClientUIControl(TPL.AvalancheArt, script.object)
          avalancheCtl:SetActive(true)
          resetAvalanche()
          for _ = 1, CHUNK_N do NextLayer() end
        else
          for i = 1, #bucket do
            local entry = bucket[i]
            entry.handle:Invoke('ReloadRenderPool', curLayer, entry.key)
          end
        end
      else
        print(string.format('[FRONT] 渲染顺序表 → 启动第 %d 层（参与者 %d）', curLayer, #bucket))
        if curLayer == WC.RenderLayers.MOUNT then
          buildingDyn = true
        elseif frontLayers[curLayer] then
          buildingFront = true
        elseif curLayer == WC.RenderLayers.AVALANCHE then
          avalancheCtl = game.InstantiateClientUIControl(TPL.AvalancheArt, script.object)
          avalancheCtl:SetActive(true)
          resetAvalanche()
          for _ = 1, CHUNK_N do NextLayer() end
        else
          for i = 1, #bucket do
            local entry = bucket[i]
            entry.handle:Invoke('BuildRenderPool', curLayer, entry.key)
          end
        end
      end
      return
    end
  end
  if reloading then
    reloading = false
    for i = 1, #chunks do
      chunks[i].fitted = false
    end
    print('[FRONT] 换场景重载顺序表完成，开始回填首屏')
    return
  end
  -- 所有层全部建完（只在开局触发一次）
  renderDone = true
  for i = 1, #chunks do
    local c = chunks[i]
    if c.fit == nil then c.fit = WC.GetScript(c.ctl, 'FrontLayer/TerrainChunk') end
    c.fit:Invoke('OnAllPoolsReady')
  end
  -- 建池完成只通知 UI 根；冻结开关由 UI 服务表统一写，游戏侧不再自己解冻。
  local uiCtl = script.object.parent and script.object.parent:GetChild('UIRoot') or nil
  local ui = uiCtl ~= nil and WC.GetScript(uiCtl, 'UIRoot') or nil
  if ui ~= nil then ui:Invoke('ReportPoolReady', 'world', 0) end
  print('[FRONT] 渲染顺序表全部建池完成，等待 UI 门闩')
end

-- 把本局随机种子与可选场景名广播到 4 个地形块与全部已注册实体管理器，避免各独立 Lua 沙箱分叉。
local function broadcastRunSeed(seed, sceneName)
  if sceneName ~= nil and sceneName ~= WC.ActiveScene then
    WC.SetScene(sceneName)
    T = WC.Terrain
    TPL = WC.Templates
  end
  for i = 1, #chunks do
    local c = chunks[i]
    if c.fit == nil then c.fit = WC.GetScript(c.ctl, 'FrontLayer/TerrainChunk') end
    if c.fit ~= nil then c.fit:Invoke('SetRunSeed', seed, sceneName) end
  end
  local sent = {}
  for i = 1, #registry do
    local h = registry[i].handle
    if h ~= nil and not sent[h] then
      sent[h] = true
      h:Invoke('SetRunSeed', seed, sceneName)
    end
  end
end

-- 第一帧 OnUpdate 时所有子脚本 OnInit 均已结束：把静态/动态 EntityMgr 汇总进对应层桶
local function finalizeRenderBuckets()
  for i = 1, #chunks do
    local c = chunks[i]
    if c.fit == nil then c.fit = WC.GetScript(c.ctl, 'FrontLayer/TerrainChunk') end
  end
  broadcastRunSeed(WC.RunSeed)
  local seenStaticLayer = {}
  for i = 1, #registry do
    local cfg = registry[i].config
    local layer = cfg.renderLayer
    if layer ~= nil then
      if cfg.isDynamic == true then
        if renderBuckets[layer] == nil then renderBuckets[layer] = {} end
        if #renderBuckets[layer] == 0 then
          renderBuckets[layer][1] = { handle = script, key = 'mount' }
        end
      elseif cfg.frontLayer == true then
        -- 前置静态层：池由 FrontRoot 自己建（控件直属 FrontRoot），块不参与
        if not frontLayers[layer] then
          frontLayers[layer] = true
          if renderBuckets[layer] == nil then renderBuckets[layer] = {} end
          renderBuckets[layer][1] = { handle = script, key = 'front' }
        end
      elseif not seenStaticLayer[layer] then
        seenStaticLayer[layer] = true
        if renderBuckets[layer] == nil then renderBuckets[layer] = {} end
        local bucket = renderBuckets[layer]
        for ci = 1, #chunks do
          bucket[#bucket + 1] = { handle = chunks[ci].fit, key = 'entity' }
        end
      end
    end
  end
  -- 雪崩层：无需外部 Mgr 容器，直挂 FrontRoot 最上层
  local avLayer = WC.RenderLayers.AVALANCHE
  if renderBuckets[avLayer] == nil then renderBuckets[avLayer] = {} end
  renderBuckets[avLayer][1] = { handle = script, key = 'avalanche' }
end

-- 动态坐骑层（MOUNT）分帧建池：全部槽位 + 像素槽位建满后连续调 CHUNK_N 次 NextLayer()
local function stepBuildDynPools()
  local allDone = true
  for pIdx = 1, #dynPools do
    local pool = dynPools[pIdx]
    ensureDynPoolSlots(pool)
    if not pool.built then allDone = false end
  end
  buildDynViews(T.viewSpawnBatch)
  if allDone then
    for pIdx = 1, #dynPools do
      local slots = dynPools[pIdx].slots
      for sIdx = 1, #slots do
        local v = slots[sIdx].view
        if v ~= nil and not v:builtAll() then
          allDone = false
          break
        end
      end
      if not allDone then break end
    end
  end
  if not allDone then return end
  buildingDyn = false
  for _ = 1, CHUNK_N do
    NextLayer()
  end
end

-- 前置静态层分帧建池：槽位（+ anim 路径的像素槽位）建满后连续调 CHUNK_N 次 NextLayer()
local function stepBuildFrontPools()
  local allDone = true
  local budget = T.viewSpawnBatch
  for pIdx = 1, #frontPools do
    local pool = frontPools[pIdx]
    ensureFrontPoolSlot(pool)
    if not pool.built then allDone = false end
    for sIdx = 1, #pool.slots do
      local v = pool.slots[sIdx].view
      if v ~= nil and not v:builtAll() then
        local before = v.built
        v:step(budget)
        budget = budget - (v.built - before)
        if v:builtAll() then v:apply() else allDone = false end
      end
    end
  end
  if budget <= 0 then return end
  if not allDone then return end
  buildingFront = false
  for _ = 1, CHUNK_N do
    NextLayer()
  end
end

function OnInit()
  script:EnableUpdate(true)
  -- 开局固定布局：用固定种子 + 首屏显式摆放（小屋 / 树），加载完就不再变化，点开始不重载。
  WC.UseOpeningSeed()
  chunkW = game.GetUICanvasSize()
  -- 里程缓坡窗口以跑图起点为原点，必须和路牌用同一个值（本脚本是独立沙箱，各设各的）
  WC.SetRunOrigin(chunkW * T.playerAnchorX)
  scroll = 0
  playerBody.worldX = chunkW * T.playerAnchorX
  -- 开局停留在开始页居中镜头（把左偏 25% 的角色与小屋移到屏幕正中）
  homeCam = true
  homePanActive = false
  camOffsetX = chunkW * CAM.homeOffsetX
  script.object.anchoredPositionX = camOffsetX
  for i = 1, CHUNK_N do
    local ctl = script.object:GetChild(T.chunks[i])
    ctl.sizeDeltaX = chunkW
    -- 起始覆盖画布中心两侧：x0 = -W, 0, W, 2W
    chunks[i] = {
      ctl = ctl,
      iceCtl = script.object:GetChild(T.iceChunks[i]),
      fit = nil,
      x0 = (i - 2) * chunkW,
      fitted = false,
    }
  end
  -- 开局不经过 ResetRunState，这里补一次计分基准初始化（否则距离分不会累计）。
  ApplyReward('run_start')
  runCoins = 0
  resetAvalanche()
end

function OnUpdate(dt)
  playerBody.worldX = scroll + chunkW * T.playerAnchorX
  syncGlobal() -- 冻结与计时取自上层的 GlobalRoot
  if not renderStarted then
    finalizeRenderBuckets()
    renderStarted = true
    startNextLayer()
  end
  if buildingDyn then
    stepBuildDynPools()
  end
  if buildingFront then
    stepBuildFrontPools()
  end
  if gFrozen then -- 冻结期间仍要定位 4 块并触发首次 Fit（建池与首填不能等解冻）
    groundY = HeightAt(playerBody.worldX)
    slopeDeg = SlopeDegAt(playerBody.worldX)
    if not reloading then placeChunks() end
    return
  end

  dt = math.min(dt, P.maxDt)
  -- 局内计时由 GlobalRoot 自己推进（时间不归环境容器，见 QueryGlobalState）
  jumpCd = math.max(0, jumpCd - dt)
  if jumpHold then jumpHoldT = jumpHoldT + dt end

  stepPlayerPhysics(dt)

  playerBody.worldX = scroll + chunkW * T.playerAnchorX
  groundY = HeightAt(playerBody.worldX)
  slopeDeg = SlopeDegAt(playerBody.worldX)
  altitude = playerBody.extraY > 0 and playerBody.extraY or 0
  updateCamera(dt)
  placeChunks()
  stepDynamicEntities(dt)
  stepFrontEntities()
  reconcileMounts()
  drainCoins()
  stepAvalanche(dt)

  countLogTimer = countLogTimer + dt
  if countLogTimer >= WC.Debug.countLogInterval then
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

-- 撞实体：施加唯一惩罚函数（强度取配置固定值，与朝向无关 —— 撞石头不能用点积，见 §三）
function ApplyCollisionPenalty()
  applyPenalty(playerBody, P.penaltyOnRock)
end

-- 实体管理器登记（重复 id 直接拒绝；isDynamic=true 分流进 FrontRoot 动态对象池）
function RegisterEntityManager(mgrHandle, config)
  local id = config.id
  for i = 1, #registry do
    if registry[i].id == id then
      print('[FRONT] 实体管理器重复登记：' .. tostring(id))
      return
    end
  end
  registry[#registry + 1] = { id = id, handle = mgrHandle, config = config }
  -- 数量黑板初始化：该种类从 0 起步；带 globalMax 的受跨块全局上限约束，没带的 = 不限
  entityCount[id] = 0
  entityCap[id] = config.globalMax
  if config.isDynamic == true then
    dynPools[#dynPools + 1] = {
      id = id,
      handle = mgrHandle,
      cfg = config,
      slots = {},
      built = false,
      nextSpawnX = config.firstSpawnX,
      spawnIndex = 0,
    }
    print(string.format('[FRONT] 登记动态实体池：%s (cap=%d)', tostring(id), config.maxActive))
  elseif config.frontLayer == true then
    frontPools[#frontPools + 1] = {
      id = id,
      handle = mgrHandle,
      cfg = config,
      slots = {},
      built = false,
    }
    print(string.format('[FRONT] 登记前置静态池：%s (槽位=%d)', tostring(id), config.maxActive))
  end
end

function GetEntityRegistry()
  return registry
end

-- 地形块建控件帧池位时来取本外观烘好的帧数据（一次烘焙、全员共用；不重复读模板）
function GetCtlAnim(id)
  return ctlCache[id]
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
-- 按 registry 遍历（实体管理器登记表，每个品种都在）：entityCount 只含记过账的、一局重置会清空，
-- entityCap 里 globalMax 为 nil 的品种又存不进表（Lua 的 nil 值等于键不存在），两者都会漏品种。
function QueryQuotas()
  local out = {}
  for i = 1, #registry do
    local id = registry[i].id
    local cap = registry[i].config.globalMax
    if cap == nil then
      out[id] = 1e9
    else
      local left = cap - (entityCount[id] or 0)
      out[id] = left > 0 and left or 0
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
  for i = 1, #list do
    local kind = list[i]
    local want = kind.n
    local id = kind.id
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
  for i = 1, #list do
    local kind = list[i]
    ReleaseEntity(kind.id, kind.n)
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

-- 登记渲染参与者（OnInit 里调用，按层号直接放进对应桶，不排序）
function RegisterRender(layer, handle, key)
  if renderBuckets[layer] == nil then renderBuckets[layer] = {} end
  local bucket = renderBuckets[layer]
  bucket[#bucket + 1] = { handle = handle, key = key }
end

-- 无参回调：当前层一名参与者建池/重载完成 → 计数器减 1，归零立刻启动下一层
function NextLayer()
  if renderDone and not reloading then return end
  layerRemain = layerRemain - 1
  if layerRemain > 0 then return end
  startNextLayer()
end

-- 玩家输入（同步 Invoke 分发）：未冻结 + 在地上 + 冷却结束 → 起跳
-- 按住：从起跳这一帧起叠一个递减的向上加速度（见 stepPlayerPhysics），松手即停
function OnPlayerInput(isPressed)
  if not isPressed then
    jumpHold = false -- 松手：后面的上升段不再给推力
    return
  end
  if gFrozen or not playerBody.grounded or jumpCd > 0 then return end
  jumpCd = P.jumpCooldown
  ApplyImpulse(0, P.jumpImpulseVy)
  jumpHold, jumpHoldT = true, 0 -- 只有真正起跳这一下才开；空中松手重按不重开（防连点刷高度）
  playerBody.grounded, playerBody.onRamp, playerBody.onCloud = false, false, false
  playerBody.onCloudId = nil
  playerBody.extraY = math.max(playerBody.extraY, P.groundLeaveTol + 2)
  print(string.format('[FRONT] 起跳 vx=%.0f vy+=%.0f（按住上限 +%.0f px/s²，%.2fs 衰竭到 0）', playerBody.vx,
    P.jumpImpulseVy, P.jumpHoldAccel, JUMP_HOLD_WINDOW))
end

-- 只读查询环境黑板（零表分配）
-- 冻结与计时是全局容器的状态，这里只回本帧镜像（签名与返回值个数保持不变，调用侧无需改动）
function QueryEnvState()
  return gFrozen, playerBody.grounded, slopeDeg, playerBody.vx, playerBody.vy, altitude, playerBody.onRamp, gTimerMin,
      gTimerMs, playerBody.forceDeg
end

-- 只读查询当前视野与速度（供地形块按速度与镜头缩放自适应计算每帧回填列数）
-- 返回：环境是否冻结, 角色当前水平速度, 视野左缘世界 x, 视野右缘世界 x, 当前缩放
function QueryFitBudget()
  local viewLeft, viewRight = getViewBounds()
  return gFrozen, playerBody.vx, viewLeft, viewRight, camScale
end

-- 设冻结：同时写全局容器与本帧镜像（真值以全局为准，下帧 syncGlobal 会覆盖本地）
function SetEnvFrozen(flag)
  callGlobal('SetFrozen', flag)
  gFrozen = flag and true or false
end

function ClearPlayerInput()
  jumpHold, jumpHoldT = false, 0
  local input = script.object.parent and script.object.parent:GetChild('InputLayer') or nil
  if input ~= nil then
    local handle = WC.GetScript(input, 'FrontLayer/InputDispatcher')
    if handle ~= nil then handle:Invoke('ClearPlayerInput') end
  end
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

-- 玩家 / 计分 / 计时的通用复位（地形与实体另行处理）
local function resetPlayerRunState(p)
  playerBody.worldX = scroll + chunkW * T.playerAnchorX
  playerBody.vx = p.initVx or P.initVx
  playerBody.vy = 0
  playerBody.extraY = 0
  playerBody.grounded, playerBody.onRamp, playerBody.onCloud = true, false, false
  playerBody.onCloudId = nil
  playerBody.supportNx, playerBody.supportNy = 0, 1
  playerBody.forceDeg = 0
  altitude = 0
  camScale, camOffsetY = 1, 0
  script.object.localScaleX = 1
  script.object.localScaleY = 1
  script.object.anchoredPositionX = 0
  script.object.anchoredPositionY = 0
  callGlobal('ResetClock')
  gTimerMin, gTimerMs = 0, 0
  jumpCd = 0
  jumpHold, jumpHoldT = false, 0
  boostAccel, boostT = 0, 0
  peakAltY = 0
  tempAccels = {}
  tempImpulses = {}
  transientEvents = {}
  for i = 1, #frontPools do
    local slots = frontPools[i].slots
    for s = 1, #slots do slots[s].triggered = false end
  end
  groundY = HeightAt(playerBody.worldX)
  slopeDeg = SlopeDegAt(playerBody.worldX)
  -- 角色自己的旋转 / 空翻 / 按住输入一起复位；环境侧只负责发起复位。
  local character = getCharacter()
  if character ~= nil then character:Invoke('ResetCharacter') end
  ApplyReward('run_start')
  runCoins = 0
  resetAvalanche()
end

-- 切换开始页居中镜头：enabled=true 居中小屋，false 移回滑行位；instant=true 跳过平滑过渡
function SetHomeCamera(enabled, instant)
  local charX = chunkW * T.playerAnchorX
  if enabled then
    homeCam = true
    homePanActive = false
    camOffsetX = chunkW * CAM.homeOffsetX
    script.object.anchoredPositionX = charX * (1 - camScale) + camOffsetX
    return
  end
  homeCam = false
  if instant or CAM.homePanTime <= 0 then
    homePanActive = false
    camOffsetX = 0
    script.object.anchoredPositionX = charX * (1 - camScale)
  else
    homePanFromX = camOffsetX
    homePanT = 0
    homePanActive = true
  end
end

-- 换种子 + 可选换场景 + 清场 + 四块重新回填（重开 / 回主页 / 死亡 / 换地图统一入口）
local function reloadWorld(seed, sceneName, params)
  local targetScene = sceneName or WC.ActiveScene
  local sceneChanged = targetScene ~= WC.ActiveScene
  -- 局种子与场景名广播到全部地形块与实体管理器（各自是独立沙箱，必须保持同一条地形曲线与材质）。
  broadcastRunSeed(seed, targetScene)
  local p = params or {}
  scroll = p.startScroll or 0
  entityCount = {} -- 数量黑板整表清零：新一局从 0 起算
  mountRidden = {}
  countLogTimer = 0
  resetPlayerRunState(p)
  SetHomeCamera(p.homeCam == true, true)
  for i = 1, #chunks do
    chunks[i].x0 = scroll + (i - 2) * chunkW
    chunks[i].fitted = false
    if chunks[i].fit == nil then chunks[i].fit = WC.GetScript(chunks[i].ctl, 'FrontLayer/TerrainChunk') end
    if p.runGen ~= nil and chunks[i].fit ~= nil then chunks[i].fit:Invoke('ResetFitProgress', p.runGen) end
  end
  for i = 1, #dynPools do
    local pool = dynPools[i]
    for s = 1, #pool.slots do
      recycleDynSlot(pool, pool.slots[s], nil)
    end
    pool.nextSpawnX = scroll + pool.cfg.firstSpawnX
    pool.spawnIndex = 0
  end
  -- 前置静态实体（房子）也清场：新一局的块会重新决策
  for i = 1, #frontPools do
    local pool = frontPools[i]
    for s = 1, #pool.slots do
      local slot = pool.slots[s]
      slot.active, slot.owner, slot.triggered = false, nil, false
      slot.visual:SetVisible(false)
    end
  end
  if sceneChanged then
    -- 场景变了：沿用同一张渲染顺序表按层重烘模板、给已有池位重套第 1 帧（不重建池）
    reloading = true
    curLayer = 0
    startNextLayer()
  else
    reloading = false
  end
end

-- 统一场景重载对外接口（重开 / 回主页 / 死亡 / 换地图共用）
function ReloadScene(params)
  local p = params or {}
  local seed = p.seedMode == 'opening' and WC.UseOpeningSeed() or WC.NextRunSeed()
  WC.OpeningLayout = true
  reloadWorld(seed, p.scene, p)
end

-- 死亡后重载地形：保留开局小屋，换随机种子生成小屋之后的地形
function ResetRunState(params)
  WC.OpeningLayout = true
  reloadWorld(WC.NextRunSeed(), nil, params)
end

-- 重开 / 回主页：回到开局固定场景（开局种子 + 滚动归零 ⇒ 小屋 / 树 / 角色都回到起点）
function ResetToOpening(params)
  reloadWorld(WC.UseOpeningSeed(), nil, params)
end

-- 临时死亡测试入口（模拟器验收用）：运行中按 X 触发一次 avalanche_caught。
function DebugTriggerDeath()
  if gFrozen then
    print('[DEBUG] 当前处于冻结/开始界面，忽略死亡测试')
    return
  end
  local board = WC.GetScript(script.object.parent, 'GlobalLayer/GlobalEventBoard')
  print('[DEBUG] 触发死亡测试 → avalanche_caught')
  board:Invoke('Publish', 'avalanche_caught', { reason = 'debug', finalScore = rewardScore })
end

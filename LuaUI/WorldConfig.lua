-- 公共配置与地形数学库（迁移原 Constant.lua）
-- 策划 / 美术可调常量集中放这里；地形高度与坡度查询为纯数学函数（严格单调下坡 + 坐标哈希确定性）。

local M = {}

-- ===== 控件模板索引（与模拟器存档 & 真机编辑器模板保持一致）=====
M.Templates = {
  Rect = 1073741852,     -- 地形列矩形（纯色 Image）
  BoxText = 1073741853,  -- 占位纯色矩形+居中文字（TextBox，角色 / 跳台 / 石头 / 企鹅 / 特效共用）
  Collider = 1073741854, -- 不可见碰撞箱占位（Image，透明不可见）
}

-- 兼容旧键名
M.RectTemplate = M.Templates.Rect

-- ===== 地形几何与分帧回填配置 =====
M.Terrain = {
  colWidth = 2,          -- 列宽（px，保持 2px 清晰度）
  colLen = 5000,         -- 列向下拉长长度（覆盖 58° 超级大下坡）
  spawnBatch = 16,       -- 建列池每帧批量（4 块并行）
  entitySpawnBatch = 8,  -- 建实体池每帧批量
  fitColBatch = 16,      -- 默认每帧回填列数兜底（16 列 = 32px 宽；仅主控未就绪时用）
  fitMinBatch = 10,      -- 最低每帧回填列数（平时就是它，10 列 = 20px 宽，单帧几乎无毛刺）
  fitMaxBatch = 120,     -- 最高每帧回填列数（余量不足 / 已进屏时的追赶档上限）
  fitBootBatch = 80,     -- 启动期冻结状态首填批量（冻结期玩家看不到毛刺，尽快就绪）
  fitLeadRatio = 0.5,    -- 目标提前量：屏幕右缘进入本块前（或本块露出过半前）即已完成大半，留出 0.5 块安全余量
  failWarn = 120,        -- 连续建控失败告警阈值
  chunks = { 'TerrainChunk1', 'TerrainChunk2', 'TerrainChunk3', 'TerrainChunk4' },
  playerAnchorX = -0.25, -- 玩家在画布水平锚点（左偏 25%，右侧留 75% 前瞻视野）
  surfaceOffset = 0,     -- 玩家脚下地表相对画布中心的垂直偏移
}

-- ===== 镜头随离地高度缩放与上移（作用在 FrontRoot 容器自身）=====
M.Camera = {
  minScale = 0.56,   -- 最高空最小缩放（1.0 → 0.56，缩小拉远视野）
  maxOffsetY = 155,  -- 最高空 FrontRoot 最大上移像素（角色往画面上方走）
  altStart = 25,     -- 开始触发拉远的离地高度阈值（px，小颠簸不抖镜头）
  altFull = 420,     -- 达到最大拉远/上移的离地高度（px）
  zoomOutLerp = 5.5, -- 飞高拉远插值速率（跟手）
  zoomInLerp = 3.2,  -- 下落回拉插值速率（柔和不突兀）
}

-- ===== 物理与手感参数（所有加速度统一走环境主控受力积分）=====
M.Physics = {
  gravity = -1650,        -- 重力加速度（px/s²，向下为负）
  baseAccelX = 110,       -- 固有前进水平加速度（px/s²）
  baseMinSpeedX = 320,    -- 最低巡航水平速度（px/s）
  baseMaxSpeedX = 620,    -- 无坐骑最高水平速度（px/s）
  slopeBoost = 420,       -- 陡坡重力沿切线额外推进系数
  groundDrag = 0.35,      -- 地面速度阻尼系数
  airDrag = 0.04,         -- 空中阻力系数
  jumpImpulseVy = 760,    -- 起跳瞬间等效速度增量（通过临时加速度 / dt 施加）
  jumpCooldown = 0.14,    -- 跳跃防连触冷却（秒）
  flipSpeedDeg = 460,     -- 空中按住时的后空翻角速度（度/秒，逆时针）
  crashAngleDeg = 105,    -- 落地时相对地表法线偏差超过此角度判摔倒（度）
  crashStunSec = 1.15,    -- 摔倒硬直基础时长（秒）
  crashTapReduce = 0.32,  -- 硬直期每次按下减少的硬直时长（秒）
  crashSpeedScale = 0.45, -- 摔倒瞬间水平速度衰减倍率
  flipBonusVx = 140,      -- 成功空翻落地奖励的水平加速增量（px/s）
  groundEnterTol = 10,    -- 进入着地的滞回容差（px）
  groundLeaveTol = 22,    -- 离开着地的滞回容差（px）
  rampNormalBoost = 520,  -- 跳台板面额外向上推升加速度（px/s²）
  rampLaunchVx = 110,     -- 滑离跳台末端时附带的小幅前冲速度（px/s）
  rampLaunchMinVy = 460,  -- 滑离跳台末端时的保底向上起飞速度（px/s）
  maxDt = 0.05,           -- 单帧最大步长钳制（防止切屏卡顿穿模）
}

-- ===== 坐骑层级表（位号从低位到高位排死，环境只取最靠前为 1 的最底层坐骑加成）=====
-- bitMask = 1 << (level - 1)
M.Mounts = {
  -- 预留：1=雪车, 2=老鹰, 3=雪人；本轮优先实现企鹅坐骑（占第 4 位）
  Penguin = {
    bit = 8, -- 位掩码 1<<3
    level = 4,
    name = '企鹅',
    rideAccelX = 180,    -- 角色骑乘企鹅时提供的额外固有前进加速度（px/s²）
    rideMaxSpeedX = 780, -- 角色骑乘企鹅时的最高水平速度（px/s）
    accelX = 180,        -- 兼容旧键名（等同 rideAccelX）
    maxSpeedX = 780,     -- 兼容旧键名（等同 rideMaxSpeedX）
    boxW = 92,           -- 骑企鹅时的角色碰撞箱宽（px）
    boxH = 68,           -- 骑企鹅时的角色碰撞箱高（px）
    bgColor = { 46, 125, 198, 255 },
    fontColor = { 255, 255, 255, 255 },
  },
}

-- 角色基础外观与碰撞箱尺寸
M.Character = {
  boxW = 72,
  boxH = 56,
  bgColor = { 250, 250, 250, 255 },
  fontColor = { 214, 72, 42, 255 },
  crashBgColor = { 230, 82, 72, 255 },
  crashFontColor = { 255, 255, 255, 255 },
}

-- 角色特效位掩码定义（本轮保留口子）
M.CharEffects = {
  BoostTrail = 1,
}

-- 实体管理器默认配置（单块容量 / 投放概率 / 跨块全局上限 / 间距 / 尺寸与占位配色）
-- 投放概率与全局上限都由策划调：概率决定"这一段地形要不要出"，上限决定"全场最多同时几份"。
M.Entities = {
  Ramp = {
    id = 'ramp',
    maxPerChunk = 3,
    globalMax = 3,       -- 跨全部地形块的全局上限（跳台；没写 = 不限）
    spawnChance = 1.0,   -- 投放概率：跳台是玩法必需，每块必出
    minSpacing = 520,
    width = 170,
    height = 34,
    tiltUpDeg = 24, -- 相对地表的上扬倾角（度）
    bgColor = { 245, 178, 42, 255 },
    fontColor = { 40, 28, 10, 255 },
  },
  Rock = {
    id = 'rock',
    maxPerChunk = 4,
    globalMax = 2,       -- 跨全部地形块的全局上限：全场同时最多 2 块石头
    spawnChance = 0.8,   -- 投放概率：本块有 80% 概率出石头（出几块再由生成函数按间距铺）
    minSpacing = 410,
    width = 64,
    height = 50,
    bgColor = { 120, 128, 138, 255 },
    fontColor = { 255, 255, 255, 255 },
  },
  Penguin = {
    id = 'penguin',
    isDynamic = true,  -- 动态实体：直挂 FrontRoot 对象池，与角色共用物理步进，穿过所有固定实体
    maxActive = 4,     -- 同屏动态池容量（出左屏自动隐藏入池）
    globalMax = 1,     -- 全局上限：全场同时只算 1 份（角色正骑着的也算这一份 ⇒ 踩着企鹅时不再刷野生企鹅）
    mountBit = 8,      -- 被骑乘时角色坐骑位掩码里的那一位（供环境主控对账"站着的那份还在场"）
    minSpacing = 1050, -- 野生企鹅刷出基础间隔（px）
    maxSpacing = 1650, -- 野生企鹅刷出最大间隔（px）
    firstSpawnX = 620, -- 开局第一只野生企鹅刷出位置（方便开局即可追上骑乘）
    width = 66,
    height = 54,
    wild = {            -- 地图上未被骑乘时的自主运动参数（比玩家慢，便于追上骑乘）
      initVx = 170,     -- 刷出初速（px/s）
      accelX = 55,      -- 野生巡航固有加速度（px/s²）
      minSpeedX = 150,  -- 野生最低巡航速（px/s）
      maxSpeedX = 240,  -- 野生最高巡航速（px/s）
      slopeBoost = 160, -- 野生下坡切线加速系数
      gravity = -1650,  -- 重力（飞行坐骑可设 0）
    },
    bgColor = { 52, 152, 219, 255 },
    fontColor = { 255, 255, 255, 255 },
  },
  RockFx = {
    id = 'rock_fx',
    maxPerChunk = 1, -- 一次性特效单块容量 = 1
    duration = 0.45,
    width = 96,
    height = 52,
    bgColor = { 242, 118, 56, 235 },
    fontColor = { 255, 255, 255, 255 },
  },
  -- 压力测试实体：同一份脚本可挂 N 个容器（各自容器名 Mgr_Stress1..N），用于测"最多同时承载多少种实体"。
  -- 它不走地形生成，只在每块地形上摆一个占位块，纯粹用来压"投放决策 + 生成函数"这条链的吞吐。
  Stress = {
    id = 'stress',
    maxPerChunk = 1,
    globalMax = 2,       -- 每种 stress 实体全场最多 2 份（压力测试里断言上限是否被正确限制）
    spawnChance = 0.6,   -- 投放概率（用来同时测"概率是否生效、数量是否达 0"）
    minSpacing = 400,
    width = 56,
    height = 46,
    bgColor = { 140, 110, 200, 255 },
    fontColor = { 255, 255, 255, 255 },
  },
}

-- ===== 调试开关 =====
M.Debug = {
  countVerbose = false, -- true = 每次占用/归还名额都打一行日志（压测时刷屏，平时关）
}

-- 预期建池报齐数量（4 个地形块 + 1 个角色本体）
M.ReadyTargetCount = 5

-- ===== 地形高度函数 h(x)：随机参数化样条原型段库 + Catmull-Rom 插值 =====
local STEP = 40

local PROTOS = {
  { 'super_drop', 1300, 1900, 0.28, {
    { 0.22, 8,  14 },
    { 0.56, 52, 58 },
    { 0.80, 48, 55 },
    { 1.00, 18, 24 },
  } },
  { 'cruise', 1100, 1700, 0.26, {
    { 0.30, 18, 25 },
    { 0.75, 20, 27 },
    { 1.00, 16, 22 },
  } },
  { 'crest_drop', 1200, 1800, 0.20, {
    { 0.28, 4,  9 },
    { 0.62, 46, 54 },
    { 0.85, 34, 42 },
    { 1.00, 16, 22 },
  } },
  { 'bowl', 1100, 1600, 0.14, {
    { 0.30, 36, 44 },
    { 0.68, 4,  9 },
    { 1.00, 18, 24 },
  } },
  { 'shelf', 750, 1200, 0.12, {
    { 0.25, 5,  10 },
    { 0.75, 6,  11 },
    { 1.00, 16, 22 },
  } },
}

local W_ALL = 0
for n = 1, #PROTOS do
  W_ALL = W_ALL + PROTOS[n][4]
end

-- 滑动窗口环形缓存：固定容量覆盖约 40,000px（> 25 屏），超长局内存恒定不膨胀
local CTRL_CAP = 1024 -- 1024 * 40px = 40,960px 环形控制点缓存
local SEG_CAP = 48    -- 48 * ~1300px ≈ 62,400px 环形段落缓存

local ctrlRing = {}
local ctrlMinK, ctrlMaxK = 1, 1
local ctrlLastH = 0
ctrlRing[1] = 0

local segRing = {}
local segHead, segTail = 1, 0
local segEndX = 0
local segIdx = 0

local function resetTerrainCache()
  ctrlRing = {}
  ctrlRing[1] = 0
  ctrlMinK, ctrlMaxK = 1, 1
  ctrlLastH = 0
  segRing = {}
  segHead, segTail = 1, 0
  segEndX = 0
  segIdx = 0
end

local function frac(v)
  return v - math.floor(v)
end

-- 确定性坐标哈希（纯函数，全模块复用）
function M.Hash(x, salt)
  return frac(math.sin(x * 12.9898 + (salt or 1) * 78.233) * 43758.5453)
end

local function pickProto(r, prevName)
  local wSum = W_ALL
  for n = 1, #PROTOS do
    if PROTOS[n][1] == prevName then
      wSum = wSum - PROTOS[n][4]
      break
    end
  end
  local acc = 0
  local last = PROTOS[1]
  for n = 1, #PROTOS do
    local p = PROTOS[n]
    if p[1] ~= prevName then
      last = p
      acc = acc + p[4] / wSum
      if r < acc then return p end
    end
  end
  return last
end

local function getSeg(idx)
  return segRing[((idx - 1) % SEG_CAP) + 1]
end

local function ensureSeg(x)
  -- 若发生重开一局（查询的 x 远早于环形窗口最旧段落），直接复位缓存从起点重算
  if segTail >= segHead then
    local oldest = getSeg(segHead)
    if oldest ~= nil and x < oldest.x0 then
      resetTerrainCache()
    end
  end
  while segEndX <= x do
    segIdx = segIdx + 1
    local i = segIdx
    local prevSeg = segTail >= segHead and getSeg(segTail) or nil
    local prevDeg = prevSeg and prevSeg.ds[#prevSeg.ds] or 0
    local proto = pickProto(M.Hash(i, 1), prevSeg and prevSeg.k or '')
    local L = proto[2] + M.Hash(i, 2) * (proto[3] - proto[2])
    local pts = proto[5]
    local ts = { 0 }
    local ds = { prevDeg }
    for m = 1, #pts do
      ts[m + 1] = pts[m][1]
      ds[m + 1] = pts[m][2] + M.Hash(i, 10 + m) * (pts[m][3] - pts[m][2])
    end
    segTail = i
    segRing[((i - 1) % SEG_CAP) + 1] = { x0 = segEndX, L = L, k = proto[1], ts = ts, ds = ds }
    if segTail - segHead + 1 > SEG_CAP then
      segHead = segTail - SEG_CAP + 1
    end
    segEndX = segEndX + L
  end
end

-- 二分查找（O(log N)）：无论当前缓存多少段，或重开后回查起点，均最多 ~6 次比较直接命中
local function segAt(x)
  ensureSeg(x)
  local lo, hi = segHead, segTail
  local ans = lo
  while lo <= hi do
    local mid = math.floor((lo + hi) * 0.5)
    local sg = getSeg(mid)
    if sg.x0 <= x then
      ans = mid
      lo = mid + 1
    else
      hi = mid - 1
    end
  end
  return getSeg(ans)
end

-- 查询 x 处地表下坡角（度，正值 = 向下倾斜，0 = 水平）
function M.SlopeDegAt(x)
  if x <= 0 then return 0 end
  local sg = segAt(x)
  local t = (x - sg.x0) / sg.L
  if t <= 0 then return sg.ds[1] end
  local ts, ds = sg.ts, sg.ds
  for m = 1, #ts - 1 do
    if t <= ts[m + 1] then
      local u = (t - ts[m]) / (ts[m + 1] - ts[m])
      local su = u * u * (3 - 2 * u)
      return ds[m] + (ds[m + 1] - ds[m]) * su
    end
  end
  return ds[#ds]
end

-- 查询 x 处地表切线斜率 dh/dx（<= 0）
function M.SlopeAt(x)
  return -math.tan(math.rad(M.SlopeDegAt(x)))
end

-- 查询 x 处地表法线单位向量（向上偏右）
function M.SurfaceNormalAt(x)
  local rad = math.rad(M.SlopeDegAt(x))
  return math.sin(rad), math.cos(rad)
end

local function pushPoint()
  local i = ctrlMaxK
  local rad = math.rad(M.SlopeDegAt((i - 1) * STEP + STEP * 0.5))
  local nextH = ctrlLastH - math.tan(rad) * STEP
  ctrlMaxK = i + 1
  ctrlLastH = nextH
  ctrlRing[((ctrlMaxK - 1) % CTRL_CAP) + 1] = nextH
  if ctrlMaxK - ctrlMinK + 1 > CTRL_CAP then
    ctrlMinK = ctrlMaxK - CTRL_CAP + 1
  end
end

local function ensureCtrl(minNeeded, maxNeeded)
  -- 重开一局或回查窗口外旧控制点时自动复位从头推进
  if minNeeded < ctrlMinK then
    resetTerrainCache()
  end
  while ctrlMaxK < maxNeeded do
    pushPoint()
  end
end

local function getCtrl(k)
  return ctrlRing[((k - 1) % CTRL_CAP) + 1]
end

-- 重置地形缓存（供重开一局显式调用，避免跨局残留旧窗口）
function M.ResetTerrainCache()
  resetTerrainCache()
end

-- 查询 x 处世界绝对高度 h(x)（向下为负；x <= 0 恒为 0）
function M.HeightAt(x)
  if x <= 0 then return 0 end
  local fi = x / STEP
  local n = math.floor(fi)
  local t = fi - n
  local k = n + 1
  local k0 = k > 1 and k - 1 or 1
  ensureCtrl(k0, k + 2)
  local p0 = getCtrl(k0)
  local p1 = getCtrl(k)
  local p2 = getCtrl(k + 1)
  local p3 = getCtrl(k + 2)
  local t2 = t * t
  local t3 = t2 * t
  return 0.5 * (2 * p1 + (-p0 + p2) * t
    + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2
    + (-p0 + 3 * p1 - 3 * p2 + p3) * t3)
end

-- 根据坐骑位掩码取最靠前（最低位）坐骑配置
function M.GetBottomMount(mountMask)
  if not mountMask or mountMask == 0 then return nil end
  -- 按 level 从小到大顺序检查
  if (mountMask % (M.Mounts.Penguin.bit * 2)) >= M.Mounts.Penguin.bit then
    return M.Mounts.Penguin
  end
  return nil
end

-- ===== 共用 2D SAT 碰撞数学工具（TerrainChunk 与 FrontRoot 共用，零重复）=====

local function projRange(p, nx, ny)
  local d = p[1] * nx + p[2] * ny
  local mn, mx = d, d
  for i = 3, 8, 2 do
    d = p[i] * nx + p[i + 1] * ny
    if d < mn then mn = d elseif d > mx then mx = d end
  end
  return mn, mx
end

-- 标准 2D SAT：两凸四边形（平铺 8 个数 {x1,y1,...,x4,y4}）是否相交
function M.SatHit(a, b)
  for k = 1, 2 do
    local p = k == 1 and a or b
    for i = 1, 7, 2 do
      local j = i + 2
      if j > 8 then j = 1 end
      local nx = -(p[j + 1] - p[i + 1])
      local ny = p[j] - p[i]
      if nx ~= 0 or ny ~= 0 then
        local a1, a2 = projRange(a, nx, ny)
        local b1, b2 = projRange(b, nx, ny)
        if a2 < b1 or b2 < a1 then return false end
      end
    end
  end
  return true
end

-- 构建旋转矩形 OBB 的 4 顶点平铺表（逆时针为正，y 向上）
function M.BuildOBB(cx, cy, halfW, halfH, rotDeg)
  local rad = math.rad(rotDeg or 0)
  local co, si = math.cos(rad), math.sin(rad)
  return {
    cx - halfW * co + halfH * si, cy - halfW * si - halfH * co,
    cx + halfW * co + halfH * si, cy + halfW * si - halfH * co,
    cx + halfW * co - halfH * si, cy + halfW * si + halfH * co,
    cx - halfW * co - halfH * si, cy - halfW * si + halfH * co,
  }, co, si
end

return M

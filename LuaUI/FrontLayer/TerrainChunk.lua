-- 地形块（管理层）：同一脚本映射挂在 TerrainChunk1/2/3 上，各自独立沙箱。
-- 逐列轴向矩形逼近地表：列的 x / 宽 / 矩形长度建池时定死，Fit 只写 anchoredPositionY。
-- 列的 y 存世界绝对高度 h(x)（向下为负），pivot 取顶边、矩形一律向下拉 len 像素 ⇒ 屏幕 y = 块 y + h(x)。
-- ⚠️ Fit 必须是裸全局函数 —— Invoke 按函数名查找，写成 local 找不到。

local CONST = {
  RectTemplate = 1073741852 -- 控件模板索引ID（编辑器上显示的「索引」）
}
local constOk, constFile = pcall(require, 'Constant')
if constOk and type(constFile) == 'table' then
  for k, v in pairs(constFile) do CONST[k] = v end
end

local CFG = {
  col = 2,            -- 列宽（世界像素）= 拟合粒度
  batch = 8,          -- 建池速度（个/帧；三块并行 ⇒ 24/帧 ≈ 2~4ms）
  failWarn = 120,     -- 连续建控失败多少帧后报一次（索引 / 父节点错了会一直失败）
  len = 2000          -- 列矩形向下拉的长度（只求盖住屏幕下沿，与成本无关）
}

-- ===== 地形高度函数 h(x)：分段累积下降 + Catmull-Rom 插值 =====
-- ⚠️ 本段与 FrontRoot.lua / TerrainChunk.lua 中的同名实现必须逐字一致（离线脚本会逐点比对）
-- 数学结构参考 gromdimon/floatation：每段按 tan(坡度)*段长 累积下降，坡度定期重掷并做一阶低通；
-- 控制点之间用 Catmull-Rom 插值 ⇒ 坡度连续、可任意点求值（回填是随机访问，不能从 0 一步步推）。
local STEP = 40 -- 段长（世界 px）
local GRADES = {
  flat = 7.5,                     -- 平地坡度（度）
  normalMin = 12, normalMax = 18, -- 普通坡度范围（度）
  steep = 22,                     -- 陡坡坡度（度；23° 时插值后的单列台阶会略超 0.85px）
  flatChance = 0.15,              -- 重掷时出平地的概率
  steepChance = 0.17,             -- 重掷时出陡坡的概率
  holdMin = 5, holdMax = 14,      -- 坡度保持多少段后才重掷
  smooth = 0.22                   -- 坡度一阶低通系数（避免坡度折角）
}

local ctrl = { 0 } -- 控制点高度 ctrl[k] = -Σdrop[1..k-1]（1 基；ctrl[1]=0 对应 x=0）
local grades = {}  -- 每段平滑后的坡度（弧度）
local gState = { grade = 15, target = 15, hold = 9 }

local function frac(v)
  return v - math.floor(v)
end

-- 确定性伪随机：同一段号永远同值（纯函数，不用 math.random 序列）
local function rnd(i, salt)
  return frac(math.sin(i * 12.9898 + salt * 78.233) * 43758.5453)
end

-- 惰性扩展一个控制点（控制点只增不减 ⇒ 任意 x 都能随机访问）
local function pushPoint()
  local i = #grades + 1
  gState.hold = gState.hold - 1
  if gState.hold <= 0 then
    gState.hold = GRADES.holdMin + math.floor(rnd(i, 1) * (GRADES.holdMax - GRADES.holdMin + 1))
    local r = rnd(i, 2)
    if r < GRADES.flatChance then
      gState.target = GRADES.flat
    elseif r < GRADES.flatChance + GRADES.steepChance then
      gState.target = GRADES.steep
    else
      gState.target = GRADES.normalMin + rnd(i, 3) * (GRADES.normalMax - GRADES.normalMin)
    end
  end
  gState.grade = gState.grade + (gState.target - gState.grade) * GRADES.smooth
  local rad = math.rad(gState.grade)
  grades[i] = rad
  ctrl[i + 1] = ctrl[i] - math.tan(rad) * STEP
end

local function ensureCtrl(k)
  while #ctrl < k do
    pushPoint()
  end
end

-- h(x)：世界绝对高度（向下为负）；x ≤ 0 为起点前的平台
local function H(x)
  if x <= 0 then return 0 end
  local fi = x / STEP
  local n = math.floor(fi)
  local t = fi - n
  local k = n + 1
  ensureCtrl(k + 2)
  local p0 = ctrl[k > 1 and k - 1 or 1]
  local p1 = ctrl[k]
  local p2 = ctrl[k + 1]
  local p3 = ctrl[k + 2]
  local t2 = t * t
  local t3 = t2 * t
  return 0.5 * (2 * p1 + (-p0 + p2) * t
    + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2
    + (-p0 + 3 * p1 - 3 * p2 + p3) * t3)
end

local pool = {}    -- 列矩形句柄，下标 = 列序号
local capacity = 0 -- 列数
local left = -800
local spawnCursor = 0
local failStreak = 0
local ready, pendingX0 = false, nil
local OFFSCREEN = 1e6 -- 建池期列的临时 y：远在画外（高度已拉满，但看不见）

local function setupColumn(c, i)
  c:SetActive(true)
  c:SetPivot(0.5, 1)              -- 顶边：anchoredPositionY 就是地表高度
  c.sizeDeltaX = CFG.col + 0.5    -- 多 0.5px 防列间缝
  c.sizeDeltaY = CFG.len          -- 一律向下拉固定长度（建池时就定死）
  c.anchoredPositionX = left + (i - 0.5) * CFG.col
  c.anchoredPositionY = OFFSCREEN -- 首次回填前放到画外，避免整块方块贴在原点
  c:SetVisible(true)
end

local function fitNow(x0)
  local t0 = os.clock()
  local col = CFG.col
  for i = 1, capacity do
    pool[i].anchoredPositionY = H(x0 + (i - 0.5) * col) -- 每列只写 1 个字段
  end
  print(string.format('[TERRAIN] Fit x0=%d 列=%d %.2fms',
    math.floor(x0), capacity, (os.clock() - t0) * 1000))
end

local function spawnBatch()
  local spawned = 0
  while spawnCursor < capacity and spawned < CFG.batch do
    local ok, c = pcall(game.InstantiateClientUIControl, CONST.RectTemplate, script.object)
    if not ok or c == nil then -- 控件创建期会被拒，下一帧再试
      failStreak = failStreak + 1
      if failStreak == CFG.failWarn then
        print(string.format('[TERRAIN] 建控连续失败 %d 次（模板索引 %d，已建 %d/%d）',
          failStreak, CONST.RectTemplate, spawnCursor, capacity))
      end
      return
    end
    failStreak = 0
    spawnCursor = spawnCursor + 1
    pool[spawnCursor] = c
    setupColumn(c, spawnCursor)
    spawned = spawned + 1
  end
  if spawnCursor < capacity then return end
  ready = true
  script:EnableUpdate(false)
  if pendingX0 ~= nil then
    local x0 = pendingX0
    pendingX0 = nil
    fitNow(x0)
  end
end

-- 回填：x0 = 本块左边缘的世界 x；建池未完成时先记下，建满后自动补
function Fit(x0)
  if ready then
    fitNow(x0)
  else
    pendingX0 = x0
  end
end

function OnInit()
  local ok, w, h = pcall(game.GetUICanvasSize)
  local canvasW = 1600
  if ok and type(w) == 'number' and w > 0 then canvasW = w end

  -- 块宽 = 画布宽（FrontRoot 也按画布宽写 sizeDeltaX，两边一致）
  left = -canvasW * 0.5

  capacity = math.ceil(canvasW / CFG.col)
  spawnCursor = 0
  failStreak = 0
  ready = false
  script:EnableUpdate(true)
end

function OnUpdate(dt)
  if ready then return end
  spawnBatch()
end

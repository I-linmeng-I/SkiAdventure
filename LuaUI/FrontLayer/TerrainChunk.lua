-- 地形块（管理层）：同一脚本映射挂在 TerrainChunk1/2/3 上，各自独立沙箱。
-- 逐列轴向矩形逼近地表：列的 x / 宽 / 底边建池时定死，Fit 只写 sizeDeltaY。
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
  surfaceBase = 0.10, -- 地表基准高度（占画布高，容器中心起算）
  bottom = -0.50      -- 矩形底边（占画布高，即画布底）
}

-- 叠加正弦：同一世界 x 永远同一高度，不需要随机数
local WAVES = {
  { a = 0.100, f = 0.0031, p = 0.0 },
  { a = 0.050, f = 0.0094, p = 1.7 },
  { a = 0.021, f = 0.0240, p = 4.1 }
}

local waves = {}   -- { amp(px), f, p }
local pool = {}    -- 列矩形句柄，下标 = 列序号
local capacity = 0 -- 列数
local left, baseY, surfaceBase = -800, -450, 90
local spawnCursor = 0
local failStreak = 0
local ready, pendingX0 = false, nil

local function surfaceY(wx)
  local y = surfaceBase
  for i = 1, #waves do
    local w = waves[i]
    y = y + w.amp * math.sin(wx * w.f + w.p)
  end
  return y
end

local function setupColumn(c, i)
  c:SetActive(true)
  c:SetPivot(0.5, 0)
  c.sizeDeltaX = CFG.col + 0.5 -- 多 0.5px 防列间缝
  c.sizeDeltaY = 0             -- Fit 前高度为 0（不可见）
  c.anchoredPositionX = left + (i - 0.5) * CFG.col
  c.anchoredPositionY = baseY
  c:SetVisible(true)
end

local function fitNow(x0)
  local t0 = os.clock()
  local col = CFG.col
  for i = 1, capacity do
    pool[i].sizeDeltaY = surfaceY(x0 + (i - 0.5) * col) - baseY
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
  local canvasW, canvasH = 1600, 900
  if ok and type(w) == 'number' and w > 0 and type(h) == 'number' and h > 0 then
    canvasW, canvasH = w, h
  end

  -- 块宽 = 画布宽（TerrainRoot 也按画布宽写 sizeDeltaX，两边一致）
  left = -canvasW * 0.5
  baseY = canvasH * CFG.bottom
  surfaceBase = canvasH * CFG.surfaceBase
  waves = {}
  for i = 1, #WAVES do
    waves[i] = { amp = canvasH * WAVES[i].a, f = WAVES[i].f, p = WAVES[i].p }
  end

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

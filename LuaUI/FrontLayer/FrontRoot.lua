-- 地形编排（挂在 FrontRoot 容器上）：FrontRoot 永不移动，由 3 个地形块容器反向滚动。
-- 每帧给 3 个块容器各写 x / y（共 6 个字段）：x 向左、y 向上（-h(scroll)）⇒ 画面往左上滚；
-- 某块整体滚出视野左侧后 x0 += 3*chunkW（⇒ 出现在右下方），再 Invoke 它的 Fit 重填。
-- 列矩形字段只在 Fit（回填）时写，每列 1 个字段。
-- 坐标：scroll = 画布中心处的世界 x；块覆盖世界 [x0, x0+chunkW]，x0 是左边缘。

local CFG = {
  chunks = { 'TerrainChunk1', 'TerrainChunk2', 'TerrainChunk3' }, -- 名字 = 环形顺序
  speed = 60,       -- px/s（向左）
  surfaceOffset = 0 -- 地表相对画布中心的额外偏移（正 = 往上；调角色站位用）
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

local chunks = {} -- 每项 { ctl = 容器句柄, fit = 容器上脚本的句柄, x0 = 左边缘世界 x, fitted = 是否已回填 }
local scroll = 0  -- 画布中心的世界 x（唯一真相）
local chunkW = 1600

function OnInit()
  script:EnableUpdate(true)
  local ok, w = pcall(game.GetUICanvasSize)
  if ok and type(w) == 'number' and w > 0 then chunkW = w end
  scroll = 0
  -- 实体注册表住本脚本对象上：EntityMgr_* 往 script.registry 里写 spec，块脚本读同一个表（下一棒使用）
  local okReg = pcall(function()
    script.registry = script.registry or {}
  end)
  if not okReg then
    -- 模拟器实测：脚本句柄上挂字段不可写 ⇒ 下一棒改用 Invoke 传表（见 技术文档/地形渲染.md §七）
    print('[FRONT] 脚本句柄不可挂字段：实体注册表（下一棒）改用 Invoke 传表')
  end
  local n = 0
  for i = 1, #CFG.chunks do
    local ctl = script.object:GetChild(CFG.chunks[i])
    if ctl ~= nil then
      ctl.sizeDeltaX = chunkW
      n = n + 1
      -- 起始让三块覆盖画布中心两侧：x0 = -W, 0, W
      chunks[n] = { ctl = ctl, fit = nil, x0 = (n - 2) * chunkW, fitted = false }
    end
  end
  if n < #CFG.chunks then
    print(string.format('[FRONT] 只找到 %d/%d 个块容器（检查块容器名字）', n, #CFG.chunks))
  end
end

function OnUpdate(dt)
  scroll = scroll + CFG.speed * dt
  local span = #chunks * chunkW
  local viewLeft = scroll - chunkW * 0.5
  -- 地形持续下降 ⇒ 三块一起往上抬；角色脚下（x = scroll）永远停在画布中心
  local y = -H(scroll) + CFG.surfaceOffset
  for i = 1, #chunks do
    local c = chunks[i]
    -- 块中心 = 左边缘 + 半宽；父级是居中的 FrontRoot ⇒ 加半宽才是块中心
    c.ctl.anchoredPositionX = c.x0 + chunkW * 0.5 - scroll
    c.ctl.anchoredPositionY = y
    -- 父脚本 OnInit 早于子脚本 OnInit，那时 GetScripts() 为空 ⇒ 这里持续重取，取到即停
    if c.fit == nil then
      local ok, handles = pcall(c.ctl.GetScripts, c.ctl)
      if ok and handles ~= nil then c.fit = handles[1] end
    end
    if c.fitted then
      if c.x0 + chunkW < viewLeft then
        c.x0 = c.x0 + span
        c.fitted = false
        print(string.format('[FRONT] 回绕 -> x0=%d', math.floor(c.x0)))
      end
    elseif c.fit ~= nil and pcall(c.fit.Invoke, c.fit, 'Fit', c.x0) then
      c.fitted = true -- 块建池未完成时会记下 x0，建满后自行回填
    end
  end
end

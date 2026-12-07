-- 压测：轴向矩形「逐列拟合」承载上限（无对象池 · 每帧全量写字段 · 无旋转）
-- 编辑器侧：本文件建脚本映射 → 挂在「客户端控件容器」画布的容器节点上（客户端控件容器本身不支持挂脚本）。
-- 索引 ID 会随重绑映射变化 ⇒ 集中写在 LuaUI/Constant.lua（下面是沙箱不支持 require 时的兜底，两边要对上）。
-- 脚本靠 script.object 拿到宿主节点，不依赖 game.GetClientUIRoots()。

local CONST = {
  RectTemplate = 1073741852, -- 控件模板索引ID（编辑器上显示的「索引」）
  RectStress = 85640
}
local constSource = 'inline'
local constOk, constFile = pcall(require, 'Constant')
if constOk and type(constFile) == 'table' then
  for k, v in pairs(constFile) do CONST[k] = v end
  constSource = 'require'
end

-- 曾经由本地跑测驱动（npm run lua）注入 ARGS；驱动已删，这里只当可选覆盖保留
local ARGS = rawget(_G, 'ARGS')

local CFG = {
  templateName = 'RectTemplate',          -- 模板控件名（只在日志/兜底里用；索引以 Constant.lua 为准）
  colWidth = 8,                           -- 单列宽度（画布像素）
  nStart = 1000,                          -- 起始矩形数
  nStep = 1000,                           -- 每档递增
  nMax = 10000,                           -- 停止加压的矩形数
  stepSeconds = 4,                        -- 每档观测时长（秒）
  batchPerFrame = 128,                    -- 建控速度（个/帧），避免建控本身把单帧打爆
  mode = 'container',   -- 'write' 写全部矩形 / 'idle' 只让它们存在 / 'container' 只写容器
  writeStyle = (ARGS and ARGS[2]) or 'x', -- 每帧写几个字段：'x'(1) / 'xy'(2) / 'xyh'(3，最差) / 'api'(SetAnchoredPosition 一次)
  abortMs = 0,                            -- >0 时：单帧写入耗时超过它（ms）就停手（0 = 一直加到 nMax）
  rootWait = 5,                           -- 等宿主控件就绪的最长秒数
  parentWait = 8,                         -- 等「可实例化的父节点」就绪的最长秒数
}

local rects, heights = {}, {}
local root, tplIndex, createParent, probeControl, pendingTpl
local containerCtl, containerBaseX
local canvasW, canvasH
local phase = 'idle' -- idle → waitRoot → waitParent → build → measure → done
local pending, spawnWall, spawnedFail = 0, 0, 0
local elapsed, winStart, frames, dtSum, dtMax = 0, 0, 0, 0, 0
local dtMin = 1e9
local costSum, costMax = 0, 0 -- 单帧「写字段」实测耗时（os.clock 包住 writeAll）
local scroll = 0
local moveT = 0
local prevCost, prevAvg, prevN
local lastStallLog = 0
local results = {}
local rootNextTry, rootDeadline = 0, 0
local parentNextTry, parentDeadline, parentBackoff = 0, 0, 0.1
local started, firstTick = false, false

local function log(fmt, ...)
  local ok, msg = pcall(string.format, fmt, ...)
  print('[STRESS] ' .. (ok and msg or fmt))
end

local function findByName(node, name)
  if node == nil or node.alive == false then return nil end
  if node.name == name then return node end
  local kids = node:GetChildren()
  for i = 1, #kids do
    local hit = findByName(kids[i], name)
    if hit ~= nil then return hit end
  end
  return nil
end

-- 宿主对象只有在脚本挂到控件上时才是控件，挂到关卡设置上时不是
local function asControl(x)
  if x == nil then return nil end
  local ok, f = pcall(function() return x.GetChildren end)
  if ok and f ~= nil then return x end
  return nil
end

local function instantiateOne(parent)
  if parent == nil then return nil end
  local ok, c = pcall(game.InstantiateClientUIControl, tplIndex, parent)
  if ok and c ~= nil then return c end
  return nil
end

-- 官方约束：只有「存为模板的控件的父节点」能作为实例化父节点 ⇒ 沿祖先链逐个试，先试最近的那个
-- ⚠️ 控件处于「创建中 / 销毁中」时实例化会被拒并被引擎记一条警告 ⇒ 失败不代表不行，要留到后续帧重试
local function resolveCreateParent(tpl, verbose)
  local cands, seen = {}, {}
  local function push(n)
    n = asControl(n)
    if n == nil or seen[n] then return end
    seen[n] = true
    cands[#cands + 1] = n
  end

  if tpl ~= nil then
    local n = asControl(tpl.parent)
    while n ~= nil do
      push(n)
      n = asControl(n.parent)
    end
  end
  push(root)
  local ok, roots = pcall(game.GetClientUIRoots) -- 画布里的默认容器节点可能与宿主不是同一个
  if ok and roots ~= nil then
    for i = 1, #roots do push(roots[i]) end
  end

  -- 兜底：宿主子树里的容器节点（模板的 parent 读不到时，上面那条祖先链会走不通）
  local function collect(node, depth)
    if node == nil or depth > 3 or #cands > 12 then return end
    local kids = node:GetChildren()
    for i = 1, #kids do
      local k = asControl(kids[i])
      if k ~= nil then
        if k.prefabIndex ~= tplIndex then push(k) end
        collect(k, depth + 1)
      end
    end
  end
  collect(root, 1)

  for i = 1, #cands do
    local c = instantiateOne(cands[i])
    if c ~= nil then
      log('建控父可用（第 %d 个候选）：%s', i, tostring(cands[i].name))
      return cands[i], c
    end
    if verbose then
      log('建控父不可用（第 %d 个候选）：%s', i, tostring(cands[i].name))
    end
  end
  return nil, nil
end

local function spawn(n)
  local t0 = os.clock()
  for _ = 1, n do
    local c = instantiateOne(createParent)
    if c == nil then
      spawnedFail = spawnedFail + 1
    else
      local idx = #rects + 1
      local h = 120 + 80 * math.sin(idx * 0.31)
      -- 顺序按实机踩坑来：先激活 → 重提几何（可能被重置）→ 最后显式可见
      c:SetActive(true)
      c.sizeDeltaX = CFG.colWidth
      c.sizeDeltaY = h -- 高度只写这一次（真实设计里矩形高度也是静态的）
      -- 'x' 样式下不会再写 y ⇒ 在这里烤好（对应真实设计里高度静态、只需位移）
      c.anchoredPositionY = -canvasH * 0.4 + h * 0.5
      c:SetVisible(true)
      rects[idx] = c
      heights[idx] = h
    end
  end
  spawnWall = spawnWall + (os.clock() - t0)
end

-- 每帧写多少，由 CFG.writeStyle 定；主指标就是它花掉的墙钟时间
local function writeAll()
  local n = #rects
  local ox = -canvasW * 0.5 - scroll
  local baseY = -canvasH * 0.4
  local style = CFG.writeStyle

  if style == 'x' then
    for i = 1, n do rects[i].anchoredPositionX = ox + ((i - 1) * CFG.colWidth) % canvasW end
    return
  end

  if style == 'xy' then
    for i = 1, n do
      local c = rects[i]
      c.anchoredPositionX = ox + ((i - 1) * CFG.colWidth) % canvasW
      c.anchoredPositionY = baseY + heights[i] * 0.5
    end
    return
  end

  if style == 'api' then
    for i = 1, n do
      rects[i]:SetAnchoredPosition(ox + ((i - 1) * CFG.colWidth) % canvasW, baseY + heights[i] * 0.5)
    end
    return
  end

  for i = 1, n do
    local c = rects[i]
    local h = heights[i]
    c.anchoredPositionX = ox + ((i - 1) * CFG.colWidth) % canvasW
    c.anchoredPositionY = baseY + h * 0.5
    c.sizeDeltaY = h
  end
end

-- 抽一个样本 + 统计存活/激活/可见数量：画面不对时靠它分辨是哪一环
local function auditRects()
  local n, nAlive, nActive, nVisible = #rects, 0, 0, 0
  for i = 1, n do
    local c = rects[i]
    if c.alive then nAlive = nAlive + 1 end
    if c.active then nActive = nActive + 1 end
    if c.visible then nVisible = nVisible + 1 end
  end
  local c = rects[n]
  local pname = '?'
  pcall(function() pname = tostring(c.parent.name) end)
  log(
    '存活=%d 激活=%d 可见=%d / %d · 末样本 active=%s activeInHierarchy=%s visible=%s pos=(%.0f,%.0f) size=(%.0f,%.0f) parent=%s',
    nAlive, nActive, nVisible, n, tostring(c.active), tostring(c.activeInHierarchy), tostring(c.visible),
    c.anchoredPositionX, c.anchoredPositionY, c.sizeDeltaX, c.sizeDeltaY, pname)
  local first = rects[1]
  pcall(function()
    log('首样本 pos=(%.0f,%.0f) size=(%.0f,%.0f)', first.anchoredPositionX, first.anchoredPositionY, first.sizeDeltaX,
      first.sizeDeltaY)
  end)
  log('  窗口 scroll=%.0f（回绕 0..%.0f）· 可视区 x ∈ [%.0f, %.0f] · 矩形 x 覆盖 [%.0f, %.0f]', scroll, canvasW,
    -canvasW * 0.5, canvasW * 0.5, -canvasW * 0.5 - scroll, -canvasW * 0.5 - scroll + canvasW)
  -- 祖先链：任一层 inactive ⇒ 子控件 activeInHierarchy=false ⇒ 不渲染（排查“看不见”关键）
  local anc = createParent
  while anc ~= nil do
    local ok, s = pcall(function()
      return string.format('active=%s activeInHierarchy=%s visible=%s', tostring(anc.active),
        tostring(anc.activeInHierarchy), tostring(anc.visible))
    end)
    log('  祖先 %s: %s', tostring(anc.name), ok and s or '(读取失败)')
    anc = asControl(anc.parent)
  end
end

local function summarize()
  log('==== 汇总（mode=%s writeStyle=%s）====', CFG.mode, CFG.writeStyle)
  for i = 1, #results do
    local r = results[i]
    log('  N=%-6d 写入=%-7.2fms max=%-7.2fms %.2fµs/个 · fps=%.1f avg=%.2fms', r.n, r.cost * 1000, r.costMax * 1000,
      r.per * 1e6, r.fps, r.avg * 1000)
  end
end

local function reportStep()
  local n = #rects
  local avg = dtSum / frames
  local fps = 1 / avg
  -- 主指标：单帧「写字段」实测耗时（与帧率封顶无关）
  local cost = costSum / frames
  local per = cost / math.max(n, 1)

  local cap = ''
  if math.abs(avg - 1 / 30) < (1 / 30) * 0.05 then
    cap = ' ⚠dt恒等1/30→帧率封顶'
  elseif math.abs(avg - 1 / 60) < (1 / 60) * 0.05 then
    cap = ' ⚠dt恒等1/60→帧率封顶'
  end

  -- 帧时间增量：每多 1 个矩形，整帧多花多少 µs（含写入 + 引擎重建/渲染）
  -- 只在帧时间已经脱离封底（> 1/60*1.05）时才可信
  local marg = ''
  if prevAvg ~= nil and n > prevN and avg > (1 / 60) * 1.05 then
    marg = string.format(' · 帧增量 %.2fµs/个', (avg - prevAvg) * 1e6 / (n - prevN))
  end

  -- 写入部分自身的边际成本（os.clock 直接量的，与封顶无关）
  local wmarg = ''
  if prevCost ~= nil and n > prevN then
    wmarg = string.format(' · 写增量 %.2fµs/个', (cost - prevCost) * 1e6 / (n - prevN))
  end

  if CFG.mode == 'idle' then
    -- idle 没有写入可量，帧时间就是唯一信号 ⇒ 多给一位小数，平坦与否靠它判断
    log('N=%-6d 帧 min=%.3f avg=%.3f max=%.3f ms · fps=%4.1f%s%s', n, dtMin * 1000, avg * 1000, dtMax * 1000, fps, cap,
      marg)
  elseif CFG.mode == 'container' then
    log('N=%-6d 容器写入=%.3fms · 帧 min=%.3f avg=%.3f max=%.3f ms · fps=%4.1f%s%s', n, cost * 1000, dtMin * 1000,
      avg * 1000, dtMax * 1000, fps, cap, marg)
  else
    log('N=%-6d 写入 avg=%6.2fms max=%6.2fms（%.2fµs/个）· 帧 min=%5.1f avg=%6.2f max=%6.2f ms%s%s%s', n, cost * 1000,
      costMax * 1000, per * 1e6, dtMin * 1000, avg * 1000, dtMax * 1000, cap, wmarg, marg)
  end

  results[#results + 1] = { n = n, cost = cost, costMax = costMax, per = per, fps = fps, avg = avg }
  prevCost, prevAvg, prevN = cost, avg, n

  if n >= CFG.nMax or (CFG.abortMs > 0 and cost * 1000 >= CFG.abortMs) then
    log('停手：N=%d · 单帧写入 %.2fms（阈值 %dms）', n, cost * 1000, CFG.abortMs)
    summarize()
    phase = 'done'
    return
  end
  pending = math.min(n + CFG.nStep, CFG.nMax) - n
  phase = 'build'
end

-- 脚本挂在容器节点上 ⇒ script.object 就是那个节点；GetClientUIRoots 仅作兜底
local function resolveRoot()
  root = asControl(script.object)
  if root ~= nil then return true end
  local ok, roots = pcall(game.GetClientUIRoots)
  if ok and roots ~= nil and #roots > 0 then
    root = asControl(roots[1])
    if root ~= nil then return true end
  end
  return false
end

-- 准备阶段：定索引、打层级链，然后进 waitParent（父节点可能因控件生命周期还不能用）
local function prepareRun()
  canvasW, canvasH = game.GetUICanvasSize()
  pendingTpl = findByName(root, CFG.templateName)

  tplIndex = CONST.RectTemplate
  if tplIndex == 0 and pendingTpl ~= nil then tplIndex = pendingTpl.prefabIndex end
  if tplIndex == 0 then
    log('拿不到控件模板索引：把编辑器里模板的「索引」填进 LuaUI/Constant.lua 的 RectTemplate')
    phase = 'done'
    return
  end

  -- 宿主层级链（内→外）：核对「存为模板」的控件挂在哪一层
  local chain, n = {}, asControl(root)
  while n ~= nil do
    chain[#chain + 1] = tostring(n.name)
    n = asControl(n.parent)
  end
  log('常量来源=%s · prefabIndex=%s · 模板控件=%s · 宿主=%s · 画布=%s×%s', constSource, tostring(tplIndex),
    pendingTpl ~= nil and tostring(pendingTpl.name) or '(宿主下未找到)', tostring(root.name), tostring(canvasW),
    tostring(canvasH))
  log('宿主层级链（内→外）：%s', table.concat(chain, ' ← '))

  phase = 'waitParent'
  parentNextTry, parentDeadline, parentBackoff = elapsed, elapsed + CFG.parentWait, 0.1
end

-- 试找一个能实例化的父节点；成功则开跑
local function tryParent(verbose)
  local p, c = resolveCreateParent(pendingTpl, verbose)
  if p == nil then return false end

  createParent, probeControl = p, c
  -- 'container' 模式要移动的那个容器（= 所有矩形的父节点，子控件跟随）
  containerCtl = createParent
  pcall(function() containerBaseX = containerCtl.anchoredPositionX end)
  if containerBaseX == nil then containerBaseX = 0 end
  if pendingTpl ~= nil then pendingTpl:SetVisible(false) end
  if probeControl ~= nil then
    probeControl:SetActive(true)
    probeControl.sizeDeltaX = CFG.colWidth
    probeControl.sizeDeltaY = 240
    probeControl.anchoredPositionY = -canvasH * 0.4 + 120
    probeControl:SetVisible(true)
    rects[1] = probeControl
    heights[1] = 240
  end

  log('mode=%s writeStyle=%s · 起 %d · 步长 %d · 上限 %d · 每档 %ds', CFG.mode, CFG.writeStyle, CFG.nStart, CFG.nStep,
    CFG.nMax, CFG.stepSeconds)
  pending = math.max(CFG.nStart - #rects, 0)
  phase = 'build'
  return true
end

-- OnInit / OnStart / OnUpdate 谁先来都能起（官方 mock 就没调 OnStart）
local function tryStart()
  if started then return end
  local tn = '?'
  pcall(function() tn = tostring(typeof(script.object)) end)
  if not resolveRoot() then
    log('宿主对象 typeof=%s 不是控件、GetClientUIRoots 也为空 ⇒ %ds 内重试', tn, CFG.rootWait)
    rootNextTry, rootDeadline = elapsed, elapsed + CFG.rootWait
    phase = 'waitRoot'
    return
  end
  started = true
  log('宿主对象 typeof=%s', tn)
  prepareRun()
end

function OnInit()
  log('OnInit 触发')
  script:EnableUpdate(true)
  tryStart()
end

function OnStart()
  log('OnStart 触发')
  tryStart()
end

function OnUpdate(dt)
  elapsed = elapsed + dt
  if not firstTick then
    firstTick = true
    log('OnUpdate 首帧 dt=%.4f', dt)
  end
  if dt > 0.5 and elapsed - lastStallLog > 1 then
    lastStallLog = elapsed
    log('单帧卡顿 %.0fms（N=%d）', dt * 1000, #rects)
  end
  if phase == 'done' then return end

  if phase == 'idle' then tryStart() end

  if phase == 'waitRoot' then
    if elapsed >= rootNextTry then
      rootNextTry = elapsed + 0.25
      tryStart()
      if started then return end
    end
    if elapsed >= rootDeadline then
      log('宿主控件一直未就绪，放弃（脚本要挂在容器节点上）')
      phase = 'done'
    end
    return
  end

  if phase == 'waitParent' then
    if elapsed >= parentNextTry then
      local first = (parentBackoff == 0.1)
      if first then log('试找可实例化的父节点…（控件创建/销毁阶段会被拒，属正常）') end
      if tryParent(first) then return end
      -- 指数退避，别把引擎警告刷满
      parentNextTry = elapsed + parentBackoff
      parentBackoff = math.min(parentBackoff * 2, 2)
    end
    if elapsed >= parentDeadline then
      log('一直没有父节点能实例化模板：确认模板控件的父节点存在、且模板是「存为模板」的')
      phase = 'done'
    end
    return
  end

  if phase == 'build' then
    local n = math.min(pending, CFG.batchPerFrame)
    spawn(n)
    pending = pending - n
    if pending <= 0 then
      writeAll()
      log('就位 N=%d（建控失败 %d）· 建控总耗时 %.2fs · 单个建控 %.0fµs',
        #rects, spawnedFail, spawnWall, spawnWall / math.max(#rects, 1) * 1e6)
      auditRects()
      frames, dtSum, dtMax, costSum, costMax = 0, 0, 0, 0, 0
      dtMin = 1e9
      winStart = elapsed
      phase = 'measure'
    end
    return
  end

  if phase == 'measure' then
    frames = frames + 1
    dtSum = dtSum + dt
    if dt > dtMax then dtMax = dt end
    if dt < dtMin then dtMin = dt end

    if CFG.mode == 'write' then
      -- ⚠️ 必须按画布宽度回绕：否则约 (画布宽 / 240px/s) 秒后整条带子滑出画布、再也看不见
      scroll = (scroll + 240 * dt) % canvasW
      -- 主指标：直接量「写字段」花了多少墙钟时间，与帧率封顶无关
      local t0 = os.clock()
      writeAll()
      local cost = os.clock() - t0
      costSum = costSum + cost
      if cost > costMax then costMax = cost end
    elseif CFG.mode == 'container' then
      -- 主线做法：每帧只动容器（全部矩形都是它的子控件，自动跟随）
      -- Lua 侧就一次赋值；真正的成本在引擎侧重建整棵子树 ⇒ 看帧时间
      moveT = moveT + dt
      local t0 = os.clock()
      containerCtl.anchoredPositionX = containerBaseX + math.sin(moveT * 1.5) * 200
      local cost = os.clock() - t0
      costSum = costSum + cost
      if cost > costMax then costMax = cost end
    end

    if elapsed - winStart >= CFG.stepSeconds then
      reportStep()
    end
  end
end

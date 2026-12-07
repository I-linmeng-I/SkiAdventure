-- 地形层（编排层）：挂在 FrontRoot 容器上，编排 3 个地形块容器（块是 FrontRoot 的子节点）。
-- 每帧写 3 个块容器的 anchoredPositionX（子控件由引擎跟随）；某块整体移出屏幕后环形移到最前，Invoke 它的 Fit。
-- 每帧只允许这 3 次字段写入；列矩形字段只在 Fit（回填）时写。
-- 坐标：scroll = 画布中心处的世界 x；块覆盖世界 [x0, x0+chunkW]，x0 是左边缘。

local CFG = {
  chunks = { 'TerrainChunk1', 'TerrainChunk2', 'TerrainChunk3' }, -- 名字 = 环形顺序
  speed = 60                                                      -- px/s（向左）
}

local chunks = {} -- 每项 { ctl = 容器句柄, fit = 容器上脚本的句柄, x0 = 左边缘世界 x, fitted = 是否已回填 }
local scroll = 0  -- 画布中心的世界 x（唯一真相）
local chunkW = 1600

function OnInit()
  script:EnableUpdate(true)
  local ok, w = pcall(game.GetUICanvasSize)
  if ok and type(w) == 'number' and w > 0 then chunkW = w end
  scroll = 0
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
    print(string.format('[TERRAIN] 只找到 %d/%d 个块容器（检查块容器名字）', n, #CFG.chunks))
  end
end

function OnUpdate(dt)
  scroll = scroll + CFG.speed * dt
  local span = #chunks * chunkW
  local viewLeft = scroll - chunkW * 0.5
  for i = 1, #chunks do
    local c = chunks[i]
    -- 块中心 = 左边缘 + 半宽；父级是居中的 FrontRoot ⇒ 加半宽才是块中心
    c.ctl.anchoredPositionX = c.x0 + chunkW * 0.5 - scroll
    -- 父脚本 OnInit 早于子脚本 OnInit，那时 GetScripts() 为空 ⇒ 这里持续重取，取到即停
    if c.fit == nil then
      local ok, handles = pcall(c.ctl.GetScripts, c.ctl)
      if ok and handles ~= nil then c.fit = handles[1] end
    end
    if c.fitted then
      if c.x0 + chunkW < viewLeft then
        c.x0 = c.x0 + span
        c.fitted = false
        print(string.format('[TERRAIN] 回绕 -> x0=%d', math.floor(c.x0)))
      end
    elseif c.fit ~= nil and pcall(c.fit.Invoke, c.fit, 'Fit', c.x0) then
      c.fitted = true -- 块建池未完成时会记下 x0，建满后自行回填
    end
  end
end

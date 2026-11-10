-- 背景层：挂在 FrontRoot 容器上，编排 3 个块容器（块是 FrontRoot 的子节点）。
-- 每帧写 3 个块容器的 anchoredPositionX（子控件由引擎跟随）；某块整体移出屏幕后环形移到最前，Invoke 它的 Fit。

local CFG = {
  chunks = { 'BgChunk1', 'BgChunk2', 'BgChunk3' }, -- 名字 = 环形顺序
  speed = 60                                       -- px/s（向左）
}

local chunks = {} -- 每项 { ctl = 容器句柄, fit = 容器上脚本的句柄 }

function OnInit()
  script:EnableUpdate(true)
  for i = 1, #CFG.chunks do
    local ctl = script.object:GetChild(CFG.chunks[i])
    chunks[i] = { ctl = ctl, fit = ctl:GetScripts()[1] }
  end
end

function OnUpdate(dt) end

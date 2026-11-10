-- 背景块：同一个脚本映射挂在 BgChunk1 / BgChunk2 / BgChunk3 上（各自独立沙箱）。
-- 每块自己 instant 池对象、自己拟合；只对外暴露裸全局函数 Fit，由 Background 在回绕时 Invoke。
-- ⚠️ Fit 必须是裸全局函数 —— Invoke 按函数名查找，写成 local 找不到。

function OnInit()
end

function OnUpdate(dt) end

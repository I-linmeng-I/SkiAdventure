-- 全局游戏状态容器（挂在 FrontRoot 的上一层 WorldRoot 上）：
-- 暂停/冻结、局内计时这类"无数系统都要依赖或修改"的状态住在这里；
-- 环境容器（FrontRoot）只持有环境自身黑板，不持有全局时间与暂停。
-- ⚠️ 对外函数必须是裸全局函数 —— Invoke 按函数名查找，写成 local 找不到。

local WC = require('WorldConfig')
local P = WC.Physics

local frozen = true            -- 开局冻结：等各层建池报齐后由环境容器调 SetFrozen(false)
local timerMin, timerMs = 0, 0 -- 局内双段计时（冻结期间不推进）

function OnInit()
    script:EnableUpdate(true) -- 计时必须每帧推进，不能像地形块那样按需开关
end

function OnUpdate(dt)
    if frozen then return end
    dt = math.min(dt, P.maxDt)
    timerMs = timerMs + dt * 1000
    if timerMs >= 60000 then
        timerMin = timerMin + 1
        timerMs = timerMs - 60000
    end
end

-- 只读查询全局状态（零表分配）：是否冻结, 分钟, 毫秒
function QueryGlobalState()
    return frozen, timerMin, timerMs
end

function SetFrozen(flag)
    frozen = flag and true or false
end

function ResetClock()
    timerMin, timerMs = 0, 0
end

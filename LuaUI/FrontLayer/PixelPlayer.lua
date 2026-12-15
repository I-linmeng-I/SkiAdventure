-- 角色像素动画（与 Character.lua 挂在同一个容器上）：数据来自烘焙产物 AnimBaked.lua 的 char 项。
-- 播放逻辑全在 PixelView 里，与坐骑 / 石头 / 跳台 / 特效共用同一套。
-- ⚠️ 对外函数必须是裸全局函数 —— Invoke 按函数名查找，写成 local 找不到。

local WC = require('WorldConfig')
local PixelView = require('PixelView')
local DEF = require('AnimBaked').char

local BUILD_BATCH = 32 -- 每帧最多建几个槽位（InstantiateClientUIControl ≈ 92~150µs/个）

local view = nil
local ready = false
local reported = false

-- 汇报建池完成（FrontRoot 靠凑满 ReadyTargetCount 个名字解冻，漏报会一直冻结）
local function reportOnce()
    if reported then return end
    reported = true
    script.object.parent:GetScriptByPath('FrontLayer/FrontRoot'):Invoke('ReportPoolReady', script.object.name)
end

function OnInit()
    script:EnableUpdate(true)
    -- 角色容器的中心就是画布原点（脚底中心），所以不额外偏移
    view = PixelView.new(script.object, DEF, 0, 0)
    view:setAction(WC.Character.action)
end

function OnUpdate(dt)
    if not ready then
        if not view:step(BUILD_BATCH) then return end
        ready = true
        view:apply() -- 建满后补一次写入
        local _, built, n = view:state()
        print(string.format('[ANIM] 池建满 %d / %d', built, n))
        reportOnce()
    end
    if view:static() then
        script:EnableUpdate(false) -- 单帧动作：不注册帧更新
        return
    end
    view:update(dt)
end

-- ===== 对外接口（裸全局函数）=====

-- 角色切动作（只在动作名变化时打一行；跨脚本调用次数 = 切换次数，不是帧数）
function SetAction(name)
    local prev = view:state()
    view:setAction(name)
    local next_ = view:state()
    if next_ ~= prev then print(string.format('[ANIM] 动作 %s → %s', prev, next_)) end
    if not view:static() then script:EnableUpdate(true) end
end

-- 供测试 / 调试：当前动作名与槽位状态
function QueryAnimState()
    return view:state()
end

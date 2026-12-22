-- 玩家输入分发器（挂在全屏透明光标事件区 InputLayer 容器上）。
-- 把「光标按下」与「空格跳跃键」两个输入源合并成单一按下状态，状态变化时通知 FrontRoot 与 Character。
-- 多端输入源计数防冲突：cursorDown / keyDown 各自独立，pressed = cursorDown or keyDown，
-- 只有汇总状态翻转才分发 ⇒ 两个源同时按住/松开不会重复触发。

local WC = require('WorldConfig')

local frontHandle        -- FrontRoot 脚本句柄
local charHandle         -- Character 脚本句柄

local cursorDown = false -- 光标按下源
local keyDown = false    -- 空格跳跃键源
local pressed = false    -- 汇总状态（上次分发出去的值）

-- 通知下游：两个脚本各自实现 OnPlayerInput(isPressed)；句柄惰性取一次
local function notify(isPressed)
    if frontHandle == nil then
        frontHandle = WC.GetScript(script.object.parent:GetChild('FrontRoot'), 'FrontLayer/FrontRoot')
    end
    if charHandle == nil then
        charHandle = WC.GetScript(script.object.parent:GetChild('FrontRoot'):GetChild('Character'),
            'FrontLayer/Character')
    end
    frontHandle:Invoke('OnPlayerInput', isPressed)
    charHandle:Invoke('OnPlayerInput', isPressed)
end

-- 任一源变化后调用：只有汇总状态翻转才分发
local function update()
    local now = cursorDown or keyDown
    if now == pressed then return end
    pressed = now
    notify(now)
end

function OnInit()
    -- 本脚本挂在 CursorEventArea 控件上（InputLayer），光标事件接口必然存在
    script.object:AddCursorEventListener(Enum.CursorEventType.CursorDown, function()
        cursorDown = true
        update()
    end)
    script.object:AddCursorEventListener(Enum.CursorEventType.CursorUp, function()
        cursorDown = false
        update()
    end)

    script.object:AddKeyEventListener(Enum.KeyEventType.KeyboardJumpKeyDown, function()
        keyDown = true
        update()
        return true -- 标记事件已消费，避免后续监听器重复处理
    end)
    script.object:AddKeyEventListener(Enum.KeyEventType.KeyboardJumpKeyUp, function()
        keyDown = false
        update()
        return true
    end)

    -- 临时死亡测试入口（模拟器验收用）：运行中按 X 触发一次死亡重载。
    script.object:AddKeyEventListener(Enum.KeyEventType.KeyboardDropKeyDown, function()
        if frontHandle == nil then
            frontHandle = WC.GetScript(script.object.parent:GetChild('FrontRoot'), 'FrontLayer/FrontRoot')
        end
        frontHandle:Invoke('DebugTriggerDeath')
        return true
    end)
end

function ClearPlayerInput()
    cursorDown = false
    keyDown = false
    if pressed then
        pressed = false
        notify(false)
    end
end

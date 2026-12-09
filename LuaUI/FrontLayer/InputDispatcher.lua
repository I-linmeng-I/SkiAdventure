-- 玩家输入分发器（挂在全屏透明光标事件区 InputLayer 容器上）。
-- 把「光标按下」与「空格跳跃键」两个输入源合并成单一按下状态，状态变化时通知 FrontRoot 与 Character。
-- 多端输入源计数防冲突：cursorDown / keyDown 各自独立，pressed = cursorDown or keyDown，
-- 只有汇总状态翻转才分发 ⇒ 两个源同时按住/松开不会重复触发。

local frontCtl           -- FrontRoot 容器句柄
local charCtl            -- Character 容器句柄
local frontHandle        -- FrontRoot 脚本句柄
local charHandle         -- Character 脚本句柄

local cursorDown = false -- 光标按下源
local keyDown = false    -- 空格跳跃键源
local pressed = false    -- 汇总状态（上次分发出去的值）

-- 惰性解析容器与脚本：父/兄弟脚本 OnInit 时序不确定，取不到就留 nil，下次状态变化再试
local function resolve()
    if frontCtl == nil then
        -- InputLayer 是 FrontRoot 的兄弟（同父）或它自身 ⇒ 先按名字找，找不到就认父节点兜底
        local parent = script.object.parent
        if parent ~= nil then
            frontCtl = parent:GetChild('FrontRoot') or parent
        end
    end
    if charCtl == nil and frontCtl ~= nil then
        charCtl = frontCtl:GetChild('Character')
    end
    if frontHandle == nil and frontCtl ~= nil then
        local ok, list = pcall(frontCtl.GetScripts, frontCtl)
        if ok and list ~= nil then frontHandle = list[1] end
    end
    if charHandle == nil and charCtl ~= nil then
        local ok, list = pcall(charCtl.GetScripts, charCtl)
        if ok and list ~= nil then charHandle = list[1] end
    end
end

-- 通知下游：两个脚本各自实现 OnPlayerInput(isPressed)
local function notify(isPressed)
    resolve()
    if frontHandle ~= nil then
        pcall(frontHandle.Invoke, frontHandle, 'OnPlayerInput', isPressed)
    end
    if charHandle ~= nil then
        pcall(charHandle.Invoke, charHandle, 'OnPlayerInput', isPressed)
    end
end

-- 任一源变化后调用：只有汇总状态翻转才分发
local function update()
    local now = cursorDown or keyDown
    if now == pressed then return end
    pressed = now
    notify(now)
end

function OnInit()
    -- 光标事件区接口只有 CursorEventArea 控件才有：挂在普通容器时 pcall 兜底，只走键盘
    pcall(function()
        script.object:AddCursorEventListener(Enum.CursorEventType.CursorDown, function()
            cursorDown = true
            update()
        end)
        script.object:AddCursorEventListener(Enum.CursorEventType.CursorUp, function()
            cursorDown = false
            update()
        end)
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
end

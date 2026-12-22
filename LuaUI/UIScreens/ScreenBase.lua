-- 界面脚本基类：状态表由 UIConfig 的 Buttons 派生，按钮名与掩码位顺序都只在配置里写一次。
local Router = require('UIFramework/UIButtonRouter')
local State = require('UIFramework/UIState')
local UIConfig = require('UIConfig')

local M = {}

--- 把 UIConfig.Screens[id].Buttons 转成状态表：第 i 项就是掩码第 i 位。
local function buildState(id)
    local def = UIConfig.Screens[id]
    if def == nil then error('UI 界面未配置: ' .. tostring(id)) end
    local buttons = def.Buttons
    if buttons == nil then error('UI 界面按钮表缺失: ' .. tostring(id)) end
    local state = {}
    for i = 1, #buttons do
        state[i] = { button = buttons[i].name, enabled = true }
    end
    return state
end

function M.new(def)
    local screen = {
        def = def,
        id = def.id,
        state = def.state or buildState(def.id),
        open = false,
        rootHandle = nil,
        content = nil,
        listener = nil,
    }

    function screen.submit(index)
        if screen.rootHandle == nil then error('UI 界面 rootHandle 未设置') end
        screen.rootHandle:Invoke('OnScreenIntent', screen.id, index)
    end

    function screen.setRootHandle(handle, id)
        if handle ~= nil and handle.Invoke == nil then error('UI 界面 rootHandle 非法') end
        screen.rootHandle = handle
        screen.id = id
    end

    function screen.setContent(content)
        screen.content = content
    end

    function screen.dispatchClick(index)
        if not screen.open then return end
        local handler = State.handlerAt(screen.state, index)
        if handler ~= nil then
            handler()
            return
        end
        screen.submit(index)
    end

    function screen.openWith(params, rootHandle)
        if rootHandle ~= nil then screen.setRootHandle(rootHandle, screen.id) end
        if params ~= nil and params.content ~= nil then
            screen.content = params.content
        end
        screen.open = true
        if screen.onOpen ~= nil then screen.onOpen(params) end
        local target = screen.content or script.object
        Router.apply(screen, target, screen.state)
    end

    function screen.close()
        local target = screen.content or script.object
        Router.clear(screen, target)
        screen.open = false
        screen.content = nil
        if screen.onClose ~= nil then screen.onClose() end
    end

    function screen.suspend()
        -- 挂起只清理监听与 open，保留 content 供恢复时复用。
        screen.open = false
        local target = screen.content or script.object
        Router.clear(screen, target)
    end

    function screen.resume(content)
        if content ~= nil then screen.content = content end
        screen.open = true
        local target = screen.content or script.object
        Router.apply(screen, target, screen.state)
        if screen.onResume ~= nil then screen.onResume() end
    end

    return screen
end

return M

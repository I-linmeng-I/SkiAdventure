-- 界面脚本基类（占位实现，只负责最小状态表和按钮路由）。
-- 后续具体 UI 只需要替换 button 名称和 state 配置。
local Router = require('UIFramework/UIButtonRouter')
local State = require('UIFramework/UIState')

local M = {}

function M.new(def)
    local screen = {
        def = def,
        id = def.id,
        state = def.state or {},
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
        local target = screen.content or script.object
        Router.apply(screen, target, screen.state)
        if screen.onOpen ~= nil then screen.onOpen(params) end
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

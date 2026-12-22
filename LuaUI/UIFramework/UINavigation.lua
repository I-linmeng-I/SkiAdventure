-- 导航队列与原子界面状态转换。
-- 所有栈操作都由这里执行；界面只通过 UIRoot 发导航意图。
local M = {}

---@class UINav
---@field bridge table
---@field getScreen fun(id:string):{id:string,object:table,handle:table,open:boolean,content:table|nil}
---@field config table
---@field stack table[]
---@field pending table[]
---@field transition table|nil
---@field runOver boolean
---@field runGen integer
---@field runStarted boolean
---@field paused boolean
---@field blocker table|nil
---@field rootHandle table|nil
---@field near table|nil
---@field lastGameEvent table|nil
---@field loader table|nil
---@field loaderHandle table|nil
---@field loaderContent table|nil
---@field loaderActive boolean
---@field request fun(intent:table, params?:table)
---@field handleGameEvent fun(event:string, payload?:table)
---@field onPoolReady fun(name:string, generation?:integer)
---@field onFitDone fun(generation?:integer)
---@field setRunReady fun(runGen?:integer)
---@field showLoader fun(params?:table)
---@field finishLoader fun()
---@field setLoaderHandle fun(handle:table)
---@field getTop fun():table|nil
---@field updateTop fun(dt:number)

local function cloneTarget(list)
    local out = {}
    for i = 1, #list do out[i] = { id = list[i] } end
    return out
end

function M.new(bridge, getScreen, screenConfig, loaderDef)
    local nav = {
        bridge = bridge,
        getScreen = getScreen,
        config = screenConfig,
        loader = loaderDef,
        loaderHandle = nil,
        loaderContent = nil,
        loaderActive = false,
        stack = {},
        pending = {},
        transition = nil,
        runOver = false,
        runGen = 0,
        runStarted = false,
        paused = false,
        blocker = nil,
        near = nil,
        lastGameEvent = nil,
    }

    local function findOnStack(id)
        for i = #nav.stack, 1, -1 do
            if nav.stack[i].id == id then return i end
        end
    end

    local function isOnStack(id)
        return findOnStack(id) ~= nil
    end

    local function invoke(handle, name, ...)
        if handle ~= nil and handle.Invoke ~= nil then
            return handle:Invoke(name, ...)
        end
    end

    local function callBridge(name, ...)
        local bridgeFn = nav.bridge and nav.bridge[name]
        if bridgeFn ~= nil then return bridgeFn(...) end
    end

    local function createContent(entry)
        local rt = nav.getScreen(entry.id)
        local cfg = nav.config[entry.id]
        if rt == nil or cfg == nil or rt.object == nil then return end
        -- 内容根每次都由控件模板实例化：平台没有「清空容器下所有子控件」的 API，
        -- 要撤掉整个界面只能销毁这个根容器，所以它必须是运行期建的，不能靠编辑器摆。
        if cfg.template == nil or cfg.template == 0 then
            error('UI 界面模板未配置: ' .. tostring(entry.id) .. '（在 UIConfig.Templates 里填模板索引）')
        end
        local content = game.InstantiateClientUIControl(cfg.template, rt.object)
        rt.content = content
        content:SetActive(true)
    end

    local function destroyContent(entry)
        local rt = nav.getScreen(entry.id)
        if rt == nil or rt.content == nil then return end
        if rt.content.alive == false then
            rt.content = nil
            return
        end
        game.DestroyClientUIControl(rt.content)
        rt.content = nil
    end

    local function closeEntry(entry, keepContent)
        local rt = nav.getScreen(entry.id)
        if rt == nil then return end
        if keepContent then
            invoke(rt.handle, 'OnSuspend')
        else
            invoke(rt.handle, 'OnClose')
            rt.open = false
            destroyContent(entry)
        end
    end

    local function openEntry(entry, params)
        local rt = nav.getScreen(entry.id)
        if rt == nil then return end
        if rt.content == nil then createContent(entry) end
        local p = params or {}
        p.rootHandle = nav.rootHandle
        p.content = rt.content
        invoke(rt.handle, 'OnOpen', p)
    end

    local function resumeEntry(entry)
        local rt = nav.getScreen(entry.id)
        if rt == nil then return end
        if rt.content == nil then createContent(entry) end
        invoke(rt.handle, 'OnResume', rt.content)
    end

    local function setBlocker(enabled)
        local top = nav.stack[#nav.stack]
        local cfg = top and nav.config[top.id] or nil
        local blocked = cfg ~= nil and cfg.blocksGameInput == true
        local blocker = nav.blocker
        if blocker ~= nil then
            local on = enabled and blocked or false
            blocker:SetActive(on)
            -- 遮罩是 CursorEventArea 控件（不是按钮，没有 interactable 字段）：
            -- raycastTarget 决定它是否吃光标事件，吃到就不再穿透到下面的游戏输入层。
            blocker.raycastTarget = on
        end
    end

    local function activateTop(previous)
        -- 宿主常驻；被盖住的底层内容根只停用，不销毁。
        for i = 1, #nav.stack do
            local rt = nav.getScreen(nav.stack[i].id)
            if rt ~= nil and rt.content ~= nil then
                rt.content:SetActive(i == #nav.stack)
            end
        end
        setBlocker(true)
        local top = nav.stack[#nav.stack]
        if top == nil then return end
        if previous == nil or previous.id ~= top.id then
            local rt = nav.getScreen(top.id)
            if rt ~= nil and rt.open then
                invoke(rt.handle, 'OnResume', rt.content)
            end
        end
    end

    local function destroyLoader()
        if nav.loaderHandle ~= nil and nav.loaderHandle.handle ~= nil then
            invoke(nav.loaderHandle.handle, 'OnClose')
        end
        if nav.loaderContent ~= nil then
            if nav.loaderContent.alive ~= false then
                game.DestroyClientUIControl(nav.loaderContent)
            end
            nav.loaderContent = nil
        end
        nav.loaderActive = false
    end

    local function showLoader(params)
        if nav.loader == nil or nav.loaderHandle == nil or nav.loaderHandle.object == nil then return end
        if nav.loaderContent ~= nil then return end
        local host = nav.loaderHandle.object
        -- 同界面内容根：加载层也是每次从模板实例化，退出动画结束后销毁。
        if nav.loader.template == nil or nav.loader.template == 0 then
            error('UI 加载层模板未配置（在 UIConfig.Templates.ScreenLoader 里填模板索引）')
        end
        local content = game.InstantiateClientUIControl(nav.loader.template, host)
        nav.loaderContent = content
        nav.loaderActive = true
        content:SetActive(true)
        local p = params or {}
        p.rootHandle = nav.rootHandle
        p.content = content
        if nav.loaderHandle.handle ~= nil then
            invoke(nav.loaderHandle.handle, 'OnOpen', p)
        end
    end

    local function finishLoader()
        if not nav.loaderActive then return end
        destroyLoader()
    end

    local function applyOpen(targets, params, mode)
        local old = nav.stack
        local newStack = cloneTarget(targets)

        if mode == 'push' then
            newStack = cloneTarget(old)
            for i = 1, #targets do newStack[#newStack + 1] = { id = targets[i] } end
        elseif mode == 'pop' then
            newStack = cloneTarget(old)
            if #newStack <= 1 then
                error('UI 出栈失败: 栈深不足，当前栈深=' .. tostring(#newStack))
            end
            newStack[#newStack] = nil
        end

        -- 主界面切换：旧主界面关闭并销毁内容根，新主界面创建内容根。
        -- 次级菜单 push/pop：只关闭或销毁菜单自己，底层主界面不销毁。
        local keep = {}
        for i = 1, #newStack do keep[newStack[i].id] = true end
        local closed = {}
        for i = #old, 1, -1 do
            local entry = old[i]
            if not keep[entry.id] and not closed[entry.id] then
                closed[entry.id] = true
                local cfg = nav.config[entry.id]
                local keepContent = cfg ~= nil and cfg.kind == 'modal'
                if cfg ~= nil and cfg.kind == 'primary' and mode ~= 'replace' then
                    keepContent = true
                end
                closeEntry(entry, keepContent)
            end
        end

        nav.stack = newStack

        -- 只有栈顶内容根处于激活；被盖住的底层内容根保留，只停用。
        for i = 1, #nav.stack do
            local rt = nav.getScreen(nav.stack[i].id)
            if rt ~= nil and rt.content ~= nil then
                rt.content:SetActive(i == #nav.stack)
            end
        end

        local top = newStack[#newStack]
        if top ~= nil then
            local rt = nav.getScreen(top.id)
            if rt ~= nil and not rt.open then
                openEntry(top, params)
            else
                resumeEntry(top)
            end
        end
        setBlocker(top ~= nil)
    end

    local function processNavigation(entry)
        local intent = entry.intent
        local params = entry.params
        local mode = intent.mode or 'replace'

        if intent.action == 'start' or intent.action == 'restart' then
            nav.runOver = false
            nav.paused = false
            showLoader(params)
            local runGen = callBridge(intent.action == 'restart' and 'restartRun' or 'startRun')
            nav.runGen = runGen or nav.runGen
            nav.runStarted = true
            applyOpen({ 'ScreenHUD' }, params, 'replace')
        elseif intent.action == 'pause' then
            nav.paused = true
            callBridge('pause')
            applyOpen({ 'ScreenPause' }, params, 'push')
        elseif intent.action == 'resume' then
            local top = nav.stack[#nav.stack]
            if top == nil or top.id ~= 'ScreenPause' then
                error('UI 恢复失败: 栈顶不是 ScreenPause')
            end
            if #nav.stack <= 1 then
                error('UI 恢复失败: 栈深不足')
            end
            nav.paused = false
            callBridge('resume')
            applyOpen({}, params, 'pop')
        elseif intent.action == 'home' then
            nav.runOver = false
            nav.runStarted = false
            nav.paused = false
            showLoader(params)
            callBridge('returnToHome')
            applyOpen({ 'ScreenHome' }, params, 'replace')
            if nav.bridge ~= nil and nav.bridge.worldReady then
                invoke(nav.rootHandle, 'LoaderReady')
            end
        elseif intent.action == 'catch' then
            nav.runOver = true
            nav.paused = false
            showLoader(params)
            callBridge('returnToHome')
            -- 结算界面尚未实现，局终暂时复用 Pause 占位页。
            applyOpen({ 'ScreenPause' }, params, 'replace')
            if nav.bridge ~= nil and nav.bridge.worldReady then
                invoke(nav.rootHandle, 'LoaderReady')
            end
        elseif mode == 'push' then
            applyOpen(intent.target or {}, params, 'push')
        elseif mode == 'pop' then
            applyOpen({}, params, 'pop')
        else
            applyOpen(intent.target or {}, params, 'replace')
        end
    end

    local function drain()
        if nav.transition ~= nil then return end
        while #nav.pending > 0 do
            local nextEntry = table.remove(nav.pending, 1)
            nav.transition = nextEntry
            processNavigation(nextEntry)
            nav.transition = nil
        end
    end

    function nav.request(intent, params)
        nav.pending[#nav.pending + 1] = { intent = intent, params = params }
        drain()
    end

    function nav.showLoader(params)
        showLoader(params)
    end

    function nav.finishLoader()
        finishLoader()
    end

    function nav.setLoaderHandle(handle)
        nav.loaderHandle = handle
    end

    function nav.getTop()
        return nav.stack[#nav.stack]
    end

    function nav.updateTop(dt)
        if nav.transition ~= nil then return end
        local top = nav.getTop()
        if top == nil then return end
        local rt = nav.getScreen(top.id)
        if rt ~= nil and rt.handle ~= nil then
            invoke(rt.handle, 'OnUpdate', dt)
        end
    end

    function nav.handleGameEvent(event, payload)
        if event == 'avalanche_caught' then
            nav.runOver = true
            nav.lastGameEvent = { event = event, payload = payload, runGen = nav.runGen }
            -- 局终先记录，再走导航；不依赖当前栈顶是否处理。
            nav.request({ action = 'catch' }, payload)
            return
        end
        if event == 'avalanche_near' then
            nav.near = {
                level = payload and payload.level or 0,
                distance = payload and payload.distance or 0,
                runGen = nav.runGen
            }
            local top = nav.stack[#nav.stack]
            if top ~= nil then
                local rt = nav.getScreen(top.id)
                if rt ~= nil then invoke(rt.handle, 'OnGameEvent', event, nav.near) end
            end
        end
    end

    local function maybeFinishLoader()
        if not nav.loaderActive or nav.bridge == nil then return end
        local ready = nav.runStarted and (nav.bridge.worldReady and nav.bridge.fitDone)
            or (not nav.runStarted and nav.bridge.worldReady)
        if ready then
            invoke(nav.rootHandle, 'LoaderReady')
        end
    end

    function nav.onPoolReady(name, generation)
        if nav.bridge ~= nil and nav.bridge.onPoolReady ~= nil then
            nav.bridge.onPoolReady(name, generation)
        end
        maybeFinishLoader()
    end

    function nav.onFitDone(generation)
        if generation ~= nil and generation ~= nav.runGen then return end
        if nav.bridge ~= nil and nav.bridge.onFitDone ~= nil then
            nav.bridge.onFitDone(generation)
        end
        maybeFinishLoader()
    end

    function nav.setRunReady(runGen)
        nav.runStarted = true
        nav.paused = false
        nav.runGen = runGen or (nav.runGen + 1)
    end

    return nav
end

return M

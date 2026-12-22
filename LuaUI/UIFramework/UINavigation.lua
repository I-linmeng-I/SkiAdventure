-- 导航队列与原子界面状态转换。
-- 所有栈操作都由这里执行；界面只通过 UIRoot 发导航意图。
local M = {}

---@class UINav
---@field bridge table
---@field getScreen fun(id:string):table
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
---@field readyNames table
---@field readyCount integer
---@field near table|nil
---@field lastGameEvent table|nil
---@field request fun(intent:table, params?:table)
---@field handleGameEvent fun(event:string, payload?:table)
---@field onPoolReady fun(name:string, generation?:integer)
---@field onFitDone fun(generation?:integer)
---@field setRunReady fun(runGen?:integer)

local function cloneTarget(list)
    local out = {}
    for i = 1, #list do out[i] = { id = list[i] } end
    return out
end

function M.new(bridge, getScreen, screenConfig)
    local nav = {
        bridge = bridge,
        getScreen = getScreen,
        config = screenConfig,
        stack = {},
        pending = {},
        transition = nil,
        runOver = false,
        runGen = 0,
        runStarted = false,
        paused = false,
        blocker = nil,
        readyNames = {},
        readyCount = 0,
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

    local function closeEntry(entry)
        local rt = nav.getScreen(entry.id)
        if rt == nil then return end
        invoke(rt.handle, 'OnClose')
        rt.open = false
        rt.object:SetActive(false)
    end

    local function openEntry(entry, params)
        local rt = nav.getScreen(entry.id)
        if rt == nil then return end
        rt.object:SetActive(true)
        rt.open = true
        local p = params or {}
        p.rootHandle = nav.rootHandle
        invoke(rt.handle, 'OnOpen', p)
    end

    local function resumeEntry(entry)
        local rt = nav.getScreen(entry.id)
        if rt == nil then return end
        rt.object:SetActive(true)
        rt.open = true
        invoke(rt.handle, 'OnResume')
    end

    local function setBlocker(enabled)
        local top = nav.stack[#nav.stack]
        local cfg = top and nav.config[top.id] or nil
        local blocked = cfg ~= nil and cfg.blocksGameInput == true
        local blocker = nav.blocker
        if blocker ~= nil then
            blocker:SetActive(enabled and blocked or false)
            blocker.interactable = enabled and blocked or false
        end
    end

    local function activateTop(previous)
        -- 只激活栈顶；被盖住的界面保持已打开但隐藏。
        for i = 1, #nav.stack do
            local rt = nav.getScreen(nav.stack[i].id)
            if rt ~= nil then rt.object:SetActive(i == #nav.stack) end
        end
        setBlocker(true)
        local top = nav.stack[#nav.stack]
        if top == nil then return end
        if previous == nil or previous.id ~= top.id then
            local rt = nav.getScreen(top.id)
            if rt ~= nil and rt.open then
                invoke(rt.handle, 'OnResume')
            end
        end
    end

    local function applyOpen(targets, params, mode)
        local old = nav.stack
        local oldTop = old[#old]
        local newStack = cloneTarget(targets)

        if mode == 'push' then
            newStack = cloneTarget(old)
            for i = 1, #targets do newStack[#newStack + 1] = { id = targets[i] } end
        elseif mode == 'pop' then
            newStack = cloneTarget(old)
            if #newStack > 0 then newStack[#newStack] = nil end
        end

        -- 关闭从旧栈移出的界面。替换时即使中间有多个界面，也全部关闭，不调恢复。
        local keep = {}
        for i = 1, #newStack do keep[newStack[i].id] = true end
        local closed = {}
        for i = #old, 1, -1 do
            local entry = old[i]
            if not keep[entry.id] and not closed[entry.id] then
                closed[entry.id] = true
                closeEntry(entry)
            end
        end

        nav.stack = newStack

        if mode == 'replace' then
            for i = 1, #newStack do
                local rt = nav.getScreen(newStack[i].id)
                if rt ~= nil then
                    rt.object:SetActive(false)
                    rt.open = false
                end
            end
            local top = newStack[#newStack]
            if top ~= nil then
                openEntry(top, params)
                activateTop(oldTop)
            else
                setBlocker(false)
            end
            return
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
        activateTop(oldTop)
    end

    local function processNavigation(entry)
        local intent = entry.intent
        local params = entry.params
        local mode = intent.mode or 'replace'

        if intent.action == 'start' or intent.action == 'restart' then
            nav.runOver = false
            nav.paused = false
            local runGen = callBridge(intent.action == 'restart' and 'restartRun' or 'startRun')
            nav.runGen = runGen or nav.runGen
            nav.runStarted = true
            applyOpen({ 'ScreenHUD' }, params, 'replace')
        elseif intent.action == 'pause' then
            nav.paused = true
            callBridge('pause')
            applyOpen({ 'ScreenPause' }, params, 'push')
        elseif intent.action == 'resume' then
            nav.paused = false
            callBridge('resume')
            applyOpen({}, params, 'pop')
        elseif intent.action == 'home' then
            nav.runOver = false
            nav.runStarted = false
            nav.paused = false
            callBridge('returnToHome')
            applyOpen({ 'ScreenHome' }, params, 'replace')
        elseif intent.action == 'catch' then
            nav.runOver = true
            applyOpen({ 'ScreenPause' }, params, 'replace')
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

    function nav.onPoolReady(name, generation)
        if generation ~= nil and generation ~= nav.runGen then return end
        if nav.bridge ~= nil and nav.bridge.onPoolReady ~= nil then
            nav.bridge.onPoolReady(name, generation)
        end
    end

    function nav.onFitDone(generation)
        if generation ~= nil and generation ~= nav.runGen then return end
        if nav.bridge ~= nil and nav.bridge.onFitDone ~= nil then
            nav.bridge.onFitDone(generation)
        end
    end

    function nav.setRunReady(runGen)
        nav.runStarted = true
        nav.paused = false
        nav.runGen = runGen or (nav.runGen + 1)
        nav.readyNames = {}
        nav.readyCount = 0
    end

    return nav
end

return M

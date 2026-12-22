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

local function cloneStack(stack)
    local out = {}
    for i = 1, #stack do out[i] = { id = stack[i].id } end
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
            if rt.content ~= nil then rt.content:SetActive(false) end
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
        rt.content:SetActive(true)
        rt.open = true
        local p = params or {}
        p.rootHandle = nav.rootHandle
        p.content = rt.content
        invoke(rt.handle, 'OnOpen', p)
    end

    local function resumeEntry(entry)
        local rt = nav.getScreen(entry.id)
        if rt == nil then return end
        if rt.content == nil then createContent(entry) end
        rt.content:SetActive(true)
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
        local oldTop = old[#old]
        local newStack

        if mode == 'push' then
            newStack = cloneStack(old)
            for i = 1, #targets do newStack[#newStack + 1] = { id = targets[i] } end
        elseif mode == 'pop' then
            newStack = cloneStack(old)
            if #newStack <= 1 then
                error('UI 出栈失败: 栈深不足，当前栈深=' .. tostring(#newStack))
            end
            newStack[#newStack] = nil
        else
            newStack = cloneTarget(targets)
        end

        local newTop = newStack[#newStack]
        local keep = {}
        for i = 1, #newStack do keep[newStack[i].id] = true end

        -- 离开新栈的所有旧界面（无论主界面还是次级菜单）一律关闭并销毁内容根；
        -- 仍留在新栈里但不再是栈顶的旧栈顶界面（被次级菜单压住的主界面）只挂起并停用，保留内容根。
        local handled = {}
        for i = #old, 1, -1 do
            local entry = old[i]
            if not handled[entry.id] then
                handled[entry.id] = true
                if not keep[entry.id] then
                    closeEntry(entry, false)
                elseif oldTop ~= nil and entry.id == oldTop.id and (newTop == nil or newTop.id ~= entry.id) then
                    closeEntry(entry, true)
                end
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

        if newTop ~= nil then
            local rt = nav.getScreen(newTop.id)
            if rt ~= nil and not rt.open then
                openEntry(newTop, params)
            else
                resumeEntry(newTop)
            end
        end
        setBlocker(newTop ~= nil)
    end

    local function processNavigation(entry)
        local intent = entry.intent
        local params = entry.params
        local mode = intent.mode or 'replace'

        -- 加载层未收起（初始加载 / 死亡重载）期间，点击开始按钮或地图都不能开局。
        if (intent.action == 'start' or intent.action == 'restart' or intent.action == 'switch_scene') and nav.loaderActive then
            return
        end
        -- 已在 HUD 时重复的开始意图（例如按钮与全屏遮罩同帧各命中一次）直接丢弃。
        if intent.action == 'start' then
            local top = nav.stack[#nav.stack]
            if top ~= nil and top.id == 'ScreenHUD' then return end
        end

        if intent.action == 'start' then
            nav.runOver = false
            nav.paused = false
            -- 点开始 / 点地图：直接解冻当前固定场景，不弹加载层、不重载地形。
            local runGen = callBridge('startRun')
            nav.runGen = runGen or nav.runGen
            nav.runStarted = true
            applyOpen({ 'ScreenHUD' }, params, 'replace')
        elseif intent.action == 'restart' then
            nav.runOver = false
            nav.paused = false
            -- 重开：弹加载层盖住回填，回到开局场景（滚动归零 + 开局种子），回填完成后自动开滑。
            showLoader(params)
            local runGen = callBridge('restartRun')
            nav.runGen = runGen or nav.runGen
            nav.runStarted = true
            applyOpen({ 'ScreenHUD' }, params, 'replace')
        elseif intent.action == 'pause' then
            local top = nav.stack[#nav.stack]
            if top ~= nil and top.id == 'ScreenPause' then return end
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
            -- 本局滑过（开过局）才需要回到开局场景；商店 / 设置从开始页返回时世界没动过，只切界面。
            if nav.runStarted then
                showLoader(params)
                local runGen = callBridge('returnToHome')
                nav.runGen = runGen or nav.runGen
            end
            nav.runOver = false
            nav.runStarted = false
            nav.paused = false
            applyOpen({ 'ScreenHome' }, params, 'replace')
        elseif intent.action == 'catch' then
            -- 死亡：弹加载层并回到开局小屋（换随机种子生成小屋之后的地形），加载完回开始页等玩家再点。
            nav.runOver = true
            nav.paused = false
            nav.near = nil
            showLoader(params)
            local runGen = callBridge('reloadWorld')
            nav.runGen = runGen or nav.runGen
            nav.runStarted = false
            applyOpen({ 'ScreenHome' }, params, 'replace')
        elseif intent.action == 'switch_scene' then
            -- 换地图：走同一条重载流程（沿用渲染顺序表重载新场景模板，不重建池），回到新场景开始页。
            nav.runOver = false
            nav.paused = false
            nav.near = nil
            showLoader(params)
            local runGen = callBridge('switchScene', intent.scene)
            nav.runGen = runGen or nav.runGen
            nav.runStarted = false
            applyOpen({ 'ScreenHome' }, params, 'replace')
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
        -- 初始加载与死亡重载都必须等世界建池完成 + 首屏地形/实体回填完成，避免露出半成品场景。
        local ready = nav.bridge.worldReady and nav.bridge.fitDone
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

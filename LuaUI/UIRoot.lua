-- UI 根：唯一导航入口、唯一游戏服务入口、唯一反向事件订阅者。
-- 具体界面脚本只通过导航意图和 ButtonRouter 工作，不持有游戏句柄。
local WC = require('WorldConfig')
local Nav = require('UIFramework/UINavigation')
local Bridge = require('UIFramework/UIGameBridge')

local screenDefs = {
    ScreenHome = { script = 'UIScreens/ScreenHome', contentName = 'ScreenHomeContainer', template = nil, kind = 'primary', blocksGameInput = true },
    ScreenShop = { script = 'UIScreens/ScreenShop', contentName = 'ScreenShopContainer', template = nil, kind = 'primary', blocksGameInput = true },
    ScreenHUD = { script = 'UIScreens/ScreenHUD', contentName = 'ScreenHUDContainer', template = nil, kind = 'primary', blocksGameInput = false },
    ScreenPause = { script = 'UIScreens/ScreenPause', contentName = 'ScreenPauseContainer', template = nil, kind = 'modal', blocksGameInput = true },
    ScreenSettings = { script = 'UIScreens/ScreenSettings', contentName = 'ScreenSettingsContainer', template = nil, kind = 'modal', blocksGameInput = true },
}

local loaderDef = {
    script = 'UIScreens/ScreenLoader',
    contentName = 'ScreenLoaderContainer',
    template = nil,
    kind = 'overlay',
    blocksGameInput = true,
}

---@type UINav
local root = nil
local screens = {}
local blocker = nil
local gameHandle = nil
local eventBoard = nil

local function getScreen(id)
    local rt = screens[id]
    if rt ~= nil then return rt end
    local def = screenDefs[id]
    if def == nil then error('UI 界面未登记: ' .. tostring(id)) end
    local ctl = script.object:GetChild(id)
    if ctl == nil then error('UI 界面容器缺失: ' .. id) end
    local handle = WC.GetScript(ctl, def.script)
    if handle == nil then error('UI 界面脚本缺失: ' .. def.script) end
    rt = { id = id, object = ctl, handle = handle, open = false, content = nil }
    screens[id] = rt
    return rt
end

local function ensureGame()
    if gameHandle ~= nil then return gameHandle end
    local front = script.object.parent and script.object.parent:GetChild('FrontRoot') or nil
    if front ~= nil then
        gameHandle = WC.GetScript(front, 'FrontLayer/FrontRoot')
    end
    return gameHandle
end

local function ensureEventBoard()
    if eventBoard ~= nil then return eventBoard end
    local parent = script.object.parent
    if parent ~= nil then
        eventBoard = WC.GetScript(parent, 'GlobalLayer/GlobalEventBoard')
    end
    return eventBoard
end

local function ensureBlocker()
    if blocker ~= nil then return blocker end
    local ctl = script.object:GetChild('UIMask')
    if ctl == nil then error('UI 遮罩容器缺失: UIMask') end
    blocker = ctl
    return blocker
end

function OnInit()
    script:EnableUpdate(true)
    ensureBlocker()
    for id in pairs(screenDefs) do getScreen(id) end
    local bridge = Bridge.new({ gameHandle = ensureGame(), readyTarget = WC.ReadyTargetCount })
    root = Nav.new(bridge, getScreen, screenDefs, loaderDef)
    local loaderHost = script.object:GetChild('ScreenLoader')
    if loaderHost ~= nil then
        root.setLoaderHandle({ object = loaderHost, handle = WC.GetScript(loaderHost, loaderDef.script) })
    end
    root.blocker = ensureBlocker()
    root.rootHandle = script
    root.request({ mode = 'replace', target = { 'ScreenHome' } })
    root.showLoader(nil)
    local board = ensureEventBoard()
    if board ~= nil and board.Invoke ~= nil then
        board:Invoke('Subscribe', script, 'OnGameEvent')
    end
end

function OnUpdate(dt)
    if root == nil then return end
    if root.transition ~= nil then return end
    local top = root.stack[#root.stack]
    if top == nil then return end
    local rt = getScreen(top.id)
    if rt ~= nil and rt.handle ~= nil then
        rt.handle:Invoke('OnUpdate', dt)
    end
end

-- 游戏侧回报：只更新就绪门闩，不直接操作界面。
function ReportPoolReady(name, generation)
    if root == nil then return end
    root.onPoolReady(name, generation)
end

function ReportFitDone(generation)
    if root == nil then return end
    root.onFitDone(generation)
end

function ResetRunState(runGen)
    if root == nil then return end
    root.setRunReady(runGen)
end

function PauseGame()
    if root == nil then return end
    root.paused = true
    if root.bridge ~= nil and root.bridge.pause ~= nil then root.bridge.pause() end
end

function ResumeGame()
    if root == nil then return end
    root.paused = false
    if root.bridge ~= nil and root.bridge.resume ~= nil then root.bridge.resume() end
end

function ReturnToHome()
    if root == nil then return end
    root.runOver = false
    root.paused = false
    if root.bridge ~= nil and root.bridge.returnToHome ~= nil then root.bridge.returnToHome() end
end

-- 导航意图入口：界面只调用这里，不直接改栈。
function Navigate(request)
    if root == nil or request == nil then return end
    root.request(request)
end

function SetRootHandle(handle)
    if root ~= nil then root.rootHandle = handle end
end

-- 界面按钮点击入口：界面脚本只报自己的 id 和按钮序号。
function OnScreenIntent(screenId, index)
    if root == nil then return end
    if screenId == 'ScreenHome' and index == 1 then
        root.request({ action = 'start' })
    elseif screenId == 'ScreenHUD' and index == 1 then
        root.request({ action = 'pause' })
    elseif screenId == 'ScreenPause' then
        if index == 1 then
            root.request({ action = 'resume' })
        elseif index == 2 then
            root.request({ action = 'restart' })
        elseif index == 3 then
            root.request({ action = 'home' })
        end
    elseif (screenId == 'ScreenSettings' or screenId == 'ScreenShop') and index == 1 then
        root.request({ action = 'home' })
    end
end

-- 游戏事件唯一入口（由事件黑板回调）。
-- 加载界面完成加载内容就绪，交给加载界面播退出动画；动画结束后再销毁。
function LoaderReady()
    if root == nil then return end
    if root.loaderHandle ~= nil then
        root.loaderHandle.handle:Invoke('OnReady')
    end
end

-- 加载界面退出动画结束：销毁本次创建的内容根。
function LoaderFinished()
    if root == nil then return end
    root.finishLoader()
end

function OnGameEvent(event, payload)
    if root == nil then return end
    root.handleGameEvent(event, payload)
end

-- UI 根：唯一导航入口、唯一游戏服务入口、唯一反向事件订阅者。
-- 具体界面脚本只通过导航意图和 ButtonRouter 工作，不持有游戏句柄。
local WC = require('WorldConfig')
local UIConfig = require('UIConfig')
local Nav = require('UIFramework/UINavigation')
local Bridge = require('UIFramework/UIGameBridge')

-- 界面表从 UIConfig 派生：模板索引与按钮表都住在配置里，本文件只做组装。
local screenDefs = {}
for name, def in pairs(UIConfig.Screens) do
    screenDefs[name] = {
        script = def.script,
        template = UIConfig.Templates[name] or 0,
        kind = def.kind,
        blocksGameInput = def.blocksGameInput,
        Buttons = def.Buttons,
    }
end

local loaderDef = {
    script = UIConfig.Loader.script,
    template = UIConfig.Templates.ScreenLoader or 0,
    kind = UIConfig.Loader.kind,
    blocksGameInput = UIConfig.Loader.blocksGameInput,
}

---@type UINav
local root = nil
local screens = {}
local blocker = nil
local gameHandle = nil
local eventBoard = nil
local bootPending = false
-- 控件生命周期（OnInit 那一帧）不能实例化控件，开界面要等第一帧 OnUpdate。
local pendingOpen = false
-- 开始页一键切地图的当前索引（对应 WorldConfig.SceneOrder）
local sceneIdx = 1
for i = 1, #WC.SceneOrder do
    if WC.SceneOrder[i] == WC.ActiveScene then sceneIdx = i break end
end

-- 界面脚本句柄由子脚本反向登记：父容器脚本的 OnInit 早于子控件脚本的 OnInit，
-- 那一刻在父里主动取子脚本句柄会拿到 nil（控件找得到、脚本还没起）。
-- 依据见 memo client-platform-pitfalls 第 86-88 行。
local function getScreen(id)
    local rt = screens[id]
    if rt == nil then return nil end
    return rt
end

-- 五个界面 + 加载层全部登记齐后，才建导航栈、开加载层。
local finishBoot

-- 子界面脚本在自家 OnInit 里调这个，把自己登记给 UIRoot（子脚本 OnInit 一定晚于本脚本 OnInit）。
function RegisterScreen(name, handle)
    local def = screenDefs[name]
    if def == nil then error('UI 界面未登记: ' .. tostring(name)) end
    local ctl = script.object:GetChild(name)
    if ctl == nil then error('UI 界面容器缺失: ' .. name) end
    screens[name] = { id = name, object = ctl, handle = handle, open = false, content = nil }
    if finishBoot then finishBoot() end
end

-- 加载层单独登记（名字不在 screenDefs 里）。
function RegisterLoader(handle)
    local ctl = script.object:GetChild('ScreenLoader')
    if ctl == nil then error('UI 加载层容器缺失: ScreenLoader') end
    screens.Loader = { id = 'Loader', object = ctl, handle = handle, open = false, content = nil }
    if finishBoot then finishBoot() end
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
    local mask = ensureBlocker()
    local bridge = Bridge.new({ gameHandle = ensureGame() })
    root = Nav.new(bridge, getScreen, screenDefs, loaderDef)
    root.blocker = mask
    root.rootHandle = script
    -- 开始页的「点地图任意位置直接开局」由全屏遮罩接管（不需要美术额外摆点击区）。
    mask:AddCursorEventListener(Enum.CursorEventType.CursorDown, function()
        if root == nil or root.loaderActive then return end
        local top = root.getTop()
        if top ~= nil and top.id == 'ScreenHome' then
            root.request({ action = 'start' })
        end
    end)
    -- 不在这里取子脚本句柄：它们还没 OnInit，等子脚本反向登记后由 finishBoot 收尾。
    bootPending = true
end

-- 五个界面 + 加载层全部登记齐后，才建导航栈、开加载层。
finishBoot = function()
    if not bootPending then return end
    for id in pairs(screenDefs) do
        if screens[id] == nil then return end
    end
    if screens.Loader == nil then return end
    bootPending = false
    local board = ensureEventBoard()
    if board ~= nil and board.Invoke ~= nil then
        board:Invoke('Subscribe', script, 'OnGameEvent')
    end
    -- 控件生命周期（所有 OnInit 所在的这一帧）里不能实例化控件，开界面推到第一帧 OnUpdate。
    pendingOpen = true
end

local function drainPendingOpen()
    if not pendingOpen then return end
    pendingOpen = false
    root.setLoaderHandle({ object = screens.Loader.object, handle = screens.Loader.handle })
    root.request({ mode = 'replace', target = { 'ScreenHome' } })
    -- 初始加载要等建池 + 首屏地形/实体回填都完成；若两者在开屏前已经完成，就不用再开加载层。
    local bridge = root.bridge
    if not (bridge ~= nil and bridge.worldReady and bridge.fitDone) then
        root.showLoader(nil)
    end
end

function OnUpdate(dt)
    if root == nil then return end
    -- OnInit 那一帧 FrontRoot 的子脚本还没起，GetScripts() 取不到句柄 ⇒ 每帧补取一次，取到就用。
    if gameHandle == nil then
        local handle = ensureGame()
        if handle ~= nil and root.bridge ~= nil and root.bridge.setGameHandle ~= nil then
            root.bridge.setGameHandle(handle)
        end
    end
    drainPendingOpen()
    root.updateTop(dt)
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
    root.request({ action = 'pause' })
end

function ResumeGame()
    if root == nil then return end
    root.request({ action = 'resume' })
end

function ReturnToHome()
    if root == nil then return end
    root.request({ action = 'home' })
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
    elseif screenId == 'ScreenHome' and index == 2 then
        sceneIdx = (sceneIdx % #WC.SceneOrder) + 1
        root.request({ action = 'switch_scene', scene = WC.SceneOrder[sceneIdx] })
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
    if root.loaderHandle ~= nil and root.loaderHandle.handle ~= nil then
        root.loaderHandle.handle:Invoke('OnReady')
    end
end

-- 加载界面退出动画结束：销毁本次创建的内容根。
function LoaderFinished()
    if root == nil then return end
    root.finishLoader()
end

-- HUD 只读查询：一次返回 分数、倍率、本局金币、最新雪崩接近状态（避免 UI 界面直连游戏）
function QueryHUDState()
    if root == nil or root.bridge == nil then return 0, 1, 0, nil end
    local score, mult, coins = root.bridge.getScore()
    return score, mult, coins, root.near
end

function OnGameEvent(event, payload)
    if root == nil then return end
    root.handleGameEvent(event, payload)
end

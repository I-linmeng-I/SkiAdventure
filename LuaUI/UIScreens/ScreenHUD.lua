-- 游戏 HUD：暂停入口 + 雪崩警告 + 本局金币数量。
-- 按钮名与掩码位顺序来自 UIConfig.Screens.ScreenHUD.Buttons。
-- 稳态 0 写/帧：按 0.1s 间隔拉取只读状态，数值/显隐变化时才写控件。
local Screen = require('UIScreens/ScreenBase')
local UIConfig = require('UIConfig')

local HUD_CFG = UIConfig.Screens.ScreenHUD
local HUD_CONTROLS = HUD_CFG.Controls
local POLL_INTERVAL = HUD_CFG.pollInterval

local screen = Screen.new({ id = 'ScreenHUD' })
local warnCtl = nil
local coinText = nil
local lastCoins = nil
local lastWarn = nil
local pollTimer = 0

screen.state[1].handler = function() screen.submit(1) end

local function applyWarn(visible)
    if warnCtl == nil or warnCtl.alive == false then return end
    if lastWarn ~= visible then
        lastWarn = visible
        warnCtl:SetVisible(visible)
    end
end

local function applyCoins(coins)
    if coinText == nil or coinText.alive == false then return end
    if lastCoins ~= coins then
        lastCoins = coins
        coinText.text = tostring(coins)
    end
end

local function bindControls(content)
    if content == nil then
        warnCtl = nil
        coinText = nil
        return
    end
    warnCtl = content:GetChild(HUD_CONTROLS.avalancheWarn)
    coinText = content:GetChild(HUD_CONTROLS.coinText)
end

local function pullHUD()
    if screen.rootHandle == nil or screen.rootHandle.Invoke == nil then return end
    local _, _, coins, near = screen.rootHandle:Invoke('QueryHUDState')
    applyCoins(coins or 0)
    local warnVisible = near ~= nil and (near.level or 0) > 0
    applyWarn(warnVisible)
end

screen.onOpen = function(params)
    bindControls(params and params.content or screen.content)
    lastCoins = nil
    lastWarn = nil
    pollTimer = 0
    pullHUD()
end

screen.onResume = function()
    bindControls(screen.content)
    lastCoins = nil
    lastWarn = nil
    pollTimer = 0
    pullHUD()
end

screen.onClose = function()
    warnCtl = nil
    coinText = nil
    lastCoins = nil
    lastWarn = nil
    pollTimer = 0
end

function OnInit()
    -- 反向登记给 UIRoot：父容器脚本的 OnInit 早于本脚本，那时它主动取本句柄会拿到 nil。
    script.object.parent:GetScripts()[1]:Invoke('RegisterScreen', 'ScreenHUD', script)
end

function OnOpen(params) screen.openWith(params, params and params.rootHandle) end

function OnClose() screen.close() end

function OnSuspend() screen.suspend() end

function OnResume(content) screen.resume(content) end

function OnUpdate(dt)
    if not screen.open then return end
    pollTimer = pollTimer + dt
    if pollTimer < POLL_INTERVAL then return end
    pollTimer = 0
    pullHUD()
end

function OnGameEvent(event, payload)
    if event ~= 'avalanche_near' then return end
    local warnVisible = payload ~= nil and (payload.level or 0) > 0
    applyWarn(warnVisible)
end

function OnButton(index) screen.dispatchClick(index) end

-- 游戏 HUD 占位：只保留暂停入口，不实现具体 HUD 内容。
local Screen = require('UIScreens/ScreenBase')

local screen = Screen.new({
    id = 'ScreenHUD',
    state = {
        { button = 'PauseButton', handler = function() end, enabled = true },
    },
})

screen.state[1].handler = function() screen.submit(1) end

function OnInit() end

function OnOpen(params) screen.openWith(params, params and params.rootHandle) end

function OnClose() screen.close() end

function OnSuspend() screen.suspend() end

function OnResume(content) screen.resume(content) end

function OnUpdate(dt) end

function OnButton(index) screen.dispatchClick(index) end

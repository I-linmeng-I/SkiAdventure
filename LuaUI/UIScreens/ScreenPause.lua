-- 暂停页占位：按钮只发导航意图。
local Screen = require('UIScreens/ScreenBase')

local screen = Screen.new({
    id = 'ScreenPause',
    state = {
        { button = 'ResumeButton',  handler = function() end, enabled = true },
        { button = 'RestartButton', handler = function() end, enabled = true },
        { button = 'HomeButton',    handler = function() end, enabled = true },
    },
})

screen.state[1].handler = function() screen.submit(1) end
screen.state[2].handler = function() screen.submit(2) end
screen.state[3].handler = function() screen.submit(3) end

function OnInit() end

function OnOpen(params) screen.openWith(params, params and params.rootHandle) end

function OnClose() screen.close() end

function OnResume(content) screen.resume(content) end

function OnButton(index) screen.dispatchClick(index) end

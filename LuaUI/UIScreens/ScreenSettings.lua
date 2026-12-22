-- 设置页占位：返回按钮只保留状态表结构。
local Screen = require('UIScreens/ScreenBase')

local screen = Screen.new({
    id = 'ScreenSettings',
    state = {
        { button = 'BackButton', handler = function() end, enabled = true },
    },
})

screen.state[1].handler = function() screen.submit(1) end

function OnInit() end

function OnOpen(params) screen.openWith(params, params and params.rootHandle) end

function OnClose() screen.close() end

function OnResume(content) screen.resume(content) end

function OnButton(index) screen.dispatchClick(index) end

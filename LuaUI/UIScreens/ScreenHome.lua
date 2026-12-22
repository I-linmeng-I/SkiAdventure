-- 开始页占位：按钮名与最终 UI 清单纯属接口占位。
local Screen = require('UIScreens/ScreenBase')

local screen = Screen.new({
    id = 'ScreenHome',
    state = {
        { button = 'StartButton', handler = function() end, enabled = true },
    },
})

screen.state[1].handler = function() screen.submit(1) end

function OnInit() end

function OnOpen(params) screen.openWith(params, params and params.rootHandle) end

function OnClose() screen.close() end

function OnSuspend() screen.suspend() end

function OnResume(content) screen.resume(content) end

function OnButton(index) screen.dispatchClick(index) end

-- 暂停页占位：按钮只发导航意图；按钮名与掩码位顺序来自 UIConfig.Screens.ScreenPause.Buttons。
local Screen = require('UIScreens/ScreenBase')

local screen = Screen.new({ id = 'ScreenPause' })

screen.state[1].handler = function() screen.submit(1) end
screen.state[2].handler = function() screen.submit(2) end
screen.state[3].handler = function() screen.submit(3) end

screen.onOpen = function(params)
    -- 局终复用暂停占位页时禁用「继续游戏」，避免栈深为 1 时误点出栈。
    screen.state[1].enabled = not (params and params.isGameOver == true)
end

function OnInit()
    -- 反向登记给 UIRoot：父容器脚本的 OnInit 早于本脚本，那时它主动取本句柄会拿到 nil。
    script.object.parent:GetScripts()[1]:Invoke('RegisterScreen', 'ScreenPause', script)
end

function OnOpen(params) screen.openWith(params, params and params.rootHandle) end

function OnClose() screen.close() end

function OnResume(content) screen.resume(content) end

function OnButton(index) screen.dispatchClick(index) end

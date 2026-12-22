-- 开始页占位：按钮名与掩码位顺序来自 UIConfig.Screens.ScreenHome.Buttons。
local Screen = require('UIScreens/ScreenBase')

local screen = Screen.new({ id = 'ScreenHome' })

screen.state[1].handler = function() screen.submit(1) end
screen.state[2].handler = function() screen.submit(2) end

function OnInit()
    -- 反向登记给 UIRoot：父容器脚本的 OnInit 早于本脚本，那时它主动取本句柄会拿到 nil。
    script.object.parent:GetScripts()[1]:Invoke('RegisterScreen', 'ScreenHome', script)
end

function OnOpen(params) screen.openWith(params, params and params.rootHandle) end

function OnClose() screen.close() end

function OnSuspend() screen.suspend() end

function OnResume(content) screen.resume(content) end

function OnButton(index) screen.dispatchClick(index) end

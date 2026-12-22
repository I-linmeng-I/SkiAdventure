-- 设置页占位：返回按钮只保留状态表结构；按钮名来自 UIConfig.Screens.ScreenSettings.Buttons。
local Screen = require('UIScreens/ScreenBase')

local screen = Screen.new({ id = 'ScreenSettings' })

screen.state[1].handler = function() screen.submit(1) end

function OnInit()
    -- 反向登记给 UIRoot：父容器脚本的 OnInit 早于本脚本，那时它主动取本句柄会拿到 nil。
    script.object.parent:GetScripts()[1]:Invoke('RegisterScreen', 'ScreenSettings', script)
end

function OnOpen(params) screen.openWith(params, params and params.rootHandle) end

function OnClose() screen.close() end

function OnResume(content) screen.resume(content) end

function OnButton(index) screen.dispatchClick(index) end

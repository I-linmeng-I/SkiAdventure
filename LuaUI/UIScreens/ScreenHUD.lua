-- 游戏 HUD 占位：只保留暂停入口，不实现具体 HUD 内容。
-- 按钮名与掩码位顺序来自 UIConfig.Screens.ScreenHUD.Buttons。
local Screen = require('UIScreens/ScreenBase')

local screen = Screen.new({ id = 'ScreenHUD' })

screen.state[1].handler = function() screen.submit(1) end

function OnInit()
    -- 反向登记给 UIRoot：父容器脚本的 OnInit 早于本脚本，那时它主动取本句柄会拿到 nil。
    script.object.parent:GetScripts()[1]:Invoke('RegisterScreen', 'ScreenHUD', script)
end

function OnOpen(params) screen.openWith(params, params and params.rootHandle) end

function OnClose() screen.close() end

function OnSuspend() screen.suspend() end

function OnResume(content) screen.resume(content) end

function OnUpdate(dt) end

function OnButton(index) screen.dispatchClick(index) end

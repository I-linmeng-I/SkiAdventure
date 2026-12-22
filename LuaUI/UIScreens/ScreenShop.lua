-- 商店页占位：具体商品与列表等到 UI 清单确定后再接入。
-- 按钮名与掩码位顺序来自 UIConfig.Screens.ScreenShop.Buttons。
local Screen = require('UIScreens/ScreenBase')

local screen = Screen.new({ id = 'ScreenShop' })

screen.state[1].handler = function() screen.submit(1) end

function OnInit()
    -- 反向登记给 UIRoot：父容器脚本的 OnInit 早于本脚本，那时它主动取本句柄会拿到 nil。
    script.object.parent:GetScripts()[1]:Invoke('RegisterScreen', 'ScreenShop', script)
end

function OnOpen(params) screen.openWith(params, params and params.rootHandle) end

function OnClose() screen.close() end

function OnResume(content) screen.resume(content) end

function OnButton(index) screen.dispatchClick(index) end

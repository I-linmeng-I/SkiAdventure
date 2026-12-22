-- 商店页占位：具体商品与列表等到 UI 清单确定后再接入。
local Screen = require('UIScreens/ScreenBase')

local screen = Screen.new({
    id = 'ScreenShop',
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

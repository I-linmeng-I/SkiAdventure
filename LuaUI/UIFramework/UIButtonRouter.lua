-- 按钮路由：按当前状态表绑定 / 解绑按钮，并维护 interactable。
-- 所有界面共用这一份，界面脚本不自行维护监听器。
local State = require('UIFramework/UIState')

local M = {}

local function getControl(screenRuntime, screenObject, buttonName)
    local ctl = screenObject:GetChild(buttonName)
    if ctl == nil then
        error('UI 按钮缺失: ' .. tostring(buttonName) .. ' @ ' .. tostring(screenRuntime.id or screenObject))
    end
    return ctl
end

function M.apply(screenRuntime, screenObject, state)
    local oldListeners = screenRuntime.buttonListeners or {}
    local newListeners = {}

    -- 先退订旧掩码的按钮，避免状态切换时重复挂监听。
    for i = 1, #oldListeners do
        local item = oldListeners[i]
        if item.ctl ~= nil and item.handler ~= nil then
            item.ctl:RemoveCursorEventListener(Enum.CursorEventType.CursorDown, item.handler)
        end
    end

    for i = 1, #state do
        local entry = state[i]
        local ctl = getControl(screenRuntime, screenObject, entry.button)
        local enabled = entry.enabled ~= false
        -- 按钮是 CursorEventArea 控件：没有 interactable 字段，只有 raycastTarget。
        ctl.raycastTarget = enabled
        if enabled then
            local listener = function()
                if screenRuntime.dispatchClick ~= nil then
                    screenRuntime.dispatchClick(i)
                end
            end
            ctl:AddCursorEventListener(Enum.CursorEventType.CursorDown, listener)
            newListeners[#newListeners + 1] = { ctl = ctl, handler = listener }
        end
    end

    screenRuntime.buttonListeners = newListeners
    screenRuntime.buttonMask = State.maskOf(state)
end

function M.clear(screenRuntime, screenObject)
    local listeners = screenRuntime.buttonListeners or {}
    for i = 1, #listeners do
        local item = listeners[i]
        if item.ctl ~= nil and item.handler ~= nil then
            item.ctl:RemoveCursorEventListener(Enum.CursorEventType.CursorDown, item.handler)
        end
    end
    screenRuntime.buttonListeners = {}
    screenRuntime.buttonMask = 0
end

return M

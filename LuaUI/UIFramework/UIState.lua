-- 界面状态表工具：按钮顺序就是位值来源。
-- 状态表每项：{ button = 'Name', handler = function, enabled = true/false }
local M = {}

local function bitForIndex(index)
    local bit = 1
    for _ = 2, index do bit = bit * 2 end
    return bit
end

function M.maskOf(state)
    local mask = 0
    for i = 1, #state do
        if state[i].enabled ~= false then
            mask = mask + bitForIndex(i)
        end
    end
    return mask
end

function M.has(mask, index)
    local bit = bitForIndex(index)
    return mask % (bit * 2) >= bit
end

function M.handlerAt(state, index)
    local item = state[index]
    if item == nil then return nil end
    if item.enabled == false then return nil end
    return item.handler
end

return M

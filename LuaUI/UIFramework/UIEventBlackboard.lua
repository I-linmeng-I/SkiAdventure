-- 唯一反向事件黑板：游戏发布状态，UI 根唯一订阅。
-- near 保存最新值；caught 是事实事件，立即投递给当前订阅者。
local M = {}

function M.new()
    local bb = {
        subscribers = {},
        near = nil,
        caught = nil,
    }

    function bb.subscribe(handle, functionName)
        bb.subscribers[#bb.subscribers + 1] = { handle = handle, functionName = functionName }
    end

    function bb.publish(event, payload)
        if event == 'avalanche_near' then
            bb.near = payload
        elseif event == 'avalanche_caught' then
            bb.caught = payload
        end
        for i = 1, #bb.subscribers do
            local s = bb.subscribers[i]
            if s.handle ~= nil and s.handle.Invoke ~= nil then
                s.handle:Invoke(s.functionName, event, payload)
            end
        end
    end

    function bb.getState(event)
        if event == 'avalanche_near' then return bb.near end
        if event == 'avalanche_caught' then return bb.caught end
        return nil
    end

    return bb
end

return M

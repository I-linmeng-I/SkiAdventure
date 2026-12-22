-- WorldRoot 上的唯一反向事件黑板：游戏侧发布，UI 根唯一订阅。
-- near 保留最新状态；caught 是局终事实，立即同步转给订阅者。
local board = {
    subscribers = {},
    near = nil,
    caught = nil,
}

function Subscribe(handle, functionName)
    board.subscribers[#board.subscribers + 1] = { handle = handle, functionName = functionName }
end

function Publish(event, payload)
    if event == 'avalanche_near' then
        board.near = payload
    elseif event == 'avalanche_caught' then
        board.caught = payload
    end
    for i = 1, #board.subscribers do
        local s = board.subscribers[i]
        if s.handle ~= nil and s.handle.Invoke ~= nil then
            s.handle:Invoke(s.functionName, event, payload)
        end
    end
end

function GetState(event)
    if event == 'avalanche_near' then return board.near end
    if event == 'avalanche_caught' then return board.caught end
    return nil
end

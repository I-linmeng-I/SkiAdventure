-- UI 唯一写 frozen/run 的门闩。游戏侧只报状态，不解冻。
local M = {}

function M.new(deps)
    local bridge = {
        deps = deps,
        runStarted = false,
        runGen = 0,
        paused = false,
        worldReady = false,
        fitDone = false,
        fitGeneration = 0,
        lastFrozen = nil,
    }

    local function gameCall(name, ...)
        local handle = bridge.deps.gameHandle
        if handle ~= nil and handle.Invoke ~= nil then
            return handle:Invoke(name, ...)
        end
    end

    local function applyFreeze()
        local handle = bridge.deps.gameHandle
        if handle == nil or handle.Invoke == nil then return end
        local shouldFreeze = not (bridge.runStarted and bridge.worldReady and bridge.fitDone and not bridge.paused)
        if bridge.lastFrozen ~= shouldFreeze then
            bridge.lastFrozen = shouldFreeze
            handle:Invoke('SetEnvFrozen', shouldFreeze)
        end
    end

    function bridge.setGameHandle(handle)
        bridge.deps.gameHandle = handle
        applyFreeze()
    end

    function bridge.startRun()
        bridge.runGen = bridge.runGen + 1
        bridge.runStarted = true
        bridge.paused = false
        -- worldReady 不清：建池只在开局发生一次，之后不会再报，清了就永远等不回来。
        bridge.fitDone = false
        bridge.fitGeneration = bridge.runGen
        applyFreeze()
        -- 局次必须传给游戏侧：地形块回填完成后用它上报，UI 才认得出是不是当前局。
        gameCall('ResetRunState', { runGen = bridge.runGen })
        return bridge.runGen
    end

    function bridge.restartRun()
        return bridge.startRun()
    end

    function bridge.returnToHome()
        bridge.runStarted = false
        bridge.paused = false
        -- worldReady 同样不清：世界建池只有一次，回主页后再开局不会再报。
        bridge.fitDone = false
        bridge.runGen = bridge.runGen + 1
        applyFreeze()
    end

    function bridge.pause()
        bridge.paused = true
        applyFreeze()
        gameCall('ClearPlayerInput')
    end

    function bridge.resume()
        bridge.paused = false
        applyFreeze()
    end

    function bridge.onPoolReady(name, generation)
        -- 世界建池只在开局发生一次，整层推进完毕才报这一条：不按局次拦截，报一次就是就绪。
        bridge.worldReady = true
        applyFreeze()
    end

    function bridge.onFitDone(generation)
        if generation ~= nil and generation ~= bridge.fitGeneration then return end
        bridge.fitDone = true
        applyFreeze()
    end

    function bridge.getScore()
        local score, multiplier = gameCall('GetRewardState')
        return score or 0, multiplier or 1
    end

    function bridge.getClock()
        local frozen, min, ms = gameCall('QueryGlobalState')
        return frozen == true, min or 0, ms or 0
    end

    return bridge
end

return M

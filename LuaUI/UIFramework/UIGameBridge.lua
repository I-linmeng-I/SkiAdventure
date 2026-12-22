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
        readyNames = {},
        readyCount = 0,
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
        local shouldFreeze = not (bridge.runStarted and bridge.worldReady and bridge.fitDone and not bridge.paused)
        if bridge.lastFrozen ~= shouldFreeze then
            bridge.lastFrozen = shouldFreeze
            gameCall('SetEnvFrozen', shouldFreeze)
        end
    end

    function bridge.setGameHandle(handle)
        bridge.deps.gameHandle = handle
    end

    function bridge.startRun()
        bridge.runGen = bridge.runGen + 1
        bridge.runStarted = true
        bridge.paused = false
        bridge.worldReady = false
        bridge.fitDone = false
        bridge.readyNames = {}
        bridge.readyCount = 0
        bridge.fitGeneration = bridge.runGen
        gameCall('SetEnvFrozen', true)
        -- 局次必须传给游戏侧：地形块回填完成后用它上报，UI 才认得出是不是当前局。
        gameCall('ResetRunState', { runGen = bridge.runGen })
        applyFreeze()
        return bridge.runGen
    end

    function bridge.restartRun()
        return bridge.startRun()
    end

    function bridge.returnToHome()
        bridge.runStarted = false
        bridge.paused = false
        bridge.worldReady = false
        bridge.fitDone = false
        bridge.runGen = bridge.runGen + 1
        gameCall('SetEnvFrozen', true)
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
        if generation ~= nil and generation ~= bridge.runGen then return end
        if bridge.readyNames[name] then return end
        bridge.readyNames[name] = true
        bridge.readyCount = bridge.readyCount + 1
        bridge.worldReady = bridge.readyCount >= (bridge.deps.readyTarget or 5)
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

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

    -- 点击开始：直接解冻当前固定场景，不换种子、不清场、不重载地形
    function bridge.startRun()
        bridge.runStarted = true
        bridge.paused = false
        applyFreeze()
        return bridge.runGen
    end

    -- 暂停页「重新开始」：只复位角色 / 计分 / 计时，不重载地形
    function bridge.restartRun()
        bridge.runStarted = true
        bridge.paused = false
        gameCall('RestartRunSameLayout')
        applyFreeze()
        return bridge.runGen
    end

    -- 返回主页：在同一固定地形上复位角色 / 计分 / 计时并冻结，不重载地形
    function bridge.returnToHome()
        bridge.runStarted = false
        bridge.paused = false
        gameCall('RestartRunSameLayout')
        applyFreeze()
    end

    -- 死亡后重载地形：换一个随机种子（仍在当前场景），等新首屏回填完成再回开始页
    function bridge.reloadWorld()
        bridge.runGen = bridge.runGen + 1
        bridge.runStarted = false
        bridge.paused = false
        bridge.fitDone = false
        bridge.fitGeneration = bridge.runGen
        gameCall('ClearPlayerInput')
        applyFreeze()
        gameCall('ResetRunState', { runGen = bridge.runGen })
        return bridge.runGen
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

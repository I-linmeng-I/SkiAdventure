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

    -- 点击开始：直接解冻当前固定场景，不换种子、不清场、不重载地形；镜头平滑移回滑行位
    function bridge.startRun()
        bridge.runStarted = true
        bridge.paused = false
        gameCall('SetHomeCamera', false, false)
        applyFreeze()
        return bridge.runGen
    end

    -- 统一重载入口（重开 / 回主页 / 死亡 / 换地图共用）：
    -- 分配新局次，滚动归零，回填完成后才可能解冻（解冻条件里有 fitDone）。
    local function reloadScene(opts)
        bridge.runGen = bridge.runGen + 1
        bridge.runStarted = opts.startRun == true
        bridge.paused = false
        bridge.fitDone = false
        bridge.fitGeneration = bridge.runGen
        gameCall('ClearPlayerInput')
        applyFreeze()
        gameCall('ReloadScene', {
            scene = opts.scene,
            seedMode = opts.seedMode,
            runGen = bridge.runGen,
            homeCam = opts.homeCam == true,
        })
        return bridge.runGen
    end

    -- 暂停页「重新开始」：回到开局场景（镜头直接到滑行位），首屏回填完成后直接开滑
    function bridge.restartRun()
        return reloadScene({ startRun = true, seedMode = 'opening', homeCam = false })
    end

    -- 返回主页：回到开局场景并保持冻结（小屋居中），等玩家再点开始
    function bridge.returnToHome()
        return reloadScene({ startRun = false, seedMode = 'opening', homeCam = true })
    end

    -- 死亡后重载：回到开局小屋居中画面，换随机种子生成小屋之后的地形
    function bridge.reloadWorld()
        return reloadScene({ startRun = false, seedMode = 'random', homeCam = true })
    end

    -- 切换地图场景：按渲染顺序表原地重载新场景模板与贴图，不重建池，回到新场景开局小屋
    function bridge.switchScene(sceneName)
        return reloadScene({ scene = sceneName, startRun = false, seedMode = 'opening', homeCam = true })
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
        local score, multiplier, coins = gameCall('GetRewardState')
        return score or 0, multiplier or 1, coins or 0
    end

    function bridge.getClock()
        local frozen, min, ms = gameCall('QueryGlobalState')
        return frozen == true, min or 0, ms or 0
    end

    return bridge
end

return M

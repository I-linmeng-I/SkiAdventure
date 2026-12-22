-- 压力测试实体管理器（挂在 FrontRoot/Mgr_Stress1..N 空容器上）
-- 用途：同一份脚本挂 N 个容器，一次测出"最多同时承载多少种实体（各自的投放决策 + 生成函数）"，
-- 以及"每种实体的跨块全局上限是否被正确限制住"。容器名决定自己的种类标识（Mgr_Stress7 → stress7）。
-- 契约与其它实体管理器完全一致：Produce / OnCollide 都是裸全局函数（外观由外观数据统一驱动，实体不再各写渲染）。

local W = require('WorldConfig')
local BASE = W.Entities.Stress
local SEED = 61

-- 从容器名推出本实例的种类标识与哈希盐，保证同一次运行里每份实例行为独立且可复现
local function idFromName(name)
    local n = tonumber(string.match(name, '(%d+)$'))
    return 'stress' .. n, n
end

local myId, myIndex
local cfgCache = nil

local function config()
    if cfgCache ~= nil then return cfgCache end
    myId, myIndex = idFromName(script.object.name)
    cfgCache = {
        id = myId,
        renderLayer = BASE.renderLayer,
        visual = BASE.visual, -- 压测实体借用石头外观
        maxPerChunk = BASE.maxPerChunk,
        globalMax = BASE.globalMax,
        spawnChance = BASE.spawnChance,
        hasCollider = true,
        isRamp = false,
        oneShot = true,
        isEffect = false,
        width = BASE.width,
        height = BASE.height,
        minSpacing = BASE.minSpacing,
    }
    return cfgCache
end

function OnInit()
    local c = config()
    local front = script.object.parent:GetScripts()[1]
    front:Invoke('RegisterEntityManager', script, c)
end

function SetRunSeed(seed, sceneName) W.SetRunSeed(seed, sceneName) end

-- 产出（自产清单）：一次调用里完成"要不要出、摆在哪"（本品种每块最多 1 个）
function Produce(x0, x1, summary, quota)
    if quota <= 0 then return {} end
    local c = config()
    local salt = SEED + myIndex * 7
    if W.RunHash(x0, salt) > c.spawnChance then return {} end
    local halfW = c.width * 0.5
    local x = x0 + halfW + W.RunHash(x0, SEED + myIndex) * (x1 - x0 - c.width)
    return { { worldX = x, offsetY = c.height * 0.5 } }
end

-- 撞到不触发任何角色交互（纯压测用），由地形块负责隐藏并归还名额
function OnCollide() end

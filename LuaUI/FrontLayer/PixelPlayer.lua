-- 角色像素动画（与 Character.lua 挂在同一个容器上）：数据来自当前场景 pixel 表指定的独立产物 lua。
-- 播放逻辑全在 PixelView 里，与坐骑 / 石头 / 跳台 / 特效共用同一套。
-- ⚠️ 对外函数必须是裸全局函数 —— Invoke 按函数名查找，写成 local 找不到。

local WC = require('WorldConfig')
local PixelView = require('Anim/PixelView')
local PixelDefs = require('Anim/PixelDefs')
local DEF = PixelDefs.get('char')

local BUILD_BATCH = 32 -- 每帧最多建几个槽位（InstantiateClientUIControl ≈ 92~150µs/个）
local CHUNK_N = #WC.Terrain.chunks

local view = nil
local building = false
local ready = false

-- 建完后连续调 Chunk 数量次 NextLayer()，把 FrontRoot 的层计数器减到 0
local function finishBuild()
    local front = WC.GetScript(script.object.parent, 'FrontLayer/FrontRoot')
    for _ = 1, CHUNK_N do
        front:Invoke('NextLayer')
    end
end

function OnInit()
    -- 角色容器的中心就是画布原点（脚底中心），所以不额外偏移；OnInit 只注册、不建池
    -- 按所有场景最大像素槽位数分配池容量，换场景时直接复用池位不重建
    view = PixelView.new(script.object, DEF, 0, 0, PixelDefs.maxPoolN('char'))
    view:setAction(WC.Character.action)
    building = false
    ready = false
    local front = WC.GetScript(script.object.parent, 'FrontLayer/FrontRoot')
    front:Invoke('RegisterRender', WC.RenderLayers.CHAR, script, 'char')
end

-- FrontRoot 渲染顺序表轮到角色层时调用：开始分帧建角色像素池（只跑一次）
function BuildRenderPool(layer, key)
    building = true
    script:EnableUpdate(true)
end

-- 换场景重载时调用：不重建槽位，直接切新场景像素帧数据并报 NextLayer
function ReloadRenderPool(layer, key)
    DEF = PixelDefs.get('char')
    view:rebindPixel(DEF)
    if ready and not view:static() then script:EnableUpdate(true) end
    finishBuild()
end

function OnUpdate(dt)
    if building then
        if not view:step(BUILD_BATCH) then return end
        building = false
        ready = true
        view:apply() -- 建满后补一次写入
        local _, built, n = view:state()
        print(string.format('[ANIM] 池建满 %d / %d', built, n))
        finishBuild()
    end
    if not ready then
        script:EnableUpdate(false)
        return
    end
    if view:static() then
        script:EnableUpdate(false) -- 单帧动作：不注册帧更新
        return
    end
    view:update(dt)
end

-- ===== 对外接口（裸全局函数）=====

-- 角色切动作（只在动作名变化时打一行；跨脚本调用次数 = 切换次数，不是帧数）
function SetAction(name)
    local prev = view:state()
    view:setAction(name)
    local next_ = view:state()
    if next_ ~= prev then print(string.format('[ANIM] 动作 %s → %s', prev, next_)) end
    if ready and not view:static() then script:EnableUpdate(true) end
end

-- 供测试 / 调试：当前动作名与槽位状态
function QueryAnimState()
    return view:state()
end

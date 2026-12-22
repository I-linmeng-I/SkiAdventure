-- 像素序列帧数据入口：按「当前场景 → 逻辑外观名 → 独立 lua 模块」解析并缓存。
-- 每个变体（场景 / 皮肤）是一份完整的独立产品 lua，由当前场景表的 pixel 映射指定；
-- 换场景 = 换场景表里的映射，渲染管线不变。映射缺失或模块加载失败直接报错，不做兜底。
-- 见 技术文档/动画呈现.md 四、五。

local WC = require('WorldConfig')

local defs = {}

local function get(name)
    local key = WC.ActiveScene .. ':' .. name
    local cached = defs[key]
    if cached ~= nil then return cached end
    local scene = WC.Scenes[WC.ActiveScene]
    local moduleName = scene.pixel[name]
    if moduleName == nil then
        error(string.format('[PIXEL] 当前场景 %s 的 pixel 表没有外观 %s', tostring(WC.ActiveScene), tostring(name)))
    end
    local def = require(moduleName)
    defs[key] = def
    return def
end

-- 取所有场景里某个外观的最大像素槽位数（开局建池按最大值分配，换场景不用重建池）
local function maxPoolN(name)
    local best = 0
    for sceneName, scene in pairs(WC.Scenes) do
        local moduleName = scene.pixel[name]
        if moduleName ~= nil then
            local key = sceneName .. ':' .. name
            local def = defs[key]
            if def == nil then
                def = require(moduleName)
                defs[key] = def
            end
            if def.poolN > best then best = def.poolN end
        end
    end
    return best
end

return { get = get, maxPoolN = maxPoolN }

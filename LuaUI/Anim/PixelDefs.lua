-- 像素序列帧数据入口：按「当前场景 → 逻辑外观名 → 独立 lua 模块」解析并缓存。
-- 每个变体（场景 / 皮肤）是一份完整的独立产品 lua，由当前场景表的 pixel 映射指定；
-- 换场景 = 换场景表里的映射，渲染管线不变。映射缺失或模块加载失败直接报错，不做兜底。
-- 见 技术文档/动画呈现.md 四、五。

local WC = require('WorldConfig')

local defs = {}

local function get(name)
    local cached = defs[name]
    if cached ~= nil then return cached end
    local scene = WC.Scenes[WC.ActiveScene]
    local moduleName = scene.pixel[name]
    if moduleName == nil then
        error(string.format('[PIXEL] 当前场景 %s 的 pixel 表没有外观 %s', tostring(WC.ActiveScene), tostring(name)))
    end
    local def = require(moduleName)
    defs[name] = def
    return def
end

return { get = get }

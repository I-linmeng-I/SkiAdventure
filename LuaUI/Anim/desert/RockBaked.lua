-- 由 工具/anim-bake.mjs 从 LuaUI/Anim/<场景>/*Anim.lua 生成，不要手改。
-- 改原始拟合数据后重跑 npm run anim:bake。格式见 技术文档/动画呈现.md 三、数据格式。
-- 每帧每个槽位 8 个字段：槽位, x, y, 宽, 高, 颜色, 旋转, 图片 id。
-- 未变化用哨兵：x/y=-5000、宽/高=-1、颜色=-1、旋转=361、图片=0；每个动作第 1 帧全量。
return {
    canvas = { w = 64, h = 50, ox = 32, oy = 0 },
    default = "rock",
    poolN = 2,
    palette = { '00000000', 'd9b36cff', '8a6a3aff' },
    slotType = { 100001, 100001 },
    actions = {
        rock = { fps = 0, loop = false, frames = {
            { 1, -60, 0, 120, 70, 2, 0, 0, 2, -34, 70, 68, 30, 3, 0, 0 },
        } },
    },
}

-- 由 工具/anim-bake.mjs 从 LuaUI/*Anim.lua 生成，不要手改。
-- 改原始拟合数据后重跑 npm run anim:bake。格式见 技术文档/动画呈现.md 三、数据格式。
return {
    char = {
        canvas = { w = 64, h = 84, ox = 32, oy = 0 },
        default = "char",
        poolN = 3,
        palette = { '00000000', 'fafaffff', 'd6482aff', '2e7dc6ff' },
        slotType = { 100001, 100001, 100001 },
        actions = {
            char = { fps = 8, loop = true, frames = {
                { 1, -40, 0, 80, 80, 3, 2, -28, 80, 56, 40, 2 },
                { 1, -40, 2, 80, 80, 3, 2, -28, 82, 56, 40, 2 },
                { 1, -40, 0, 80, 80, 3, 2, -28, 80, 56, 40, 2 },
            } },
            char_penguin = { fps = 8, loop = true, frames = {
                { 1, -60, 0, 120, 48, 4, 2, -40, 48, 80, 64, 3, 3, -28, 112, 56, 40, 2 },
                { 1, -60, 2, 120, 48, 4, 2, -40, 50, 80, 64, 3, 3, -28, 114, 56, 40, 2 },
                { 1, -60, 0, 120, 48, 4, 2, -40, 48, 80, 64, 3, 3, -28, 112, 56, 40, 2 },
            } },
        },
    },
    coin = {
        canvas = { w = 22, h = 22, ox = 11, oy = 0 },
        default = "coin",
        poolN = 2,
        palette = { '00000000', 'f2b134ff', 'ffe28aff' },
        slotType = { 100001, 100001 },
        actions = {
            coin = { fps = 0, loop = false, frames = {
                { 1, -22, 0, 44, 8, 3, 2, -22, 8, 44, 36, 2 },
            } },
        },
    },
    fx = {
        canvas = { w = 96, h = 52, ox = 48, oy = 0 },
        default = "burst",
        poolN = 3,
        palette = { '00000000', 'f27638ff', 'ffd35aff' },
        slotType = { 100001, 100002, 100001 },
        actions = {
            burst = { fps = 0, loop = false, frames = {
                { 1, -96, 0, 192, 40, 2, 2, -70, 40, 140, 30, 2, 3, -30, 30, 60, 74, 3 },
            } },
        },
    },
    penguin = {
        canvas = { w = 66, h = 56, ox = 33, oy = 0 },
        default = "walk",
        poolN = 2,
        palette = { '00000000', '3498dbff', 'ffffffff' },
        slotType = { 100001, 100001 },
        actions = {
            walk = { fps = 6, loop = true, frames = {
                { 1, -60, 0, 120, 70, 2, 2, -40, 70, 80, 38, 3 },
                { 1, -60, 2, 120, 70, 2, 2, -40, 72, 80, 38, 3 },
            } },
        },
    },
    ramp = {
        canvas = { w = 170, h = 34, ox = 85, oy = 0 },
        default = "ramp",
        poolN = 2,
        palette = { '00000000', 'f5b22aff', '8a5a12ff' },
        slotType = { 100001, 100001 },
        actions = {
            ramp = { fps = 0, loop = false, frames = {
                { 1, -170, 0, 340, 48, 2, 2, -160, 48, 320, 20, 3 },
            } },
        },
    },
    rock = {
        canvas = { w = 64, h = 50, ox = 32, oy = 0 },
        default = "rock",
        poolN = 2,
        palette = { '00000000', '78808aff', '5a626bff' },
        slotType = { 100001, 100001 },
        actions = {
            rock = { fps = 0, loop = false, frames = {
                { 1, -60, 0, 120, 70, 2, 2, -34, 70, 68, 30, 3 },
            } },
        },
    },
}

-- 石头外观的原始拟合数据（占位）。石头是不变的静态实体 ⇒ 只有 1 帧。
-- 格式：技术文档/动画呈现.md 三、数据格式。x 居中于 0，y 从 0（贴地）向上。

return {
    canvas = { w = 64, h = 50, ox = 32, oy = 0 },
    default = 'rock',
    palette = { '00000000', '78808aff', '5a626bff' },
    actions = {
        rock = {
            fps = 0,
            loop = false,
            frames = {
                { -60, 0, 120, 70, 2, -34, 70, 68, 30, 3 },
            },
        },
    },
}

-- 跳台外观的原始拟合数据（占位）。跳台是不变的静态实体 ⇒ 只有 1 帧。
-- 格式：技术文档/动画呈现.md 三、数据格式。容器整体按 tiltUpDeg 旋转，数据本身画「水平」的板面。

return {
    canvas = { w = 170, h = 34, ox = 85, oy = 0 },
    default = 'ramp',
    palette = { '00000000', 'f5b22aff', '8a5a12ff' },
    actions = {
        ramp = {
            fps = 0,
            loop = false,
            frames = {
                { -170, 0, 340, 48, 2, -160, 48, 320, 20, 3 },
            },
        },
    },
}

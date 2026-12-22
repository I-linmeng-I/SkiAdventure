-- 跳台外观的原始拟合数据（占位）。跳台是不变的静态实体 ⇒ 只有 1 帧。（场景变体：Volcano / 火山熔岩；完整数据，形状暂与雪地一致，配色按本场景）
-- 格式：技术文档/动画呈现.md 三、数据格式。容器整体按 tiltUpDeg 旋转，数据本身画「水平」的板面。

return {
    canvas = { w = 170, h = 34, ox = 85, oy = 0 },
    default = 'ramp',
    palette = { '00000000', 'ffae42ff', '6b2d12ff' },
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

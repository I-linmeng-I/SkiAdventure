-- 角色动画数据（一个外观一份，由 PixelPlayer 加载）。
--
-- ⚠️ 本文件目前是**占位数据**：图案是纯色方块，文字标签由 PixelPlayer 建。
--    真美术像素数据到位后，整个文件替换成扁平静态表即可，播放器代码一行都不用改。
--    数据格式规范见 技术文档/动画呈现.md 三、数据格式。
--
-- 坐标约定（三处必须一致）：
--   * x / y 单位是**像素格**，已相对原点（脚底中心）；y 轴向上为正，脚底 y = 0。
--   * w 是宽度格数，**高度恒为 1 格**（横线拟合，靠相邻行拼出形状）。
--   * 一帧是扁平数组，步长固定 4：x, y, w, 色索引。
--   * 1 格 = 0.5 UI 单位（由播放器的 PX 常量换算，数据里不写 UI 单位）。

-- 占位：把一块实心方块摊成「一行一个 1 格高矩形」——真像素数据也是这个形状
local function rows(x, y, w, h, ci)
    local f = {}
    for r = 0, h - 1 do
        f[#f + 1] = x
        f[#f + 1] = y + r
        f[#f + 1] = w
        f[#f + 1] = ci
    end
    return f
end

local function append(dst, src)
    for i = 1, #src do dst[#dst + 1] = src[i] end
    return dst
end

-- 占位：角色 = 身体 + 头（bob = 整体上抬格数，用来让肉眼看出在播）
local function charFrame(bob)
    local f = rows(-20, bob, 40, 56, 2)
    append(f, rows(-14, 56 + bob, 28, 24, 1))
    return f
end

-- 占位：骑企鹅 = 企鹅 + 身体 + 头（矩形数比纯角色多，用来演示「宽帧 → 窄帧」清理）
local function penguinFrame(bob)
    local f = rows(-28, bob, 56, 32, 3)
    append(f, rows(-20, 32 + bob, 40, 36, 2))
    append(f, rows(-14, 68 + bob, 28, 24, 1))
    return f
end

return {
    -- 画布（UI 单位）；ox / oy = 原点在画布上的位置（左起 / 下起），只给美术和校验用
    canvas = { w = 48, h = 64, ox = 24, oy = 64 },

    -- 调色板：索引 1 起，每色 8 位十六进制 rrggbbaa
    palette = { 'fafaffff', 'd6482aff', '2e7dc6ff', 'ffffffff' },

    -- 动作表：键 = 动作名，播放器就按这个键找（查不到即黑屏）
    actions = {
        char = {
            fps = 8,
            loop = true,
            label = '角色', -- 占位文字；真数据到位后连同 label 一起删
            frames = { charFrame(0), charFrame(1), charFrame(0) },
        },
        char_penguin = {
            fps = 8,
            loop = true,
            label = '角色+企鹅',
            frames = { penguinFrame(0), penguinFrame(1), penguinFrame(0) },
        },
    },
}

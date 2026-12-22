-- 开局「阅后即焚」烘焙：把控件帧模板读成与像素序列帧同构的数据。
-- 每帧每个槽位 8 个字段：槽位、x、y、宽、高、颜色、旋转、图片 id；
-- 槽位号 = 按先序遍历递归收集模板子树图片控件的第几个（无需控件名）；跨帧按序号对应。
-- 未变化用哨兵占位（x/y -5000、宽高 -1、颜色 -1、旋转 361、图片 0）。
-- 由 FrontRoot 在渲染表轮到该外观那一层时调一次，结果缓存后所有池位共用。见 技术文档/动画呈现.md 五。

local Bake = {}

local X_KEEP = -5000
local W_KEEP = -1
local C_KEEP = -1
local R_KEEP = 361
local I_KEEP = 0

local function colorKey(c)
    local r, g, b, a = Color.ToRGBA(c)
    return string.format('%02x%02x%02x%02x', r, g, b, a)
end

local function readSlot(c)
    if c.imageId == nil then
        error(string.format('[CTLBAKE] 控件 %s 不是图片控件', tostring(c.name)))
    end
    return c.anchoredPositionX, c.anchoredPositionY, c.sizeDeltaX * c.localScaleX, c.sizeDeltaY * c.localScaleY,
        c.localRotationZ, c.imageId
end

-- 只有图片控件进槽位；文本等装饰控件原样留在模板里（如路牌里程数字），不参与帧数据。
-- 槽位号 = 按先序遍历（文档/层级顺序）收集到的第几个图片控件；支持根下直接挂图片，也支持根→容器→图片。
-- 跨帧按同一序号对应：不再使用控件名，图片无需改名。
local function collectInto(ctrl, out)
    local kids = ctrl:GetChildren()
    for i = 1, #kids do
        local c = kids[i]
        if c.imageId ~= nil then out[#out + 1] = c end
        collectInto(c, out)
    end
    return out
end

function Bake.collectImages(root)
    return collectInto(root, {})
end

-- parent：临时实例化挂靠的容器（FrontRoot 自己）；
-- source：{ frames = { 模板索引... }, fps, loop }；duration：特效的总存活时长（非特效传 nil）
function Bake.bake(parent, source, duration)
    local nf = #source.frames
    -- 特效时长契约：末帧必须在存活期内播到 ⇒ duration ≥ (帧数−1)/fps；小于就是截帧，直接报错
    if duration ~= nil and nf > 1 then
        if not (source.fps > 0) then
            error(string.format('[CTLBAKE] 多帧特效 fps 必须大于 0（当前 %s）', tostring(source.fps)))
        end
        local minDur = (nf - 1) / source.fps
        if duration < minDur then
            error(string.format(
                '[CTLBAKE] duration=%.3fs 小于 (帧数−1)/fps=%.3fs，末帧会被截断：把 duration 调大或 fps 调小',
                duration, minDur))
        end
    end

    local out = {
        default = 'anim',
        slots = 0,
        palette = {},
        actions = { anim = { fps = source.fps, loop = source.loop, frames = {} } },
    }
    local paletteIndex = {}
    local rows = out.actions.anim.frames
    local prev = {}

    for fi = 1, #source.frames do
        local root = game.InstantiateClientUIControl(source.frames[fi], parent)
        root:SetActive(true)
        root:SetVisible(false)
        local children = Bake.collectImages(root)

        if fi == 1 then
            out.slots = #children
        elseif #children ~= out.slots then
            local n = #children
            game.DestroyClientUIControl(root)
            error(string.format(
                '[CTLBAKE] 第 %d 帧图片控件数 %d ≠ 第 1 帧 %d（各帧图片数量与读取顺序必须一致）',
                fi, n, out.slots))
        end

        local row = {}
        local cur = {}
        for s = 1, out.slots do
            local c = children[s]
            if c == nil or c.imageId == nil then
                game.DestroyClientUIControl(root)
                error(string.format('[CTLBAKE] 第 %d 帧缺少第 %d 个图片控件', fi, s))
            end

            local x, y, w, h, rot, img = readSlot(c)
            local ck = colorKey(c.imageColor)
            local ci = paletteIndex[ck]
            if ci == nil then
                ci = #out.palette + 1
                out.palette[ci] = ck
                paletteIndex[ck] = ci
            end

            local p = prev[s]
            row[#row + 1] = s
            row[#row + 1] = (p ~= nil and p[1] == x) and X_KEEP or x
            row[#row + 1] = (p ~= nil and p[2] == y) and X_KEEP or y
            row[#row + 1] = (p ~= nil and p[3] == w) and W_KEEP or w
            row[#row + 1] = (p ~= nil and p[4] == h) and W_KEEP or h
            row[#row + 1] = (p ~= nil and p[5] == ci) and C_KEEP or ci
            row[#row + 1] = (p ~= nil and p[6] == rot) and R_KEEP or rot
            row[#row + 1] = (p ~= nil and p[7] == img) and I_KEEP or img
            cur[s] = { x, y, w, h, ci, rot, img }
        end
        prev = cur
        rows[fi] = row
        game.DestroyClientUIControl(root)
    end

    return out
end

return Bake

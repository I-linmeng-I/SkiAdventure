-- 角色像素动画播放器（与 Character.lua 挂在同一个容器上）。
-- 职责只有一件：把「当前动作的当前帧」写进共用像素池，不碰任何容器变换。
-- 位置 / 朝向 / 贴坡 / 坐骑全由所在容器的 Character 代劳 —— 见 技术文档/动画呈现.md 五。
-- ⚠️ 对外函数必须是裸全局函数 —— Invoke 按函数名查找，写成 local 找不到。
-- ⚠️ 数据表 CharAnim.lua 目前是占位数据（纯色方块 + 一个字标签）。

local WC = require('WorldConfig')
local DEF = require('CharAnim')

local PX = 0.5         -- 1 像素格 = 0.5 UI 单位
local BUILD_BATCH = 32 -- 每帧最多建几个池位（InstantiateClientUIControl ≈ 92~150µs/个）
local TIMING = false   -- 压测开关：true 时每 300 帧打一次写入耗时（只包写入循环）

-- ===== 私有状态 =====
local pool = {}    -- 池位控件，1 起
local poolN = 0    -- 需要建多少槽 = 全部动作全部帧里最大的矩形数
local built = 0    -- 已建几个
local palette = {} -- 1 起，加载期已转成 Color 对象（播放期零分配）
local cur = nil    -- 当前动作表的引用
local curName = ''
local t = 0        -- 动作内累计时间
local pn = 0       -- 上一帧写到第几槽
local ready = false -- 池已建满
local reported = false
local done = false  -- 一次性动作已播完
local label = nil   -- 占位文字控件
local tFrames = 0
local tWorst = 0

-- 加载期：调色板字符串 → Color 对象（播放期不再解析、不再分配）
local function buildPalette()
    palette = {}
    local src = DEF.palette
    for i = 1, #src do
        local s = src[i]
        local r = tonumber(string.sub(s, 1, 2), 16)
        local g = tonumber(string.sub(s, 3, 4), 16)
        local b = tonumber(string.sub(s, 5, 6), 16)
        local a = tonumber(string.sub(s, 7, 8), 16)
        palette[i] = Color.FromRGBA(r, g, b, a)
    end
end

-- 池容量 N = 全部动作全部帧里最大的矩形个数
local function scanPoolSize()
    local m = 0
    for _, act in pairs(DEF.actions) do
        local frames = act.frames
        for i = 1, #frames do
            local n = #frames[i] / 4
            if n > m then m = n end
        end
    end
    return m
end

-- 分帧建池（每帧最多 BUILD_BATCH 个）
local function buildPool()
    local budget = BUILD_BATCH
    while budget > 0 and built < poolN do
        local c = game.InstantiateClientUIControl(WC.Templates.Rect, script.object)
        built = built + 1
        pool[built] = c
        c:SetActive(true)
        c:SetPivot(0, 0) -- 左下角做锚：x / y 就是「格坐标 × PX」，不需要再算居中偏移
        c.anchoredPositionX = 0
        c.anchoredPositionY = 0
        c.sizeDeltaX = 0 -- 宽 0 = 不占屏幕；本帧用到时再写实际宽度
        c.sizeDeltaY = PX
        c.imageColor = Color.FromRGBA(0, 0, 0, 0)
        c:SetVisible(true)
        budget = budget - 1
    end
end

-- 占位文字控件（真像素数据到位后连同本段与数据里的 label 一起删）
local function ensureLabel()
    if label ~= nil then return end
    label = game.InstantiateClientUIControl(WC.Templates.BoxText, script.object)
    local c = label
    c:SetActive(true)
    c:SetPivot(0.5, 0)
    c.sizeDeltaX = 96
    c.sizeDeltaY = 18
    c.anchoredPositionX = 0
    c.anchoredPositionY = 34 -- 画布顶端附近，不压住图案
    c.fontSize = 18
    c.horizontalAlignment = Enum.TextHorizontalAlignment.Middle
    c.verticalAlignment = Enum.TextVerticalAlignment.Middle
    c.bgColor = Color.FromRGBA(250, 250, 250, 255)
    c.fontColor = Color.FromRGBA(214, 72, 42, 255)
    c.text = (cur ~= nil and cur.label) or curName
    c:SetVisible(true)
end

-- 汇报建池完成（FrontRoot 靠凑满 ReadyTargetCount 个名字解冻，漏报会一直冻结）
local function reportOnce()
    if reported then return end
    reported = true
    script.object.parent:GetScriptByPath('FrontLayer/FrontRoot'):Invoke('ReportPoolReady', script.object.name)
end

-- 逐帧播放：只有两条规则（写 1..n 的 x/y/宽/色；尾巴写宽 0），零分支
local function play(dt)
    local frames = cur.frames
    local nf = #frames
    t = t + dt
    local idx = math.floor(t * cur.fps) + 1
    if cur.loop then
        idx = (idx - 1) % nf + 1
    elseif idx > nf then
        idx = nf
        if not done then
            done = true
            script:EnableUpdate(false) -- 一次性动作播完就停，不再空转
            print(string.format('[ANIM] 动作 %s 播完（不循环），停止逐帧', curName))
        end
    end

    local f = frames[idx]
    local total = #f

    if TIMING then tFrames = tFrames + 1 end
    local t0 = TIMING and os.clock() or 0

    local i, k = 1, 1
    while k <= total do
        local ci = f[k + 3]
        local col = palette[ci]
        local s = pool[i]
        s.anchoredPositionX = f[k] * PX
        s.anchoredPositionY = f[k + 1] * PX
        s.sizeDeltaX = f[k + 2] * PX
        s.imageColor = col
        i = i + 1
        k = k + 4
    end

    -- 第二条规则：上一帧比这一帧用得多，就把多余的尾巴宽度写 0
    local used = i - 1
    if pn > used then
        for j = used + 1, pn do
            pool[j].sizeDeltaX = 0
        end
    end
    pn = used

    if TIMING then
        local ms = (os.clock() - t0) * 1000
        if ms > tWorst then tWorst = ms end
        if tFrames >= 300 then
            print(string.format('[ANIM] 逐帧写入 %d 帧：最坏 %.3fms（本帧 %d 矩形）',
                tFrames, tWorst, used))
            tFrames, tWorst = 0, 0
        end
    end
end

-- ===== 生命周期 =====

function OnInit()
    script:EnableUpdate(true)
    -- 不碰容器变换：同一容器上 Character 每帧在写位置与旋转，这里写只会跟它抢
    buildPalette()
    poolN = scanPoolSize()
    -- 默认先播本体动作，解冻前也有画面；之后完全由 Character 的 SetAction 驱动
    local d = WC.Character.action
    if DEF.actions[d] ~= nil then
        cur, curName = DEF.actions[d], d
    end
end

function OnUpdate(dt)
    if not ready then
        if built < poolN then
            buildPool()
            return -- 还没建完，本帧不播放
        end
        ready = true
        print(string.format('[ANIM] 池建满 %d 个（占位数据）', built))
        ensureLabel()
        reportOnce()
    end

    if cur == nil then return end
    play(dt)
end

-- ===== 对外接口（裸全局函数）=====

-- 切动作：名字不变时立即返回（上层每帧调用也不产生任何写入）
-- 数据里没有这个动作时什么都不做：保持上一动作，不写任何兜底画面或日志
function SetAction(name)
    if name == curName then return end
    local prev = curName == '' and '(无)' or curName
    local act = DEF.actions[name]
    if act == nil then return end
    cur = act
    curName = name
    t = 0
    done = false
    if label ~= nil then label.text = act.label or name end
    script:EnableUpdate(true)
    print(string.format('[ANIM] 动作 %s → %s', prev, name))
end

-- 供测试 / 调试：当前动作名与池状态
function QueryAnimState()
    return curName, built, poolN, pn
end

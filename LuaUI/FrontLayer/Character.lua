-- 角色本体（挂在 FrontRoot/Character 容器上）：私有状态黑板 + 占位视觉 + 对外查询接口。
-- 容器位置恒为 (charX, surfaceOffset)，每帧只写 localRotationZ；
-- 视觉控件与碰撞箱都按 boxH 上抬半个身位 ⇒ 脚底正好踩在 surfaceOffset 上。
-- ⚠️ 对外函数必须是裸全局函数 —— Invoke 按函数名查找，写成 local 找不到。

local WC = require('WorldConfig')
local P = WC.Physics
local T = WC.Terrain
local TPL = WC.Templates
local CH = WC.Character
local PG = WC.Mounts.Penguin

local GROUND_LERP = 10 -- 贴地角度插值速率（越大越贴合坡度）
local FONT_SIZE = 24   -- 占位大字字号（整数）

-- ===== 私有状态（不暴露写接口）=====
local pressed = false
local rotDeg = 0     -- 当前旋转角（逆时针为正，度）
local flipAccum = 0  -- 空中累计旋转角（满 360° 折一次空翻）
local flipCount = 0  -- 空翻计数（落地清零）
local mountMask = 0  -- 坐骑位掩码
local effectMask = 0 -- 特效位掩码
local stunTimer = 0  -- 摔倒硬直剩余秒数

-- ===== 碰撞箱 4 顶点（FrontRoot 坐标：左下 / 左上 / 右上 / 右下）=====
local p1x, p1y, p2x, p2y, p3x, p3y, p4x, p4y = 0, 0, 0, 0, 0, 0, 0, 0

local charX = 0
local surfaceOffset = T.surfaceOffset
local visual = nil     -- 占位 TextBox 控件
local reported = false -- 是否已报齐
local shownKey = ''    -- 当前视觉状态键（避免每帧重复写控件）
local parentScript = nil
local failStreak = 0

-- 惰性获取父脚本句柄（FrontRoot）
local function getParent()
    if parentScript ~= nil then return parentScript end
    local ok, handles = pcall(script.object.parent.GetScripts, script.object.parent)
    if ok and handles ~= nil and handles[1] ~= nil then parentScript = handles[1] end
    return parentScript
end

-- 按函数名调用 FrontRoot（未挂 / 报错一律忽略）
local function callFront(name, ...)
    local s = getParent()
    if s == nil then return end
    pcall(s.Invoke, s, name, ...)
end

-- 当前生效尺寸：有坐骑用坐骑的碰撞箱，否则用角色本体
local function currentSize()
    local m = WC.GetBottomMount(mountMask)
    if m then return m.boxW, m.boxH end
    return CH.boxW, CH.boxH
end

-- 围绕 (charX, surfaceOffset + boxH/2) 实时重算 4 顶点
local function updateBox()
    local bw, bh = currentSize()
    local hw, hh = bw * 0.5, bh * 0.5
    local cx, cy = charX, surfaceOffset + hh
    local rad = math.rad(rotDeg)
    local co, si = math.cos(rad), math.sin(rad)
    p1x, p1y = cx - hw * co + hh * si, cy - hw * si - hh * co
    p2x, p2y = cx - hw * co - hh * si, cy - hw * si + hh * co
    p3x, p3y = cx + hw * co - hh * si, cy + hw * si + hh * co
    p4x, p4y = cx + hw * co + hh * si, cy + hw * si - hh * co
end

-- 只在视觉状态变化时写控件字段
local function paint(key, text, bg, fc, w, h)
    if key == shownKey then return end
    shownKey = key
    visual.text = text
    visual.bgColor = Color.FromRGBA(bg[1], bg[2], bg[3], bg[4])
    visual.fontColor = Color.FromRGBA(fc[1], fc[2], fc[3], fc[4])
    visual.sizeDeltaX = w
    visual.sizeDeltaY = h
    visual.anchoredPositionY = h * 0.5
end

-- 按状态刷新占位动画（摔倒 > 空翻 > 坐骑 > 普通）
local function refreshVisual()
    if visual == nil then return end
    local mount = WC.GetBottomMount(mountMask)
    if stunTimer > 0 then
        paint('crash', '摔倒!', CH.crashBgColor, CH.crashFontColor, CH.boxW, CH.boxH)
    elseif flipCount > 0 then
        if mount then
            paint('flip_' .. flipCount .. '_m', mount.name .. '+空翻x' .. flipCount,
                mount.bgColor, mount.fontColor, mount.boxW, mount.boxH)
        else
            paint('flip_' .. flipCount, '角色+空翻x' .. flipCount,
                CH.bgColor, CH.fontColor, CH.boxW, CH.boxH)
        end
    elseif mount then
        paint('mount', '角色+' .. mount.name, mount.bgColor, mount.fontColor, mount.boxW, mount.boxH)
    else
        paint('normal', '角色', CH.bgColor, CH.fontColor, CH.boxW, CH.boxH)
    end
end

-- 建视觉控件（失败下帧重试），建好即报齐（只报一次）
local function spawnVisual()
    local ok, c = pcall(game.InstantiateClientUIControl, TPL.BoxText, script.object)
    if not ok or c == nil then
        failStreak = failStreak + 1
        if failStreak == T.failWarn then
            print(string.format('[CHAR] 建角色视觉连续失败 %d 次（模板 %d）', failStreak, TPL.BoxText))
        end
        return
    end
    failStreak = 0
    visual = c
    c:SetActive(true)
    c:SetPivot(0.5, 0.5)
    c.fontSize = FONT_SIZE
    c.horizontalAlignment = Enum.TextHorizontalAlignment.Middle
    c.verticalAlignment = Enum.TextVerticalAlignment.Middle
    c:SetVisible(true)
    shownKey = ''
    updateBox()
    refreshVisual()
    if not reported then
        reported = true
        callFront('ReportPoolReady', script.object.name)
    end
end

-- 位掩码：算术实现（Lua 5.1 / Fengari 通用，不用位运算符）
local function bitSet(mask, bit)
    return math.floor(mask / bit) % 2 == 1
end

local function bitApply(mask, bit, on)
    local has = math.floor(mask / bit) % 2 == 1
    if on and not has then return mask + bit end
    if not on and has then return mask - bit end
    return mask
end

-- 角度归一化到 (-180, 180]
local function normDeg(d)
    d = d % 360
    if d > 180 then d = d - 360 end
    return d
end

-- ===== 生命周期 =====

function OnInit()
    script:EnableUpdate(true)
    local ok, w = pcall(game.GetUICanvasSize)
    local chunkW = (ok and type(w) == 'number' and w > 0) and w or 1600
    charX = chunkW * T.playerAnchorX
    -- 容器位置定死：中心落在地表线上，之后只写 localRotationZ
    script.object.anchoredPositionX = charX
    script.object.anchoredPositionY = surfaceOffset
    script.object.localRotationZ = 0
    updateBox()
end

function OnUpdate(dt)
    -- 建池阶段：每帧退避重试，建不出来就先不跑逻辑
    if visual == nil then
        spawnVisual()
        if visual == nil then return end
    end

    local s = getParent()
    if s == nil then return end
    local ok, frozen, grounded, slopeDeg = pcall(s.Invoke, s, 'QueryEnvState')
    if not ok or frozen then return end

    if stunTimer > 0 then stunTimer = math.max(0, stunTimer - dt) end

    if not grounded and pressed and stunTimer <= 0 then
        -- 空中按住：后空翻，每满 360° 记一次空翻
        local delta = P.flipSpeedDeg * dt
        rotDeg = rotDeg + delta
        flipAccum = flipAccum + delta
        while flipAccum >= 360 do
            flipAccum = flipAccum - 360
            flipCount = flipCount + 1
            print(string.format('[CHAR] 完成空翻 x%d！', flipCount))
        end
    elseif grounded then
        if stunTimer > 0 then
            rotDeg = -slopeDeg + 90 -- 摔倒倾角
        else
            -- 平滑贴合脚下坡度，并清空空翻计数
            local diff = normDeg(-slopeDeg - rotDeg)
            rotDeg = rotDeg + diff * math.min(1, GROUND_LERP * dt)
            flipCount, flipAccum = 0, 0
        end
    end

    script.object.localRotationZ = rotDeg
    updateBox()
    refreshVisual()
end

-- ===== 对外接口（裸全局函数）=====

function OnPlayerInput(isPressed)
    pressed = not not isPressed
    if pressed and stunTimer > 0 then
        local before = stunTimer
        stunTimer = math.max(0, stunTimer - P.crashTapReduce) -- 硬直期连按缩短
        print(string.format('[CHAR] 硬直加速起身 %.2fs -> %.2fs', before, stunTimer))
    end
end

-- 物理快照：零表分配多返回值
function QueryCharacterPhysics()
    return rotDeg, mountMask, (stunTimer > 0),
        p1x, p1y, p2x, p2y, p3x, p3y, p4x, p4y
end

function QueryCharacterState()
    return pressed, rotDeg, flipCount, mountMask, effectMask, stunTimer
end

function SetMountBit(bit, enabled)
    mountMask = bitApply(mountMask, bit, enabled)
end

function SetEffectBit(bit, enabled)
    effectMask = bitApply(effectMask, bit, enabled)
end

function OnLandingResult(resultType)
    if resultType == 'crash' then
        stunTimer = P.crashStunSec
        print(string.format('[CHAR] 落地摔倒！硬直 %.2fs', stunTimer))
        flipCount, flipAccum = 0, 0
    elseif resultType == 'normal' and flipCount > 0 then
        print(string.format('[CHAR] 空翻落地奖励 x%d！vx+=%.0f', flipCount, P.flipBonusVx * flipCount))
        callFront('ApplyImpulse', P.flipBonusVx * flipCount, 0) -- 空翻落地奖励
        flipCount, flipAccum = 0, 0
    end
end

function OnEntityInteract(evtType, payload)
    if evtType == 'hit_rock' then
        if bitSet(mountMask, PG.bit) then
            -- 企鹅挡伤：剥离坐骑 + 小幅上弹，不摔倒
            mountMask = bitApply(mountMask, PG.bit, false)
            print('[CHAR] 撞石头 → 企鹅挡伤并掉落！')
            callFront('ApplyImpulse', 40, 260)
        else
            stunTimer = P.crashStunSec
            print(string.format('[CHAR] 撞石头摔倒！硬直 %.2fs', stunTimer))
            callFront('ApplyImpulse', -160, 0)
        end
    elseif evtType == 'pickup_penguin' then
        mountMask = bitApply(mountMask, PG.bit, true)
        print('[CHAR] 拾取企鹅坐骑！')
        callFront('ApplyImpulse', 100, 0)
    end
end

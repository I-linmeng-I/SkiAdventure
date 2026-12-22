-- 角色本体（挂在 FrontRoot/Character 容器上）：私有状态黑板 + 对外查询接口。
-- 容器位置恒为 (charX, surfaceOffset)，每帧只写 localRotationZ；
-- 像素动画不在这里做：转给同一个容器上的 PixelPlayer（见 技术文档/动画呈现.md 七）。
-- ⚠️ 对外函数必须是裸全局函数 —— Invoke 按函数名查找，写成 local 找不到。

local WC = require('WorldConfig')
local P = WC.Physics
local T = WC.Terrain
local CH = WC.Character
local Sled = WC.Mounts.Sled

local VISUAL_PATH = 'FrontLayer/PixelPlayer' -- 同容器上的动画脚本（相对 external_lua_file，不带扩展名）

-- ===== 私有状态（不暴露写接口）=====
local pressed = false
local rotDeg = 0     -- 当前旋转角（逆时针为正，度）
local fallDeg = nil  -- 撞到实体后要倒到的角度（度，逆时针为正；负 = 顺时针向前扑倒）；nil = 正常朝合力方向转
local flipAccum = 0  -- 空中累计旋转角（满 360° 折一次空翻）
local flipCount = 0  -- 空翻计数（落地清零）
local mountMask = 0  -- 坐骑位掩码
local effectMask = 0 -- 特效位掩码

-- ===== 碰撞箱 4 顶点（FrontRoot 坐标：左下 / 左上 / 右上 / 右下）=====
local p1x, p1y, p2x, p2y, p3x, p3y, p4x, p4y = 0, 0, 0, 0, 0, 0, 0, 0

local charX = 0
local surfaceOffset = T.surfaceOffset
local curAction = ''     -- 当前已下发的动作名（不变就不跨脚本调用）
local visualScript = nil -- 同容器上 PixelPlayer 的脚本句柄
local parentScript = nil
local sledArt = nil      -- 雪橇车占位模板控件（开局建一次，按坐骑位显隐）
local sledVisible = false

-- 惰性获取父脚本句柄（FrontRoot；父容器上只挂了这一个脚本，按路径取更稳）
local function getParent()
    if parentScript == nil then parentScript = WC.GetScript(script.object.parent, 'FrontLayer/FrontRoot') end
    return parentScript
end

-- 按函数名调用 FrontRoot
local function callFront(name, ...)
    getParent():Invoke(name, ...)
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

-- 惰性取同容器上 PixelPlayer 的脚本句柄
local function getVisualScript()
    if visualScript == nil then visualScript = WC.GetScript(script.object, VISUAL_PATH) end
    return visualScript
end

-- 动作名由坐骑表声明（坐骑有 action 就用它的，否则用本体动作），变化才下发一次
local function refreshVisual()
    local mount = WC.GetBottomMount(mountMask)
    local name = (mount and mount.action) or CH.action
    if name ~= curAction then
        curAction = name
        getVisualScript():Invoke('SetAction', name)
    end
    -- 雪橇车外观模板按坐骑位显隐（只在变化时写控件）
    local hasSled = math.floor(mountMask / Sled.bit) % 2 == 1
    if hasSled ~= sledVisible then
        sledVisible = hasSled
        sledArt:SetVisible(hasSled)
    end
end

-- 位掩码：算术实现（Lua 5.1 / Fengari 通用，不用位运算符）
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

-- 雪橇车占位模板：开局第一帧建一次（OnInit 里平台不允许建控件，返回 nil）；模板根居中，底边抬到脚底
local function ensureSledArt()
    if sledArt ~= nil then return end
    sledArt = game.InstantiateClientUIControl(Sled.visual.frames[1], script.object)
    sledArt:SetActive(true)
    sledArt:SetVisible(false)
    sledArt.anchoredPositionX = 0
    sledArt.anchoredPositionY = Sled.boxH * 0.5
end

function OnInit()
    script:EnableUpdate(true)
    charX = game.GetUICanvasSize() * T.playerAnchorX
    -- 容器位置定死：中心落在地表线上，之后只写 localRotationZ
    script.object.anchoredPositionX = charX
    script.object.anchoredPositionY = surfaceOffset
    script.object.localRotationZ = 0
    updateBox()
end

function OnUpdate(dt)
    ensureSledArt() -- 早于角色像素池创建 ⇒ 画在角色像素下面
    local s = getParent()
    -- 第 10 值是合力方向（环境主控算好的目标角）：角色自己不算坡度/不用插值
    local frozen, grounded, slopeDeg, vx, vy, alt, onRamp, tMin, tMs, forceDeg = s:Invoke('QueryEnvState')
    if frozen then return end

    if not grounded and pressed then
        fallDeg = nil -- 起跳 / 空翻 = 起身，摔倒目标作废
        -- 空中按住：后空翻，每满 360° 记一次空翻（纯表现，不影响速度）
        -- 空中旋转速度按当前生效坐骑配置（没骑坐骑用人物本体）；缺配置直接报错，不兜底
        local flipSpeed = CH.flipSpeedDeg
        local mount = WC.GetBottomMount(mountMask)
        if mount then flipSpeed = mount.flipSpeedDeg end
        local delta = flipSpeed * dt
        rotDeg = rotDeg + delta
        flipAccum = flipAccum + delta
        while flipAccum >= 360 do
            flipAccum = flipAccum - 360
            flipCount = flipCount + 1
            print(string.format('[CHAR] 完成空翻 x%d！', flipCount))
        end
    else
        -- 转向：朝目标方向限幅旋转，永远不越过目标（是否加速由环境主控按对齐门槛决定）
        -- 有摔倒目标（fallDeg）就先朝它转，转到后归零，下一帧自动继续朝合力方向转
        local step = P.turnDegPerSec * dt
        local target = fallDeg or forceDeg
        local diff = normDeg(target - rotDeg)
        if fallDeg ~= nil and math.abs(diff) <= step then fallDeg = nil end
        if diff > step then diff = step elseif diff < -step then diff = -step end
        rotDeg = normDeg(rotDeg + diff)
        if grounded then flipCount, flipAccum = 0, 0 end
    end

    script.object.localRotationZ = rotDeg
    updateBox()
    refreshVisual()
end

-- ===== 对外接口（裸全局函数）=====

function OnPlayerInput(isPressed)
    pressed = not not isPressed
end

function ResetCharacter()
    pressed = false
    rotDeg = 0
    flipAccum = 0
    flipCount = 0
    mountMask = 0
    effectMask = 0
    fallDeg = nil
    script.object.localRotationZ = 0
    updateBox()
    refreshVisual()
end


-- 物理快照：零表分配多返回值（朝向, 坐骑掩码, 4 顶点）
function QueryCharacterPhysics()
    return rotDeg, mountMask, p1x, p1y, p2x, p2y, p3x, p3y, p4x, p4y
end

function QueryCharacterState()
    return pressed, rotDeg, flipCount, mountMask, effectMask
end

function SetMountBit(bit, enabled)
    mountMask = bitApply(mountMask, bit, enabled)
end

-- 只读查询：当前是否骑着某一位坐骑（木屋判定「已有雪橇车就不再判定」用）
function HasMount(bit)
    return math.floor(mountMask / bit) % 2 == 1
end

function SetEffectBit(bit, enabled)
    effectMask = bitApply(effectMask, bit, enabled)
end

-- 落地回报：速度惩罚由环境主控在 stepPlayerPhysics 里一次性施加（角色拿不到速度，不能自己改）
-- 这里只做表现层的记账：空翻计数清零，并把圈数带回给奖励函数
function OnLandingResult(resultType)
    local flips = flipCount
    if flips > 0 then
        print(string.format('[CHAR] 空翻落地 x%d（不给速度加成，只算表现）', flips))
    end
    flipCount, flipAccum = 0, 0
    return flips
end

-- 获得坐骑的唯一入口：登记位掩码 → 按这只坐骑的配置给一脚冲刺 → 通知环境主控
-- 速度只归环境主控改，角色只发请求；冲刺力度来自坐骑配置，逻辑里不出现数字
local function acquireMount(bit)
    local m = WC.GetMountByBit(bit)
    mountMask = bitApply(mountMask, bit, true)
    print(string.format('[CHAR] 骑上%s → 冲刺加速 +%.0f px/s', m.name, m.dashImpulseVx))
    callFront('ApplyImpulse', m.dashImpulseVx, 0)
    callFront('ApplyReward', 'mount', bit)
end

-- 实体交互入口：撞障碍（石头 / 路牌）/ 拾取坐骑（payload = 坐骑位）
-- topCos = 接触法线与该实体顶面法线的余弦（判踩顶用）
function OnEntityInteract(evtType, payload, topCos, fallDegArg)
    local hitName = nil
    if evtType == 'hit_rock' then
        hitName = '石头'
    elseif evtType == 'hit_sign' then
        hitName = '路牌'
    end

    if hitName ~= nil then
        -- 踩顶：接触法线与顶面法线夹角 ≤ 配置阈值 ⇒ 不算硬撞（石头照常炸、路牌照常留着），
        -- 不调唯一惩罚函数、也不剥坐骑
        if topCos >= math.cos(math.rad(P.rockTopContactDeg)) then
            print(string.format('[CHAR] 踩在%s上 → 接触角 %.0f°（≤%.0f°），不减速', hitName,
                math.deg(math.acos(math.min(topCos, 1))), P.rockTopContactDeg))
            callFront('ApplyReward', 'rock_safe', 'top')
            return
        end
        -- 正面硬撞：先看有没有能挡伤的坐骑（配置标记，默认都能挡）：挡伤不进惩罚函数，不摔倒
        local mt = WC.GetBlockingMount(mountMask)
        if mt ~= nil then
            mountMask = bitApply(mountMask, mt.bit, false)
            print(string.format('[CHAR] 撞%s → %s 挡伤并掉落！', hitName, tostring(mt.action or mt.name)))
            callFront('ApplyImpulse', P.rockBounceVx, P.rockBounceVy)
            callFront('ApplyReward', 'rock_safe', 'mount')
        else
            -- 没坐骑：惩罚 = 两件独立的事
            --   ① 速度惩罚（唯一入口，速度住在环境主控那边）
            --   ② 姿态惩罚（表现层自己的 fallDeg，相对当前朝向转过去；负角顺时针 = 向前扑倒）
            if fallDegArg ~= nil and fallDegArg ~= 0 then fallDeg = normDeg(rotDeg + fallDegArg) end
            print(string.format('[CHAR] 撞%s → 施加固定惩罚 %.2f', hitName, P.penaltyOnRock))
            callFront('ApplyCollisionPenalty')
            callFront('ApplyReward', 'crash')
        end
    elseif evtType == 'pickup_mount' then
        acquireMount(payload)
    end
end

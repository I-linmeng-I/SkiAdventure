-- 本地验证工具：模拟编辑器 API，驱动被测脚本的生命周期
-- 用法: lua.exe mock_editor.lua [scenario]
-- scenario: ok(默认) / name_mismatch / not_ready
--
-- [本地 vendored] 来自 miliastra/lua-client-template @ lua/test/mock_editor.lua
-- 三处本地改动，均以 `-- [本地]` 标注：
--   ① 被测文件改由驱动脚本注入（MOCK_TARGET）—— 未注入则本文件只提供 API 定义，不驱动任何脚本
--   ② 官方骨架专用的常量替换用 MOCK_PATCH_CONFIG 控制（业务脚本没有那些常量）
--   ③ 帧数与场景钩子可注入（MOCK_FRAMES / MOCK_SETUP）
--   ④ 补上 OnStart() —— 官方 mock 只跑 OnInit/OnUpdate/OnDestroy，漏了真机有的 OnStart
-- ⚠️ 只当引用定义 + 本地跑用。**不要给它建脚本映射** —— 编辑器沙箱里没有 io.*
local TARGET = MOCK_TARGET
local SCENARIO = MOCK_SCENARIO or (arg and arg[1]) or "ok"

-- 标准库补充（编辑器提供，Lua 5.4 本地需模拟）
math.isnan = function(n) return n ~= n end
math.isinf = function(n) return n == math.huge or n == -math.huge end
printerr = function(...)
    local parts = {}
    for _, v in ipairs({ ... }) do parts[#parts + 1] = tostring(v) end
    io.stdout:write("[printerr] " .. table.concat(parts, "\t") .. "\n")
end

-- 类型查询（API 文档 3.(1)）：本地模拟只区分「控件」与其他 Lua 值
function typeof(v)
    if type(v) == "table" and v.prefabIndex ~= nil then
        return "ClientUIControl"
    end
    return type(v)
end

-- 模板 pivot 模拟：真机里每个控件模板的 pivot 由创作者在编辑器里设定，脚本无法假定。
-- pivotX≈0.5 → anchoredPosition 指的是盒子中心；pivotX≈0 → 指的是盒子左边缘。
-- 场景通过改写这些值，验证脚本在两种约定下都能把控件摆进画布（真机反馈过按钮跑到屏幕外）。
TEXT_PIVOT_X, TEXT_PIVOT_Y = 0.5, 0.5
IMAGE_PIVOT_X, IMAGE_PIVOT_Y = 0.5, 0.5
BUTTON_PIVOT_X, BUTTON_PIVOT_Y = 0.5, 0.5

-- 枚举
Enum = {
    EaseType = {
        Linear = "Linear",
        InSine = "InSine",
        OutSine = "OutSine",
        InOutSine = "InOutSine",
        InQuad = "InQuad",
        OutQuad = "OutQuad",
        InOutQuad = "InOutQuad",
        InCubic = "InCubic",
        OutCubic = "OutCubic",
        InOutCubic = "InOutCubic",
        InQuart = "InQuart",
        OutQuart = "OutQuart",
        InOutQuart = "InOutQuart",
        InQuint = "InQuint",
        OutQuint = "OutQuint",
        InOutQuint = "InOutQuint",
        InExpo = "InExpo",
        OutExpo = "OutExpo",
        InOutExpo = "InOutExpo",
        InCirc = "InCirc",
        OutCirc = "OutCirc",
        InOutCirc = "InOutCirc",
        InBack = "InBack",
        OutBack = "OutBack",
        InOutBack = "InOutBack",
        InElastic = "InElastic",
        OutElastic = "OutElastic",
        InOutElastic = "InOutElastic",
        InBounce = "InBounce",
        OutBounce = "OutBounce",
        InOutBounce = "InOutBounce",
    },
    TextHorizontalAlignment = { Left = "Left", Middle = "Middle", Right = "Right" },
    TextVerticalAlignment = { Top = "Top", Middle = "Middle", Bottom = "Bottom" },
    -- API 文档 11.(7)：8 类光标事件
    CursorEventType = {
        CursorDown = "CursorDown",
        CursorUp = "CursorUp",
        CursorEnter = "CursorEnter",
        CursorExit = "CursorExit",
        CursorDrag = "CursorDrag",
        CursorBeginDrag = "CursorBeginDrag",
        CursorEndDrag = "CursorEndDrag",
        CursorClick = "CursorClick",
    },
    ImageSource = { StaticReference = "StaticReference" },
    ImageType = { Basic = "Basic", Stretch = "Stretch" },
    ImageFillType = {
        Unused = "Unused",
        Horizontal = "Horizontal",
        Vertical = "Vertical",
        Radial90 = "Radial90",
        Radial180 = "Radial180",
        Radial360 = "Radial360",
    },
    ImageFillHorizontalType = { Left = "Left", Right = "Right" },
    ImageFillVerticalType = { Bottom = "Bottom", Top = "Top" },
    ImageFillRadial90Type = {
        BottomLeft = "BottomLeft",
        TopLeft = "TopLeft",
        TopRight = "TopRight",
        BottomRight = "BottomRight",
    },
    ImageFillRadialType = { Bottom = "Bottom", Left = "Left", Top = "Top", Right = "Right" },
    ImageMaskSoftEdgeMode = { Percentage = "Percentage", Pixel = "Pixel" },
    Device = {
        KeyboardAndMouse = "KeyboardAndMouse",
        Mobile = "Mobile",
        Controller = "Controller",
        MobileController = "MobileController",
    },
    StageMode = { Beyond = "Beyond", Classic = "Classic" },
    LanguageType = {
        LanguageNone = "LanguageNone",
        LanguageEng = "LanguageEng",
        LanguageChs = "LanguageChs",
        LanguageCht = "LanguageCht",
        LanguageFra = "LanguageFra",
        LanguageDeu = "LanguageDeu",
        LanguageSpa = "LanguageSpa",
        LanguagePor = "LanguagePor",
        LanguageRus = "LanguageRus",
        LanguageJpn = "LanguageJpn",
        LanguageKor = "LanguageKor",
    },
    ScrollAlignType = { Top = "Top", Center = "Center", Bottom = "Bottom" },
    UIAnimationLayer = { AboveAllControls = "AboveAllControls", BelowAllControls = "BelowAllControls" },
    CustomVariableEntityType = { Level = "Level", PlayerSelf = "PlayerSelf", AvatarSelf = "AvatarSelf" },
    KeyEventType = {
        KeyboardCraftspersonKey1Down = "KeyboardCraftspersonKey1Down",
        KeyboardCraftspersonKey2Down = "KeyboardCraftspersonKey2Down",
        KeyboardCraftspersonKey36Down = "KeyboardCraftspersonKey36Down",
        KeyboardCraftspersonKey36Up = "KeyboardCraftspersonKey36Up",
        KeyboardCraftspersonKey37Down = "KeyboardCraftspersonKey37Down",
        KeyboardCraftspersonKey37Up = "KeyboardCraftspersonKey37Up",
        KeyboardCraftspersonKey38Down = "KeyboardCraftspersonKey38Down",
        KeyboardCraftspersonKey38Up = "KeyboardCraftspersonKey38Up",
        KeyboardCraftspersonKey39Down = "KeyboardCraftspersonKey39Down",
        KeyboardCraftspersonKey39Up = "KeyboardCraftspersonKey39Up",
        ControllerCraftspersonKey1Down = "ControllerCraftspersonKey1Down",
        ControllerCraftspersonKey2Down = "ControllerCraftspersonKey2Down",
    },
}

-- 颜色
Color = {}
function Color.FromRGBA(r, g, b, a)
    return { r = r, g = g, b = b, a = a or 255 }
end

function Color.FromRGB(r, g, b)
    return { r = r, g = g, b = b, a = 255 }
end

function Color.ToRGBA(c)
    return c.r, c.g, c.b, c.a
end

-- 控件模拟
local allControls = {}
local controlSeq = 0
local keyRemoveCount = 0 -- RemoveKeyEventListener 实际移除次数（验证清理路径）

-- CursorEventData 模拟（API 文档 19）：字段 + GetUIPos / GetPressUIPos / GetUIPosDelta
local function newCursorEventData(posX, posY, pressX, pressY, dX, dY, dragging, touchId)
    local d = { dragging = dragging and true or false, touchId = touchId or 0 }
    function d:GetUIPos() return posX, posY end

    function d:GetPressUIPos() return pressX, pressY end

    function d:GetUIPosDelta() return dX, dY end

    return d
end

local function newControl(prefabIndex, parent)
    controlSeq = controlSeq + 1
    local c = {
        alive = true,
        id = controlSeq,
        prefabIndex = prefabIndex,
        active = false,
        activeInHierarchy = false,
        visible = false,
        name = "control" .. controlSeq,
        parent = parent,
        anchoredPositionX = 0,
        anchoredPositionY = 0,
        sizeDeltaX = 0,
        sizeDeltaY = 0,
        anchorMinX = 0,
        anchorMinY = 0,
        anchorMaxX = 0,
        anchorMaxY = 0,
        pivotX = 0.5,
        pivotY = 0.5,
        localScaleX = 1,
        localScaleY = 1,
        localScaleZ = 1,
        localRotationX = 0,
        localRotationY = 0,
        localRotationZ = 0,
        interactable = false,
        raycastTarget = false,
        showCursor = false,
        imageId = 0,
        imageType = nil,
        imageColor = nil,
        -- 图片填充 / 遮罩 / 羽化
        enableMask = false,
        reverseMaskArea = false,
        enableSoftEdge = false,
        softEdgeMode = nil,
        softEdgeWidthX = 0,
        softEdgeWidthY = 0,
        horizontalSoftRange = 0,
        verticalSoftRange = 0,
        fillType = nil,
        fillAmount = 0,
        -- 文本
        text = nil,
        fontSize = 0,
        fontColor = nil,
        bgColor = nil,
        outlineColor = nil,
        enableOutline = false,
        adaptiveFontSize = false,
        minimumFontSize = 0,
        _scripts = {},
        _cursorListeners = {},
    }
    function c:SetImage(source, id)
        self.imageSource = source; self.imageId = id
    end

    function c:GetChild(name)
        for _, o in ipairs(allControls) do
            if o.alive and o.parent == self and o.name == name then return o end
        end
        return nil
    end

    -- 直接子控件（API 文档 13.(2)）
    function c:GetChildren()
        local out = {}
        for _, o in ipairs(allControls) do
            if o.alive and o.parent == self then out[#out + 1] = o end
        end
        return out
    end

    -- 网格视窗模拟
    c.itemPrefabIndex = 0
    c.showScrollBar = false
    c._items = {}
    function c:RefreshItems(count, cb)
        while #self._items < count do
            local item = newControl(self.itemPrefabIndex, self)
            item.name = "gridItem" .. #self._items
            item:SetActive(true)
            item:SetVisible(true)
            self._items[#self._items + 1] = item
        end
        for i = 1, count do
            local item = self._items[i]
            item._gridIndex = i
            cb(item, i)
        end
    end

    function c:GetItemIndex(control) return control._gridIndex end

    function c:GetItemSize() return 120, 120 end

    function c:ScrollToItemAt(index, align) self._scrolledTo = index end

    function c:SetActive(v) self.active = v and true or false end

    function c:SetVisible(v) self.visible = v and true or false end

    function c:SetAsLastSibling()
        self._lastSibling = (self._lastSibling or 0) + 1; return true
    end

    function c:SetAsFirstSibling()
        self._firstSibling = (self._firstSibling or 0) + 1; return true
    end

    function c:SetLocalScale(x, y, z)
        self.localScaleX = x; self.localScaleY = y; self.localScaleZ = z or 1
    end

    function c:GetLocalScale() return self.localScaleX, self.localScaleY, self.localScaleZ end

    function c:SetLocalRotation(x, y, z)
        self.localRotationX = x; self.localRotationY = y; self.localRotationZ = z or 0
    end

    function c:GetLocalRotation() return self.localRotationX, self.localRotationY, self.localRotationZ end

    function c:SetAnchoredPosition(x, y)
        self.anchoredPositionX = x; self.anchoredPositionY = y
    end

    function c:GetAnchoredPosition() return self.anchoredPositionX, self.anchoredPositionY end

    function c:SetSizeDelta(x, y)
        self.sizeDeltaX = x; self.sizeDeltaY = y
    end

    function c:GetSizeDelta() return self.sizeDeltaX, self.sizeDeltaY end

    function c:SetPivot(x, y)
        self.pivotX = x; self.pivotY = y
    end

    function c:GetPivot() return self.pivotX, self.pivotY end

    function c:SetAnchorMin(x, y)
        self.anchorMinX = x; self.anchorMinY = y
    end

    function c:SetAnchorMax(x, y)
        self.anchorMaxX = x; self.anchorMaxY = y
    end

    -- 图片填充 / 羽化：与编辑器一致，同时写入 fillType 与 fillAmount
    function c:SetFillUnused()
        self.fillType = Enum.ImageFillType.Unused; self.fillAmount = 0
    end

    function c:SetFillHorizontal(t, amount)
        self.fillType = Enum.ImageFillType.Horizontal; self.fillHorizontalType = t; self.fillAmount = amount
    end

    function c:SetFillVertical(t, amount)
        self.fillType = Enum.ImageFillType.Vertical; self.fillVerticalType = t; self.fillAmount = amount
    end

    function c:SetFillRadial90(t, amount)
        self.fillType = Enum.ImageFillType.Radial90; self.fillRadial90Type = t; self.fillAmount = amount
    end

    function c:SetFillRadial180(t, amount)
        self.fillType = Enum.ImageFillType.Radial180; self.fillRadialType = t; self.fillAmount = amount
    end

    function c:SetFillRadial360(t, amount)
        self.fillType = Enum.ImageFillType.Radial360; self.fillRadialType = t; self.fillAmount = amount
    end

    function c:SetSoftEdgeWidth(x, y)
        self.softEdgeWidthX = x; self.softEdgeWidthY = y
    end

    -- 按模板索引套用 pivot（990000002 文本框 / 990000003 图片 / 990000005 按钮，与下方测试配置注入一致）
    if prefabIndex == 990000002 then
        c.pivotX, c.pivotY = TEXT_PIVOT_X, TEXT_PIVOT_Y
    elseif prefabIndex == 990000003 then
        c.pivotX, c.pivotY = IMAGE_PIVOT_X, IMAGE_PIVOT_Y
    elseif prefabIndex == 990000005 then
        c.pivotX, c.pivotY = BUTTON_PIVOT_X, BUTTON_PIVOT_Y
    end
    -- 界面动效模拟
    c.animationId = 0
    c.playSoundEffect = false
    c.layer = nil
    function c:PlayAnimation() self._animPlaying = true end

    function c:StopAnimation() self._animPlaying = false end

    function c:GetScripts() return self._scripts end

    function c:AddCursorEventListener(eventType, callback)
        self._cursorListeners[eventType] = self._cursorListeners[eventType] or {}
        table.insert(self._cursorListeners[eventType], callback)
    end

    function c:RemoveCursorEventListener(eventType, callback)
        local list = self._cursorListeners[eventType]
        if not list then return end
        for i, cb in ipairs(list) do
            if cb == callback then
                table.remove(list, i)
                return
            end
        end
    end

    -- 按键事件模拟
    c._keyListeners = {}
    function c:AddKeyEventListener(eventType, callback)
        self._keyListeners[eventType] = self._keyListeners[eventType] or {}
        table.insert(self._keyListeners[eventType], callback)
    end

    function c:RemoveKeyEventListener(eventType, callback)
        local list = self._keyListeners[eventType]
        if not list then return end
        for i, cb in ipairs(list) do
            if cb == callback then
                table.remove(list, i)
                keyRemoveCount = keyRemoveCount + 1
                return
            end
        end
    end

    function c:SimulateKey(eventType)
        local handled = false
        local list = self._keyListeners[eventType] or {}
        for _, cb in ipairs(list) do
            if cb() then handled = true end
        end
        return handled
    end

    function c:KeyListenerCount()
        local n = 0
        for _, list in pairs(self._keyListeners) do n = n + #list end
        return n
    end

    -- 派发任意光标事件；data 为 CursorEventData（默认是未按下的点击数据）
    function c:SimulateCursorEvent(eventType, data)
        local list = self._cursorListeners[eventType] or {}
        local n = 0
        for _, cb in ipairs(list) do
            cb(data)
            n = n + 1
        end
        return n
    end

    function c:CursorListenerCount(eventType)
        local list = self._cursorListeners[eventType]
        if not list then return 0 end
        return #list
    end

    function c:SimulateCursorClick()
        self:SimulateCursorEvent(Enum.CursorEventType.CursorClick,
            newCursorEventData(0, 0, 0, 0, 0, 0, false, 0))
    end

    allControls[#allControls + 1] = c
    return c
end

local function findControl(name)
    for _, c in ipairs(allControls) do
        if c.alive and c.name == name then return c end
    end
    return nil
end

-- 容器（脚本宿主）
local container = newControl(990000001, nil)
container.name = "容器节点"

-- 脚本全局
script = {
    alive = true,
    scriptMappingId = 990000010,
    object = container,
    path = "C:/external_lua_file/levelScript.lua",
    enabled = true,
    _updateEnabled = false,
}
if SCENARIO == "name_mismatch" then
    script.path = "C:/external_lua_file/otherScript.lua"
end
if SCENARIO == "not_ready" then
    script.object = nil
end
function script:EnableUpdate(v) self._updateEnabled = v and true or false end

table.insert(container._scripts, script)

-- 服务器信号监听模拟
script._signalHandlers = {}
function script:RegisterServerSignalHandler(name, cb)
    self._signalHandlers[name] = cb
end

function script:UnregisterServerSignalHandler(name)
    self._signalHandlers[name] = nil
end

-- 全局自定义变量变化监听模拟
script._customVarHandlers = {}
local function customVarKey(entityType, name)
    return tostring(entityType) .. "/" .. tostring(name)
end
function script:RegisterCustomVariableChangedHandler(entityType, name, cb)
    self._customVarHandlers[customVarKey(entityType, name)] = cb
end

function script:UnregisterCustomVariableChangedHandler(entityType, name)
    self._customVarHandlers[customVarKey(entityType, name)] = nil
end

-- 场景用：模拟服务器侧写入后触发变化回调
local function fireCustomVarChanged(entityType, name)
    local cb = script._customVarHandlers[customVarKey(entityType, name)]
    if cb then
        cb(entityType, name)
        return true
    end
    return false
end

-- 脚本公开变量模拟（编辑器脚本变量管理窗口配置的值）
local scriptParams = { title = "来自编辑器的标题", ballCount = 42, gravity = 1600.5 }
function script:GetParam(name)
    return scriptParams[name]
end

-- game 全局
local tweenSeq = 0
game = {}
function game.InstantiateClientUIControl(prefabIndex, parent)
    local c = newControl(prefabIndex, parent)
    return c
end

function game.DestroyClientUIControl(control)
    control.alive = false
end

-- 真机实测：画布尺寸可能是带小数的浮点，格式化 %d 前必须取整。
local canvasW, canvasH = 1600, 900
function game.GetUICanvasSize()
    return canvasW, canvasH
end

-- 光标轮询位置（API 文档 6.(1)）：场景可改写 cursorUIPos 驱动
cursorUIPos = { 0, 0 }
function game.GetCursorUIPos()
    return cursorUIPos[1], cursorUIPos[2]
end

-- 设备 / 关卡 / 本地化查询（API 文档 6.(2)、(4)）
local pausedLevel = false
function game.GetDevice() return Enum.Device.KeyboardAndMouse end

function game.GetLanguageType() return Enum.LanguageType.LanguageChs end

function game.GetStageMode() return Enum.StageMode.Beyond end

function game.IsTestPlay() return true end

function game.PauseLevelTime(p) pausedLevel = p and true or false end

function game.IsLevelTimePaused() return pausedLevel end

-- 手柄左摇杆轴（API 文档 6.(2)）：场景可改写 stickAxis 驱动
stickAxis = { 0, 0 }
function game.GetControllerLeftStickAxis()
    return stickAxis[1], stickAxis[2]
end

local function newTween()
    tweenSeq = tweenSeq + 1
    local t = { _id = tweenSeq, killed = false, loops = 1 }
    local function chain(self) return self end
    t.SetEase = chain
    t.SetRelative = chain
    t.Play = chain
    t.Restart = chain
    t.Pause = chain
    t.Resume = chain
    t.Complete = chain
    t.SetOnComplete = chain
    t.SetOnStepComplete = chain
    function t.SetLoops(self, n)
        self.loops = n; return self
    end

    function t.Kill(self, complete) self.killed = true end

    return t
end
function game.Tween(obj, data, duration)
    assert(type(data) == "table" and type(duration) == "number")
    return newTween()
end

function game.TweenSequence()
    local s = { killed = false, steps = 0 }
    local function chain(self) return self end
    function s.Append(self, t)
        self.steps = self.steps + 1; return self
    end

    function s.Join(self, t) return self end

    function s.Insert(self, time, t)
        self.steps = self.steps + 1; return self
    end

    s.AppendInterval = chain
    s.AppendCallback = chain
    s.InsertCallback = chain
    s.Play = chain
    s.Restart = chain
    s.Pause = chain
    s.Resume = chain
    s.Complete = chain
    s.SetOnComplete = chain
    s.SetOnStepComplete = chain
    function s.SetLoops(self, n)
        self.loops = n; return self
    end

    function s.Kill(self, complete) self.killed = true end

    return s
end

-- 全局自定义变量模拟（编辑器侧在关卡实体 / 玩家 / 角色上定义的自定义变量）
local globalCustomVars = {
    [Enum.CustomVariableEntityType.Level] = { probeLevel = 111 },
    [Enum.CustomVariableEntityType.PlayerSelf] = { probePlayer = "player" },
    [Enum.CustomVariableEntityType.AvatarSelf] = { probeAvatar = 2.5 },
}
function game.GetGlobalCustomVariableValue(entityType, name)
    local scope = globalCustomVars[entityType]
    return scope and scope[name] or nil
end

-- 音频模拟
local audioSeq = 0
local audioInstances = {}
local audioPlayCount = 0
function game.PlayAudio2D(audioId)
    audioSeq = audioSeq + 1
    audioInstances[audioSeq] = true
    audioPlayCount = audioPlayCount + 1
    return audioSeq
end

function game.StopAudio(id) audioInstances[id] = false end

function game.IsAudioAlive(id) return audioInstances[id] == true end

-- 服务器信号发送模拟：捕获客户端发出的信号
local sentSignals = {}
function game.ServerSignal(name)
    local s = { name = name, params = {} }
    local function add(v) s.params[#s.params + 1] = v end
    function s:AddInt(v) add(v) end

    function s:AddString(v) add(v) end

    function s:SendSignal()
        sentSignals[#sentSignals + 1] = { name = self.name, params = self.params }
    end

    return s
end

-- 模拟服务器向客户端脚本广播信号
local function simulateServerSignal(name, params)
    local cb = script._signalHandlers[name]
    if cb then
        cb(name, params)
        return true
    end
    return false
end

-- [本地] 未注入被测文件 ⇒ 到此为止只加载 API 定义（可作 IDE 引用），不驱动任何脚本
if TARGET == nil then return end

-- 加载被测脚本
local src
do
    local f = assert(io.open(TARGET, "r"))
    src = f:read("a")
    f:close()
end

-- 注入测试配置：无论脚本里当前是占位 0 还是已交接的真实索引，
-- 都替换为 mock 测试值（找不到任一常量即报错，防骨架被改坏后假回归）
local TEST_CONFIG = {
    CONTAINER_NODE_INDEX = 990000001,
    TEXTBOX_PREFAB_INDEX = 990000002,
    IMAGE_PREFAB_INDEX = 990000003,
    CURSOR_AREA_PREFAB_INDEX = 990000004,
    BUTTON_PREFAB_INDEX = 990000005,
    CONTAINER_PREFAB_INDEX = 990000006,
    GRID_PREFAB_INDEX = 990000007,
    ANIMATION_PREFAB_INDEX = 990000008,
}
-- [本地] 官方骨架专用：把占位常量替换为 mock 值。业务脚本没有这些常量 ⇒ 用 MOCK_PATCH_CONFIG 关掉。
if MOCK_PATCH_CONFIG then
    for k, v in pairs(TEST_CONFIG) do
        local pat = "local " .. k .. " = %d+"
        assert(src:find(pat), "config constant not found in level script: " .. k)
        src = src:gsub(pat, "local " .. k .. " = " .. v, 1)
    end
end

assert(load(src, "levelScript.lua"))()

-- [本地] 驱动前挂钩：驱动脚本可在加载被测脚本后、跑生命周期前搭好场景
if MOCK_SETUP then MOCK_SETUP() end

-- 驱动生命周期
local frames = 0
assert(type(OnInit) == "function", "OnInit missing")
OnInit()
-- [本地] 官方 mock 漏了 OnStart（真机生命周期里有）：不补，把宿主查找 / 建控放在 OnStart 的脚本永远不跑
if type(OnStart) == "function" then OnStart() end
local totalFrames = MOCK_FRAMES or 400
for i = 1, totalFrames do
    frames = i
    OnUpdate(1 / 60)
end
for i = 1, 5 do OnUpdate(1 / 60) end

if type(OnDestroy) == "function" then
    OnDestroy()
end
print("[mock] scenario=" .. SCENARIO .. " frames=" .. frames .. " done")

-- 探针 v2：Root 从「别的控件」上取脚本句柄 → Invoke（回答跨容器分发是否可行）
local function log(fmt, ...)
    print('[PROBE2] ' .. string.format(fmt, ...))
end

-- 与 ProbeB 里的裸全局函数同名，用来分辨 Invoke 到底调到了谁
function Ping(tag, v)
    log('Root 自己的 Ping 被调用了（tag=%s v=%s）—— 说明 Invoke 只在自己沙箱里找函数！', tostring(tag), tostring(v))
    return 'root-pong'
end

local elapsed, done = 0, false

local function findByName(node, name, depth)
    if node == nil or (depth or 0) > 6 then return nil end
    if node.name == name then return node end
    local kids = node:GetChildren()
    for i = 1, #kids do
        local hit = findByName(kids[i], name, (depth or 0) + 1)
        if hit ~= nil then return hit end
    end
    return nil
end

local function probe()
    done = true
    local me = script.object
    log('我自己=%s · 同控件脚本数=%d', tostring(me.name), #me:GetScripts())

    -- ① 找一个兄弟控件（探针 B 挂的那个容器）
    local target = findByName(me.parent, 'ProbeB', 1)
    if target == nil then
        log('① 没找到兄弟控件「ProbeB」：确认它在同一个父节点下、名字一字不差')
        return
    end
    log('① 找到兄弟控件 %s', tostring(target.name))

    -- ② 对「兄弟控件」取脚本句柄：这就是本轮要回答的问题
    local ok, handles = pcall(function() return target:GetScripts() end)
    if not ok or handles == nil then
        log('② target:GetScripts() 失败：ok=%s handles=%s', tostring(ok), tostring(handles))
        return
    end
    log('② 兄弟控件的脚本数=%d', #handles)
    for i = 1, #handles do
        local h = handles[i]
        log('   #%d 是自己=%s mappingId=%s path=%s', i, tostring(h == script), tostring(h.scriptMappingId), tostring(h.path))
    end

    -- ③ 调它：若打出「ProbeB 的 Ping 被调用」才是真分发；若打到 Root 的 Ping 就是假分发
    for i = 1, #handles do
        local h = handles[i]
        if h ~= script then
            local ok2, ret = pcall(function() return h:Invoke('Ping', 'from-root', 7) end)
            log('③ Invoke ok=%s 返回=%s', tostring(ok2), tostring(ret))
            return
        end
    end
    log('③ 兄弟控件的句柄里没有别的脚本 ⇒ GetScripts 不是「按控件」取的')
end

function OnInit()
    log('OnInit')
    script:EnableUpdate(true)
end

function OnUpdate(dt)
    if done then return end
    elapsed = elapsed + dt
    if elapsed >= 1 then probe() end
end

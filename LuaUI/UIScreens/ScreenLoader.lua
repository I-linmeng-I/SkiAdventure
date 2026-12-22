-- 全局加载覆盖层：宿主常驻，内容根每次加载时创建，退出动画结束后销毁。
-- 动画本身不在框架里实现，后续由这个界面脚本接入。
local screen = {
    content = nil,
    rootHandle = nil,
    opened = false,
    ready = false,
}

function OnInit()
    -- 反向登记给 UIRoot：父容器脚本的 OnInit 早于本脚本，那时它主动取本句柄会拿到 nil。
    script.object.parent:GetScripts()[1]:Invoke('RegisterLoader', script)
end

function OnOpen(params)
    if params == nil or params.content == nil then
        error('ScreenLoader 打开失败: 缺少 content')
    end
    screen.content = params.content
    screen.rootHandle = params.rootHandle
    screen.opened = true
    screen.ready = false
end

function OnReady()
    if not screen.opened then return end
    screen.ready = true
    -- 后续动画：这里开始播放“雪流走”的退出动画；占位版直接通知销毁本次内容根。
    if screen.rootHandle ~= nil and screen.rootHandle.Invoke ~= nil then
        screen.rootHandle:Invoke('LoaderFinished')
    end
end

function OnClose()
    screen.content = nil
    screen.rootHandle = nil
    screen.opened = false
    screen.ready = false
end

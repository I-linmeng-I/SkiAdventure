-- 全局加载覆盖层：宿主常驻，内容根每次加载时创建，退出动画结束后销毁。
-- 动画本身不在框架里实现，后续由这个界面脚本接入。
local screen = {
    content = nil,
    opened = false,
    ready = false,
}

function OnOpen(params)
    if params == nil or params.content == nil then
        error('ScreenLoader 打开失败: 缺少 content')
    end
    screen.content = params.content
    screen.opened = true
    screen.ready = false
end

function OnReady()
    if not screen.opened then return end
    screen.ready = true
    -- 后续动画：这里开始播放“雪流走”的退出动画。
    -- 动画结束时调用 root 的 LoaderFinished 销毁本次内容根。
end

function OnClose()
    screen.content = nil
    screen.opened = false
    screen.ready = false
end

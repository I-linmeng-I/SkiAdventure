-- 探针 A：拿同控件上的其它脚本句柄 → 试调用（回答「跨脚本能不能通信」）
local function log(fmt, ...)
  print('[PROBE-A] ' .. string.format(fmt, ...))
end

local elapsed, tries, done = 0, 0, false

local function probe()
  tries = tries + 1
  local handles = script.object:GetScripts()
  log('第%d次 · 同控件脚本数=%d · 自己 mappingId=%s · _G=%s', tries, #handles, tostring(script.scriptMappingId),
    tostring(_G))
  log('  读到 B 写的裸全局 RawProbe=%s', tostring(RawProbe))
  for i = 1, #handles do
    local h = handles[i]
    log('  #%d 是自己=%s mappingId=%s path=%s', i, tostring(h == script), tostring(h.scriptMappingId), tostring(h.path))
  end

  -- 找到另一个脚本就调它（Ping 是 B 里的裸全局函数）
  for i = 1, #handles do
    local h = handles[i]
    if h ~= script then
      local t0 = os.clock()
      local ok, ret = pcall(function() return h:Invoke('Ping', 'from-A', 123) end)
      log('  Invoke(Ping) ok=%s 返回=%s · 同步耗时=%.3fms', tostring(ok), tostring(ret), (os.clock() - t0) * 1000)
      done = true
      return
    end
  end

  if tries >= 5 then
    log('5 次都没看到第二个脚本 ⇒ GetScripts 只有自己')
    done = true
  end
end

function OnInit()
  log('OnInit · 自己 path=%s', tostring(script.path))
  script:EnableUpdate(true)
end

function OnUpdate(dt)
  if done then return end
  elapsed = elapsed + dt
  if elapsed >= 1 then
    elapsed = 0
    probe()
  end
end

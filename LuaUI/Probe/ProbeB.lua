-- 探针 B：等 A 来调；Ping 必须是裸全局函数（Invoke 按名字查找）
local function log(fmt, ...)
  print('[PROBE-B] ' .. string.format(fmt, ...))
end

function Ping(tag, v)
  log('ProbeB 的 Ping 被调用 · tag=%s v=%s', tostring(tag), tostring(v))
  return 'pongB'
end

-- 顺便验 _G 是否共享：B 写、A 读
RawProbe = 42

function OnInit()
  log('OnInit · 自己 path=%s mappingId=%s · _G=%s', tostring(script.path), tostring(script.scriptMappingId), tostring(_G))
end

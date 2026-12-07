-- 本地跑测驱动：mock 编辑器 API → 搭最小场景 → 跑被测脚本生命周期
-- 用法: node LuaUI/test/runlua.cjs LuaUI/test/run.lua [被测脚本] [帧数]
-- ⚠️ 这里只验逻辑（语法 / 启动 / 状态机 / API 用法），性能数字以真机为准

-- 本项目默认跑哪个脚本（换脚本改这一行）；命令行传参可覆盖
local DEFAULT_TARGET = "LuaUI/StressTest/RectStress.lua"

local HERE = (arg and arg[0] and arg[0]:match("^@?(.-)[^/\\]*$")) or "./"

local TARGET = (arg and arg[1]) or DEFAULT_TARGET
local FRAMES = tonumber(arg and arg[2]) or 320

if TARGET == nil or io.open(TARGET, "r") == nil then
    print("[run] 打不开被测脚本：" .. tostring(TARGET))
    print("[run] 用法: node LuaUI/test/runlua.cjs LuaUI/test/run.lua <被测脚本.lua> [帧数]")
    print("[run] 或把本文件的 DEFAULT_TARGET 改成自己的脚本路径")
    return
end

-- 注入给 mock_editor.lua
MOCK_TARGET = TARGET
MOCK_FRAMES = FRAMES
MOCK_PATCH_CONFIG = false -- 业务脚本没有官方骨架那批占位常量

-- 额外参数（第 3 个起）透给被测脚本读：ARGS[1] / ARGS[2] ...
ARGS = {}
if arg ~= nil then
    for i = 3, #arg do ARGS[#ARGS + 1] = arg[i] end
end

-- 让被测脚本里的 require('Constant') 能解析到 LuaUI/Constant.lua
package.path = 'LuaUI/?.lua;' .. package.path

-- mock 加载被测脚本后、跑生命周期前调用：造出脚本要找的控件
MOCK_SETUP = function()
    local tpl = game.InstantiateClientUIControl(990000003, script.object)
    tpl.name = "RectTemplate"

    -- 地形层：真机上是「Root > FrontRoot（挂 TerrainRoot）> TerrainChunk1/2/3（各挂 TerrainChunk）」⇒ 这里照造一份
    -- ⚠️ 按**文件名**匹配：临时驱动脚本也得叫 tmp_xxxTerrainRootxxx.lua，否则场景造不出来
    if TARGET:find("TerrainRoot") ~= nil then
        local root = game.InstantiateClientUIControl(990000006, script.object)
        root.name = "Root"
        local front = game.InstantiateClientUIControl(990000006, root)
        front.name = "FrontRoot"
        for i = 1, 3 do
            local c = game.InstantiateClientUIControl(990000006, front)
            c.name = "TerrainChunk" .. i
            c._scripts[1] = {
                path = "FrontLayer/TerrainChunk",
                scriptMappingId = i,
                Invoke = function(_, name, arg)
                    print("[mock-script] TerrainChunk" .. i .. ":Invoke('" .. name .. "', " .. tostring(arg) .. ")")
                    return "ok"
                end
            }
        end
        script.object = front -- 脚本宿主 = FrontRoot，TerrainChunk 是它的子节点
    end
end

print("[run] target=" .. TARGET .. " frames=" .. FRAMES)
print("[run] ============================================================")
print("[run] 本地 mock 环境（fengari 跑 Lua + 假 game/script/画布）")
print("[run] 只验逻辑：语法 / 启动 / 状态机 / API 用法 / 日志文案")
print("[run] 帧率与 dt 是写死的(1/60)、没有渲染 ⇒ **性能数字全部无效**")
print("[run] 性能请在编辑器里保存 + 试玩，看「客户端脚本」日志面板")
print("[run] ============================================================")
dofile(HERE .. "mock_editor.lua")

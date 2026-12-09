import fs from 'node:fs'
import { createRequire } from 'node:module'
import { performance } from 'node:perf_hooks'

const require = createRequire(import.meta.url)
const fengari = require('fengari')
const { lua, lauxlib, lualib, to_luastring, to_jsstring } = fengari

const L = lauxlib.luaL_newstate()
lualib.luaL_openlibs(L)

const wcSrc = fs.readFileSync('LuaUI/WorldConfig.lua', 'utf8')
function runLua(code) {
  const status = lauxlib.luaL_dostring(L, to_luastring(code))
  if (status !== lua.LUA_OK) {
    console.error('Lua error:', to_jsstring(lua.lua_tostring(L, -1)))
    process.exit(1)
  }
}

runLua(`
local wcLoader = load([===[${wcSrc}]===], 'WorldConfig.lua')
_G.W = wcLoader()
`)

function timeLua(expr, label) {
  const t0 = performance.now()
  runLua(expr)
  const dt = performance.now() - t0
  console.log(`${label}: ${dt.toFixed(3)} ms`)
  return dt
}

const rss = () => (process.memoryUsage().heapUsed / 1024 / 1024).toFixed(2)
console.log(`JS/LuaVM heap initial: ${rss()} MB`)

// 1. 分帧回填纯算力对比（80 / 200 / 800 列）
timeLua(
  'local s=0; for i=1,80 do local x=10000+i*2; s=s+W.HeightAt(x)+W.SlopeDegAt(x) end',
  '回填 80 列纯算力 (x=10k)'
)
timeLua(
  'local s=0; for i=1,200 do local x=10000+i*2; s=s+W.HeightAt(x)+W.SlopeDegAt(x) end',
  '回填 200 列纯算力 (x=10k)'
)
timeLua(
  'local s=0; for i=1,800 do local x=10000+i*2; s=s+W.HeightAt(x)+W.SlopeDegAt(x) end',
  '回填 800 列整块纯算力 (x=10k)'
)

// 2. 长局距离扩展与内存增长（2min / 10min / 21min / 64min）
for (const [x, desc] of [
  [100000, 'x=100k (~2.1分钟)'],
  [500000, 'x=500k (~10.6分钟)'],
  [1000000, 'x=1,000k (~21.3分钟)'],
  [3000000, 'x=3,000k (~64分钟)']
]) {
  timeLua(`local h=W.HeightAt(${x})`, `首次扩展至 ${desc}`)
  runLua(
    `print(string.format("  @ ${desc}: h=%.1f, slope=%.1f°", W.HeightAt(${x}), W.SlopeDegAt(${x})))`
  )
  console.log(`  JS/LuaVM heapUsed: ${rss()} MB`)
}

// 3. 超远距离下单帧回填 80 列是否退化（检查是否 O(1)）
timeLua(
  'local s=0; for i=1,80 do local x=2990000+i*2; s=s+W.HeightAt(x)+W.SlopeDegAt(x) end',
  '远距 x=2.99M 回填 80 列纯算力'
)
timeLua(
  'local s=0; for i=1,800 do local x=2990000+i*2; s=s+W.HeightAt(x)+W.SlopeDegAt(x) end',
  '远距 x=2.99M 回填 800 列纯算力'
)

// 4. 共用 WorldConfig.SatHit + BuildOBB 碰撞压力测试（1000 帧总耗时 & 单帧均值）
runLua(`
_G.benchSAT = function(entitiesPerFrame, frames)
  local a = {-36,0, -36,56, 36,56, 36,0}
  local hits = 0
  for f = 1, frames do
    for e = 1, entitiesPerFrame do
      local b = W.BuildOBB(10, 20, 32, 25, -24)
      if W.SatHit(a, b) then hits = hits + 1 end
    end
  end
  return hits
end
_G.benchBodies = function(bodiesPerFrame, frames)
  local xs = {}
  for i = 1, bodiesPerFrame do xs[i] = 1000 + i * 220 end
  local acc = 0
  for f = 1, frames do
    for i = 1, bodiesPerFrame do
      local x = xs[i]
      local deg = W.SlopeDegAt(x)
      local h = W.HeightAt(x)
      local nx, ny = W.SurfaceNormalAt(x)
      xs[i] = x + 3.2
      acc = acc + deg + h + nx + ny
    end
  end
  return acc
end
`)
for (const n of [4, 12, 30, 60, 120]) {
  const dt = timeLua(`benchSAT(${n}, 1000)`, `SatHit+BuildOBB ${n}实体/帧 x 1000帧`)
  console.log(`  -> 单帧均耗时: ${(dt / 1000).toFixed(4)} ms`)
}
for (const m of [5, 15, 30, 60]) {
  const dt = timeLua(`benchBodies(${m}, 1000)`, `统一物理步进 ${m}运动体/帧 x 1000帧`)
  console.log(`  -> 单帧均耗时: ${(dt / 1000).toFixed(4)} ms`)
}

// 4b. segAt 回溯退化测试（在已扩展至 3M px 时，对比末尾访问 vs 中段随机回溯访问）
timeLua(
  'local s=0; for i=1,80 do s=s+W.SlopeDegAt(2998000+i*2) end',
  'segAt 80次 末尾顺序访问 (x=2.998M)'
)
timeLua(
  'local s=0; for i=1,80 do s=s+W.SlopeDegAt(1500000+i*2) end',
  'segAt 80次 中段回溯访问 (x=1.5M, O(N)退化)'
)

// 4c. 严格单调性与坡度边界检验（0 ~ 100k px）
runLua(`
  local minSlope, maxSlope, upCount = 999, -999, 0
  local prevH = W.HeightAt(0)
  for x = 2, 100000, 10 do
    local h = W.HeightAt(x)
    if h > prevH + 1e-6 then upCount = upCount + 1 end
    prevH = h
    local d = W.SlopeDegAt(x)
    if d < minSlope then minSlope = d end
    if d > maxSlope then maxSlope = d end
  end
  print(string.format('单调性检验(0~100k): 上坡次数=%d, 坡度=[%.2f°, %.2f°]', upCount, minSlope, maxSlope))
`)

// 5. 模拟真实滑行 200 次连续回绕（新开干净 LuaVM，顺序推进 x=6400 -> 326400，含正常渐进式 ensureCtrl 扩展）
const L2 = lauxlib.luaL_newstate()
lualib.luaL_openlibs(L2)
lauxlib.luaL_dostring(
  L2,
  to_luastring(`local f=load([===[${wcSrc}]===]); _G.W=f(); W.HeightAt(6400)`)
)
const batchTimes = []
for (let w = 0; w < 200; w++) {
  const x0 = 6400 + w * 1600
  for (let b = 0; b < 10; b++) {
    const bt0 = performance.now()
    lauxlib.luaL_dostring(
      L2,
      to_luastring(
        `local s=0; for i=1,80 do local x=${x0}+( ${b}*80 + i - 0.5 )*2; s=s+W.HeightAt(x)+W.SlopeDegAt(x) end`
      )
    )
    batchTimes.push(performance.now() - bt0)
  }
}
batchTimes.sort((a, b) => a - b)
const p = (q) =>
  batchTimes[Math.min(batchTimes.length - 1, Math.floor(batchTimes.length * q))].toFixed(3)
const avg = (batchTimes.reduce((a, b) => a + b, 0) / batchTimes.length).toFixed(3)
console.log(
  `连续 200 次回绕 (2000 批 x 80列) 单批耗时: avg=${avg}ms, P50=${p(0.5)}ms, P95=${p(0.95)}ms, P99=${p(0.99)}ms, max=${p(1)}ms`
)

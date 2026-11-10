// Minimal Lua runner on top of fengari (Lua 5.3 in JS), used for local
// verification of the editor script and the decoder modules.
// Usage: node LuaUI/test/runlua.cjs <file.lua> [script args...]
//
// [本地 vendored] 来自 miliastra/lua-client-template @ tools/runlua.js
// 本地改动：① 改名为 .cjs（本项目 package.json 是 type: module，.js 会被当 ESM）
//           ② fengari 改从项目 node_modules 取（官方从 .work/npm/node_modules 取）
const fs = require('fs')
const path = require('path')
const fengari = require(path.join(__dirname, '..', '..', 'node_modules', 'fengari'))
const { lua, lauxlib, lualib, to_luastring } = fengari

const args = process.argv.slice(2)
if (args.length < 1) {
  console.error('usage: node tools/runlua.js <file.lua> [args...]')
  process.exit(2)
}
const file = args[0]

const L = lauxlib.luaL_newstate()
lualib.luaL_openlibs(L)

// fengari's io library only covers a subset; provide a stdout writer for `io.stdout:write`
const write = (s) => process.stdout.write(s)
lua.lua_pushjsfunction(L, (LL) => {
  const n = lua.lua_gettop(LL)
  let out = ''
  for (let i = 1; i <= n; i++) out += fengari.to_jsstring(lua.lua_tostring(LL, i))
  write(out)
  lua.lua_pushboolean(LL, 1)
  return 1
})
lua.lua_setglobal(L, '__write')

lua.lua_createtable(L, 0, 1)
lua.lua_pushjsfunction(L, (LL) => {
  lua.lua_getglobal(LL, '__write')
  const n = lua.lua_gettop(LL)
  lua.lua_pushvalue(LL, n)
  return 0
})
lua.lua_setfield(L, -2, 'write')
lua.lua_setglobal(L, 'io_stdout_stub')

// build `arg` table like the standard lua CLI
lua.lua_createtable(L, args.length, 0)
for (let i = 0; i < args.length; i++) {
  lua.lua_pushstring(L, to_luastring(args[i]))
  lua.lua_rawseti(L, -2, i)
}
lua.lua_setglobal(L, 'arg')

// fengari's io library has no io.open; back it with the host filesystem so the
// project's mock harness can load levelScript.lua
lua.lua_getglobal(L, 'io')
lua.lua_pushjsfunction(L, (LL) => {
  const p = fengari.to_jsstring(lua.lua_tostring(LL, 1))
  const mode =
    lua.lua_gettop(LL) >= 2 && lua.lua_type(LL, 2) === lua.LUA_TSTRING
      ? fengari.to_jsstring(lua.lua_tostring(LL, 2))
      : 'r'
  let data = ''
  if (mode.indexOf('w') < 0 && mode.indexOf('a') < 0) {
    try {
      data = fs.readFileSync(p, 'utf8')
    } catch (e) {
      lua.lua_pushnil(LL)
      lua.lua_pushstring(LL, to_luastring(String(e && e.message ? e.message : e)))
      return 2
    }
  }
  lua.lua_createtable(LL, 0, 3)
  lua.lua_pushjsfunction(LL, (L2) => {
    lua.lua_pushstring(L2, to_luastring(data))
    return 1
  })
  lua.lua_setfield(LL, -2, 'read')
  const pending = []
  const writable = mode.indexOf('w') >= 0 || mode.indexOf('a') >= 0 || mode.indexOf('+') >= 0
  lua.lua_pushjsfunction(L, (L3) => {
    const n = lua.lua_gettop(L3)
    let s = ''
    for (let i = 1; i <= n; i++) {
      if (lua.lua_type(L3, i) === lua.LUA_TSTRING) s += fengari.to_jsstring(lua.lua_tostring(L3, i))
    }
    pending.push(s)
    lua.lua_pushboolean(L3, true)
    return 1
  })
  lua.lua_setfield(LL, -2, 'write')
  lua.lua_pushjsfunction(LL, (L4) => {
    // never touch files opened read-only: this shim must not modify the file it read
    if (writable) {
      try {
        fs.writeFileSync(p, pending.join(''))
      } catch (e) {
        /* ignore */
      }
    }
    lua.lua_pushboolean(L4, true)
    return 1
  })
  lua.lua_setfield(LL, -2, 'close')
  return 1
})
lua.lua_setfield(L, -2, 'open')
lua.lua_pop(L, 1)

const status = lauxlib.luaL_loadfile(L, to_luastring(file))
if (status !== lua.LUA_OK) {
  console.error('load error: ' + fengari.to_jsstring(lua.lua_tostring(L, -1)))
  process.exit(1)
}
const call = lua.lua_pcall(L, 0, lua.LUA_MULTRET, 0)
if (call !== lua.LUA_OK) {
  console.error('runtime error: ' + fengari.to_jsstring(lua.lua_tostring(L, -1)))
  process.exit(1)
}

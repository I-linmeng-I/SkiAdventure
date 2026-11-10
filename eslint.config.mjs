import full from 'genshin-ts/configs/eslint/full.mjs'

export default [
  // LuaUI 是客户端 Lua 侧：业务 lua 不受 ESLint 管辖，test/ 下是官方模板仓 vendored 的工具
  { ignores: ['LuaUI/test/**'] },

  ...full
]

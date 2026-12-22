// 动画烘焙器：读 LuaUI/Anim/<场景>/*Anim.lua 原始拟合数据 → 同目录生成 <名>Baked.lua。
// 例：LuaUI/Anim/snow/CharAnim.lua → LuaUI/Anim/snow/CharBaked.lua；场景表 pixel 映射指向模块路径。
// 做四件事：矩形二维合并、逐帧配槽（不变 → 原地改色 → 平移 → 伸缩 → 残差）、逐帧等价断言、统计打印。
// 用法：node 工具/anim-bake.mjs

import { readdirSync, readFileSync, writeFileSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const LUA_DIR = join(ROOT, 'LuaUI')
const RECT = 100001 // 图元：矩形。缺省图元就是它

// 运行时哨兵（见 技术文档/动画呈现.md 六）：未变化的字段按这几个数落盘，运行时命中就跳过不写
const X_KEEP = -5000
const SIZE_KEEP = -1
const COLOR_KEEP = -1
const ROT_KEEP = 361
const IMG_KEEP = 0

// ===== Lua 数据文件解析（只认本项目的表构造子集：数字 / 字符串 / 布尔 / 嵌套表 / key = value）=====

function fail(where, msg) {
  throw new Error(`${where}：${msg}`)
}

function tokenize(src, where) {
  const out = []
  let i = 0
  while (i < src.length) {
    const ch = src[i]
    if (ch === '-' && src[i + 1] === '-') {
      while (i < src.length && src[i] !== '\n') i++
      continue
    }
    if (/\s/.test(ch)) {
      i++
      continue
    }
    if ('{},;=[]'.includes(ch)) {
      out.push({ t: ch })
      i++
      continue
    }
    if (ch === '"' || ch === "'") {
      const q = ch
      let s = ''
      i++
      while (i < src.length && src[i] !== q) {
        s += src[i]
        i++
      }
      if (i >= src.length) fail(where, '字符串没有闭合')
      i++
      out.push({ t: 'str', v: s })
      continue
    }
    const num = /^-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?/.exec(src.slice(i))
    if (num) {
      out.push({ t: 'num', v: Number(num[0]) })
      i += num[0].length
      continue
    }
    const id = /^[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)*/.exec(src.slice(i))
    if (id) {
      // 配置里会出现模块引用（如 M.RenderLayers.RAMP / M.Templates.TreeArtA）：整段吃成一个 id，
      // 由 parseValue 当作“已解析的引用”处理；校验只关心字段存在与类型，不关心引用值本身。
      let v = id[0]
      let j = i + id[0].length
      while (src[j] === '.') {
        const next = /^[A-Za-z_][A-Za-z0-9_]*/.exec(src.slice(j + 1))
        if (!next) break
        v += '.' + next[0]
        j += 1 + next[0].length
      }
      out.push({ t: 'id', v })
      i = j
      continue
    }
    fail(where, `无法解析的字符 ${JSON.stringify(ch)}（位置 ${i}）`)
  }
  return out
}

function parseValue(toks, p, where) {
  const tk = toks[p.i]
  if (tk === undefined) fail(where, '表达式意外结束')
  if (tk.t === '{') return parseTable(toks, p, where)
  if (tk.t === 'num' || tk.t === 'str') {
    p.i++
    return tk.v
  }
  if (tk.t === 'id') {
    p.i++
    if (tk.v === 'true') return true
    if (tk.v === 'false') return false
    if (tk.v === 'nil') return null
    if (tk.v.includes('.')) return tk.v // 点号常量路径（如 M.RenderLayers.RAMP）：不参与校验，只认名字
    fail(where, `不支持的标识符 ${tk.v}（只认字面量表，不认变量与函数调用）`)
  }
  fail(where, `意外的符号 ${tk.t}`)
}

function parseTable(toks, p, where) {
  p.i++ // {
  const arr = []
  const obj = {}
  let keyed = false
  while (toks[p.i] !== undefined && toks[p.i].t !== '}') {
    if (toks[p.i].t === 'id' && toks[p.i + 1] !== undefined && toks[p.i + 1].t === '=') {
      const k = toks[p.i].v
      p.i += 2
      obj[k] = parseValue(toks, p, where)
      keyed = true
    } else {
      if (keyed) fail(where, '同一个表里混用了带键项与顺序项')
      arr.push(parseValue(toks, p, where))
    }
    if (toks[p.i] !== undefined && (toks[p.i].t === ',' || toks[p.i].t === ';')) p.i++
  }
  if (toks[p.i] === undefined) fail(where, '表没有闭合')
  p.i++ // }
  return keyed ? obj : arr
}

function parseLuaFile(path, where) {
  const toks = tokenize(readFileSync(path, 'utf8'), where)
  let p = { i: 0 }
  while (toks[p.i] !== undefined && !(toks[p.i].t === 'id' && toks[p.i].v === 'return')) p.i++
  if (toks[p.i] === undefined) fail(where, '找不到 return')
  p.i++
  return parseValue(toks, p, where)
}

// ===== 校验与归一化 =====

function expectInt(v, where, field) {
  if (!Number.isInteger(v)) fail(where, `${field} 必须是整数，实际是 ${String(v)}`)
  return v
}

function readFrame(action, frame, paletteLen, where, strideKnown) {
  const stride =
    strideKnown ?? (action.stride === undefined ? 5 : expectInt(action.stride, where, 'stride'))
  if (stride !== 5 && stride !== 6) fail(where, `stride 只能是 5 或 6，实际是 ${stride}`)
  if (frame.length % stride !== 0) fail(where, `帧长度 ${frame.length} 不是 ${stride} 的整数倍`)
  const rects = []
  for (let i = 0; i < frame.length; i += stride) {
    const o = stride === 6 ? 1 : 0
    const r = {
      type: stride === 6 ? expectInt(frame[i], where, '图元类型') : RECT,
      x: expectInt(frame[i + o], where, 'x'),
      y: expectInt(frame[i + o + 1], where, 'y'),
      w: expectInt(frame[i + o + 2], where, '宽'),
      h: expectInt(frame[i + o + 3], where, '高'),
      ci: expectInt(frame[i + o + 4], where, '色索引')
    }
    if (r.w <= 0 || r.h <= 0) fail(where, `宽 / 高必须为正，实际 ${r.w}×${r.h}`)
    if (r.ci < 1 || r.ci > paletteLen) fail(where, `色索引 ${r.ci} 超出调色板 [1, ${paletteLen}]`)
    rects.push(r)
  }
  return rects
}

function checkInCanvas(rects, canvas, where) {
  const w = expectInt(canvas?.w, where, 'canvas.w')
  const h = expectInt(canvas?.h, where, 'canvas.h')
  const ox = expectInt(canvas?.ox, where, 'canvas.ox')
  const oy = expectInt(canvas?.oy, where, 'canvas.oy')
  const left = -(ox * 2)
  const right = (w - ox) * 2
  const bottom = -(oy * 2)
  const top = (h - oy) * 2
  for (const r of rects) {
    if (r.x < left || r.x + r.w > right || r.y < bottom || r.y + r.h > top) {
      fail(
        where,
        `矩形越出画布：x=${r.x} y=${r.y} ${r.w}×${r.h}（画布 x ${left}~${right}、y ${bottom}~${top}）`
      )
    }
  }
}

// 纯矩形帧：还原成格子图，再按「行内同色极大段 → 向下长高」重切成最少的矩形
function mergeRectFrame(rects, where) {
  if (!rects.every((r) => r.type === RECT)) return rects // 含图元：面积不可知，原样保留
  let minX = Infinity
  let maxX = -Infinity
  let minY = Infinity
  let maxY = -Infinity
  for (const r of rects) {
    minX = Math.min(minX, r.x)
    maxX = Math.max(maxX, r.x + r.w - 1)
    minY = Math.min(minY, r.y)
    maxY = Math.max(maxY, r.y + r.h - 1)
  }
  const W = maxX - minX + 1
  const H = maxY - minY + 1
  const grid = new Int32Array(W * H)
  for (const r of rects) {
    for (let dy = 0; dy < r.h; dy++) {
      for (let dx = 0; dx < r.w; dx++) {
        const idx = (r.y - minY + dy) * W + (r.x - minX + dx)
        if (grid[idx] !== 0) fail(where, '矩形重叠：同一格被两个矩形涂了色')
        grid[idx] = r.ci
      }
    }
  }
  const used = new Uint8Array(W * H)
  const out = []
  for (let y = 0; y < H; y++) {
    for (let x = 0; x < W; x++) {
      const i = y * W + x
      if (used[i] !== 0 || grid[i] === 0) continue
      const c = grid[i]
      let w = 1
      while (x + w < W && used[i + w] === 0 && grid[i + w] === c) w++
      let h = 1
      grow: while (y + h < H) {
        for (let k = 0; k < w; k++) {
          const j = (y + h) * W + x + k
          if (used[j] !== 0 || grid[j] !== c) break grow
        }
        h++
      }
      for (let dy = 0; dy < h; dy++) {
        for (let dx = 0; dx < w; dx++) used[(y + dy) * W + x + dx] = 1
      }
      out.push({ type: RECT, x: x + minX, y: y + minY, w, h, ci: c })
    }
  }
  return out
}

// ===== 配槽：同一槽位跨帧尽量沿用，槽位的图元类型固定 =====

// 返回候选代价：0 完全不变、1 原地改色、2 平移 / 伸缩（同色）
function matchCost(prev, r) {
  if (prev.type !== r.type) return null
  const sameGeom = prev.x === r.x && prev.y === r.y && prev.w === r.w && prev.h === r.h
  if (sameGeom) return { tier: prev.ci === r.ci ? 0 : 1, dist: 0 }
  if (prev.ci !== r.ci) return null
  return {
    tier: 2,
    dist:
      Math.abs(prev.x - r.x) +
      Math.abs(prev.y - r.y) +
      Math.abs(prev.w - r.w) +
      Math.abs(prev.h - r.h)
  }
}

function assignFrame(rects, prev, slots, tiers, allowNewSlot) {
  const taken = new Uint8Array(slots.length + 1)
  const unmatched = new Set()
  if (prev !== null) for (const p of prev) unmatched.add(p.slot)
  const out = new Array(rects.length)

  // ① 先按「不变 / 改色 / 平移伸缩」贪心配对上一帧的槽位
  const used = prev === null ? [] : prev.map((p) => ({ ...p, done: false }))
  for (let i = 0; i < rects.length; i++) {
    const r = rects[i]
    let best = -1
    let bestTier = 99
    let bestDist = Infinity
    for (let k = 0; k < used.length; k++) {
      const p = used[k]
      if (p.done) continue
      const c = matchCost(p, r)
      if (c === null) continue
      if (c.tier < bestTier || (c.tier === bestTier && c.dist < bestDist)) {
        best = k
        bestTier = c.tier
        bestDist = c.dist
      }
    }
    if (best >= 0) {
      const p = used[best]
      p.done = true
      taken[p.slot] = 1
      unmatched.delete(p.slot)
      tiers[bestTier]++
      out[i] = { slot: p.slot, ...r }
    }
  }

  // ② 配不上的：优先用「上一帧用过但这帧空出来的槽位」，其次任意同类型空槽，最后新开
  for (let i = 0; i < rects.length; i++) {
    if (out[i] !== undefined) continue
    const r = rects[i]
    let slot = 0
    for (const s of unmatched) {
      if (taken[s] === 0 && slots[s - 1].type === r.type) {
        slot = s
        break
      }
    }
    if (slot === 0) {
      for (let s = 1; s <= slots.length; s++) {
        if (taken[s] === 0 && slots[s - 1].type === r.type) {
          slot = s
          break
        }
      }
    }
    if (slot === 0) {
      if (!allowNewSlot) fail('配槽', '环缝重配时不允许新开槽位')
      slots.push({ type: r.type })
      slot = slots.length
    }
    taken[slot] = 1
    unmatched.delete(slot)
    tiers[3]++
    out[i] = { slot, ...r }
  }
  return out
}

function bakeAppearance(name, raw, stats) {
  const where = name
  const canvas = raw.canvas
  const palette = raw.palette
  if (!Array.isArray(palette) || palette.length === 0) fail(where, '缺少 palette')
  for (const s of palette) {
    if (typeof s !== 'string' || !/^[0-9a-fA-F]{8}$/.test(s))
      fail(where, `调色板元素必须是 8 位十六进制 rrggbbaa，实际是 ${String(s)}`)
  }
  const rawActions = raw.actions
  if (rawActions === null || typeof rawActions !== 'object') fail(where, '缺少 actions')
  const defaultAction = raw.default
  if (typeof defaultAction !== 'string' || rawActions[defaultAction] === undefined) {
    fail(where, `default 必须指向 actions 里的动作，实际是 ${String(defaultAction)}`)
  }

  const slots = []
  const tiers = [0, 0, 0, 0]
  const actions = {}
  let rawCells = 0
  let mergedCells = 0

  for (const actionName of Object.keys(rawActions)) {
    const act = rawActions[actionName]
    const aw = `${where}.${actionName}`
    const fps = act.fps
    if (typeof fps !== 'number' || fps < 0) fail(aw, 'fps 必须是不小于 0 的数字')
    if (typeof act.loop !== 'boolean') fail(aw, 'loop 必须是布尔')
    if (!Array.isArray(act.frames) || act.frames.length === 0) fail(aw, 'frames 必须是非空数组')
    if (act.loop && act.frames.length > 1 && !(fps > 0)) fail(aw, '循环动作的 fps 必须大于 0')

    const normalized = act.frames.map((frame, fi) => {
      const fw = `${aw}[${fi + 1}]`
      const rects = readFrame(act, frame, palette.length, fw)
      checkInCanvas(rects, canvas, fw)
      rawCells += rects.length
      const merged = mergeRectFrame(rects, fw)
      mergedCells += merged.length
      return merged
    })

    const frames = []
    let prev = null
    for (const rects of normalized) {
      const assigned = assignFrame(rects, prev, slots, tiers, true)
      frames.push(assigned)
      prev = assigned
    }
    if (act.loop && normalized.length > 1) {
      frames[0] = assignFrame(normalized[0], frames[frames.length - 1], slots, tiers, false)
    }
    actions[actionName] = { fps, loop: act.loop, frames }
  }

  const slotType = slots.map((s) => s.type)
  const def = { canvas, default: defaultAction, palette, poolN: slots.length, slotType, actions }
  stats.push({ name, poolN: slots.length, tiers, rawCells, mergedCells, actions })
  return def
}

// ===== 逐帧等价断言 + 写入统计（与运行时同一套影子比较逻辑）=====

function replay(def, name) {
  const n = def.poolN
  const st = Array.from({ length: n }, () => ({ x: 0, y: 0, w: 0, h: 0, ci: 0, set: false }))
  const rows = []
  for (const actionName of Object.keys(def.actions)) {
    const act = def.actions[actionName]
    let prevUsed = []
    act.frames.forEach((frame, fi) => {
      const where = `${name}.${actionName}[${fi + 1}]`
      const seen = new Set()
      const curUsed = []
      let writes = 0
      for (let i = 0; i < frame.length; i++) {
        const r = frame[i]
        const s = r.slot
        if (seen.has(s)) fail(where, `同一帧里槽位 ${s} 被用了两次`)
        seen.add(s)
        curUsed.push(s)
        const t = st[s - 1]
        if (!t.set || t.x !== r.x) {
          t.x = r.x
          writes++
        }
        if (!t.set || t.y !== r.y) {
          t.y = r.y
          writes++
        }
        if (!t.set || t.w !== r.w) {
          t.w = r.w
          writes++
        }
        if (!t.set || t.h !== r.h) {
          t.h = r.h
          writes++
        }
        if (!t.set || t.ci !== r.ci) {
          t.ci = r.ci
          writes++
        }
        t.set = true
      }
      for (const s of prevUsed) {
        if (!seen.has(s) && st[s - 1].w !== 0) {
          st[s - 1].w = 0
          writes++
        }
      }
      prevUsed = curUsed

      // 状态还原出的矩形集必须与目标帧完全一致（含图元类型）
      const live = []
      for (let s = 1; s <= n; s++) {
        const t = st[s - 1]
        if (t.set && t.w > 0)
          live.push({ type: def.slotType[s - 1], x: t.x, y: t.y, w: t.w, h: t.h, ci: t.ci })
      }
      const exact = frame.every((r) => r.type === RECT)
      if (exact) compareGrids(live, frame, where)
      rows.push({ action: actionName, frame: fi + 1, writes, rects: frame.length, exact })
    })
  }
  return rows
}

function gridOf(rects) {
  if (rects.length === 0) return { cells: new Map(), label: '空帧' }
  let minX = Infinity
  let minY = Infinity
  let maxX = -Infinity
  let maxY = -Infinity
  for (const r of rects) {
    minX = Math.min(minX, r.x)
    minY = Math.min(minY, r.y)
    maxX = Math.max(maxX, r.x + r.w)
    maxY = Math.max(maxY, r.y + r.h)
  }
  const cells = new Map()
  for (const r of rects) {
    for (let y = r.y; y < r.y + r.h; y++) {
      for (let x = r.x; x < r.x + r.w; x++) {
        const k = `${x},${y}`
        if (cells.has(k)) fail('等价断言', `格子 ${k} 被涂了两次`)
        cells.set(k, r.ci)
      }
    }
  }
  return { cells, box: [minX, minY, maxX, maxY] }
}

function compareGrids(live, target, where) {
  const a = gridOf(live)
  const b = gridOf(target)
  if (a.cells.size !== b.cells.size)
    fail(where, `等价断言失败：格子数 ${a.cells.size} ≠ ${b.cells.size}`)
  for (const [k, v] of b.cells) {
    if (a.cells.get(k) !== v) fail(where, `等价断言失败：格子 ${k} 颜色 ${a.cells.get(k)} ≠ ${v}`)
  }
}

// ===== 输出：一个变体一份独立 lua（模块名 = 原始文件名去掉 Anim.lua 再加 Baked） =====

function emit(def) {
  const lines = []
  lines.push('-- 由 工具/anim-bake.mjs 从 LuaUI/Anim/<场景>/*Anim.lua 生成，不要手改。')
  lines.push(
    '-- 改原始拟合数据后重跑 npm run anim:bake。格式见 技术文档/动画呈现.md 三、数据格式。'
  )
  lines.push('-- 每帧每个槽位 8 个字段：槽位, x, y, 宽, 高, 颜色, 旋转, 图片 id。')
  lines.push('-- 未变化用哨兵：x/y=-5000、宽/高=-1、颜色=-1、旋转=361、图片=0；每个动作第 1 帧全量。')
  lines.push('return {')
  const c = def.canvas
  lines.push(`    canvas = { w = ${c.w}, h = ${c.h}, ox = ${c.ox}, oy = ${c.oy} },`)
  lines.push(`    default = ${JSON.stringify(def.default)},`)
  lines.push(`    poolN = ${def.poolN},`)
  lines.push(`    palette = { ${def.palette.map((s) => `'${s}'`).join(', ')} },`)
  lines.push(`    slotType = { ${def.slotType.join(', ')} },`)
  lines.push('    actions = {')
  for (const [actionName, act] of Object.entries(def.actions)) {
    lines.push(`        ${actionName} = { fps = ${act.fps}, loop = ${act.loop}, frames = {`)
    let prev = null
    for (const frame of act.frames) {
      const bySlot = new Map()
      const nums = []
      for (const r of frame) {
        const p = prev === null ? null : prev.get(r.slot)
        const keep = (k) => p !== null && p[k] === r[k]
        nums.push(
          r.slot,
          keep('x') ? X_KEEP : r.x,
          keep('y') ? X_KEEP : r.y,
          keep('w') ? SIZE_KEEP : r.w,
          keep('h') ? SIZE_KEEP : r.h,
          keep('ci') ? COLOR_KEEP : r.ci,
          prev === null ? 0 : ROT_KEEP,
          IMG_KEEP
        )
        bySlot.set(r.slot, r)
      }
      lines.push(`            { ${nums.join(', ')} },`)
      prev = bySlot
    }
    lines.push('        } },')
  }
  lines.push('    },')
  lines.push('}')
  return lines.join('\n') + '\n'
}

// ===== 源码里的表切片：从行首的 `<marker> = {` 开始，按括号配平取整张表（跳过字符串与注释）=====

function sliceTable(src, marker, where) {
  const m = new RegExp(`^${marker.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}\\s*=\\s*\\{`, 'm').exec(src)
  if (m == null) fail(where, `找不到 ${marker} = {`)
  const open = src.indexOf('{', m.index)
  let i = open
  if (i < 0) fail(where, `${marker} 后面没有表`)
  let depth = 0
  while (i < src.length) {
    const ch = src[i]
    if (ch === '-' && src[i + 1] === '-') {
      while (i < src.length && src[i] !== '\n') i++
      continue
    }
    if (ch === '"' || ch === "'") {
      const q = ch
      i++
      while (i < src.length && src[i] !== q) {
        if (src[i] === '\\') i++
        i++
      }
      i++
      continue
    }
    if (ch === '{') depth++
    else if (ch === '}') {
      depth--
      if (depth === 0) return src.slice(open, i + 1)
    }
    i++
  }
  fail(where, `${marker} 的表没有闭合`)
}

// 一套外观（visual / visual2 …）：两态之一 + 像素帧的单帧约束
function checkOneVisual(where, v, cfg, bakedDefs, templateNames, scenePixel) {
  if (v === null || typeof v !== 'object')
    fail('WorldConfig', `${where} 必须是表（像素帧 / 控件帧）`)
  if (v.kind === 'pixel') {
    if (typeof v.anim !== 'string')
      fail('WorldConfig', `${where} 是像素帧，必须写 anim = '<外观名>'`)
    const moduleName = scenePixel[v.anim]
    if (moduleName === undefined)
      fail('WorldConfig', `${where}.anim = '${v.anim}' 在当前场景的 pixel 表里没有指定数据模块`)
    const def = bakedDefs[moduleName]
    if (def === undefined)
      fail(
        'WorldConfig',
        `场景 pixel.${v.anim} = '${moduleName}' 没有对应的 *Anim.lua 原始数据（产物缺失）`
      )
    // 块内静态实体只在建池时铺一次像素、没有逐帧推进的地方 ⇒ 像素外观必须是单帧
    if (cfg.isDynamic !== true && cfg.isEffect !== true) {
      for (const actionName of Object.keys(def.actions)) {
        if (def.actions[actionName].frames.length !== 1)
          fail(
            'WorldConfig',
            `${where} 是块内静态实体，像素外观 '${v.anim}' 的 ${actionName} 有 ` +
              `${def.actions[actionName].frames.length} 帧 —— 块内静态实体不推进帧；要多帧请改用控件帧`
          )
      }
    }
    return
  }
  if (v.kind !== 'ctl')
    fail('WorldConfig', `${where}.kind 只能是 'pixel' 或 'ctl'，实际是 ${String(v.kind)}`)
  if (!Array.isArray(v.frames) || v.frames.length === 0)
    fail('WorldConfig', `${where}.frames 必须是非空数组（一帧一个控件模板索引）`)
  for (const f of v.frames) {
    const isNumber = typeof f === 'number'
    const isRef = typeof f === 'string' && f.startsWith('M.Templates.')
    if (!isNumber && !isRef)
      fail('WorldConfig', `${where}.frames 的元素必须是模板索引（数字或 M.Templates.* 引用）`)
    if (isRef && !templateNames.has(f.slice('M.Templates.'.length)))
      fail(
        'WorldConfig',
        `${where}.frames 引用了不存在的模板名 ${f}（M.Templates 里没有这个键）`
      )
  }
  if (v.fps === undefined || typeof v.fps !== 'number' || v.fps < 0)
    fail('WorldConfig', `${where}.fps 必须是不小于 0 的数字`)
  if (typeof v.loop !== 'boolean')
    fail('WorldConfig', `${where}.loop 必须是布尔`)
  if (v.frames.length > 1 && !(v.fps > 0))
    fail('WorldConfig', `${where} 是多帧外观，fps 必须大于 0（否则永远停在第一帧）`)
  if (v.loop && v.frames.length > 1 && !(v.fps > 0))
    fail('WorldConfig', `${where} 是循环多帧，fps 必须大于 0`)
  // 特效存活时长契约：末帧必须在存活期内播到（duration ≥ (帧数−1)/fps），否则末帧被截断
  if (cfg.isEffect === true && typeof cfg.duration === 'number' && v.frames.length > 1) {
    const minDur = (v.frames.length - 1) / v.fps
    if (cfg.duration < minDur)
      fail(
        'WorldConfig',
        `${where}.duration = ${cfg.duration}s 小于 (帧数−1)/fps = ${minDur.toFixed(3)}s，` +
          `末帧会被截断：把 duration 调大或 fps 调小`
      )
  }
}

// ===== 场景表校验：每张场景表都要有 terrain / templates / pixel，pixel 指定的产物必须存在 =====

function checkScenes(src, bakedDefs) {
  const activeMatch = /^M\.ActiveScene\s*=\s*'([^']+)'/m.exec(src)
  if (activeMatch == null) fail('WorldConfig', '找不到 M.ActiveScene')
  const active = activeMatch[1]
  const scenes = parseValue(
    tokenize(sliceTable(src, 'M.Scenes', 'WorldConfig'), 'WorldConfig'),
    { i: 0 },
    'WorldConfig'
  )
  if (scenes === null || typeof scenes !== 'object') fail('WorldConfig', 'M.Scenes 必须是表')
  if (scenes[active] === undefined)
    fail('WorldConfig', `M.ActiveScene = '${active}' 在 M.Scenes 里不存在`)
  for (const sceneName of Object.keys(scenes)) {
    const scene = scenes[sceneName]
    for (const part of ['terrain', 'templates', 'pixel']) {
      if (scene[part] === null || typeof scene[part] !== 'object')
        fail('WorldConfig', `M.Scenes.${sceneName} 缺少 ${part} 表`)
    }
    const terrain = scene.terrain
    if (typeof terrain.rimColor !== 'string' || !/^[0-9a-fA-F]{8}$/.test(terrain.rimColor))
      fail('WorldConfig', `M.Scenes.${sceneName}.terrain.rimColor 必须是 8 位十六进制 rrggbbaa`)
    if (typeof terrain.slopeScale !== 'number' || !(terrain.slopeScale > 0))
      fail('WorldConfig', `M.Scenes.${sceneName}.terrain.slopeScale 必须是大于 0 的数字`)
    const pw = terrain.protoWeights
    if (pw === null || typeof pw !== 'object')
      fail('WorldConfig', `M.Scenes.${sceneName}.terrain.protoWeights 必须是表`)
    let sum = 0
    for (const k of ['super_drop', 'cruise', 'crest_drop', 'bowl', 'shelf']) {
      if (typeof pw[k] !== 'number' || pw[k] < 0)
        fail('WorldConfig', `M.Scenes.${sceneName}.terrain.protoWeights.${k} 缺失或非法`)
      sum += pw[k]
    }
    if (!(sum > 0)) fail('WorldConfig', `M.Scenes.${sceneName}.terrain.protoWeights 总和必须大于 0`)
    if (scene.pixel.char === undefined)
      fail('WorldConfig', `M.Scenes.${sceneName}.pixel.char 缺失：角色必须指定像素帧产物模块`)
    for (const [appearance, moduleName] of Object.entries(scene.pixel)) {
      if (typeof moduleName !== 'string')
        fail('WorldConfig', `M.Scenes.${sceneName}.pixel.${appearance} 必须是产物模块名（字符串）`)
      if (bakedDefs[moduleName] === undefined)
        fail(
          'WorldConfig',
          `M.Scenes.${sceneName}.pixel.${appearance} = '${moduleName}' 没有对应的 *Anim.lua 原始数据（产物缺失）`
        )
    }
  }
  return { active, scenes }
}

// ===== 实体配置校验：外观来源只有两态（pixel / ctl）=====

function checkEntityVisuals(bakedDefs) {
  const src = readFileSync(join(LUA_DIR, 'WorldConfig.lua'), 'utf8')
  const { active, scenes } = checkScenes(src, bakedDefs)
  const scene = scenes[active]
  const templateNames = new Set(Object.keys(scene.templates))
  const toks = tokenize(sliceTable(src, 'M.Entities', 'WorldConfig'), 'WorldConfig')
  const p = { i: 0 }
  const entities = parseValue(toks, p, 'WorldConfig')
  const referencedTemplates = new Set()

  for (const name of Object.keys(entities)) {
    const cfg = entities[name]
    if (cfg.anim !== undefined || cfg.template !== undefined)
      fail('WorldConfig', `Entities.${name} 还留着旧的 anim / template 字段，统一改成 visual`)
    // 一个实体可以有多套外观（双树种：visual / visual2）：全都按同一套规则校验，避免第二套写错没人拦
    const keys = Object.keys(cfg).filter((k) => k === 'visual' || /^visual\d+$/.test(k))
    if (!keys.includes('visual'))
      fail('WorldConfig', `Entities.${name} 缺少 visual（外观来源：像素帧 / 控件帧）`)
    for (const key of keys) {
      const v = cfg[key]
      checkOneVisual(`Entities.${name}.${key}`, v, cfg, bakedDefs, templateNames, scene.pixel)
      if (v && v.kind === 'ctl' && Array.isArray(v.frames)) {
        for (const f of v.frames) {
          if (typeof f === 'string' && f.startsWith('M.Templates.'))
            referencedTemplates.add(f.slice('M.Templates.'.length))
        }
      }
    }
  }

  // 坐骑外观（Mounts.*.visual）同样走两态，引用的模板每张地图都必须有槽位
  const mountToks = tokenize(sliceTable(src, 'M.Mounts', 'WorldConfig'), 'WorldConfig')
  const mounts = parseValue(mountToks, { i: 0 }, 'WorldConfig')
  for (const name of Object.keys(mounts)) {
    const mount = mounts[name]
    const keys = Object.keys(mount).filter((k) => k === 'visual' || /^visual\d+$/.test(k))
    for (const key of keys) {
      const v = mount[key]
      checkOneVisual(`Mounts.${name}.${key}`, v, mount, bakedDefs, templateNames, scene.pixel)
      if (v && v.kind === 'ctl' && Array.isArray(v.frames)) {
        for (const f of v.frames) {
          if (typeof f === 'string' && f.startsWith('M.Templates.'))
            referencedTemplates.add(f.slice('M.Templates.'.length))
        }
      }
    }
  }

  // 每个地图各自维护 templates（独立占位、后续换模板 ID 不用改代码）：实体 / 坐骑引用到的每个模板名都必须存在
  for (const sceneName of Object.keys(scenes)) {
    const tpl = scenes[sceneName].templates
    for (const name of referencedTemplates) {
      if (typeof tpl[name] !== 'number')
        fail(
          'WorldConfig',
          `M.Scenes.${sceneName}.templates.${name} 缺失或不是模板索引（每个地图各自维护 templates）`
        )
    }
  }

  const dir = join(LUA_DIR, 'FrontLayer')
  for (const f of readdirSync(dir)
    .filter((f) => /^EntityMgr_.*\.lua$/.test(f))
    .sort()) {
    if (!/\bvisual\s*=/.test(readFileSync(join(dir, f), 'utf8')))
      fail(`FrontLayer/${f}`, 'CONFIG 里没有 visual 字段：外观来源传不进实体池')
  }
}

// ===== 入口 =====

const ANIM_DIR = join(LUA_DIR, 'Anim')
const sceneDirs = readdirSync(ANIM_DIR, { withFileTypes: true })
  .filter((e) => e.isDirectory())
  .map((e) => e.name)
  .sort()

const fileJobs = [] // { scene, file, base, relPath }
for (const scene of sceneDirs) {
  const dir = join(ANIM_DIR, scene)
  for (const file of readdirSync(dir).sort()) {
    if (/^[A-Z][A-Za-z0-9]*Anim\.lua$/.test(file)) {
      const base = file.replace(/Anim\.lua$/, '') // 例：Char
      fileJobs.push({ scene, file, base, relPath: `Anim/${scene}/${file}` })
    }
  }
}
if (fileJobs.length === 0) fail('扫目录', 'LuaUI/Anim/<场景>/ 下没有任何 *Anim.lua 原始数据')

const bakedDefs = {} // 产物模块路径 -> 外观数据（模块路径不含 .lua，例 Anim/snow/CharBaked）
const defsByKey = {} // 场景/外观基名 -> 外观数据（统计用）
const stats = []
for (const job of fileJobs) {
  const key = `${job.scene}/${job.base}` // 例：snow/Char
  const moduleName = `Anim/${job.scene}/${job.base}Baked`
  if (bakedDefs[moduleName] !== undefined) fail(job.relPath, `产物模块 ${moduleName} 重复`)
  const srcPath = join(ANIM_DIR, job.scene, job.file)
  const def = bakeAppearance(key, parseLuaFile(srcPath, job.relPath), stats)
  bakedDefs[moduleName] = def
  defsByKey[key] = def
}

// 先把全部断言跑完，再落盘：断言失败绝不能覆盖上一份能用的产物
const rowsByName = new Map()
for (const s of stats) rowsByName.set(s.name, replay(defsByKey[s.name], s.name))
checkEntityVisuals(bakedDefs)

for (const s of stats) {
  const scene = s.name.split('/')[0]
  writeFileSync(join(ANIM_DIR, scene, s.name.split('/')[1] + 'Baked.lua'), emit(defsByKey[s.name]), 'utf8')
}

// 统计：不设门槛，只报数字
console.log(`\n烘焙完成：${fileJobs.length} 个变体 → LuaUI/Anim/<场景>/ 下各自独立的 Baked.lua\n`)
let totalBefore = 0
let totalAfter = 0
for (const s of stats) {
  const rows = rowsByName.get(s.name)
  const avgWrites = rows.reduce((a, r) => a + r.writes, 0) / rows.length
  const worst = rows.reduce((a, r) => (r.writes > a.writes ? r : a), rows[0])
  const perRect = rows.reduce((a, r) => a + r.rects * 5, 0) / rows.length
  totalBefore += perRect
  totalAfter += avgWrites
  const t = s.tiers
  console.log(
    `[${s.name}] 槽位 N=${s.poolN}  矩形 ${s.rawCells} → ${s.mergedCells}（二维合并）  ` +
      `配槽：不变 ${t[0]} / 改色 ${t[1]} / 平移伸缩 ${t[2]} / 残差 ${t[3]}`
  )
  console.log(
    `        每帧字段 5×矩形=${perRect.toFixed(1)} → 实写 ${avgWrites.toFixed(1)}，` +
      `最坏 ${worst.writes} 字段（${worst.action}[${worst.frame}]）`
  )
  const skipped = rows.filter((r) => !r.exact).length
  if (skipped > 0) console.log(`        含图元的帧 ${skipped} 个：跳过逐格等价断言`)
}
console.log(`\n全部外观合计：每帧字段 ${totalBefore.toFixed(1)} → ${totalAfter.toFixed(1)}\n`)

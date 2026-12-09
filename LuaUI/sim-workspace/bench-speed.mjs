// 自适应回绕速度极限仿真（与 FrontRoot.lua / TerrainChunk.lua 完全一致的算法）
const chunkW = 1600,
  colW = 2,
  colCount = 800,
  chunkN = 4
const playerAnchorX = -0.25,
  charX = chunkW * playerAnchorX
const minB = 12,
  maxB = 80,
  leadRatio = 0.5

function simSpeed(vx, camScale, fps) {
  const dt = 1 / fps
  let scroll = 0
  const frontX = charX * (1 - camScale)
  const inv = 1 / camScale
  const chunks = [-1, 0, 1, 2].map((i) => ({ x0: i * chunkW, cursor: colCount, fitting: false }))
  let minProgressAtScreenEnter = 1
  let maxBatchUsed = 0
  let wrapCount = 0
  let unreadyFramesInView = 0

  for (let f = 0; f < fps * 15; f++) {
    scroll += vx * dt
    const viewLeft = scroll + (-chunkW * 0.5 - frontX) * inv - 60
    const viewRight = scroll + (chunkW * 0.5 - frontX) * inv + 120
    const screenRight = scroll + (chunkW * 0.5 - frontX) * inv

    for (const c of chunks) {
      if (!c.fitting && c.x0 + chunkW < viewLeft) {
        c.x0 += chunkN * chunkW
        c.cursor = 0
        c.fitting = true
        wrapCount++
      }
      if (c.fitting) {
        const remain = colCount - c.cursor
        const deadlineX = c.x0 + chunkW * leadRatio
        const dist = deadlineX - viewRight
        let batch
        if (dist <= 0) batch = Math.min(remain, maxB)
        else {
          const framesAvail = Math.max(1, dist / vx / dt - 2)
          batch = Math.ceil((remain / framesAvail) * 1.2)
          batch = Math.max(minB, Math.min(maxB, batch))
        }
        if (batch > maxBatchUsed) maxBatchUsed = batch
        c.cursor = Math.min(colCount, c.cursor + batch)
        if (c.cursor >= colCount) c.fitting = false
      }
      if (c.x0 <= screenRight && c.x0 + chunkW >= viewLeft) {
        const prog = c.cursor / colCount
        if (prog < minProgressAtScreenEnter) minProgressAtScreenEnter = prog
        if (c.cursor < colCount && c.x0 + c.cursor * colW < screenRight) {
          unreadyFramesInView++
        }
      }
    }
  }
  return {
    vx,
    camScale,
    fps,
    wrapCount,
    maxBatchUsed,
    minProgPct: +(minProgressAtScreenEnter * 100).toFixed(1),
    unreadyFramesInView
  }
}

for (const [camScale, fps] of [
  [1.0, 60],
  [0.56, 60],
  [0.56, 30]
]) {
  console.log(`\n=== 缩放=${camScale}, 帧率=${fps} FPS (单帧回填上限=${maxB}根) ===`)
  for (const vx of [800, 1200, 1600, 2000, 2500, 3000, 4000, 5000, 6000, 8000]) {
    const r = simSpeed(vx, camScale, fps)
    const status =
      r.unreadyFramesInView > 0
        ? '❌ 露白(顶不住)'
        : r.minProgPct < 100
          ? '⚠️ 边进屏边补(未露白)'
          : '✅ 进屏前100%完成'
    console.log(
      `速度 ${String(vx).padStart(4)} px/s | 最高每帧 ${String(r.maxBatchUsed).padStart(2)} 根 | 进屏时完成 ${String(r.minProgPct).padStart(5)}% | 屏内露白帧=${String(r.unreadyFramesInView).padStart(3)} | ${status}`
    )
  }
}

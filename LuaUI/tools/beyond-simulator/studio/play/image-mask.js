/**
 * Shared image masks for editor, PNG and play rendering.
 *
 * Device evidence (MASK v1, PC, 2026-10-11, scale 1, asset 100001): enableMask
 * clips descendants, not siblings; imageColor alpha does not disable the mask
 * or hide children; pixel feather fades inward from both edges of that axis and
 * does not reveal content outside the rectangle. Width 0 stays a hard edge.
 *
 * TORDER-01 (2026-12-05), rectangular Pixel masks: the two axis fades multiply,
 * and parent scale does not scale the on-screen feather width.
 * FEATHER-02 (2026-12-06): the five basic nonrectangular masks multiply their
 * original contour by the rectangle's Pixel fades, preserving sloped edges and
 * holes. The same preview policy is used for other textures (not measured).
 * Percentage retains the earlier scanline approximation and opaque spans.
 * Pixel fades use the FEATHER-01 PNG calibration (native editor,
 * 90% canvas zoom): smoothstep over 0.83 of the compensated width. This is a
 * display approximation; GIA/Lua parameters are not converted.
 * 3b60f6a bounds the complement after feathering to the mask rectangle.
 */
import { applyMatrix } from '../ui/layout.js'
import { imagePrimitive } from '../constants.js'
import { imageSourceName } from '../assets/catalog.js'
import { featherAxisCoverage, rasterizeMask, sampleMaskRaster } from './image-mask-raster.js'

const nonnegative = value => Number.isFinite(Number(value)) ? Math.max(0, Number(value)) : 0

const maskAxisScale = matrix => ({ x: Math.max(1e-8, Math.hypot(matrix.a, matrix.b)),
  y: Math.max(1e-8, Math.hypot(matrix.c, matrix.d)) })

export function imageMaskSpec(item, matrix) {
  if (!item || item.kind !== 'image' || item.enableMask !== true || !matrix) return null
  const width = nonnegative(item.sourceWidth ?? item.width)
  const height = nonnegative(item.sourceHeight ?? item.height)
  const soft = item.enableSoftEdge === true
  const percent = (item.softEdgeMode?.Name ?? item.softEdgeMode) !== 'Pixel'
  const rawX = soft ? nonnegative(item.softEdgeWidthX) : 0
  const rawY = soft ? nonnegative(item.softEdgeWidthY) : 0
  const edge = (size, range) => size * (1 - Math.max(0, Math.min(100, Number(range ?? 85))) / 100) / 2
  const scale = maskAxisScale(matrix)
  return {
    id: item.id,
    matrix,
    width,
    height,
    primitive: item.primitive ?? (item.imageId == null ? 'rect' : imagePrimitive(item.imageId, item.imageSource)),
    imageId: item.imageId,
    imageSource: imageSourceName(item.imageSource),
    imageType: item.imageType?.Name ?? item.imageType ?? null,
    reverseMaskArea: item.reverseMaskArea === true,
    softEdgeMode: percent ? 'Percentage' : 'Pixel',
    featherX: soft && percent ? edge(width, item.horizontalSoftRange) : rawX / scale.x,
    featherY: soft && percent ? edge(height, item.verticalSoftRange) : rawY / scale.y,
  }
}

export function centerMaskMatrix(matrix, centerX, centerY) {
  const center = applyMatrix(matrix, centerX, centerY)
  return { a: matrix.a, b: matrix.b, c: matrix.c, d: matrix.d, tx: center.x, ty: center.y }
}

export function isHardRectMask(mask) {
  return mask.primitive === 'rect' && !(mask.featherX > 0 || mask.featherY > 0)
}

export function imageMaskCoverage(localX, localY, mask, raster) {
  // A reversed mask only complements in local rectangle coordinates, never
  // outside the box (including the corners of a rotated box's screen bounds).
  if (!(Math.abs(localX) < mask.width / 2 && Math.abs(localY) < mask.height / 2)) return 0
  const coverage = mask.primitive && mask.primitive !== 'rect' ? sampleMaskRaster(localX, localY, mask, raster)
    : featherAxisCoverage(mask.width / 2 - Math.abs(localX), mask.featherX, mask.softEdgeMode)
      * featherAxisCoverage(mask.height / 2 - Math.abs(localY), mask.featherY, mask.softEdgeMode)
  return mask.reverseMaskArea ? 1 - coverage : coverage
}

export function createMaskSampler(mask, createCanvas, asset) {
  const raster = mask.primitive && mask.primitive !== 'rect' ? rasterizeMask(mask, createCanvas, asset) : null
  return (x, y) => imageMaskCoverage(x, y, mask, raster)
}

// A flattened paint list retains mask identity. Consecutive items under the same
// ancestor compose once before that ancestor's mask is applied, just like Pixi.
export function groupMaskedPaint(items) {
  const root = { children: [] }
  const stack = [root]
  let keys = []
  for (const item of items || []) {
    if (!item || item.id == null) continue
    const masks = item.masks || []
    const nextKeys = masks.map(mask => JSON.stringify(mask))
    let common = 0
    while (common < keys.length && common < nextKeys.length && keys[common] === nextKeys[common]) common++
    stack.length = common + 1
    for (let i = common; i < masks.length; i++) {
      const group = { mask: masks[i], children: [] }
      stack.at(-1).children.push(group)
      stack.push(group)
    }
    stack.at(-1).children.push({ item })
    keys = nextKeys
  }
  return root.children
}

// The legacy paint fallback has no parent tree. Reconstruct only mask groups;
// all faces and viewport polygons are already in canvas space. The group must
// not transform them, even if the mask's own projected plane is singular.
export function maskedPaintScene(items) {
  const nodes = []
  let sequence = 0
  const visit = (entries, parent = null) => {
    entries.forEach((entry, index) => {
      const id = `paint-mask:${sequence++}`
      const z = entries.length - 1 - index
      if (entry.mask) {
        const mask = entry.mask
        const scale = maskAxisScale(mask.matrix)
        nodes.push({ id, parent, z, group: false, kind: 'image', primitive: mask.primitive || 'rect', imageColor: 0,
          imageId: mask.imageId, imageSource: mask.imageSource, imageType: mask.imageType, reverseMaskArea: mask.reverseMaskArea,
          sourceWidth: mask.width, sourceHeight: mask.height, projectedMatrix: mask.matrix,
          enableMask: true, enableSoftEdge: true, softEdgeMode: mask.softEdgeMode ?? 'Pixel',
          horizontalSoftRange: mask.width > 0 ? 100 * (1 - 2 * mask.featherX / mask.width) : 100,
          verticalSoftRange: mask.height > 0 ? 100 * (1 - 2 * mask.featherY / mask.height) : 100,
          // Flattened masks already contain local widths. Restore Pixel units
          // before imageMaskSpec converts them, so scaling is applied once.
          softEdgeWidthX: mask.featherX * scale.x, softEdgeWidthY: mask.featherY * scale.y })
        visit(entry.children, id)
      } else {
        const item = entry.item
        const width = item.sourceWidth ?? item.width ?? 0, height = item.sourceHeight ?? item.height ?? 0
        const angle = (item.rotationZ || 0) * Math.PI / 180
        const world = item.matrix || { a: Math.cos(angle), b: Math.sin(angle), c: -Math.sin(angle), d: Math.cos(angle),
          tx: (item.left || 0) + width / 2, ty: (item.bottom || 0) + height / 2 }
        const { masks, ...paint } = item
        nodes.push({ ...paint, id, parent, z, group: false, enableMask: false, clipToParent: false,
          sourceWidth: width, sourceHeight: height, projectedMatrix: world })
      }
    })
  }
  visit(groupMaskedPaint(items))
  return { format: 'tree-v1', reset: true, nodes }
}

// Paint final coverage in the mask rectangle. Both the DOM and Pixi treat the
// area outside this image as transparent, even when its texels are reversed.
export function paintMaskCanvas(canvas, mask, asset, createCanvas = (w, h) => {
  const result = canvas.ownerDocument.createElement('canvas')
  result.width = w; result.height = h
  return result
}) {
  const width = Math.max(1, canvas.width)
  const height = Math.max(1, canvas.height)
  const ctx = canvas.getContext('2d')
  const image = ctx.createImageData(width, height)
  const data = image.data
  const reverse = mask.reverseMaskArea
  const raster = mask.primitive && mask.primitive !== 'rect' ? rasterizeMask(mask, createCanvas, asset) : null
  // At the contour's own pixel centers, reading the source alpha is equivalent
  // to bilinear sampling, without four lookups per texel.
  if (mask.width > 0 && mask.height > 0 && raster?.width === width && raster.height === height) {
    data.fill(255)
    for (let y = 0; y < height; y++) {
      const source = (y + 1) * (width + 2) + 1
      for (let x = 0; x < width; x++) {
        const alpha = raster.alpha[source + x]
        data[(y * width + x) * 4 + 3] = reverse ? 255 - alpha : alpha
      }
    }
    ctx.putImageData(image, 0, 0)
    return canvas
  }
  for (let y = 0; y < height; y += 1) {
    const localY = mask.height / 2 - (y + 0.5) * mask.height / height
    for (let x = 0; x < width; x += 1) {
      const localX = -mask.width / 2 + (x + 0.5) * mask.width / width
      const alpha = Math.round(255 * imageMaskCoverage(localX, localY, mask, raster))
      const i = (y * width + x) * 4
      data[i] = 255
      data[i + 1] = 255
      data[i + 2] = 255
      data[i + 3] = alpha
    }
  }
  ctx.putImageData(image, 0, 0)
  return canvas
}

import test from 'node:test'
import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { createRequire } from 'node:module'
import { build } from 'esbuild'
import { startTestBrowser } from './browser-helper.mjs'
import { editorMaskProject, maskScenes, maskSamples, maskAlphas, contourSamples, contourAlphas, contourScene, disjointReverseMaskScene } from '../../studio/test/fixtures/image-mask.mjs'
import { imageTiltFixture } from '../../studio/test/fixtures/image-tilt.mjs'
import { renderScenePng, flattenScenePaint } from '../../studio/host-png.js'
import { createStudio } from '../../studio/index.js'
import { createWebServer } from '../server.js'
import { ImageAssetStore } from '../../studio/host/image-assets.js'
import { imageAssetKey } from '../../studio/assets/catalog.js'
import { createNode } from '../../studio/ui/authoring.js'
import { createRectTransform } from '../../studio/ui/layout.js'
import { PLATFORMS } from '../../studio/constants.js'

// Native Canvas instances must come from the same module as Host PNG.
const { createCanvas, loadImage } = createRequire(new URL('../../studio/package.json', import.meta.url))('@napi-rs/canvas')

test('GPU and PNG agree on hierarchy projection, masks and viewport updates', { skip: !process.env.QXQY_BROWSER, timeout: 90_000 }, async t => {
  const bundle = await build({ stdin: { resolveDir: fileURLToPath(new URL('../../', import.meta.url)), sourcefile: 'mask-test.js', contents: `
import { PixiPlayRenderer } from './studio/play/pixi-renderer.js';
import { refreshBrowserImage } from './studio/assets/browser.js';
import { Rectangle } from 'pixi.js';
const renderer = new PixiPlayRenderer(document.querySelector('canvas'));
window.renderer = renderer;
window.refreshMask = id => refreshBrowserImage(id);
window.sample = async (scene, flat = false, samples = ${JSON.stringify(maskSamples)}) => {
  if (flat) await renderer.render(scene, 240, 160); else await renderer.applyScene(scene, 240, 160);
  const out = renderer.app.renderer.extract.pixels({target: renderer.app.stage, frame: new Rectangle(0,0,240,160)});
  return samples.map(([x,y]) => Array.from(out.pixels.slice((y*out.width+x)*4,(y*out.width+x)*4+4)));
};
renderer.ready.then(() => window.ready = true);
` }, bundle: true, platform: 'browser', format: 'esm', write: false, logLevel: 'silent',
    // The virtual entry resolves './studio/...' from the repo root, but bare
    // 'pixi.js' is a studio dependency that pnpm keeps out of the root store,
    // so esbuild needs studio's node_modules on its lookup path explicitly.
    nodePaths: [fileURLToPath(new URL('../../studio/node_modules', import.meta.url))] })
  const assetImage = createCanvas(10, 10), assetCtx = assetImage.getContext('2d')
  assetCtx.fillStyle = '#fff'; assetCtx.fillRect(0, 0, 10, 10); assetCtx.clearRect(2, 2, 6, 6)
  let assetPng = assetImage.toBuffer('image/png')
  const meta = { width: 10, height: 10, border: { left: 2, right: 2, top: 2, bottom: 2 } }
  const app = createServer((req, res) => {
    if (req.url.startsWith('/qxqy-assets/')) {
      const metadata = new URL(req.url, 'http://localhost').pathname.endsWith('.json')
      res.setHeader('content-type', metadata ? 'application/json' : 'image/png')
      res.end(metadata ? JSON.stringify(meta) : assetPng)
      return
    }
    res.setHeader('content-type', req.url === '/bundle.js' ? 'text/javascript' : 'text/html')
    res.end(req.url === '/bundle.js' ? bundle.outputFiles[0].text : '<!doctype html><canvas></canvas><script type="module" src="/bundle.js"></script>')
  })
  await new Promise(resolve => app.listen(0, '127.0.0.1', resolve))
  const directory = mkdtempSync(join(tmpdir(), 'qxqy-mask-'))
  let browser
  t.after(async () => { await browser?.close(); await new Promise(resolve => app.close(resolve)); rmSync(directory, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 }) })
  browser = await startTestBrowser(directory)
  await browser.navigate(`http://127.0.0.1:${app.address().port}`)
  await browser.wait('window.ready')
  const check = async (scene, alpha, flat = false, samples = maskSamples, assets = {}) => {
    const gpu = await browser.evaluate(`window.sample(${JSON.stringify(flat ? flattenScenePaint(scene) : scene)},${flat},${JSON.stringify(samples)})`)
    const ctx = createCanvas(240, 160).getContext('2d')
    ctx.drawImage(await loadImage(renderScenePng(scene, 240, 160, { background: 'transparent', ...assets }).data), 0, 0)
    samples.forEach(([x, y], i) => {
      const png = [...ctx.getImageData(x, y, 1, 1).data]
      const expected = [png[0] * png[3] / 255, png[1] * png[3] / 255, png[2] * png[3] / 255, png[3]]
      assert.ok(Math.abs(png[3] - alpha[i]) <= 1, `PNG alpha at ${x},${y}: ${png[3]}, expected ${alpha[i]}`)
      gpu[i].forEach((channel, c) => assert.ok(Math.abs(channel - expected[c]) <= 2, `flat=${flat} pixel=${x},${y} GPU=${gpu[i]} PNG=${expected}`))
    })
  }
  for (const [name, scene] of Object.entries(maskScenes())) {
    await check(scene, maskAlphas[name])
    await check(scene, maskAlphas[name], true)
  }
  const feather = contourScene('rect', { sourceWidth: 120, sourceHeight: 68,
    enableSoftEdge: true, softEdgeWidthX: 10, softEdgeWidthY: 10 })
  const featherSamples = [[29, 80], [120, 63], [29, 63], [120, 80]]
  // TORDER-01 row 4: parent (1.6,.65) leaves the Pixel transition width fixed.
  for (const flat of [false, true]) {
    Object.assign(feather.nodes[0].matrix, { a: 1, d: 1 })
    await check(feather, [188, 188, 138, 255], flat, [[65, 80], [120, 51], [65, 51], [120, 80]])
    Object.assign(feather.nodes[0].matrix, { a: 1.6, d: .65 })
    await check(feather, [188, 192, 141, 255], flat, featherSamples)
  }
  Object.assign(feather.nodes[0].matrix, { a: 1, d: 1 })
  await check(feather, [255], false, [[120, 80]])
  await browser.evaluate(`window.featherTexture=renderer.nodes.get('mask').__imageMask.texture;void 0`)
  Object.assign(feather.nodes[0].matrix, { a: 1.6, d: .65 })
  const scaledFeather = await browser.evaluate(`window.sample(${JSON.stringify({ format: 'tree-v1', reset: false, changed: [feather.nodes[0]] })},false,${JSON.stringify(featherSamples)})`)
  scaledFeather.forEach((pixel, i) => assert.ok(Math.abs(pixel[3] - [188, 192, 141, 255][i]) <= 2, 'parent-only scale repaints descendant feather'))
  assert.equal(await browser.evaluate(`renderer.nodes.get('mask').__imageMask.texture === featherTexture`), true, 'scale changes reuse the GPU texture')
  for (const [primitive, alpha] of Object.entries(contourAlphas)) for (const reverseMaskArea of [false, true]) {
    const scene = contourScene(primitive, { reverseMaskArea })
    const expected = alpha.map((a, i) => reverseMaskArea && i !== 0 ? 255 - a : a)
    await check(scene, expected, false, contourSamples)
    await check(scene, expected, true, contourSamples)
  }
  // FEATHER-02: diagonals, concave corners and the ring's inner edge remain
  // hard away from the rectangle fade. Rim samples are 5.5 units from a side.
  for (const [primitive, samples, expected] of [
    ['circle', [[156, 116], [170, 80], [70, 30]], [255, 96, 0]],
    ['triangle', [[95, 80], [120, 130], [70, 30]], [255, 96, 0]],
    ['fourstar', [[130, 90], [170, 80], [70, 30]], [255, 96, 0]],
    ['fivestar', [[120, 52], [170, 64], [70, 30]], [255, 96, 0]],
    ['ring', [[155, 115], [170, 80], [120, 80]], [255, 96, 0]],
  ]) {
    const scene = contourScene(primitive, { sourceWidth: 112, sourceHeight: 112,
      enableSoftEdge: true, softEdgeWidthX: 16, softEdgeWidthY: 16 })
    for (const flat of [false, true]) await check(scene, expected, flat, samples)
  }
  await check(contourScene('ring', { reverseMaskArea: true, sourceWidth: 0 }), contourSamples.map(() => 0), false, contourSamples)
  const inverseSoft = contourScene('rect', { reverseMaskArea: true, enableSoftEdge: true, softEdgeWidthX: 20 })
  for (const flat of [false, true]) await check(inverseSoft, [0, 78, 0, 0, 0], flat)
  for (const angle of [0, 45, 90]) {
    const disjoint = disjointReverseMaskScene(angle)
    for (const flat of [false, true]) await check(disjoint, [0, 0], flat, [[164, 80], [76, 80]])
  }
  const rotated = maskScenes().single
  const s = Math.SQRT1_2
  Object.assign(rotated.nodes[1], { reverseMaskArea: true, matrix: { a: s, b: s, c: -s, d: s, tx: 0, ty: 0 } })
  rotated.nodes[2].sourceHeight = 140
  // (80,50) is inside the screen bounds but outside the rotated rectangle;
  // (148,51) is 9.7 units inside the right feather in mask-local coordinates.
  for (const flat of [false, true]) await check(rotated, [0, 96, 0], flat, [[80, 50], [148, 51], [120, 80]])
  const percentage = contourScene('rect', { enableSoftEdge: true, softEdgeMode: 'Percentage', horizontalSoftRange: 100, verticalSoftRange: 100 })
  // The two edge samples are 10.5 units into the mask; range 60 gives a 20-unit feather on a 100-unit side.
  const percentageSamples = [[60, 80], [80, 80], [120, 40], [120, 80]]
  await check(percentage, [0, 255, 255, 255], false, percentageSamples)
  const percentageMask = percentage.nodes.find(n => n.id === 'mask')
  for (const [extra, alpha] of [
    [{ horizontalSoftRange: 60 }, [0, 134, 255, 255]],
    [{ verticalSoftRange: 60 }, [0, 134, 134, 255]],
    [{ reverseMaskArea: true }, [0, 121, 121, 0]],
    [{ reverseMaskArea: false }, [0, 134, 134, 255]],
  ]) {
    Object.assign(percentageMask, extra)
    const delta = { format: 'tree-v1', reset: false, changed: [percentageMask] }
    const gpu = await browser.evaluate(`window.sample(${JSON.stringify(delta)},false,${JSON.stringify(percentageSamples)})`)
    gpu.forEach((pixel, i) => assert.ok(Math.abs(pixel[3] - alpha[i]) <= 2, `${JSON.stringify(extra)}: pixel ${percentageSamples[i]} alpha ${pixel[3]}, expected ${alpha[i]}`))
  }
  // A 270° sector intersects the reversed feather, rather than revealing
  // pixels cut by either the fill shape or the mask rectangle.
  const radial = contourScene('rect', { sourceWidth: 80, reverseMaskArea: true, enableSoftEdge: true, softEdgeWidthX: 20 })
  const artwork = radial.nodes.at(-1)
  Object.assign(artwork, { sourceWidth: 100, sourceHeight: 60, fillType: 'Radial360', fillRadialType: 'Top', fillAmount: .75 })
  const fillSamples = [[90, 65], [150, 65], [90, 95], [150, 95], [128, 94], [75, 95], [164, 95]]
  await check(radial, [0, 100, 78, 100, 0, 0, 0], false, fillSamples)
  const turned = { format: 'tree-v1', reset: false, changed: [{ ...artwork, fillRadialType: 'Right' }] }
  const filled = await browser.evaluate(`window.sample(${JSON.stringify(turned)},false,${JSON.stringify(fillSamples)})`)
  for (const [i, alpha] of [78, 0, 78, 100, 0, 0, 0].entries()) {
    assert.ok(Math.abs(filled[i][3] - alpha) <= 2, `changing only the origin updates the GPU clip at ${fillSamples[i]}`)
  }
  await check(radial, [0, 100, 78, 100, 0, 0, 0], true, fillSamples)
  // Device comparison: the point 45% from left / 50% from top stays inside
  // the Radial90 half cut when a triangle is widened. Check actual GPU pixels.
  const radial90 = { ...radial, nodes: [radial.nodes[0], { ...artwork, parent: 'root', primitive: 'triangle',
    imageId: 100003, sourceHeight: 140, fillType: 'Radial90', fillRadial90Type: 'BottomLeft', fillAmount: .5 }] }
  for (const width of [140, 200]) {
    radial90.nodes[1].sourceWidth = width
    const samples = [[120 - width * .05, 80], [120 + width * .05, 80]]
    for (const flat of [false, true]) await check(radial90, [255, 0], flat, samples)
  }
  const contour = contourScene('circle')
  await check(contour, contourAlphas.circle, false, contourSamples)
  const baseMask = contour.nodes.find(n => n.id === 'mask')
  const changedMask = { ...baseMask, primitive: 'ring', imageId: 100006, reverseMaskArea: true }
  const changed = await browser.evaluate(`window.sample(${JSON.stringify({ format: 'tree-v1', reset: false, changed: [changedMask] })},false,${JSON.stringify(contourSamples)})`)
  changed.forEach((pixel, i) => assert.ok(Math.abs(pixel[3] - (i === 0 ? 0 : 255 - contourAlphas.ring[i])) <= 2, 'incremental shape + reverse'))
  const nested = contourScene('circle')
  const inner = { ...baseMask, id: 'inner', parent: 'mask', primitive: 'ring', imageId: 100006, reverseMaskArea: true }
  nested.nodes.find(n => n.id === 'red').parent = 'inner'
  nested.nodes.splice(2, 0, inner)
  await check(nested, contourAlphas.circle.map((alpha, i) => alpha && !contourAlphas.ring[i] ? 255 : 0), false, contourSamples)
  const grid = maskScenes().grid
  await check(grid, maskAlphas.grid)
  const item = grid.nodes.find(n => n.id === 'mask')
  for (const [extra, alpha] of [
    [{ softEdgeWidthX: 40 }, [0, 0, 250, 255, 0]],
    [{ sourceWidth: 0 }, [0, 0, 0, 0, 0]],
    [{}, maskAlphas.grid],
    [{ enableMask: false }, maskAlphas.grid],
    [{ clipToParent: false }, maskAlphas.single],
  ]) {
    const updated = { ...item, ...extra }
    const pixels = await browser.evaluate(`window.sample(${JSON.stringify({ format: 'tree-v1', reset: false, changed: [updated] })})`)
    pixels.forEach((p, i) => {
      assert.ok(Math.abs(p[3] - alpha[i]) <= 2, `incremental ${JSON.stringify(extra)}: ${pixels}`)
      assert.equal(p[1], 0, 'no abandoned white clip graphic')
      assert.equal(p[2], 0, 'no abandoned white clip graphic')
    })
  }
  const tilted = imageTiltFixture(t)
  const tiltSamples = [[58, 80], [81, 80], [120, 80], [159, 80], [182, 80]]
  const [clear, cyan, red, yellow] = [[0, 0, 0, 0], [55, 203, 231, 255], [255, 0, 0, 255], [255, 255, 0, 255]]
  const original = [clear, red, cyan, yellow, clear]
  let tiltScene = tilted.scene()
  const sampleTilt = scene => browser.evaluate(`window.sample(${JSON.stringify(scene)},false,${JSON.stringify(tiltSamples)})`)
  assert.deepEqual(await sampleTilt(tiltScene), original)
  for (const [change, expected] of [
    [() => tilted.lua('Pose', 45, 45), Array(5).fill(clear)],
    [() => tilted.lua('Pose', 45, -45), original],
    [() => tilted.lua('SetDepth', 2), [red, cyan, cyan, cyan, yellow]],
    [() => { tilted.lua('SetDepth', 1); tilted.lua('Pose', 90, -90) }, original],
    [() => tilted.lua('Pose', 90, 90), [clear, yellow, cyan, red, clear]],
    [() => tilted.lua('Pose', 0, 0), original],
  ]) {
    change()
    tiltScene = tilted.scene(tiltScene.revision)
    assert.equal(tiltScene.reset, false)
    assert.deepEqual(await sampleTilt(tiltScene), expected)
  }

  // Separate projected planes: viewport x=110..130, image mask x=85..125
  // with a 20-unit on-screen Pixel feather. The face behind them remains face-on.
  const projected = maskScenes().grid
  const [, viewport, mask, face] = projected.nodes
  mask.group = true
  const plane = (a, tx = 0) => ({ a, b: 0, c: 0, d: 1, tx, ty: 0 })
  viewport.projectedMatrix = plane(.5)
  mask.projectedMatrix = plane(.4, -15)
  face.projectedMatrix = plane(1)
  const projectedSamples = [[89, 80], [112, 80], [121, 80], [128, 80], [135, 80]]
  for (const flat of [true, false]) await check(projected, [0, 216, 29, 0, 0], flat, projectedSamples)
  await browser.evaluate(`window.tiltMaskTexture = renderer.nodes.get('mask').__imageMask.texture;void 0`)
  const deltaAlphas = async changed => {
    const delta = { format: 'tree-v1', reset: false, changed }
    const pixels = await browser.evaluate(`window.sample(${JSON.stringify(delta)},false,${JSON.stringify(projectedSamples)})`)
    return pixels.map(p => p[3])
  }
  // Projection-only movement must not rebuild the soft edge raster.
  mask.projectedMatrix = plane(.4, -7)
  const movedAlphas = await deltaAlphas([mask])
  for (const [i, alpha] of [0, 255, 198, 46, 0].entries()) {
    assert.ok(Math.abs(movedAlphas[i] - alpha) <= 2, `moved mask alpha at ${projectedSamples[i]}`)
  }
  assert.equal(await browser.evaluate(`renderer.nodes.get('mask').__imageMask.texture === tiltMaskTexture`), true)
  // The edge-on mask clips even when reversed. Disabling it, however, must
  // restore the face inside its independent viewport without flattening it.
  mask.projectedMatrix = plane(0)
  assert.deepEqual(await deltaAlphas([mask]), [0, 0, 0, 0, 0])
  mask.reverseMaskArea = true
  assert.deepEqual(await deltaAlphas([mask]), [0, 0, 0, 0, 0])
  for (const flat of [true, false]) await check(projected, [0, 0, 0, 0, 0], flat, projectedSamples)
  mask.enableMask = false
  assert.deepEqual(await deltaAlphas([mask]), [0, 255, 255, 255, 0])
  viewport.projectedMatrix = plane(0)
  assert.deepEqual(await deltaAlphas([viewport]), [0, 0, 0, 0, 0])
  viewport.projectedMatrix = plane(.5)
  assert.deepEqual(await deltaAlphas([viewport]), [0, 255, 255, 255, 0])

  const textureScene = contourScene('sprite', { imageId: 101001, imageType: 'Basic' })
  const textureMask = textureScene.nodes.find(n => n.id === 'mask')
  const textureSamples = [[60, 80], [82, 80], [120, 80], [169, 80]]
  const assets = { images: new Map([[imageAssetKey(101001), await loadImage(assetPng)]]), imageMetadata: new Map([[imageAssetKey(101001), meta]]) }
  await browser.evaluate(`window.sample(${JSON.stringify(textureScene)})`)
  await browser.wait(`!!renderer.imageTextures.get('StaticReference:101001')?.texture`)
  await check(textureScene, [0, 255, 0, 255], false, textureSamples, assets)
  const spriteFill = { ...radial, nodes: [radial.nodes[0], { ...artwork, parent: 'root', primitive: 'sprite',
    imageId: 101001, imageType: 'Stretch', fillRadialType: 'Bottom', fillAmount: .25 }] }
  await check(spriteFill, [255, 0, 0], false, [[70, 96], [90, 96], [169, 96]], assets)
  textureMask.imageType = 'Stretch'
  await check(textureScene, [0, 0, 0, 255], false, textureSamples, assets)
  textureMask.reverseMaskArea = true
  await check(textureScene, [0, 255, 255, 0], false, textureSamples, assets)
  await check(textureScene, [0, 255, 255, 0], true, textureSamples, assets)
  await browser.wait(`!!renderer.imageTextures.get('StaticReference:101001')?.texture`)
  await browser.evaluate(`window.oldMaskTexture=[...renderer.nodes.values()].find(root=>root.__imageMask).__imageMask.texture;window.oldImageTexture=renderer.imageTextures.get('StaticReference:101001').texture;void 0`)
  assetCtx.fillStyle = '#fff'; assetCtx.fillRect(0, 0, 10, 10)
  assetPng = assetImage.toBuffer('image/png')
  await browser.evaluate(`refreshMask(101001)`)
  await browser.wait(`oldImageTexture.destroyed && !!renderer.imageTextures.get('StaticReference:101001')?.texture`)
  // No scene update: completion must repaint the bounded reversed alpha on
  // the existing GPU resource.
  const refreshed = await browser.evaluate(`window.sample({format:'tree-v1',reset:false,changed:[]},false,${JSON.stringify(textureSamples)})`)
  assert.deepEqual(refreshed.map(p => p[3]), [0, 0, 0, 0])
  assert.equal(await browser.evaluate(`oldMaskTexture.destroyed`), false)
  await browser.evaluate(`renderer.destroy()`)
  assert.equal(await browser.evaluate(`oldMaskTexture.destroyed`), true)
})

test('editor DOM applies grouped feathering, updates mask settings and leaves selection editable', {
  skip: !process.env.QXQY_BROWSER, timeout: 90_000,
}, async t => {
  const directory = mkdtempSync(join(tmpdir(), 'qxqy-editor-mask-'))
  const project = editorMaskProject({ nested: true })
  const outer = project.root.children[0].children.find(n => n.id === 'mask')
  Object.assign(outer, { horizontalSoftRange: 60, verticalSoftRange: 100 })
  const inner = outer.children[0]
  for (const image of [inner, ...inner.children]) for (const transform of Object.values(image.transformByPlatform)) transform.size.y = 100
  // Separate artwork exercises the editor path, not only the runtime renderer.
  for (const [id, x, imageId, fillType, origin] of [
    ['fill-triangle', -260, 100003, 'Radial90', 'BottomLeft'],
    ['fill-sprite', 260, 101001, 'Radial360', 'Top'],
  ]) project.root.children[0].children.unshift(createNode('image', {
    id, name: id, imageId, imageType: 'Basic', imageColor: 0xffffffff,
    enableFill: true, fillType, fillRadial90Type: 'BottomLeft', fillRadialType: origin === 'Top' ? 'Top' : 'Bottom', fillAmount: .5,
    transformByPlatform: Object.fromEntries(PLATFORMS.map(p => [p, createRectTransform({ size: [200, 100], offset: [x, 200] })])),
  }))
  const studio = createStudio(project)
  const assetImage = createCanvas(10, 10), assetContext = assetImage.getContext('2d')
  assetContext.fillStyle = '#fff'; assetContext.fillRect(0, 0, 10, 10); assetContext.clearRect(2, 2, 6, 6)
  const metadata = { m_Rect: { width: 10, height: 10 }, m_Border: { X: 2, Y: 2, Z: 2, W: 2 },
    m_RD: { textureRectOffset: { X: 0, Y: 0 }, textureRect: { width: 10, height: 10 }, settingsRaw: { packingRotation: 'None' } } }
  const images = new ImageAssetStore({ cacheDir: join(directory, 'cache'), fetch: async url =>
    String(url).endsWith('.png') ? new Response(assetImage.toBuffer('image/png')) : Response.json(metadata) })
  writeFileSync(join(directory, 'mask.save.json'), JSON.stringify(studio.archiveData()))
  const app = await createWebServer({ workspace: directory, port: 0, initialPath: 'mask.save.json', imageAssets: images })
  let browser
  t.after(async () => { await browser?.close(); await app.close(); rmSync(directory, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 }) })
  browser = await startTestBrowser(directory)
  const { evaluate, wait, send, sessionId } = browser
  await send('Emulation.setDeviceMetricsOverride', { width: 2400, height: 1250, deviceScaleFactor: 1, mobile: false }, sessionId)
  const sample = async () => {
    const clip = await evaluate(`(()=>{const r=document.querySelector('.qxsim-stage').getBoundingClientRect();return {x:r.x,y:r.y,width:r.width,height:r.height,scale:1}})()`)
    const shot = await send('Page.captureScreenshot', { format: 'png', clip }, sessionId)
    const ctx = createCanvas(1600, 900).getContext('2d')
    ctx.drawImage(await loadImage(Buffer.from(shot.data, 'base64')), 0, 0)
    return (x, y) => [...ctx.getImageData(x, y, 1, 1).data]
  }
  await browser.navigate(app.url + '/editor')
  await wait(`Boolean(document.querySelector('.qxsim-stage'))`)
  await evaluate(`(() => {
    const zoom=document.querySelector('[aria-label="画布缩放"]');zoom.value='1';zoom.dispatchEvent(new Event('change',{bubbles:true}));
    const style=document.createElement('style');style.textContent='.qxsim-stage{background:#000!important;border:0!important}.qxsim-stage:before,.qxsim-stage:after{display:none}';document.head.append(style);
  })()`)
  await wait(`document.querySelector('.qxsim-stage').getBoundingClientRect().width === 1600`)
  assert.equal(await evaluate(`document.querySelectorAll('[data-mask-id="mask"] [data-control-id]').length`), 4)
  let pixel = await sample()
  assert.deepEqual(pixel(740, 450), [0, 0, 0, 255])
  assert.ok(Math.abs(pixel(760, 450)[0] - 123) <= 3, 'nested groups multiply; overlapping children share each feather')
  assert.deepEqual(pixel(800, 450), [255, 0, 0, 255])
  assert.deepEqual(pixel(910, 450), [0, 0, 255, 255])
  assert.deepEqual(pixel(530, 250), [255, 255, 255, 255], 'wide triangle retains the left side of a normalized radial cut')
  assert.deepEqual(pixel(550, 250), [0, 0, 0, 255], 'triangle progress clips its artwork')
  await wait(`!!document.querySelector('[data-control-id="fill-sprite"] canvas')`)
  const spritePixel = () => evaluate(`(()=>{const c=document.querySelector('[data-control-id="fill-sprite"] canvas');return [c.getContext('2d').getImageData(1,1,1,1).data[3],c.getContext('2d').getImageData(8,1,1,1).data[3]]})()`)
  await wait(`document.querySelector('[data-control-id="fill-sprite"] canvas').width === 10`)
  assert.deepEqual(await spritePixel(), [0, 255], 'sprite applies the Top radial sector')
  await evaluate(`Array.from(document.querySelectorAll('.qxsim-row')).find(row=>row.querySelector('.qxsim-row-label')?.textContent==='fill-sprite').click()`)
  await wait(`Boolean(document.querySelector('[data-selection-id="fill-sprite"]'))`)
  await evaluate(`(()=>{const field=Array.from(document.querySelectorAll('.qxsim-field')).find(row=>row.querySelector('.qxsim-field-label')?.textContent==='起点');const select=field.querySelector('select');select.value='Bottom';select.dispatchEvent(new Event('change',{bubbles:true}));})()`)
  await wait(`(()=>{const c=document.querySelector('[data-control-id="fill-sprite"] canvas');return c.getContext('2d').getImageData(1,1,1,1).data[3]===255})()`)
  assert.deepEqual(await spritePixel(), [255, 0], 'origin-only edits redraw the sprite clip')
  await evaluate(`Array.from(document.querySelectorAll('.qxsim-row')).find(row=>row.querySelector('.qxsim-row-label')?.textContent==='mask').click()`)
  await wait(`Boolean(document.querySelector('[data-selection-id="mask"]'))`)
  // Both modes resolve to widths 20/0; only the interpolation changes.
  const chooseMode = value => evaluate(`(()=>{const select=Array.from(document.querySelectorAll('select')).find(s=>Array.from(s.options).some(o=>o.value==='Pixel'));select.value=${JSON.stringify(value)};select.dispatchEvent(new Event('change',{bubbles:true}));})()`)
  const pixelMask = await evaluate(`document.querySelector('[data-mask-id="mask"]').style.maskImage`)
  await chooseMode('Percentage')
  await wait(`document.querySelector('[data-mask-id="mask"]').style.maskImage !== ${JSON.stringify(pixelMask)}`)
  pixel = await sample()
  assert.ok(Math.abs(pixel(760, 450)[0] - 93) <= 3, 'mode-only edit repaints equal-width gradients')
  await chooseMode('Pixel')
  await wait(`document.querySelector('[data-mask-id="mask"]').style.maskImage === ${JSON.stringify(pixelMask)}`)
  const previousMask = await evaluate(`document.querySelector('[data-mask-id="mask"]').style.maskImage`)
  await evaluate(`(() => {
    const row=Array.from(document.querySelectorAll('.qxsim-pair')).find(row=>row.querySelector('.qxsim-pair-name')?.textContent==='羽化宽度');
    const input=row.querySelector('input');input.focus();
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(input,'40');
    input.dispatchEvent(new Event('input',{bubbles:true}));
  })()`)
  await evaluate(`document.activeElement.blur()`)
  await wait(`document.querySelector('[data-mask-id="mask"]').style.maskImage !== ${JSON.stringify(previousMask)}`)
  pixel = await sample()
  assert.ok(Math.abs(pixel(760, 450)[0] - 42) <= 3, 'inspector commit updates feathering without a page refresh')
  await evaluate(`Array.from(document.querySelectorAll('.qxsim-row')).find(row=>row.querySelector('.qxsim-row-label')?.textContent==='red').click()`)
  await wait(`Boolean(document.querySelector('[data-selection-id="red"]'))`)
  assert.equal(await evaluate(`document.querySelector('[data-selection-id="red"]').closest('.qxsim-mask-group') === null`), true)
  await evaluate(`document.querySelector('[aria-label="mask画布可见性"]').click()`)
  await wait(`!document.querySelector('[data-control-id="red"]')`)
  assert.equal(await evaluate(`Boolean(document.querySelector('[data-control-id="sibling"]'))`), true)
  await evaluate(`document.querySelector('[aria-label="mask画布可见性"]').click()`)
  await wait(`Boolean(document.querySelector('[data-control-id="red"]'))`)
  const select = async id => {
    await evaluate(`Array.from(document.querySelectorAll('.qxsim-row')).find(row=>row.querySelector('.qxsim-row-label')?.textContent===${JSON.stringify(id)}).click()`)
    await wait(`Boolean(document.querySelector('[data-selection-id="${id}"]'))`)
  }
  const toggle = async label => {
    await evaluate(`Array.from(document.querySelectorAll('.qxsim-switch-row')).find(row=>row.querySelector('span').textContent===${JSON.stringify(label)}).querySelector('input').click()`)
  }
  const number = async (label, value) => {
    await evaluate(`(()=>{const input=Array.from(document.querySelectorAll('.qxsim-field')).find(row=>row.querySelector('.qxsim-field-label')?.textContent===${JSON.stringify(label)}).querySelector('input');input.focus();Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(input,${JSON.stringify(String(value))});input.dispatchEvent(new Event('input',{bubbles:true}));})()`)
    await evaluate(`document.activeElement.blur()`)
  }
  await select('mask')
  await toggle('开启遮罩')
  await wait(`!document.querySelector('[data-mask-id="mask"]')`)
  await select('inner')
  await toggle('边缘羽化')
  await wait(`!Array.from(document.querySelectorAll('.qxsim-switch-row')).find(row=>row.textContent==='边缘羽化').querySelector('input').checked`)
  await number('imageId', 100002)
  await wait(`document.querySelector('[data-control-id="inner"]').style.borderRadius === '50%' && document.querySelector('[data-mask-id="inner"]').style.maskImage.includes('image')`)
  // Samples avoid the independent selection outline on the mask rectangle.
  pixel = await sample()
  assert.deepEqual(pixel(800, 450), [255, 0, 0, 255])
  assert.deepEqual(pixel(760, 410), [0, 0, 0, 255], 'circle clips the rectangle corner in DOM')
  await toggle('边缘羽化')
  await wait(`Array.from(document.querySelectorAll('.qxsim-switch-row')).find(row=>row.textContent==='边缘羽化').querySelector('input').checked`)
  pixel = await sample()
  assert.deepEqual(pixel(768, 418), [255, 0, 0, 255], 'Pixel fade does not erode the circle diagonal in DOM')
  assert.ok(Math.abs(pixel(754, 450)[0] - 46) <= 3, 'the same circle still fades near the rectangle side')
  await toggle('边缘羽化')
  await wait(`!Array.from(document.querySelectorAll('.qxsim-switch-row')).find(row=>row.textContent==='边缘羽化').querySelector('input').checked`)
  await toggle('遮罩区域反转')
  await wait(`Array.from(document.querySelectorAll('.qxsim-switch-row')).find(row=>row.textContent==='遮罩区域反转').querySelector('input').checked`)
  pixel = await sample()
  assert.deepEqual(pixel(800, 450), [0, 0, 0, 255])
  assert.deepEqual(pixel(760, 410), [255, 0, 0, 255])
  assert.deepEqual(pixel(730, 450), [0, 0, 0, 255], 'reversed DOM mask still clips outside its rectangle')
  await number('imageId', 100006)
  await wait(`document.querySelector('[data-control-id="inner"]').style.maskImage.includes('radial-gradient')`)
  pixel = await sample()
  assert.deepEqual(pixel(800, 450), [255, 0, 0, 255], 'inverted ring preserves the hole')
  assert.deepEqual(pixel(845, 450), [0, 0, 0, 255], 'inverted ring hides its band')
  await toggle('遮罩区域反转')
  await number('imageId', 101001)
  await wait(`!!document.querySelector('[data-control-id="inner"] canvas[data-image-id="101001"]')`)
  await wait(`document.querySelector('[data-mask-id="inner"]').style.maskImage.includes('image')`)
  pixel = await sample()
  assert.deepEqual(pixel(800, 450), [0, 0, 0, 255], 'remote alpha hole reaches DOM')
  assert.deepEqual(pixel(762, 450), [0, 0, 0, 255], 'default Stretch retains a two-unit border')
  const typeSelect = 'document.querySelector(\'[aria-label="图片类型"]\')'
  await wait(`${typeSelect}?.selectedOptions[0]?.textContent === '自动（拉伸）'`)
  const chooseType = value => evaluate(`(()=>{const select=${typeSelect};select.value=${JSON.stringify(value)};select.dispatchEvent(new Event('change',{bubbles:true}));})()`)
  await chooseType('Stretch')
  await wait(`${typeSelect}?.selectedOptions[0]?.textContent === '拉伸'`)

  await chooseType('Basic')
  await wait(`document.querySelector('[data-control-id="inner"] canvas').dataset.imageType === 'Basic'`)
  pixel = await sample()
  assert.deepEqual(pixel(762, 450), [255, 0, 0, 255], 'Basic alpha border expands with the image')
  assert.deepEqual(pixel(800, 450), [0, 0, 0, 255], 'the old image still has a hole')
  assetContext.fillStyle = '#fff'; assetContext.fillRect(0, 0, 10, 10)
  await evaluate(`Array.from(document.querySelectorAll('button')).find(b=>b.textContent==='↻ 重新下载此素材').click()`)
  // The refresh first paints an empty mask while the replacement image loads.
  await wait(`(async () => {
    const maskImage = document.querySelector('[data-mask-id="inner"]').style.maskImage
    const image = new Image()
    image.src = maskImage.slice(5, -2)
    await image.decode()
    const canvas = document.createElement('canvas')
    canvas.width = canvas.height = 1
    const context = canvas.getContext('2d')
    context.drawImage(image, -800, -450)
    return context.getImageData(0, 0, 1, 1).data[3] === 255
  })()`)
  pixel = await sample()
  assert.deepEqual(pixel(800, 450), [255, 0, 0, 255], 'refresh changes coverage without reload')
})

// 生成 LuaUI/sim-workspace/terrain-demo.save.json：在现有存档基底上补齐服务端控件树、客户端控件模板与脚本映射。
// 用法：node LuaUI/sim-workspace/build-demo-save.mjs
// 每次执行都以磁盘上的 .lua 源码为准 ⇒ 改完 Lua 重跑本脚本即可同步存档。

import { readFileSync, writeFileSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const HERE = dirname(fileURLToPath(import.meta.url))
const LUA_ROOT = resolve(HERE, '..') // LuaUI/
const BASE_PATH = join(HERE, 'terrain-demo.save.json') // 基底存档（读）
// 输出路径：默认覆盖演示存档；压测时用 SAVE_OUT=terrain-stress.save.json 另存，不污染演示存档
const SAVE_PATH = process.env.SAVE_OUT ? join(HERE, process.env.SAVE_OUT) : BASE_PATH
const SERVER_ASSET = 'server-control-template'

// ===== 变换与节点构造（字段顺序 / 默认值与 studio/ui/authoring.js 的 createNode 保持一致）=====
const PLATFORMS = ['KEYBOARD', 'TOUCHSCREEN', 'CONTROLLER_CONSOLE', 'CONTROLLER_MOBILE']

function transform({
  anchorMin = [0.5, 0.5],
  anchorMax = [0.5, 0.5],
  size = [0, 0],
  offset = [0, 0],
  pivot = [0.5, 0.5],
  rotationZ = 0
} = {}) {
  const one = () => ({
    scale: { x: 1, y: 1, z: 1 },
    rotation: { x: 0, y: 0, z: rotationZ },
    anchorMin: { x: anchorMin[0], y: anchorMin[1] },
    anchorMax: { x: anchorMax[0], y: anchorMax[1] },
    offset: { x: offset[0], y: offset[1] },
    size: { x: size[0], y: size[1] },
    pivot: { x: pivot[0], y: pivot[1] }
  })
  return Object.fromEntries(PLATFORMS.map((p) => [p, one()]))
}

const STRETCH = { anchorMin: [0, 0], anchorMax: [1, 1] } // 铺满父级（size 0,0）
const center = (w, h) => ({ anchorMin: [0.5, 0.5], anchorMax: [0.5, 0.5], size: [w, h] })

// giaRaw 默认值来自 studio/gia/raw-fields.js 的 rawFieldDefinitions
const GIA_RAW = {
  container: { genericField501: 0, footerField505: 0 },
  cursor: { genericField501: 0, footerField505: 0, cursorField501: 1 },
  textbox: {
    genericField501: 0,
    footerField505: 0,
    textField501: 20,
    textField503: 12,
    textAlign: 1
  },
  image: {
    genericField501: 0,
    footerField505: 0,
    imageSlotType: 0,
    imageField502: 1,
    imageField503: 0,
    imageField504: 1,
    imageField505: 1,
    imageField506: 0,
    imageField507: 2,
    imageFillType: 1
  }
}

function makeNode({
  id,
  kind,
  name,
  guid,
  giaInfoIndex,
  layout,
  children = [],
  scriptMappingIds = [],
  fields = {}
}) {
  return {
    id,
    kind,
    name,
    guid,
    giaRelatedGuids: [],
    ...(giaInfoIndex ? { giaInfoIndex, giaInfoIndexSource: 'authoring' } : {}),
    active: true,
    visible: true,
    canControllerFocus: false,
    syncAllDevices: true,
    giaRaw: { ...GIA_RAW[kind] },
    transformByPlatform: transform(layout),
    children,
    scriptMappingIds,
    ...fields
  }
}

// 容器节点（模拟器新建容器默认 showCursor=true，否则 CursorEvent 点不到）
function containerNode(
  id,
  name,
  guid,
  { layout = center(1600, 900), children = [], scriptMappingIds = [] } = {}
) {
  return makeNode({
    id,
    kind: 'container',
    name,
    guid,
    layout,
    children,
    scriptMappingIds,
    fields: {
      isolateNavigation: false,
      disableKeyEventPassthrough: false,
      disableCursorEventPassthrough: false,
      showCursor: true
    }
  })
}

// ===== 脚本清单（guid 号段：节点 1073741900-1918；脚本 1073741904-1907 / 1073741920-1934 / 1073742301-2333）=====
const SCRIPTS = [
  { guid: 1073741920, path: 'WorldConfig.lua', controlId: '' }, // 纯配置模块（场景表 + 地形常量 + 实体表）：只供 require
  { guid: 1073741941, path: 'Anim/PixelView.lua', controlId: '' }, // 序列帧播放器模块（像素帧 / 控件帧共用）：角色 / 坐骑 / 实体 / 特效共用
  { guid: 1073742301, path: 'Anim/PixelDefs.lua', controlId: '' }, // 像素帧数据入口：按当前场景 pixel 表加载各变体产物
  { guid: 1073741946, path: 'Anim/CtlBake.lua', controlId: '' }, // 控件帧「阅后即焚」烘焙模块：开局读控件模板
  { guid: 1073742302, path: 'Anim/snow/CharAnim.lua', controlId: '' }, // 雪地角色原始拟合数据（烘焙输入）
  { guid: 1073742303, path: 'Anim/snow/RockAnim.lua', controlId: '' }, // 雪地石头原始拟合数据（烘焙输入）
  { guid: 1073742304, path: 'Anim/snow/RampAnim.lua', controlId: '' }, // 雪地跳台原始拟合数据（烘焙输入）
  { guid: 1073742305, path: 'Anim/snow/CoinAnim.lua', controlId: '' }, // 雪地金币原始拟合数据（烘焙输入）
  { guid: 1073742306, path: 'Anim/snow/CharBaked.lua', controlId: '' }, // 雪地角色烘焙产物（由 anim:bake 生成）
  { guid: 1073742307, path: 'Anim/snow/RockBaked.lua', controlId: '' }, // 雪地石头烘焙产物
  { guid: 1073742308, path: 'Anim/snow/RampBaked.lua', controlId: '' }, // 雪地跳台烘焙产物
  { guid: 1073742309, path: 'Anim/snow/CoinBaked.lua', controlId: '' }, // 雪地金币烘焙产物
  { guid: 1073742310, path: 'Anim/volcano/CharAnim.lua', controlId: '' }, // 火山熔岩角色原始拟合数据（烘焙输入）
  { guid: 1073742311, path: 'Anim/volcano/RockAnim.lua', controlId: '' }, // 火山熔岩石头原始拟合数据（烘焙输入）
  { guid: 1073742312, path: 'Anim/volcano/RampAnim.lua', controlId: '' }, // 火山熔岩跳台原始拟合数据（烘焙输入）
  { guid: 1073742313, path: 'Anim/volcano/CoinAnim.lua', controlId: '' }, // 火山熔岩金币原始拟合数据（烘焙输入）
  { guid: 1073742314, path: 'Anim/volcano/CharBaked.lua', controlId: '' }, // 火山熔岩角色烘焙产物
  { guid: 1073742315, path: 'Anim/volcano/RockBaked.lua', controlId: '' }, // 火山熔岩石头烘焙产物
  { guid: 1073742316, path: 'Anim/volcano/RampBaked.lua', controlId: '' }, // 火山熔岩跳台烘焙产物
  { guid: 1073742317, path: 'Anim/volcano/CoinBaked.lua', controlId: '' }, // 火山熔岩金币烘焙产物
  { guid: 1073742318, path: 'Anim/desert/CharAnim.lua', controlId: '' }, // 沙漠遗迹角色原始拟合数据（烘焙输入）
  { guid: 1073742319, path: 'Anim/desert/RockAnim.lua', controlId: '' }, // 沙漠遗迹石头原始拟合数据（烘焙输入）
  { guid: 1073742320, path: 'Anim/desert/RampAnim.lua', controlId: '' }, // 沙漠遗迹跳台原始拟合数据（烘焙输入）
  { guid: 1073742321, path: 'Anim/desert/CoinAnim.lua', controlId: '' }, // 沙漠遗迹金币原始拟合数据（烘焙输入）
  { guid: 1073742322, path: 'Anim/desert/CharBaked.lua', controlId: '' }, // 沙漠遗迹角色烘焙产物
  { guid: 1073742323, path: 'Anim/desert/RockBaked.lua', controlId: '' }, // 沙漠遗迹石头烘焙产物
  { guid: 1073742324, path: 'Anim/desert/RampBaked.lua', controlId: '' }, // 沙漠遗迹跳台烘焙产物
  { guid: 1073742325, path: 'Anim/desert/CoinBaked.lua', controlId: '' }, // 沙漠遗迹金币烘焙产物
  { guid: 1073742326, path: 'Anim/night_forest/CharAnim.lua', controlId: '' }, // 幽夜森林角色原始拟合数据（烘焙输入）
  { guid: 1073742327, path: 'Anim/night_forest/RockAnim.lua', controlId: '' }, // 幽夜森林石头原始拟合数据（烘焙输入）
  { guid: 1073742328, path: 'Anim/night_forest/RampAnim.lua', controlId: '' }, // 幽夜森林跳台原始拟合数据（烘焙输入）
  { guid: 1073742329, path: 'Anim/night_forest/CoinAnim.lua', controlId: '' }, // 幽夜森林金币原始拟合数据（烘焙输入）
  { guid: 1073742330, path: 'Anim/night_forest/CharBaked.lua', controlId: '' }, // 幽夜森林角色烘焙产物
  { guid: 1073742331, path: 'Anim/night_forest/RockBaked.lua', controlId: '' }, // 幽夜森林石头烘焙产物
  { guid: 1073742332, path: 'Anim/night_forest/RampBaked.lua', controlId: '' }, // 幽夜森林跳台烘焙产物
  { guid: 1073742333, path: 'Anim/night_forest/CoinBaked.lua', controlId: '' }, // 幽夜森林金币烘焙产物
  { guid: 1073741929, path: 'FrontLayer/PixelPlayer.lua', controlId: 'n20' },
  { guid: 1073741904, path: 'FrontLayer/FrontRoot.lua', controlId: 'n12' },
  { guid: 1073741905, path: 'FrontLayer/TerrainChunk.lua', controlId: 'n13' },
  { guid: 1073741906, path: 'FrontLayer/TerrainChunk.lua', controlId: 'n14' },
  { guid: 1073741907, path: 'FrontLayer/TerrainChunk.lua', controlId: 'n15' },
  { guid: 1073741927, path: 'FrontLayer/TerrainChunk.lua', controlId: 'n26' },
  { guid: 1073741921, path: 'FrontLayer/Character.lua', controlId: 'n20' },
  { guid: 1073741922, path: 'FrontLayer/EntityMgr_Ramp.lua', controlId: 'n21' },
  { guid: 1073741923, path: 'FrontLayer/EntityMgr_Rock.lua', controlId: 'n22' },
  { guid: 1073741924, path: 'FrontLayer/EntityMgr_Penguin.lua', controlId: 'n23' },
  { guid: 1073741925, path: 'FrontLayer/EntityMgr_RockFx.lua', controlId: 'n24' },
  { guid: 1073741931, path: 'FrontLayer/EntityMgr_Coin.lua', controlId: 'n27' },
  { guid: 1073741926, path: 'FrontLayer/InputDispatcher.lua', controlId: 'n25' },
  { guid: 1073741933, path: 'FrontLayer/EntityMgr_Sign.lua', controlId: 'n38' },
  { guid: 1073741934, path: 'FrontLayer/EntityMgr_Tree.lua', controlId: 'n44' },
  { guid: 1073741935, path: 'FrontLayer/EntityMgr_House.lua', controlId: 'n57' },
  // 全局状态容器：挂在 n1（WorldRoot 层）上，是 FrontRoot 的父容器的脚本
  { guid: 1073741930, path: 'GlobalLayer/GlobalRoot.lua', controlId: 'n1' }
]

const mounts = new Map() // controlId -> [scriptGuid]

// ===== 压力测试实体（可选）：同一份脚本挂到 N 个容器上，用来测"最多同时承载多少种实体" =====
// 用法：STRESS_N=32 SAVE_OUT=terrain-stress.save.json node LuaUI/sim-workspace/build-demo-save.mjs
// 容器名 Mgr_Stress<i>，脚本用它推出自己的种类标识 stress<i>，各自独立登记、独立计数、独立上限。
const STRESS_N = Number(process.env.STRESS_N || 0)
const stressNodes = []
for (let i = 1; i <= STRESS_N; i++) {
  const scriptGuid = 1073743000 + i
  SCRIPTS.push({ guid: scriptGuid, path: 'FrontLayer/EntityMgr_Stress.lua', controlId: 'sx' + i })
  stressNodes.push(
    containerNode('sx' + i, 'Mgr_Stress' + i, 1073742000 + i, { scriptMappingIds: [scriptGuid] })
  )
}

for (const script of SCRIPTS) {
  if (!script.controlId) continue
  mounts.set(script.controlId, [...(mounts.get(script.controlId) || []), script.guid])
}
const mountOf = (id) => mounts.get(id) || []

// ===== 服务端控件树 =====
// Character 与 PixelPlayer 共用同一个容器（一个容器可以挂多个脚本）：
// 池位直接是它的子控件，旋转由它代劳，不必为动画多建一层容器。
const FRONT_CHILDREN = [
  containerNode('n13', 'TerrainChunk1', 1073741901, { scriptMappingIds: mountOf('n13') }),
  containerNode('n14', 'TerrainChunk2', 1073741902, { scriptMappingIds: mountOf('n14') }),
  containerNode('n15', 'TerrainChunk3', 1073741903, { scriptMappingIds: mountOf('n15') }),
  containerNode('n26', 'TerrainChunk4', 1073741916, { scriptMappingIds: mountOf('n26') }),
  // 层级（靠后 = 更下层）：地形/实体 → 角色 → 冰层（冰 + 树）。
  containerNode('n20', 'Character', 1073741910, { scriptMappingIds: mountOf('n20') }),
  // 冰层专用容器 ×4（不挂脚本，与 TerrainChunk1~4 一一对应；排在角色之后 = 画在下面；树也挂这里）
  containerNode('n40', 'IceChunk1', 1073741947),
  containerNode('n41', 'IceChunk2', 1073741948),
  containerNode('n42', 'IceChunk3', 1073741949),
  containerNode('n43', 'IceChunk4', 1073741950),
  containerNode('n21', 'Mgr_Ramp', 1073741911, { scriptMappingIds: mountOf('n21') }),
  containerNode('n22', 'Mgr_Rock', 1073741912, { scriptMappingIds: mountOf('n22') }),
  containerNode('n23', 'Mgr_Penguin', 1073741913, { scriptMappingIds: mountOf('n23') }),
  containerNode('n24', 'Mgr_RockFx', 1073741914, { scriptMappingIds: mountOf('n24') }),
  containerNode('n38', 'Mgr_Sign', 1073741918, { scriptMappingIds: mountOf('n38') }),
  containerNode('n27', 'Mgr_Coin', 1073741917, { scriptMappingIds: mountOf('n27') }),
  containerNode('n44', 'Mgr_Tree', 1073741959, { scriptMappingIds: mountOf('n44') }),
  // 房子管理器：只做选址决策，控件由 FrontRoot 的前置静态池建（块容器层级盖不住坐骑）
  containerNode('n57', 'Mgr_House', 1073742020, { scriptMappingIds: mountOf('n57') }),
  ...stressNodes
]

const frontRoot = containerNode('n12', 'FrontRoot', 1073741900, {
  children: FRONT_CHILDREN,
  scriptMappingIds: mountOf('n12')
})

// 全屏光标事件区：kind 必须是 cursor（只有光标检测区域才有 AddCursorEventListener）
const inputLayer = makeNode({
  id: 'n25',
  kind: 'cursor',
  name: 'InputLayer',
  guid: 1073741915,
  layout: STRETCH,
  scriptMappingIds: mountOf('n25'),
  fields: { raycastTarget: true }
})

// 图像矩形节点（客户端模板里的一个控件；模拟器按 ARGB 打包颜色）
function imageRectNode(id, name, guid, giaInfoIndex, { w, h, x = 0, y = 0, color = 0xff78808a }) {
  return makeNode({
    id,
    kind: 'image',
    name,
    guid,
    giaInfoIndex,
    layout: { anchorMin: [0.5, 0.5], anchorMax: [0.5, 0.5], size: [w, h], offset: [x, y] },
    fields: {
      imageSource: 'StaticReference',
      imageType: null,
      imageId: 100001,
      imageColor: color,
      enableMask: false,
      enableSoftEdge: false,
      softEdgeMode: 'Percentage',
      softEdgeWidthX: 8,
      softEdgeWidthY: 8,
      horizontalSoftRange: 85,
      verticalSoftRange: 85,
      enableFill: false,
      fillType: 'Horizontal',
      fillHorizontalType: 'Left',
      fillVerticalType: 'Bottom',
      fillRadial90Type: 'BottomLeft',
      fillRadialType: 'Bottom',
      fillAmount: 1,
      reverseMaskArea: false
    }
  })
}

// 美术手动摆放的石头测试模板：根是容器（64×50 = 石头碰撞宽高，pivot 居中），
// 容器下直接挂控件（扁平，不再套根控件）；脚底对齐中心下方 25。
// 只写进模拟器存档：真机没有这个测试模板，仓库配置仍走 anim，不能提前切。
const ROCK_ART_TEMPLATE = 1073741866
const rockArtTemplate = makeNode({
  id: 'n30',
  kind: 'container',
  name: '美术石头模板',
  guid: ROCK_ART_TEMPLATE,
  giaInfoIndex: 10,
  layout: center(64, 50),
  children: [
    imageRectNode('n31', '石头主体', 1073741867, 11, {
      w: 40,
      h: 30,
      x: 0,
      y: -10,
      color: 0xff78808a
    }),
    imageRectNode('n32', '石头高光', 1073741868, 12, {
      w: 24,
      h: 20,
      x: 10,
      y: 5,
      color: 0xff5a626b
    })
  ],
  fields: {
    isolateNavigation: false,
    disableKeyEventPassthrough: false,
    disableCursorEventPassthrough: false,
    showCursor: false
  }
})

// 里程路牌测试模板：根 = 牌面（= 碰撞箱 150×64，pivot 居中），两根立柱画在根下方、一直伸到地表以下，
// 牌面正中放文字控件（名字必须等于 WorldConfig.Entities.Sign.textPath）。
// 牌面中心离地 = WorldConfig.Sign.centerHeight（130）；立柱多画 150px 伸到雪面以下，
// 多出来的部分由地形遮住（路牌整块置底，见 TerrainChunk 的 behindTerrain），斜面上就不会有柱子翘出雪面。
const SIGN_ART_TEMPLATE = 1073741869
const signArtTemplate = makeNode({
  id: 'n33',
  kind: 'container',
  name: '里程路牌',
  guid: SIGN_ART_TEMPLATE,
  giaInfoIndex: 13,
  layout: center(150, 64),
  children: [
    // 美术实际结构是根 → 容器 → 图片/文字；这里也套一层容器，验证递归收集与文本递归查找
    makeNode({
      id: 'signInner',
      kind: 'container',
      name: '路牌内容',
      guid: 1073742014,
      giaInfoIndex: 60,
      layout: center(150, 64),
      children: [
        // 同级列表里先出现的画在上面 ⇒ 文字控件必须排在牌面之前，否则被牌面盖住
        makeNode({
          id: 'n37',
          kind: 'textbox',
          name: 'Mileage',
          guid: 1073741873,
          giaInfoIndex: 17,
          layout: center(144, 56),
          fields: {
            fontSize: 34,
            adaptiveFontSize: true,
            minimumFontSize: 12,
            fontColor: 0xfff2e6d8,
            bgColor: 0x00000000,
            enableOutline: true,
            outlineColor: 0xff000000,
            horizontalAlignment: 'Middle',
            verticalAlignment: 'Middle',
            text: '100m'
          }
        }),
        imageRectNode('n34', '牌面', 1073741870, 14, { w: 150, h: 64, color: 0xff3a2519 }),
        imageRectNode('n35', '立柱左', 1073741871, 15, {
          w: 10,
          h: 248,
          x: -60,
          y: -156,
          color: 0xff5a3d24
        }),
        imageRectNode('n36', '立柱右', 1073741872, 16, {
          w: 10,
          h: 248,
          x: 60,
          y: -156,
          color: 0xff5a3d24
        })
      ],
      fields: {
        isolateNavigation: false,
        disableKeyEventPassthrough: false,
        disableCursorEventPassthrough: false,
        showCursor: false
      }
    })
  ],
  fields: {
    isolateNavigation: false,
    disableKeyEventPassthrough: false,
    disableCursorEventPassthrough: false,
    showCursor: false
  }
})

// 两种树的占位模板：根容器 120×320（= WorldConfig.Entities.Tree.width/height），pivot 居中；
// 树干画在中心下方、树冠在中心上方。只写进模拟器存档：真机模板由美术在编辑器里建好后填索引。
const TREE_A_TEMPLATE = 1073741951
const treeArtTemplateA = makeNode({
  id: 'n45',
  kind: 'container',
  name: '占位树A',
  guid: TREE_A_TEMPLATE,
  giaInfoIndex: 18,
  layout: center(120, 320),
  children: [
    imageRectNode('n46', '树干A', 1073741953, 19, {
      w: 24,
      h: 190,
      x: 0,
      y: -65,
      color: 0xff5a3d24
    }),
    imageRectNode('n47', '树冠A下', 1073741954, 20, {
      w: 100,
      h: 120,
      x: 0,
      y: 35,
      color: 0xff2f6b3a
    }),
    imageRectNode('n48', '树冠A上', 1073741955, 21, {
      w: 72,
      h: 100,
      x: 0,
      y: 105,
      color: 0xff3b7f45
    })
  ],
  fields: {
    isolateNavigation: false,
    disableKeyEventPassthrough: false,
    disableCursorEventPassthrough: false,
    showCursor: false
  }
})

const TREE_B_TEMPLATE = 1073741952
const treeArtTemplateB = makeNode({
  id: 'n49',
  kind: 'container',
  name: '占位树B',
  guid: TREE_B_TEMPLATE,
  giaInfoIndex: 22,
  layout: center(120, 320),
  children: [
    imageRectNode('n50', '树干B', 1073741956, 23, {
      w: 20,
      h: 200,
      x: 0,
      y: -60,
      color: 0xff4a3322
    }),
    imageRectNode('n51', '树冠B下', 1073741957, 24, {
      w: 88,
      h: 110,
      x: 0,
      y: 40,
      color: 0xff3f7f72
    }),
    imageRectNode('n52', '树冠B上', 1073741958, 25, {
      w: 64,
      h: 90,
      x: 0,
      y: 100,
      color: 0xff58a18f
    }),
    imageRectNode('n53', '树冠B雪顶', 1073741960, 26, {
      w: 54,
      h: 20,
      x: 0,
      y: 150,
      color: 0xffeaf6f4
    })
  ],
  fields: {
    isolateNavigation: false,
    disableKeyEventPassthrough: false,
    disableCursorEventPassthrough: false,
    showCursor: false
  }
})

// 野生企鹅测试模板：根是容器（66×54 = 企鹅碰撞宽高，pivot 居中），脚下对齐中心下方 27。
const PENGUIN_ART_TEMPLATE = 1073741999
const penguinArtTemplate = makeNode({
  id: 'n54',
  kind: 'container',
  name: '企鹅模板',
  guid: PENGUIN_ART_TEMPLATE,
  giaInfoIndex: 27,
  layout: center(66, 54),
  children: [
    imageRectNode('n55', '企鹅身体', 1073741874, 28, {
      w: 40,
      h: 48,
      x: 0,
      y: -3,
      color: 0xff3498db
    }),
    imageRectNode('n56', '企鹅肚皮', 1073741875, 29, {
      w: 26,
      h: 30,
      x: 0,
      y: -10,
      color: 0xffffffff
    })
  ],
  fields: {
    isolateNavigation: false,
    disableKeyEventPassthrough: false,
    disableCursorEventPassthrough: false,
    showCursor: false
  }
})

// 木屋占位模板：根容器 420×340（= WorldConfig.Entities.House.width/height），pivot 居中；
// 房身画在中心下方、房顶在中心上方，底边 = 模板底边（运行时再按 sinkPx 沉进雪里 60px）。
// 只写进模拟器存档：真机模板由美术在编辑器里建好后填 M.Templates.HouseArt。
const HOUSE_ART_TEMPLATE = 1073742021
const houseArtTemplate = makeNode({
  id: 'n58',
  kind: 'container',
  name: '占位木屋',
  guid: HOUSE_ART_TEMPLATE,
  giaInfoIndex: 64,
  layout: center(420, 340),
  children: [
    imageRectNode('n59', '木屋墙', 1073742022, 65, {
      w: 300,
      h: 190,
      x: 0,
      y: -65,
      color: 0xff8a5a33
    }),
    imageRectNode('n60', '积雪屋顶', 1073742023, 66, {
      w: 420,
      h: 110,
      x: 0,
      y: 75,
      color: 0xfff4fbff
    }),
    imageRectNode('n61', '门', 1073742024, 67, {
      w: 80,
      h: 120,
      x: 0,
      y: -100,
      color: 0xff4a2c17
    }),
    imageRectNode('n62', '窗', 1073742025, 68, {
      w: 70,
      h: 60,
      x: 100,
      y: -55,
      color: 0xffffd980
    })
  ],
  fields: {
    isolateNavigation: false,
    disableKeyEventPassthrough: false,
    disableCursorEventPassthrough: false,
    showCursor: false
  }
})
// ===== 石头破碎：控件帧序列的测试模板（3 帧，每帧同一组同名图片控件）=====
// 真实美术按帧在编辑器里摆；这里给模拟器一组占位，用来验证「开局读控件 → 换帧只改变换」。
// 模拟美术结构：根 → 容器 → 图片；图片全部同名，按读取顺序对齐（不再依赖控件名）。
const ROCKFX_TEMPLATES = [1073742011, 1073742012, 1073742013]
const ROCKFX_FRAMES = [
  [
    { name: '碎1', x: -26, y: 6, w: 18, h: 18, r: 0 },
    { name: '碎2', x: -6, y: 10, w: 14, h: 14, r: 0 },
    { name: '碎3', x: 10, y: 4, w: 20, h: 20, r: 0 },
    { name: '碎4', x: 28, y: 8, w: 12, h: 12, r: 0 }
  ],
  [
    { name: '碎1', x: -44, y: 18, w: 12, h: 12, r: 45 },
    { name: '碎2', x: -14, y: 26, w: 10, h: 10, r: -30 },
    { name: '碎3', x: 18, y: 20, w: 14, h: 14, r: 60 },
    { name: '碎4', x: 46, y: 16, w: 8, h: 8, r: -15 }
  ],
  [
    { name: '碎1', x: -56, y: 6, w: 8, h: 8, r: 90 },
    { name: '碎2', x: -20, y: 12, w: 6, h: 6, r: -60 },
    { name: '碎3', x: 26, y: 8, w: 8, h: 8, r: 120 },
    { name: '碎4', x: 58, y: 4, w: 6, h: 6, r: 30 }
  ]
]
const rockFxTemplates = ROCKFX_TEMPLATES.map((guid, fi) =>
  makeNode({
    id: 'rfx' + (fi + 1),
    kind: 'container',
    name: '碎石模板' + (fi + 1),
    guid,
    giaInfoIndex: 31 + fi,
    layout: center(96, 52),
    children: [
      // 模拟美术结构：根 → 容器 → 图片；图片故意全部同名（按读取顺序当槽位，不靠名字对齐）
      makeNode({
        id: 'rfx' + (fi + 1) + '_c',
        kind: 'container',
        name: '碎块容器',
        guid: 1073742220 + fi,
        giaInfoIndex: 61 + fi,
        layout: center(96, 52),
        children: ROCKFX_FRAMES[fi].map((part, pi) =>
          makeNode({
            id: 'rfx' + (fi + 1) + '_' + (pi + 1),
            kind: 'image',
            name: '图片',
            guid: 1073742100 + fi * 10 + pi,
            giaInfoIndex: 34 + fi * 10 + pi,
            layout: {
              anchorMin: [0.5, 0.5],
              anchorMax: [0.5, 0.5],
              size: [part.w, part.h],
              offset: [part.x, part.y],
              pivot: [0.5, 0.5],
              rotationZ: part.r
            },
            fields: {
              imageSource: 'StaticReference',
              imageType: null,
              imageId: 100001,
              imageColor: 0xff78808a,
              enableMask: false,
              enableSoftEdge: false,
              softEdgeMode: 'Percentage',
              softEdgeWidthX: 8,
              softEdgeWidthY: 8,
              horizontalSoftRange: 85,
              verticalSoftRange: 85,
              enableFill: false,
              fillType: 'Horizontal',
              fillHorizontalType: 'Left',
              fillVerticalType: 'Bottom',
              fillRadial90Type: 'BottomLeft',
              fillRadialType: 'Bottom',
              fillAmount: 1,
              reverseMaskArea: false
            }
          })
        ),
        fields: {
          isolateNavigation: false,
          disableKeyEventPassthrough: false,
          disableCursorEventPassthrough: false,
          showCursor: false
        }
      })
    ],
    fields: {
      isolateNavigation: false,
      disableKeyEventPassthrough: false,
      disableCursorEventPassthrough: false,
      showCursor: false
    }
  })
)

// ===== 客户端控件模板（Lua 侧 CreateControlByTemplateIndex 用的索引 = 节点 guid）=====
const clientTemplates = [
  makeNode({
    id: 'n17',
    kind: 'textbox',
    name: '占位方块',
    guid: 1073741853,
    giaInfoIndex: 8,
    layout: center(100, 40),
    fields: {
      fontSize: 22,
      adaptiveFontSize: false,
      minimumFontSize: 20,
      fontColor: 0xffd6482a,
      bgColor: 0xfffafafa,
      enableOutline: true,
      outlineColor: 858993459,
      horizontalAlignment: 'Middle',
      verticalAlignment: 'Middle',
      text: '占位'
    }
  }),
  makeNode({
    id: 'n18',
    kind: 'image',
    name: '碰撞箱',
    guid: 1073741865,
    giaInfoIndex: 9,
    layout: center(80, 80),
    fields: {
      imageSource: 'StaticReference',
      imageType: null,
      imageId: 100001,
      imageColor: 0x00ffffff, // 全透明：只占位不显示
      enableMask: false,
      enableSoftEdge: false,
      softEdgeMode: 'Percentage',
      softEdgeWidthX: 8,
      softEdgeWidthY: 8,
      horizontalSoftRange: 85,
      verticalSoftRange: 85,
      enableFill: false,
      fillType: 'Horizontal',
      fillHorizontalType: 'Left',
      fillVerticalType: 'Bottom',
      fillRadial90Type: 'BottomLeft',
      fillRadialType: 'Bottom',
      fillAmount: 1,
      reverseMaskArea: false
    }
  }),
  rockArtTemplate,
  signArtTemplate,
  treeArtTemplateA,
  treeArtTemplateB,
  penguinArtTemplate,
  houseArtTemplate,
  ...rockFxTemplates
]

// ===== 落地 =====
const save = JSON.parse(readFileSync(BASE_PATH, 'utf8'))
const serverRoot = save.assets.server.root
const serverContainer = serverRoot.children.find((node) => node.id === 'n1')
if (!serverContainer) throw new Error('基底存档缺少 server 容器节点 n1')
serverContainer.children = [frontRoot, inputLayer]
// 去重 + 剪掉已删除脚本的映射（重复执行不能把同一 ID 追加多次，也不能留下指向不存在脚本的条目）
const scriptGuids = new Set(SCRIPTS.map((s) => s.guid))
serverContainer.scriptMappingIds = [
  ...new Set([...(serverContainer.scriptMappingIds || []), ...mountOf('n1')])
].filter((guid) => scriptGuids.has(guid))

const clientRoot = save.assets.client.root
const columnRect = clientRoot.children.find((node) => node.id === 'n16')
if (!columnRect) throw new Error('基底存档缺少 client 列矩形模板 n16')
clientRoot.children = [columnRect, ...clientTemplates]
save.assets.client.meta.giaNextAssetIndex = 70

// 模拟器专用：把仓库里的真机模板索引换成测试台自带的模板，验证控件帧建池 + 开局烘焙。
// 基线把石头 / 跳台 / 金币都切成了控件帧，而模拟器只有石头 / 路牌 / 树 / 企鹅 / 碎石 的测试模板，
// 所以在存档快照里：跳台 / 金币退回像素帧（SIM_FALLBACK 标记），其余模板索引替换成测试台 guid。
// 只改内嵌快照，仓库里的 WorldConfig.lua 不动。
function patchWorldConfigForDemo(src) {
  let out = src
  const must = (before, after, what) => {
    if (before === after) throw new Error(`模拟器存档：未能${what}`)
    return after
  }
  // 全局替换：配置里的注释也可能出现同样的引用文字（比如「模板索引来自 M.Templates.SignArt」），
  // 只换第一处会漏掉真正的 frames 列表，导致测试台拿着一个不存在的模板索引去实例化。
  const swap = (text, from, to, what) => {
    const next = text.split(from).join(to)
    return must(text, next, what)
  }

  out = must(
    out,
    out.replace(
      "visual = { kind = 'ctl', frames = { M.Templates.RampArt }, fps = 0, loop = false }, -- SIM_FALLBACK:Ramp",
      "visual = { kind = 'pixel', anim = 'ramp' }, -- 模拟器专用：测试台没有跳台模板，退回像素帧"
    ),
    '把 Entities.Ramp 退回像素帧'
  )
  out = must(
    out,
    out.replace(
      "visual = { kind = 'ctl', frames = { M.Templates.CoinArt }, fps = 0, loop = false }, -- SIM_FALLBACK:Coin",
      "visual = { kind = 'pixel', anim = 'coin' }, -- 模拟器专用：测试台没有金币模板，退回像素帧"
    ),
    '把 Entities.Coin 退回像素帧'
  )
  out = swap(out, 'M.Templates.RockArt', String(ROCK_ART_TEMPLATE), '把石头模板切换到测试模板')
  out = swap(out, 'M.Templates.SignArt', String(SIGN_ART_TEMPLATE), '把路牌模板切换到测试模板')
  out = swap(out, 'M.Templates.TreeArtA', String(TREE_A_TEMPLATE), '把树模板 A 切换到占位树')
  out = swap(out, 'M.Templates.TreeArtB', String(TREE_B_TEMPLATE), '把树模板 B 切换到占位树')
  out = swap(out, 'M.Templates.RockFx1', String(ROCKFX_TEMPLATES[0]), '把碎石第 1 帧切换到测试模板')
  out = swap(out, 'M.Templates.RockFx2', String(ROCKFX_TEMPLATES[1]), '把碎石第 2 帧切换到测试模板')
  out = swap(out, 'M.Templates.RockFx3', String(ROCKFX_TEMPLATES[2]), '把碎石第 3 帧切换到测试模板')
  out = swap(out, 'M.Templates.HouseArt', String(HOUSE_ART_TEMPLATE), '把木屋模板切换到占位木屋')
  // 验房子画面用：
  //   HOUSE_CHANCE=1  只在存档快照里把投放概率拉满（仓库配置不动），跑完重新生成即可恢复
  //   HOUSE_FORCE=1   再放松缓坡 / 清净半径，保证开局几屏内一定看得到一栋（只用于看画面与层级）
  const houseChance = Number(process.env.HOUSE_CHANCE || NaN)
  if (Number.isFinite(houseChance)) {
    const next = out.replace(/(House\s*=\s*\{[\s\S]*?)spawnChance\s*=\s*[\d.]+/, `$1spawnChance = ${houseChance}`)
    if (next === out) throw new Error('模拟器存档：未能调整房子投放概率')
    out = next
  }
  if (process.env.HOUSE_FORCE === '1') {
    let next = out
      .replace(/(House\s*=\s*\{[\s\S]*?)clearRadius\s*=\s*[\d.]+/, '$1clearRadius = 0')
      .replace(/(House\s*=\s*\{[\s\S]*?)maxSlopeDeg\s*=\s*[\d.]+/, '$1maxSlopeDeg = 90')
      .replace(/(House\s*=\s*\{[\s\S]*?)safeX\s*=\s*[\d.]+/, '$1safeX = 0')
      .replace(/(House\s*=\s*\{[\s\S]*?)maxActive\s*=\s*\d+/, '$1maxActive = 6')
      .replace(/(House\s*=\s*\{[\s\S]*?)globalMax\s*=\s*\d+/, '$1globalMax = 6')
      .replace(/(House\s*=\s*\{[\s\S]*?)maxPerChunk\s*=\s*\d+/, '$1maxPerChunk = 2')
    if (next === out) throw new Error('模拟器存档：未能把房子切换到强制摆放模式')
    out = next
  }
  return out
}

save.assets.scripts = SCRIPTS.map((script) => {
  const source = readFileSync(join(LUA_ROOT, script.path), 'utf8')
  return {
    id: String(script.guid),
    guid: script.guid,
    path: script.path,
    source: script.path === 'WorldConfig.lua' ? patchWorldConfigForDemo(source) : source,
    controlId: script.controlId,
    controlAsset: script.controlId ? SERVER_ASSET : ''
  }
})

// ===== 自检：出错就中止，不写坏存档 =====
// 节点 id 只在单个资产内唯一（两侧根节点都叫 sc1）；guid 与 giaInfoIndex 全局唯一。
const trees = {}
const guids = new Map()
for (const tree of ['server', 'client']) {
  const nodes = new Map()
  const giaIndices = new Map()
  const walk = (node) => {
    if (nodes.has(node.id)) throw new Error(`${tree} 节点 id 重复：${node.id}`)
    nodes.set(node.id, node)
    if (node.giaInfoIndex) {
      if (giaIndices.has(node.giaInfoIndex))
        throw new Error(`giaInfoIndex 重复：${node.giaInfoIndex}`)
      giaIndices.set(node.giaInfoIndex, node.id)
    }
    if (guids.has(node.guid))
      throw new Error(`guid 重复：${node.guid}（${guids.get(node.guid)} / ${node.id}）`)
    guids.set(node.guid, node.id)
    for (const child of node.children) walk(child)
  }
  walk(save.assets[tree].root)
  trees[tree] = nodes
}
for (const script of save.assets.scripts) {
  if (guids.has(script.guid)) throw new Error(`脚本 guid 与节点 guid 冲突：${script.guid}`)
  guids.set(script.guid, script.path)
  if (!script.source.trim()) throw new Error(`脚本源码为空：${script.path}`)
  if (script.controlId && !trees.server.has(script.controlId))
    throw new Error(`脚本 ${script.path} 的 controlId ${script.controlId} 不存在`)
}
for (const [controlId, scriptGuids] of mounts) {
  const mounted = trees.server.get(controlId).scriptMappingIds
  for (const guid of scriptGuids) {
    if (!mounted.includes(guid)) throw new Error(`节点 ${controlId} 缺少 scriptMappingIds ${guid}`)
  }
}

const json = JSON.stringify(save, null, 2)
JSON.parse(json) // 输出合法性兜底
writeFileSync(SAVE_PATH, json + '\n', 'utf8')

console.log(`已写入 ${SAVE_PATH}`)
console.log(
  `  服务端节点 ${trees.server.size} 个 / 客户端模板 ${trees.client.size} 个 / 脚本 ${save.assets.scripts.length} 条`
)
if (STRESS_N > 0)
  console.log(`  压力测试实体 ${STRESS_N} 个（Mgr_Stress1..${STRESS_N} → 各自独立种类标识）`)
console.log(
  `  手动摆放模板：石头 → ${ROCK_ART_TEMPLATE}，里程路牌 → ${SIGN_ART_TEMPLATE}，` +
    `占位树A/B → ${TREE_A_TEMPLATE}/${TREE_B_TEMPLATE}，企鹅 → ${PENGUIN_ART_TEMPLATE}，` +
    `占位木屋 → ${HOUSE_ART_TEMPLATE}；` +
    `跳台退回拟合外观（测试台无跳台模板）`
)
console.log(
  `  挂载：${save.assets.scripts
    .filter((s) => s.controlId)
    .map((s) => `${s.path}→${s.controlId}`)
    .join('，')}`
)
console.log(
  `  未挂载（仅 require 用）：${
    save.assets.scripts
      .filter((s) => !s.controlId)
      .map((s) => s.path)
      .join('，') || '无'
  }`
)

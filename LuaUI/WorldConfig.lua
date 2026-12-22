-- 公共配置与地形数学库（迁移原 Constant.lua）
-- 策划 / 美术可调常量集中放这里；地形高度与坡度查询为纯数学函数（严格单调下坡 + 坐标哈希确定性）。

local M = {}

-- ===== 控件模板索引（与模拟器存档 & 真机编辑器模板保持一致）=====
-- 每个地图的 templates 表独立维护：每个实体各有自己的模板 ID 槽位；当前美术模板未齐，先填默认地图
-- snow 的模板 ID 当占位，后续美术就绪只需替换对应地图、对应实体的模板 ID，不改代码和结构。
M.ActiveScene = 'snow'
-- 一键切换地图时的轮换顺序（策划增删/调整顺序改这里；键名必须与 M.Scenes 一致）
M.SceneOrder = { 'snow', 'volcano', 'desert', 'night_forest' }
M.Scenes = {
  snow = {
    -- 美术模板索引（本表只归 snow；每个实体独立模板槽位，当前作为其它地图的占位默认值）
    templates = {
      Rect = 1073741852,     -- 矩形（纯色 Image）：像素池的一个格子，也是地形列
      Collider = 1073741865, -- 不可见碰撞箱占位（Image，透明不可见），同时用作实体视觉的透明容器
      -- 雪板：24×1500 的纯色块（图库图 id，走 StaticReference）。
      -- 素材组 / Prefab 是服务端侧的客户端读不到（白问号）；控件模板又漏色 ⇒ 先用纯色占位。
      SnowColumn = 100001,
      -- 雪身层渐变图：上白下透明的竖直渐变（16×64，官方图库 106096；顶行与左右各 1px 透明）。
      SnowGradient = 106096,
      -- 美术手动摆放的实体模板（编辑器里建好客户端控件模板后把索引填进来）：
      -- 模板根必须是容器，尺寸 = 该实体碰撞宽高，pivot 居中，脚底画在中心下方 高/2；根容器不要开遮罩。
      -- 实体配置统一写 visual = { kind = 'ctl', frames = { 模板索引, ... } }：单帧就是静态模板。
      RockArt = 1073741881,
      RampArt = 1073741886,
      CoinArt = 1073741889,
      SignArt = 1073741893,
      PenguinArt = 1073741999,
      -- 两种树模板：真机在编辑器里建好后填索引；0 = 未填（模拟器存档会替换成占位树）。
      TreeArtA = 1073742005,
      TreeArtB = 1073742007,
      -- 木屋模板（基线新增）：美术建好「木屋」客户端控件模板后填索引
      HouseArt = 1073742514,
      CloudArt = 1073744819, -- 云模板控件 ID（碰撞箱基准宽高运行时直接读模板根控件）
      -- 雪橇车占位模板（通用占位，四张地图先填同一个 ID）：美术交付后按地图替换各自 ID
      SledArt = 1073742066,
      -- 石头破碎特效 rock_fx：5 帧控件模板（一帧一个模板，按美术交付的真实索引填写）。
      RockFx1 = 1073744027,
      RockFx2 = 1073744118,
      RockFx3 = 1073744209,
      RockFx4 = 1073744300,
      RockFx5 = 1073744367,
      -- 撞路牌特效 signfx：独立特效、独立模板槽位；当前美术模板未齐，暂用石头模板 ID 占位。
      -- 后续美术交付后只替换这五个 ID，不改代码。
      SignFx1 = 1073744027,
      SignFx2 = 1073744118,
      SignFx3 = 1073744209,
      SignFx4 = 1073744300,
      SignFx5 = 1073744367,
      -- 雪崩模板（全场 1 份，直挂 FrontRoot 最上层）
      AvalancheArt = 1073744816,
    },
    -- 地形几何与分帧回填配置
    terrain = {
      colWidth = 8, -- 列距（切向步进）：雪缘板沿地表每 8px 摆一块，与雪身同列宽同采样点 ⇒ 两曲线形状一致
      -- ===== 雪板（一张不透明合并图，取代原来的 冰层列 + 雪身 + 雪缘 三层）=====
      -- 图元内容（真机是美术做的雪板控件模板；占位图见 工具/snow-column-asset.mjs）：
      --   从板顶边往下：前 ~80px 纯白，之后一路缓慢过渡到 #A2C6D2（约 440px）、#7397A9（约 1000px），
      --   1000px 之后到图底保持纯色 —— 配色是从原游戏截图逐列取色、按屏宽归一后平均出来的。
      -- 尺寸恒定：所有列共用同一块 boardWidth × rimThickness 的板（法向厚度不变），回填只写位置 y 与旋转角。
      boardWidth = 34,    -- 板宽（切向）：8px 列距下实测 ≥34 才全视区零漏缝（工具/snow-band-fit.mjs --col 8）
      rimThickness = 140, -- 雪缘层厚度（法向，px）：板从地表往下的法向厚度；竖直方向为 rimThickness÷cosθ（陡坡自动更厚）
      -- ===== 冰层（底层）：竖直矩形（不旋转），右上角贴该处 h(x)；列宽按区间落差自适应 =====
      -- 顶边藏在雪缘层白色覆盖里（不会从白板下面冒出来），向下一直拉到屏外。
      iceMaxDist = 130,      -- 冰层顶边到雪面的最大竖直距离（px）：越大矩形越少，超过雪缘覆盖深度就会露冰
      iceMaxGap = 0,         -- 允许露出量（px）：雪缘底边之下可以露出多少冰色的竖直深度；越大冰层矩形越少越宽
      iceDepth = 3200,       -- 冰层向下拉长长度（px）：盖住最宽画布 + 58° 陡坡（≈1436/cos58° ≈ 2710）+ 余量
      iceMaxColumns = 48,    -- 单块冰层矩形池上限（最陡坡下约 20 块）
      iceColor = '84AAB7FF', -- 冰层颜色（rrggbbaa）
      -- ===== 雪身层（顶层）：竖直渐变补丁，盖在雪缘之上，做白色→冰色的过渡 =====
      -- 板永远竖直向下（不旋转）：半透明渐变若沿切线倾斜，凹坑张开漏竖缝、凸坑重叠叠色。
      -- 顶边贴雪缘真实底边，底边按总法向厚度（雪缘 + 下沉 + 雪身）求地表真实等距曲线，
      -- 使平坡、陡坡、凸包与凹弯中垂直于雪面的渐变带厚度处处严格相等。
      snowColWidth = 8,        -- 雪身列宽（水平步进 px）：与雪缘 colWidth 同值同采样，每块 200 列
      snowWidthOverlap = 1.31, -- 雪身宽度 = 列宽 + 这个数（px）；贴图左右各 1px 透明，靠越界互相压住
      snowSink = 0,            -- 雪身渐变起点相对雪缘底边再往下多少 px（竖直）
      snowDepth = 400,         -- 雪身渐变厚度（px，垂直于雪面的真实法向厚度）
      snowColor = 'FFFFFFFF',  -- 雪身渐变图乘色
      rimColor = 'FFFFFFFF',   -- 雪板顶色乘色（图本身是中性白，乘该色得到场景主色）
      -- 地形原型权重与坡度倍率（按场景生成地形；五个原型的键必须齐全，无兜底默认）
      protoWeights = { super_drop = 0.28, cruise = 0.26, crest_drop = 0.20, bowl = 0.14, shelf = 0.12 },
      slopeScale = 1.0,     -- 生成坡度的整体倍率（1 = 不缩放；>1 更陡，<1 更缓）
      spawnBatch = 16,      -- 建列池每帧批量（4 块并行）
      entitySpawnBatch = 8, -- 建实体池每帧批量
      viewSpawnBatch = 24,  -- 建实体像素槽位每帧批量（每个实体池位 = 若干矩形子控件）
      fitColBatch = 16,     -- 默认每帧回填列数兜底（16 列 = 64px 宽；仅主控未就绪时用）
      fitMinBatch = 10,     -- 最低每帧回填列数（平时就是它，10 列 = 40px 宽，单帧几乎无毛刺）
      fitMaxBatch = 120,    -- 最高每帧回填列数（余量不足 / 已进屏时的追赶档上限）
      fitBootBatch = 80,    -- 启动期冻结状态首填批量（冻结期玩家看不到毛刺，尽快就绪）
      fitLeadRatio = 0.5,   -- 目标提前量：屏幕右缘进入本块前（或本块露出过半前）即已完成大半，留出 0.5 块安全余量
      chunks = { 'TerrainChunk1', 'TerrainChunk2', 'TerrainChunk3', 'TerrainChunk4' },
      -- 每块地形一个冰层专用容器（与 chunks 一一对应，不挂脚本，排在 TerrainChunk 之后 = 画在块下面）：
      -- 跨块覆盖顺序由编辑器里容器的固定先后决定；块内层级（雪缘/实体）仍由全局渲染顺序表定建池先后。
      iceChunks = { 'IceChunk1', 'IceChunk2', 'IceChunk3', 'IceChunk4' },
      playerAnchorX = -0.25, -- 玩家在画布水平锚点（左偏 25%，右侧留 75% 前瞻视野）
      surfaceOffset = 0,     -- 玩家脚下地表相对画布中心的垂直偏移
      -- 视野判定的左右额外余量（世界 px）：算出的可视边界再往外扩这么多，块才判"出屏"。
      -- 左边管回绕：拉远镜头时可视左缘一帧最多左移约 16px（卡顿一帧 50ms 时约 48px），
      -- 余量必须大于这个数，否则最左那块会被判晚了、左边缘闪一帧空白。现取 120 = 2.5 倍余量。
      -- 右边管前瞻：让块和野生坐骑在进屏前就准备好，别等露头才补。
      viewMarginLeft = 120,
      viewMarginRight = 120,
      -- 跑图起点世界 x（= 画布宽 × playerAnchorX）：里程缓坡窗口与里程路牌共用这一个原点。
      -- 每个会查地形的脚本都要在 OnInit 里调 M.SetRunOrigin 设一次（各脚本是独立沙箱，各有一份模块）。
      -- 没设就查地形 = 当场 nil 错，不静默兜底。
      runOriginX = nil,
    },
    -- 像素序列帧数据模块（逻辑外观名 → 独立 lua 模块名；只有角色走像素帧，其余实体都用控件模板）
    pixel = {
      char = 'Anim/snow/CharBaked',
    },
  },
  volcano = {
    -- 美术模板索引（本表只归 volcano；每个实体独立模板槽位）：当前填默认地图 snow 的占位 ID，
    -- 美术交付本场景模板后逐个替换对应实体 ID 即可，不改代码
    templates = {
      Rect = 1073741852,
      Collider = 1073741865,
      SnowColumn = 100001,
      SnowGradient = 106096,
      RockArt = 1073741881,
      RampArt = 1073741886,
      CoinArt = 1073741889,
      SignArt = 1073741893,
      PenguinArt = 1073741999,
      TreeArtA = 1073742005,
      TreeArtB = 1073742007,
      -- 木屋模板（基线新增）：美术建好「木屋」客户端控件模板后填索引
      HouseArt = 1073742514,
      CloudArt = 1073744819, -- 云模板控件 ID（碰撞箱基准宽高运行时直接读模板根控件）
      -- 雪橇车占位模板（通用占位，四张地图先填同一个 ID）：美术交付后按地图替换各自 ID
      SledArt = 1073742066,
      RockFx1 = 1073744027,
      RockFx2 = 1073744118,
      RockFx3 = 1073744209,
      RockFx4 = 1073744300,
      RockFx5 = 1073744367,
      SignFx1 = 1073744027,
      SignFx2 = 1073744118,
      SignFx3 = 1073744209,
      SignFx4 = 1073744300,
      SignFx5 = 1073744367,
      -- 雪崩模板（全场 1 份，直挂 FrontRoot 最上层）
      AvalancheArt = 1073744816,
    },
    terrain = {
      colWidth = 8,
      boardWidth = 36,
      rimThickness = 150,
      iceMaxDist = 130,
      iceMaxGap = 0,
      iceDepth = 3200,
      iceMaxColumns = 48,
      iceColor = 'FF5A1AFF',
      snowColWidth = 8,
      snowWidthOverlap = 1.31,
      snowSink = 10,
      snowDepth = 360,
      snowColor = 'FFE0B0FF',
      rimColor = 'FFE0B0FF',
      protoWeights = { super_drop = 0.4, cruise = 0.12, crest_drop = 0.25, bowl = 0.15, shelf = 0.08 },
      slopeScale = 1.08,
      spawnBatch = 16,
      entitySpawnBatch = 8,
      viewSpawnBatch = 24,
      fitColBatch = 16,
      fitMinBatch = 10,
      fitMaxBatch = 120,
      fitBootBatch = 80,
      fitLeadRatio = 0.5,
      chunks = { 'TerrainChunk1', 'TerrainChunk2', 'TerrainChunk3', 'TerrainChunk4' },
      iceChunks = { 'IceChunk1', 'IceChunk2', 'IceChunk3', 'IceChunk4' },
      playerAnchorX = -0.25,
      surfaceOffset = 0,
      viewMarginLeft = 120,
      viewMarginRight = 120,
      runOriginX = nil,
    },
    pixel = {
      char = 'Anim/volcano/CharBaked',
    },
  },
  desert = {
    -- 美术模板索引（本表只归 desert；每个实体独立模板槽位）：当前填默认地图 snow 的占位 ID，
    -- 美术交付本场景模板后逐个替换对应实体 ID 即可，不改代码
    templates = {
      Rect = 1073741852,
      Collider = 1073741865,
      SnowColumn = 100001,
      SnowGradient = 106096,
      RockArt = 1073741881,
      RampArt = 1073741886,
      CoinArt = 1073741889,
      SignArt = 1073741893,
      PenguinArt = 1073741999,
      TreeArtA = 1073742005,
      TreeArtB = 1073742007,
      -- 木屋模板（基线新增）：美术建好「木屋」客户端控件模板后填索引
      HouseArt = 1073742514,
      CloudArt = 1073744819, -- 云模板控件 ID（碰撞箱基准宽高运行时直接读模板根控件）
      -- 雪橇车占位模板（通用占位，四张地图先填同一个 ID）：美术交付后按地图替换各自 ID
      SledArt = 1073742066,
      RockFx1 = 1073744027,
      RockFx2 = 1073744118,
      RockFx3 = 1073744209,
      RockFx4 = 1073744300,
      RockFx5 = 1073744367,
      SignFx1 = 1073744027,
      SignFx2 = 1073744118,
      SignFx3 = 1073744209,
      SignFx4 = 1073744300,
      SignFx5 = 1073744367,
      -- 雪崩模板（全场 1 份，直挂 FrontRoot 最上层）
      AvalancheArt = 1073744816,
    },
    terrain = {
      colWidth = 8,
      boardWidth = 34,
      rimThickness = 140,
      iceMaxDist = 130,
      iceMaxGap = 0,
      iceDepth = 3200,
      iceMaxColumns = 48,
      iceColor = 'C89B5AFF',
      snowColWidth = 8,
      snowWidthOverlap = 1.31,
      snowSink = 0,
      snowDepth = 380,
      snowColor = 'F3D79AFF',
      rimColor = 'F3D79AFF',
      protoWeights = { super_drop = 0.06, cruise = 0.42, crest_drop = 0.12, bowl = 0.18, shelf = 0.22 },
      slopeScale = 0.92,
      spawnBatch = 16,
      entitySpawnBatch = 8,
      viewSpawnBatch = 24,
      fitColBatch = 16,
      fitMinBatch = 10,
      fitMaxBatch = 120,
      fitBootBatch = 80,
      fitLeadRatio = 0.5,
      chunks = { 'TerrainChunk1', 'TerrainChunk2', 'TerrainChunk3', 'TerrainChunk4' },
      iceChunks = { 'IceChunk1', 'IceChunk2', 'IceChunk3', 'IceChunk4' },
      playerAnchorX = -0.25,
      surfaceOffset = 0,
      viewMarginLeft = 120,
      viewMarginRight = 120,
      runOriginX = nil,
    },
    pixel = {
      char = 'Anim/desert/CharBaked',
    },
  },
  night_forest = {
    -- 美术模板索引（本表只归 night_forest；每个实体独立模板槽位）：当前填默认地图 snow 的占位 ID，
    -- 美术交付本场景模板后逐个替换对应实体 ID 即可，不改代码
    templates = {
      Rect = 1073741852,
      Collider = 1073741865,
      SnowColumn = 100001,
      SnowGradient = 106096,
      RockArt = 1073741881,
      RampArt = 1073741886,
      CoinArt = 1073741889,
      SignArt = 1073741893,
      PenguinArt = 1073741999,
      TreeArtA = 1073742005,
      TreeArtB = 1073742007,
      -- 木屋模板（基线新增）：美术建好「木屋」客户端控件模板后填索引
      HouseArt = 1073742514,
      CloudArt = 1073744819, -- 云模板控件 ID（碰撞箱基准宽高运行时直接读模板根控件）
      -- 雪橇车占位模板（通用占位，四张地图先填同一个 ID）：美术交付后按地图替换各自 ID
      SledArt = 1073742066,
      RockFx1 = 1073744027,
      RockFx2 = 1073744118,
      RockFx3 = 1073744209,
      RockFx4 = 1073744300,
      RockFx5 = 1073744367,
      SignFx1 = 1073744027,
      SignFx2 = 1073744118,
      SignFx3 = 1073744209,
      SignFx4 = 1073744300,
      SignFx5 = 1073744367,
      -- 雪崩模板（全场 1 份，直挂 FrontRoot 最上层）
      AvalancheArt = 1073744816,
    },
    terrain = {
      colWidth = 8,
      boardWidth = 34,
      rimThickness = 140,
      iceMaxDist = 130,
      iceMaxGap = 4,
      iceDepth = 3200,
      iceMaxColumns = 48,
      iceColor = '27365AFF',
      snowColWidth = 8,
      snowWidthOverlap = 1.31,
      snowSink = 4,
      snowDepth = 420,
      snowColor = 'B7F5D8FF',
      rimColor = 'B7F5D8FF',
      protoWeights = { super_drop = 0.1, cruise = 0.22, crest_drop = 0.18, bowl = 0.32, shelf = 0.18 },
      slopeScale = 1,
      spawnBatch = 16,
      entitySpawnBatch = 8,
      viewSpawnBatch = 24,
      fitColBatch = 16,
      fitMinBatch = 10,
      fitMaxBatch = 120,
      fitBootBatch = 80,
      fitLeadRatio = 0.5,
      chunks = { 'TerrainChunk1', 'TerrainChunk2', 'TerrainChunk3', 'TerrainChunk4' },
      iceChunks = { 'IceChunk1', 'IceChunk2', 'IceChunk3', 'IceChunk4' },
      playerAnchorX = -0.25,
      surfaceOffset = 0,
      viewMarginLeft = 120,
      viewMarginRight = 120,
      runOriginX = nil,
    },
    pixel = {
      char = 'Anim/night_forest/CharBaked',
    },
  },
}

-- 旧字段别名：指向当前场景，原有调用点（WC.Templates / WC.Terrain）不用改
M.Templates = M.Scenes[M.ActiveScene].templates
M.Terrain = M.Scenes[M.ActiveScene].terrain
M.RectTemplate = M.Templates.Rect

-- ===== 镜头随离地高度缩放与上移（作用在 FrontRoot 容器自身）=====
M.Camera = {
  minScale = 0.56,    -- 最高空最小缩放（1.0 → 0.56，缩小拉远视野）
  maxOffsetY = 155,   -- 最高空 FrontRoot 最大上移像素（角色往画面上方走）
  altStart = 25,      -- 开始触发拉远的离地高度阈值（px，小颠簸不抖镜头）
  altFull = 420,      -- 达到最大拉远/上移的离地高度（px）
  zoomOutLerp = 5.5,  -- 飞高拉远插值速率（跟手）
  zoomInLerp = 3.2,   -- 下落回拉插值速率（柔和不突兀）
  homeOffsetX = 0.25, -- 开始页画面横向偏移（占画布宽比例：0.25 = 把左偏 25% 的角色和小屋移到屏幕正中）
  homePanTime = 1.2,  -- 开局镜头从居中位平滑移到滑行位（屏幕左起 25%）的时长（秒；越大越慢，0 = 瞬切）
}

-- ===== 物理与手感参数（速度向量 + 限幅转向 + 唯一惩罚函数，见 技术文档/角色运动与碰撞.md）=====
-- 速度只存一个向量 (vx, vy)：加速度只改它的长度不改方向，重力只改竖直分量。
-- 没有最低速度、没有速度阻尼、没有硬直计时、没有二值摔倒判定。
-- 没有硬性最高速度：*MaxSpeed* 系列都只是「超速回落阈值」，速度可以超过它，之后按回落速率降回。
M.Physics = {
  initVx = 360,             -- 开局初速（px/s）：一局开始时角色的水平速度
  gravity = -1650,          -- 重力加速度（px/s²，向下为负）：只改速度的竖直分量
  baseAccelX = 110,         -- 固有前进加速度（px/s²）：沿当前速度方向加长
  baseMaxSpeedX = 620,      -- 超速回落阈值（px/s）：只是「超过它才开始按回落速率下降」的坎，不是硬上限
  slopeBoost = 420,         -- 陡坡助推（px/s²）：按下坡倾角沿切线折算成额外前进加速度
  turnDegPerSec = 540,      -- 每秒最大转角（度/秒）：限幅转向步长上限，偏差大就转得久
  alignTolDeg = 6,          -- 「已对齐」角度门槛（度）：夹角小于它才算转正、才恢复加速
  overSpeedFallRate = 900,  -- 超速回落速率（px/s 每秒）：速度高于阈值时按此速率降回阈值，可以高于阈值
  landingInheritScale = 1,  -- 落地继承补正：把空中速度长度转成坡向速度的倍率
  penaltyOnLand = 1,        -- 落地惩罚幅度：强度 = (1-对齐度) × 该值；1 = 头着地直接归零
  penaltyOnRock = 0.55,     -- 撞石头固定惩罚强度：等效对齐度 0.45（姿态惩罚只属于落地）
  rockTopContactDeg = 45,   -- 踩顶判定角（度）：接触法线与石头顶面法线夹角 ≤ 该值 = 踩在石头上（石头照常炸、不减速）；改小 = 更严格
  rockBounceVx = 40,        -- 撞石头被坐骑挡伤瞬间的前冲速度（px/s）
  rockBounceVy = 260,       -- 撞石头被坐骑挡伤瞬间的上弹速度（px/s）
  wildSpeedRatio = 0.9,     -- 野生坐骑超速回落阈值 = 角色基础阈值 × 该系数
  jumpImpulseVy = 760,      -- 起跳瞬间的向上速度（px/s）：点按那一跳靠它
  jumpHoldAccel = 4000,     -- 按住跳跃第一帧额外向上的加速度（px/s²）：越大按得越猛、封顶越高
  jumpHoldDecay = 9000,     -- 该加速度每秒衰减多少（px/s² 每秒）：4000/9000≈0.44 秒归零 ⇒ 按住最多再高这么多
  landingBoostAccel = 1200, -- 落地后短时窗口内额外向前的加速度（px/s²）：与 overSpeedFallRate 同时生效，净变化 = 它 − overSpeedFallRate
  landingBoostTime = 0.2,   -- 落地奖励窗口时长（秒）：窗口结束后只剩超速回落
  jumpCooldown = 0.14,      -- 跳跃防连触冷却（秒）
  groundEnterTol = 10,      -- 进入着地的滞回容差（px）
  groundLeaveTol = 22,      -- 离开着地的滞回容差（px）
  rampNormalBoost = 520,    -- 跳台板面额外向上推升加速度（px/s²）
  rampLaunchVx = 110,       -- 滑离跳台末端时附带的小幅前冲速度（px/s）
  rampLaunchMinVy = 460,    -- 滑离跳台末端时的保底向上起飞速度（px/s）
  maxDt = 0.05,             -- 单帧最大步长钳制（防止切屏卡顿穿模）
}

-- ===== 坐骑层级表（位号从低位到高位排死，环境只取最靠前为 1 的最底层坐骑加成）=====
-- bitMask = 1 << (level - 1)
-- 挡伤顺序同样按 level 从小到大：雪橇车（1 层）先挡，再轮到企鹅（4 层）
M.Mounts = {
  -- 1=雪橇车（已实现）；预留 2=老鹰, 3=雪人；企鹅占第 4 位
  Sled = {
    bit = 1, -- 位掩码 1<<0
    level = 1,
    name = '雪橇车', -- 不配 action：骑乘时角色仍播本体动作，雪橇车外观由下方 visual 模板叠在角色脚下
    rideAccelX = 240, -- 角色骑乘雪橇车时提供的额外固有前进加速度（px/s²）
    rideMaxSpeedX = 900, -- 角色骑乘雪橇车时的超速回落阈值（px/s）：超过它才按回落速率下降，不是硬上限
    accelX = 240, -- 兼容旧键名（等同 rideAccelX）
    maxSpeedX = 900, -- 兼容旧键名（等同 rideMaxSpeedX）
    canBlockDamage = true, -- 能否替角色挡一次碰撞伤害（撞石头时按层级优先消耗）
    dashImpulseVx = 600, -- 骑上瞬间额外加的水平速度（px/s）：这就是「冲刺」的力度，策划改这一个数即可
    boxW = 124, -- 骑雪橇车时的角色碰撞箱宽（px），也是占位模板根尺寸宽
    boxH = 64, -- 骑雪橇车时的角色碰撞箱高（px），也是占位模板根尺寸高
    flipSpeedDeg = 260, -- 空中按住时的后空翻角速度（度/秒，逆时针）：低于人物本体 460
    visual = { kind = 'ctl', frames = { M.Templates.SledArt }, fps = 0, loop = false },
  },
  Penguin = {
    bit = 8, -- 位掩码 1<<3
    level = 4,
    name = '企鹅',
    action = 'char_penguin', -- 骑乘时播的动作名（对应当前场景角色数据 Anim/snow/CharBaked.lua 的 actions 键）
    rideAccelX = 180,        -- 角色骑乘企鹅时提供的额外固有前进加速度（px/s²）
    rideMaxSpeedX = 780,     -- 角色骑乘企鹅时的超速回落阈值（px/s）：超过它才按回落速率下降，不是硬上限
    accelX = 180,            -- 兼容旧键名（等同 rideAccelX）
    maxSpeedX = 780,         -- 兼容旧键名（等同 rideMaxSpeedX）
    canBlockDamage = true,   -- 能否替角色挡一次碰撞伤害（撞石头时按层级优先消耗）；新增坐骑默认 true
    dashImpulseVx = 700,     -- 骑上瞬间额外加的水平速度（px/s）：这就是「冲刺」的力度，策划改这一个数即可
    boxW = 92,               -- 骑企鹅时的角色碰撞箱宽（px）
    boxH = 68,               -- 骑企鹅时的角色碰撞箱高（px）
    flipSpeedDeg = 460,      -- 空中按住时的后空翻角速度（度/秒，逆时针）
  },
}

-- 角色基础外观与碰撞箱尺寸
M.Character = {
  action = 'char', -- 常态动作名（对应当前场景角色数据 Anim/snow/CharBaked.lua 的 actions 键）
  boxW = 72,
  boxH = 56,
  flipSpeedDeg = 460, -- 未骑坐骑时空中按住的后空翻角速度（度/秒，逆时针）；每个坐骑在 Mounts 里各自配置
}

-- ===== 奖励与分数倍率（唯一奖励函数只读这张表，策划改数值不用碰逻辑）=====
-- 距离分：每前进 distanceStepPx 像素加「distanceBasePoints × 当前倍率」，
-- 等价于每像素 (distanceBasePoints × 当前倍率) / distanceStepPx。
M.Reward = {
  distanceStepPx = 100,    -- 每前进多少像素结算一次距离分（公式里的 m）
  distanceBasePoints = 10, -- 每结算一次的基础分，再乘当前倍率
  initialMultiplier = 1,   -- 开局倍率
  maxMultiplier = 3,       -- 倍率上限
  multiplierStep = 0.5,    -- 每次特殊操作增加的倍率
  crashMultiplier = 1,     -- 倒地后回到的倍率：1 = 清掉额外叠加；要真回到 0 就改 0
  landingMinFlips = 1,     -- 落地至少转几圈才给翻滚落地奖励
  baseScores = {           -- 每种特殊操作的独立基础分（键名与奖励事件名一致）
    landing = 100,
    mount = 50,
    coin_group = 30,
    rock_safe = 20,
  },
}

-- 角色特效位掩码定义（本轮保留口子）
M.CharEffects = {
  BoostTrail = 1,
}

-- ===== 里程单位与里程碑（分数 / 路牌 / HUD 共用的唯一换算口）=====
M.Distance = {
  pxPerMeter = 10, -- 1 米 = 多少 px：改它 = 同时改路牌间距与里程速度，路牌池位数按它自动重算
}

-- 路牌里程点：头部固定点 + 尾段等差数列（一直往后每 tailStep 一个）
M.Miles = {
  head = { 100, 300, 500, 1000, 1500 },
  tailStart = 2000,
  tailStep = 1000,
}

-- 第 i 个里程点（i 从 1 开始，单调递增）
function M.MileAt(i)
  local head = M.Miles.head
  if i <= #head then return head[i] end
  return M.Miles.tailStart + (i - #head - 1) * M.Miles.tailStep
end

-- 第一个 >= meters 的里程点下标：从它开始往后枚举即可，不必逐个数
function M.FirstMileIndexAtOrAbove(meters)
  local head = M.Miles.head
  for i = 1, #head do
    if head[i] >= meters then return i end
  end
  local k = math.ceil((meters - M.Miles.tailStart) / M.Miles.tailStep)
  if k < 0 then k = 0 end
  return #head + 1 + k
end

-- ===== 里程碑缓坡窗口（路牌脚下的地形处理）=====
-- 路牌位置由里程定死、牌子世界竖直摆放：落在陡坡中途时，牌面离地高度不变而地面急降，看起来会「凸起」。
-- 这里在里程点附近把坡度平滑压向目标值：平台只盖住牌子本身，再往外缓慢接回原坡度（牌子允许站在平台边缘）。
-- 只压坡度、不改其它结构 ⇒ 仍然严格单调下降；坡度连续 ⇒ 以后用导数拟合的阴影不会看到硬折角。
M.Miles.FlatLevel = 1 -- 0 = 关闭；1 = 轻度（默认）；2 / 3 = 更宽更平（数字见下表）
M.Miles.FlatLevels = {
  -- coreHalfPx  = 平台半宽：里程点两侧这么宽内坡度压到 targetDeg（150px = 15 米，正好罩住 15 米宽的牌子）
  -- blendHalfPx = 过渡终点：从这里往外恢复原坡度；两者之间用平滑曲线过渡（两端导数为 0 ⇒ 坡度、曲率都连续）
  -- targetDeg   = 平台目标坡度：要低于地形天然最缓坡度（原型段最小值 4°），否则压平会把缓坡反而抬陡
  { coreHalfPx = 150, blendHalfPx = 800,  targetDeg = 3 }, -- 1 轻度（当前）
  { coreHalfPx = 300, blendHalfPx = 1050, targetDeg = 2 }, -- 2 中度
  { coreHalfPx = 450, blendHalfPx = 1200, targetDeg = 1 }, -- 3 重度
}

-- 实体管理器默认配置（单块容量 / 投放概率 / 跨块全局上限 / 间距 / 尺寸与占位配色）
-- 概率决定"这一段地形要不要出"，块池位决定"单块最多几个"，全局上限决定"同一时刻总共几个"。
-- ⚠️ 全局上限在回绕决策时**先到先得**：先回绕的块把它占满，后回绕的块这一轮就没份 ⇒
--    块与块之间疏密不均是设计，不是失误（实体跟着地形块生灭，详见 技术文档/渲染编排.md §八）。
--    想让某实体「每块必有」：全局上限设成 ≥ 块池位 × 块数（或干脆不写 = 不限），再用块池位限量。
-- ===== 全局渲染顺序表（建池顺序 = 绘制层序，从底到顶；只在开局跑一次）=====
-- 层号越小越先建、画在越下面；新增实体/层只改这张表，不动 FrontRoot 推进逻辑。
M.RenderLayers = {
  TREE = 1,       -- 树（未做，占位）
  SIGN = 2,       -- 路牌（在地形之下，立柱自然被雪遮住，不再用 behindTerrain / SetAsFirstSibling）
  RAMP = 3,       -- 跳台（紧随路牌吸取：路牌要显示在跳台之后）
  ICE = 4,        -- 冰层
  RIM = 5,        -- 雪缘
  BODY = 6,       -- 雪身（未做，占位）
  CLOUD = 7,      -- 云（天空平台：画在地形之上、金币和角色之下）
  COIN = 8,       -- 金币
  CHAR = 9,       -- 角色
  ROCK = 10,      -- 石头
  ROCK_FX = 11,   -- 碎石特效（块内一次性特效）
  SIGN_FX = 12,   -- 撞路牌特效（独立特效，块内一次性；与碎石共用模板占位但渲染层独立）
  MOUNT = 13,     -- 坐骑（动态实体，穿过石头和跳台）
  STRESS = 14,    -- 压测实体（仅压测存档用，平时无参与者自动跳过）
  HOUSE = 15,     -- 房子（纯背景，全场最前：坐骑也会穿过它，所以必须画在坐骑之上）
  AVALANCHE = 16, -- 雪崩（全场 1 份，直挂 FrontRoot 最上层，压在房子之上）
}
M.RenderLayerCount = 16

-- ===== 雪崩（全场 1 份，直挂 FrontRoot 最上层，推进逻辑只在环境主控内）=====
M.Avalanche = {
  renderLayer = M.RenderLayers.AVALANCHE,
  speed = 600,              -- 雪崩初始推进速度（px/s）：向右推进的起始速度
  accel = 12,               -- 雪崩推进加速度（px/s²）：滑行中每秒增加的速度，越大越紧迫
  startDistanceMeters = 80, -- 开局相对角色起点的初始落后距离（米）
  warnDistanceMeters = 60,  -- 雪崩警告出现距离（米）：雪崩离角色多少米以内显示警告图标
  pollInterval = 0.1,       -- 接近警告事件刷新间隔（秒）：避免每帧跨沙箱通知 UI
  catchOffsetPx = 0,        -- 吞没判定偏移（px）：正值更早判定追上，负值更宽容（对齐画面雪浪前沿用）
  width = 600,              -- 模板宽（px）
  height = 900,             -- 模板高（px）
  offsetY = 0,              -- 垂直偏移（px）：相对雪崩前沿地表高度 h(avalancheX) 的上下微调
}

M.Entities = {
  Ramp = {
    id = 'ramp',
    renderLayer = M.RenderLayers.RAMP,
    maxPerChunk = 3,
    globalMax = 3,     -- 跨全部地形块；回绕时先决策的块先占满，后决策的块本轮没份
    spawnChance = 1.0, -- 1.0 = 本块必出跳台；全场总数仍受 globalMax 限制（跨块先到先得）
    minSpacing = 1200, -- 跳台之间的最小中心距（px）：同一段内、以及相邻段块缝两侧都算（见 RampSlots 的三段窗口）
    width = 170,
    height = 34,
    tiltUpDeg = 24,   -- 相对地表的上扬倾角（度）
    maxSlopeDeg = 20, -- 陡坡阈值（度）：板面整块所在坡道下坡角超过它就不生成（24° 上扬 - 20° 坡 = 只剩 4° 世界仰角）
    rockMinGap = 700, -- 石头与跳台的最小中心距（px）：石头前、后都要留够，避免石头贴着跳台把金币生成搅乱
    signMinGap = 700, -- 路牌与跳台的最小中心距（px）：牌子前、后都要留够，块缝两侧也算（跳台在第三批避让）
    seed = 11,        -- 坐标哈希盐：改它 = 换一批跳台位置（石头避让会自动跟随，不用同步改）
    safeX = 300,      -- 出生点前多少 px 内不生成跳台（避免开局撞台）
    batch = 3,        -- 生成批次：跳台在第三批（能看见房子与石头/告示板的已决定表）
    -- 外观来源两态之一：控件帧（frames 一帧一个模板；单帧 = 静态模板）。见 技术文档/动画呈现.md 五。
    visual = { kind = 'ctl', frames = { M.Templates.RampArt }, fps = 0, loop = false },
  },
  Rock = {
    id = 'rock',
    renderLayer = M.RenderLayers.ROCK,
    maxPerChunk = 4,
    globalMax = 2,     -- 跨全部地形块：全场同时最多 2 块；回绕时先决策的块先占满，后决策的块本轮没份
    spawnChance = 0.8, -- 投放概率：本块有 80% 概率出石头（出几块再由生成函数按间距铺）
    minSpacing = 410,
    width = 64,
    height = 50,
    seed = 21,        -- 坐标哈希盐：改它 = 换一批石头位置
    safeX = 420,      -- 出生点前多少 px 内不生成石头
    rampNudge = 40,   -- 被跳台挤开后向右顺延的兜底偏移（px）
    sinkRatio = 0.45, -- 垂直摆放比例：0.5 = 中心贴地表，越小埋得越深
    visual = { kind = 'ctl', frames = { M.Templates.RockArt }, fps = 0, loop = false },
    fallDeg = -90,    -- 撞石头后角色的惩罚旋转角（度，相对当前朝向；逆时针为正）：负 = 顺时针向前扑倒，正 = 逆时针向后仰倒；转到这个角再自己转回坡向；0 / 不写 = 只减速不摔
  },
  -- 树：一个实体管理器注册两个池，每个树种一个池（各 maxPerChunk 个槽位，共 8 个）。
  -- 两个池共用同一套分层抖动生成函数；每个候选点用哈希决定进 A 池还是 B 池（各 50%）。
  -- 每棵树按坐标哈希在 scaleMin~scaleMax 间随机缩放（同一位置尺寸稳定）；
  -- 纵向位置同时按缩放补偿，保证树干底部埋深一致：offsetY = height*scale/2 - sinkPx ± floatPx。
  Tree = {
    idA = 'tree_a',
    idB = 'tree_b',
    renderLayer = M.RenderLayers.TREE,
    maxPerChunk = 4,  -- 每个池的槽位数：A 池 4 个、B 池 4 个，共 8 个
    countMin = 1,     -- 每块最少几个候选点
    countMax = 4,     -- 每块最多几个候选点：不能超过 maxPerChunk，否则某个池装不下
    maxSlopeDeg = 30, -- 陡坡阈值（度）：候选点及左右树宽边缘任一点超过它就不种
    width = 120,      -- 树模板根容器宽（px）：两个树模板都用这个尺寸
    height = 320,     -- 树模板根容器高（px）：缩放补偿与纵向浮动基准
    scaleMin = 0.75,  -- 随机缩放下限（视觉大小，不影响碰撞：树无碰撞）
    scaleMax = 1.15,  -- 随机缩放上限
    sinkPx = 80,      -- 基准埋深（px）：树根埋进雪里多少；必须大于 floatPx，保证最高的一棵也不露根
    floatPx = 40,     -- 上下浮动幅度（px）：相邻候选点交替上浮 / 下沉，形成一根高一根低
    seed = 31,        -- 坐标哈希盐：改它 = 换一批树位置 / 分流 / 大小
    visual = { kind = 'ctl', frames = { M.Templates.TreeArtA }, fps = 0, loop = false },
    visual2 = { kind = 'ctl', frames = { M.Templates.TreeArtB }, fps = 0, loop = false },
  },
  -- 云：只挡顶面的一次性支撑平台（不消耗、不隐藏）；外观模板根控件实际宽高即基准碰撞箱宽高（运行时从模板根读）。
  -- 整朵云落在同一块地形内、水平不旋转；长短靠横向拉伸；云底离覆盖范围内最高地面留 clearanceMin~Max 净空。
  Cloud = {
    id = 'cloud',
    renderLayer = M.RenderLayers.CLOUD,
    maxPerChunk = 2,         -- 单块最多 2 朵
    globalMax = 8,           -- = maxPerChunk × 4：4 块同时在场不互相抢名额
    spawnChance = 0.65,      -- 本块出云概率；出了再随机 1~2 朵
    countMin = 1,
    countMax = 2,
    stretchMin = 0.6,        -- 横向最短拉伸倍数（1 = 模板根控件原宽）
    stretchMax = 1.6,        -- 横向最长拉伸倍数
    clearanceMin = 140,      -- 云底面离其覆盖范围内最高地面的最小净空（px）
    clearanceMax = 300,      -- 最大净空（px）
    edgeMargin = 20,         -- 整朵云离本块左右边界的余量（px）：不跨块缝
    minGap = 60,             -- 同块云与云之间的最小水平间隔（px）
    safeX = 400,             -- 出生点前多少 px 内不生成云
    landMaxVy = 900,         -- 踩云最大下落竖直速度（px/s）：超过就穿过云
    landMaxTiltDeg = 30,     -- 踩云最大倾角（度）：角色朝向与云顶水平面夹角超过就穿过（头朝下必穿）
    upright = true,          -- 世界竖直摆放（云是水平平台，不贴坡旋转）
    sizeFromTemplate = true, -- 基准宽高直接读模板根控件实际宽高，不在配置里手填
    batch = 2,               -- 生成批次：第 2 批（云上金币在第 4 批读取云的已决定表）
    visual = { kind = 'ctl', frames = { M.Templates.CloudArt }, fps = 0, loop = false },
  },
  -- 金币：密度由 spawnChance / 每块组数 / 每组颗数 / 段间 60 米共同决定；
  -- 池位（maxPerChunk / globalMax）只是上限，不追求填满，也不参与密度计算。
  Coin = {
    renderLayer = M.RenderLayers.COIN,
    id = 'coin',
    maxPerChunk = 72,      -- 单块上限（只当上限，不追求填满；按 60 米段间距，一块通常只放得下 1–2 段）
    globalMax = 288,       -- = maxPerChunk × 4：4 块同时在场才不至于互相抢名额（详见渲染编排 §八）
    spawnChance = 0.85,    -- 本块要不要出金币：一次概率同时决定石头/跳台/贴地的组数，不再各抽一套
    groupsMin = 1,         -- 每块最少几组
    groupsMax = 3,         -- 每块最多几组
    countMin = 5,          -- 每组最少几颗（只用于贴地串；石头弧/跳台轨迹的颗数由几何长度 ÷ gap 算出）
    countMax = 10,         -- 每组最多几颗（同上）
    gap = 46,              -- 金币间距（px）：贴地串、石头弧、跳台轨迹共用这一个值，全部按它等距取样
    segmentGapMeters = 60, -- 段与段的最小间隔（米）：上一段最后一颗到下一段第一颗；× Distance.pxPerMeter = 600px
    obstacleMinCount = 7,  -- 石头弧/跳台轨迹的最少颗数：本组随机颗数不到它就补到它（实际 7–10 颗）
    arcClearRatio = 0.5,   -- 石头弧顶：箱顶沿坡面法线到弧顶金币的固定距离 = 半颗金币 × (1 + 该值)，只跟碰撞箱有关
    arcHalfWidth = 138,    -- 石头弧在平地上的半宽（px）：曲率 = 平地弧顶高度 ÷ 该值²，坡度与颗数都不影响曲率；多余金币沿坡面往左右延展
    approachMin = 1,       -- 跳台轨迹在台子前随机铺几颗（贴着雪面）：1–2 颗
    approachMax = 2,
    groundRatio = 0.5,     -- 垂直摆放比例：0.5 = 外观底面正好贴地，越大越悬空
    cloudChance = 0.5,     -- 每朵云出金币的概率：不中 = 整朵无金币；中了 = 按 gap 沿云顶整排铺满
    width = 22,
    height = 22,
    safeX = 260, -- 出生点前多少 px 内不生成金币
    batch = 4,   -- 生成批次：金币在第四批（能看见房子 / 石头 / 告示板 / 跳台 / 云的已决定表）
    visual = { kind = 'ctl', frames = { M.Templates.CoinArt }, fps = 0, loop = false },
  },
  Penguin = {
    id = 'penguin',
    renderLayer = M.RenderLayers.MOUNT,
    isDynamic = true,  -- 动态实体：直挂 FrontRoot 对象池，与角色共用物理步进，穿过所有固定实体
    maxActive = 4,     -- 同屏动态池容量（出左屏自动隐藏入池）
    globalMax = 1,     -- 全局上限：全场同时只算 1 份（角色正骑着的也算这一份 ⇒ 踩着企鹅时不再刷野生企鹅）
    mountBit = 8,      -- 被骑乘时角色坐骑位掩码里的那一位（供环境主控对账"站着的那份还在场"）
    minSpacing = 1050, -- 野生企鹅刷出基础间隔（px）
    maxSpacing = 1650, -- 野生企鹅刷出最大间隔（px）
    firstSpawnX = 620, -- 开局第一只野生企鹅刷出位置（方便开局即可追上骑乘）
    width = 66,
    height = 54,
    wild = {            -- 地图上未被骑乘时的自主运动参数：与角色完全同一套模型，只是加速度更小
      initExtraY = 0,   -- 刷出时的离地高度（px）：0 = 贴地刷出
      initVx = 170,     -- 刷出初速（px/s）
      accelX = 55,      -- 野生巡航固有加速度（px/s²）
      slopeBoost = 160, -- 野生下坡切线加速系数
      gravity = -1650,  -- 重力（飞行坐骑可设 0）
      -- 超速回落阈值不在这里配：运行期取 Physics.baseMaxSpeedX * Physics.wildSpeedRatio
    },
    visual = { kind = 'ctl', frames = { M.Templates.PenguinArt }, fps = 0, loop = false },
  },
  RockFx = {
    id = 'rock_fx',
    renderLayer = M.RenderLayers.ROCK_FX,
    maxPerChunk = 1, -- 一次性特效单块容量 = 1
    -- 总存活时长（秒）。契约：必须 ≥ (帧数−1) ÷ fps，否则末帧会被截断；
    -- 等于 帧数 ÷ fps 时刚好播完，大一点就是末帧静止保持。当前 5 帧 ÷ 15fps ≈ 0.333s，取 0.34。
    duration = 0.34,
    width = 96,
    height = 52,
    isEffect = true, -- 块内一次性特效：由 TerrainChunk 的 updateEffects 逐帧推进
    -- 控件帧序列：5 帧模板（一帧一个模板）
    visual = {
      kind = 'ctl',
      frames = {
        M.Templates.RockFx1, M.Templates.RockFx2, M.Templates.RockFx3, M.Templates.RockFx4, M.Templates.RockFx5 },
      fps = 15,
      loop = false
    },
  },
  -- 撞路牌一次性特效：与石头破碎是两套独立特效（独立 id / 管理器 / 模板槽位）。
  -- 当前 SignFx1..5 的模板索引借用石头那 5 个占位，美术交付后只替换场景表 templates 里的 SignFx1..5。
  SignFx = {
    id = 'signfx',
    renderLayer = M.RenderLayers.SIGN_FX,
    maxPerChunk = 1,
    duration = 0.34,
    width = 96,
    height = 52,
    isEffect = true,
    visual = {
      kind = 'ctl',
      frames = {
        M.Templates.SignFx1, M.Templates.SignFx2, M.Templates.SignFx3, M.Templates.SignFx4, M.Templates.SignFx5 },
      fps = 15,
      loop = false
    },
  },
  -- 里程路牌：位置由里程算（不吃概率 / 间距 / 哈希），撞一次只受击一次、牌子常驻
  Sign = {
    id = 'sign',
    renderLayer = M.RenderLayers.SIGN,
    width = 150,          -- 碰撞箱 = 牌面尺寸（立柱不参与碰撞）
    height = 64,
    centerHeight = 260,   -- 牌面中心离地高度（px）：牌面底边 98，高于角色/坐骑箱在任何坡度下的顶边（最坏约 91）⇒ 站地面永远从下方滑过
    textPath = 'Mileage', -- 模板里写里程数字的文本控件路径（相对模板根）
    -- 路牌常驻生成（不打概率）：模板索引来自 M.Templates.SignArt，美术未交付时真机开局会在 CtlBake 报错
    visual = { kind = 'ctl', frames = { M.Templates.SignArt }, fps = 0, loop = false },
  },
  -- 房子：纯背景（不挡角色也不挡坐骑，两者穿过去），画面最前（排在坐骑之后建池）；
  -- 碰撞只做一次性触发事件（撞上后按 sledChance 概率获得雪橇车，已持有雪橇车时不判定）。
  -- 控件不在地形块里：块容器在编辑器里排在角色/坐骑之下、层级改不了，
  -- 所以房子控件由 FrontRoot 的「前置静态池」直接建在 FrontRoot 下（见 渲染编排.md §一·五）。
  -- 生成方向：房子**最先决策**（第 1 批）—— 它先挑一块缓坡空地，后面的石头/跳台/金币再来躲开它；
  -- 树不参与这套隔离（房子与树不冲突，树可以长在房子旁边）。
  House = {
    id = 'house',
    renderLayer = M.RenderLayers.HOUSE,
    frontLayer = true,                                                                   -- 前置静态池：控件直属 FrontRoot，坐骑层之后建池 = 盖在坐骑与角色之上
    maxActive = 1,                                                                       -- 前置池槽位数（同屏最多几栋）
    maxPerChunk = 1,                                                                     -- 单块上限
    globalMax = 1,                                                                       -- 全场上限：同一时刻最多 1 栋
    spawnChance = 0.06,                                                                  -- 投放概率：本块 6% 概率尝试出房子（还要过缓坡 + 避开路牌两道关）
    clearRadius = 500,                                                                   -- 清净半径（px）：石头/跳台/金币都要离房子中心 ≥ 这个距离（房子第 1 批先决策，它们负责避让）
    maxSlopeDeg = 14,                                                                    -- 缓坡阈值（度）：房基任一点超过它就不出（与地形块的缓坡段口径一致）
    width = 420,                                                                         -- 模板根容器宽（px），也是房基采样宽度和碰撞箱宽
    height = 340,                                                                        -- 模板根容器高（px），也是碰撞箱高
    sinkPx = 60,                                                                         -- 埋深（px）：房子世界竖直摆放，靠下沉盖住 14° 坡上房基一头翘起的高度差（约 52px）
    safeX = 500,                                                                         -- 出生点前多少 px 内不生成房子
    seed = 41,                                                                           -- 坐标哈希盐：改它 = 换一批房子位置
    sledChance = 0.5,                                                                    -- 撞木屋掉落雪橇车的概率（0~1）：仅在当前没有雪橇车时掷一次
    visual = { kind = 'ctl', frames = { M.Templates.HouseArt }, fps = 0, loop = false }, -- 单帧控件模板（美术手动摆放；房子不做像素拟合）
  },
  -- 压力测试实体：同一份脚本可挂 N 个容器（各自容器名 Mgr_Stress1..N），用于测"最多同时承载多少种实体"。
  -- 它不走地形生成，只在每块地形上摆一个占位块，纯粹用来压"投放决策 + 生成函数"这条链的吞吐。
  Stress = {
    id = 'stress',
    renderLayer = M.RenderLayers.STRESS,
    maxPerChunk = 1,
    globalMax = 2,     -- 每种 stress 实体全场最多 2 份（压力测试里断言上限是否被正确限制）
    spawnChance = 0.6, -- 投放概率（用来同时测"概率是否生效、数量是否达 0"）
    minSpacing = 400,
    width = 56,
    height = 46,
    visual = { kind = 'ctl', frames = { M.Templates.RockArt }, fps = 0, loop = false }, -- 压测实体用石头控件模板
  },
}

-- ===== 调试开关 =====
M.Debug = {
  countVerbose = false, -- true = 每次占用/归还名额都打一行日志（压测时刷屏，平时关）
  countLogInterval = 2, -- 计数快照日志间隔（秒）
}

-- ===== 地形高度函数 h(x)：随机参数化样条原型段库 + Catmull-Rom 插值 =====
local STEP = 40
-- 缓坡窗口「只封顶不抬坡」的软过渡带（度）：坡度在目标值以上这么宽的区间内逐渐受封顶影响，
-- 两端导数为 0 ⇒ 缓坡段（起点弯入、天然 4° 缓段）原样保留，不会出现坡度折点。
local FLAT_GATE_DEG = 1

local PROTOS = {
  { 'super_drop', 1300, 1900, 0.28, {
    { 0.22, 8,  14 },
    { 0.56, 52, 58 },
    { 0.80, 48, 55 },
    { 1.00, 18, 24 },
  } },
  { 'cruise', 1100, 1700, 0.26, {
    { 0.30, 18, 25 },
    { 0.75, 20, 27 },
    { 1.00, 16, 22 },
  } },
  { 'crest_drop', 1200, 1800, 0.20, {
    { 0.28, 4,  9 },
    { 0.62, 46, 54 },
    { 0.85, 34, 42 },
    { 1.00, 16, 22 },
  } },
  { 'bowl', 1100, 1600, 0.14, {
    { 0.30, 36, 44 },
    { 0.68, 4,  9 },
    { 1.00, 18, 24 },
  } },
  { 'shelf', 750, 1200, 0.12, {
    { 0.25, 5,  10 },
    { 0.75, 6,  11 },
    { 1.00, 16, 22 },
  } },
}

-- 按当前场景取原型权重（场景表 terrain.protoWeights 五个键必须齐全；无兜底默认）
local protoWeightsCache, protoWeightSum = nil, nil
local function activeProtoWeights()
  if protoWeightsCache ~= nil then return protoWeightsCache, protoWeightSum end
  local w = M.Terrain.protoWeights
  if type(w) ~= 'table' then error('[WorldConfig] 当前场景缺少 terrain.protoWeights') end
  local out, sum = {}, 0
  for n = 1, #PROTOS do
    local name = PROTOS[n][1]
    local v = w[name]
    if type(v) ~= 'number' or v < 0 then
      error(string.format('[WorldConfig] 当前场景 terrain.protoWeights.%s 缺失或非法', name))
    end
    out[n] = v
    sum = sum + v
  end
  if sum <= 0 then error('[WorldConfig] 当前场景 terrain.protoWeights 总和必须大于 0') end
  protoWeightsCache, protoWeightSum = out, sum
  return out, sum
end

-- 滑动窗口环形缓存：固定容量覆盖约 40,000px（> 25 屏），超长局内存恒定不膨胀
local CTRL_CAP = 1024 -- 1024 * 40px = 40,960px 环形控制点缓存
local SEG_CAP = 48    -- 48 * ~1300px ≈ 62,400px 环形段落缓存

local ctrlRing = {}
local ctrlMinK, ctrlMaxK = 1, 1
local ctrlLastH = 0
ctrlRing[1] = 0

local segRing = {}
local segHead, segTail = 1, 0
local segEndX = 0
local segIdx = 0

local function resetTerrainCache()
  ctrlRing = {}
  ctrlRing[1] = 0
  ctrlMinK, ctrlMaxK = 1, 1
  ctrlLastH = 0
  segRing = {}
  segHead, segTail = 1, 0
  segEndX = 0
  segIdx = 0
end

local function frac(v)
  return v - math.floor(v)
end

-- 确定性坐标哈希（纯函数，全模块复用）
function M.Hash(x, salt)
  return frac(math.sin(x * 12.9898 + (salt or 1) * 78.233) * 43758.5453)
end

-- ===== 每局变化的实体摆放 =====
-- 地形高度必须每局一致（物理与碰撞都依赖它），所以 M.Hash 保持纯函数、不带随机性。
-- 实体摆放（树 / 石头 / 房子 / 跳台 / 金币…）要每局不同 ⇒ 用「局种子」混进 salt 里。
-- 局种子由环境容器在开局固定一次、死亡重载时换一次。
M.RunSeed = 0

-- ===== 开局固定布局（开始界面背后的首屏场景）=====
-- 开局使用固定种子，并显式指定首屏必须出现的小屋和树，保证开始界面加载完就固定看到这些布局；
-- 死亡重载时改用 NextRunSeed 随机种子，不再套用下面的显式摆放（只换种子，始终留在当前场景）。
M.Opening = {
  seed = 20261222,
  -- 小屋中心相对角色起点的水平偏移（px）：0 = 角色正好待在小屋里；正数往右、负数往左。
  -- 角色起点 = 画布宽 × playerAnchorX（1600 宽时是世界 x = -400，即屏幕左起 25% 处）。
  houseOffsetX = 0,
  trees = {
    { x = -680, kind = 'A', scale = 0.95, float = 18 },
    { x = -140, kind = 'B', scale = 1.05, float = -22 },
    { x = 60,   kind = 'A', scale = 0.88, float = 20 },
    { x = 220,  kind = 'B', scale = 1.02, float = -18 },
    { x = 560,  kind = 'A', scale = 0.92, float = 16 },
    { x = 740,  kind = 'B', scale = 1.08, float = -20 },
  },
}
-- 是否启用开局固定小屋 / 树摆放（与局种子解耦：死亡重载换随机种子时仍保留开局小屋）
M.OpeningLayout = true

-- 切换当前场景并原地刷新全局别名与实体模板帧索引（各脚本独立沙箱各自调一次）
function M.SetScene(sceneName)
  local sc = M.Scenes[sceneName]
  if sc == nil then error('[WorldConfig] 场景不存在: ' .. tostring(sceneName)) end
  local prevOrigin = M.Terrain and M.Terrain.runOriginX or nil
  M.ActiveScene = sceneName
  M.Templates = sc.templates
  M.Terrain = sc.terrain
  if prevOrigin ~= nil and M.Terrain.runOriginX == nil then
    M.Terrain.runOriginX = prevOrigin
  end
  M.RectTemplate = sc.templates.Rect
  protoWeightsCache, protoWeightSum = nil, nil
  resetTerrainCache()
  local tpl = sc.templates
  M.Entities.Ramp.visual.frames[1] = tpl.RampArt
  M.Entities.Rock.visual.frames[1] = tpl.RockArt
  M.Entities.Tree.visual.frames[1] = tpl.TreeArtA
  M.Entities.Tree.visual2.frames[1] = tpl.TreeArtB
  M.Entities.Coin.visual.frames[1] = tpl.CoinArt
  M.Entities.Penguin.visual.frames[1] = tpl.PenguinArt
  M.Entities.Sign.visual.frames[1] = tpl.SignArt
  M.Entities.House.visual.frames[1] = tpl.HouseArt
  M.Entities.Cloud.visual.frames[1] = tpl.CloudArt
  M.Mounts.Sled.visual.frames[1] = tpl.SledArt
  M.Entities.RockFx.visual.frames = { tpl.RockFx1, tpl.RockFx2, tpl.RockFx3, tpl.RockFx4, tpl.RockFx5 }
  M.Entities.SignFx.visual.frames = { tpl.SignFx1, tpl.SignFx2, tpl.SignFx3, tpl.SignFx4, tpl.SignFx5 }
end

-- 开局固定种子（只设置种子，不切换 ActiveScene）
function M.UseOpeningSeed()
  M.RunSeed = M.Opening.seed
  M.OpeningLayout = true
  resetTerrainCache()
  return M.RunSeed
end

-- 当前是否处于开局固定布局（与种子解耦：死亡重载换随机种子时首屏仍可保留小屋与树）
function M.IsOpeningLayout()
  return M.OpeningLayout == true
end

-- 开局固定树的摆放清单（纯函数；按块区间与 A/B 池过滤，位置与缩放来自 M.Opening.trees）
function M.OpeningTreeSlots(x0, x1, isA)
  local E = M.Entities.Tree
  local out = {}
  for i = 1, #M.Opening.trees do
    local t = M.Opening.trees[i]
    if t.x >= x0 and t.x < x1 and ((t.kind == 'A') == (isA == true)) then
      out[#out + 1] = {
        worldX = t.x,
        offsetY = E.height * t.scale * 0.5 - E.sinkPx + t.float,
        scale = t.scale,
      }
    end
  end
  return out
end

-- 换一个局种子：每开一局调一次。只用时间不够（同一时刻重开会一样），
-- 所以叠加一个自增计数，保证每次都不同。
-- 换种子必须同时清地形缓存：段落的原型选择吃局种子，旧缓存是按旧种子算的。
local seedCounter = 0
function M.NextRunSeed()
  seedCounter = seedCounter + 1
  M.RunSeed = seedCounter * 1000 + math.floor((os.clock() % 1) * 1000)
  resetTerrainCache()
  return M.RunSeed
end

-- 同步局种子（供地形块与各实体管理器沙箱接收 FrontRoot 广播的同一局种子；可选同时切场景）
function M.SetRunSeed(seed, sceneName)
  if sceneName ~= nil and sceneName ~= M.ActiveScene then
    M.SetScene(sceneName)
  end
  M.RunSeed = seed
  resetTerrainCache()
end

-- 带局种子的哈希：只给「每局应当不同的实体摆放」用，地形高度仍用 M.Hash。
function M.RunHash(x, salt)
  return M.Hash(x, (salt or 1) + M.RunSeed * 0.0173)
end

-- 陡坡过滤：整块板面按 20px 采样取最大下坡角，超过 Ramp.maxSlopeDeg 的候选直接不产出
-- （板面在世界里的上扬角 = tiltUpDeg - 坡角，再陡就变成下坡板）。石头避让因此自动跟随，不用另写一套。
local function rampSlopeOk(x, halfW, maxSlopeDeg)
  local n = math.ceil(halfW * 2 / 20)
  for i = 0, n do
    local wx = x - halfW + (halfW * 2) * i / n
    if M.SlopeDegAt(wx) > maxSlopeDeg then return false end
  end
  return true
end

-- 某一段地形上的「原始」跳台候选（未做跨块缝的最小间距过滤）
local function rampSlotsRaw(x0, x1)
  local E = M.Entities.Ramp
  local out = {}
  -- 跳台是实体摆放：每局要不一样，所以用带局种子的 RunHash（地形高度仍用 M.Hash）。
  if M.RunHash(x0, E.seed + 5) > E.spawnChance then return out end
  local count = 1 + math.floor(M.RunHash(x0, E.seed + 6) * E.maxPerChunk)
  local halfW = E.width * 0.5
  local x = math.max(x0, E.safeX) + halfW + M.RunHash(x0, E.seed + 1) * E.minSpacing * 0.5
  for _ = 1, count do
    if x > x1 - halfW then break end
    if rampSlopeOk(x, halfW, E.maxSlopeDeg) then out[#out + 1] = x end
    x = x + E.minSpacing
  end
  return out
end

-- 某段地形上跳台的 X 坐标清单（纯函数）。
-- 跳台管理器自产、石头管理器避让都调用这一份 ⇒ 位置计算只有一处，不会漂移。
-- 最小间距跨块缝也严格：把左/中/右三段候选合起来按 x 排序，左边先占，右边的必须离它 ≥ minSpacing
-- 才留下 ⇒ 缝两侧的那一对里只有左边那个会生成，两边各算一次结果也一致（右边的块看到左边那个是邻居）。
function M.RampSlots(x0, x1)
  local E = M.Entities.Ramp
  local w = x1 - x0
  local xs = {}
  local windows = { { x0 - w, x0 }, { x0, x1 }, { x1, x1 + w } }
  for k = 1, #windows do
    local s = rampSlotsRaw(windows[k][1], windows[k][2])
    for i = 1, #s do xs[#xs + 1] = s[i] end
  end
  table.sort(xs)

  local out, last = {}, nil
  for i = 1, #xs do
    local x = xs[i]
    if last == nil or x - last >= E.minSpacing then
      last = x
      if x >= x0 and x <= x1 then out[#out + 1] = x end
    end
  end
  return out
end

-- 某段地形上的里程路牌位置（纯函数）：只由里程表 + 跑图起点决定，不吃概率、不吃坐标哈希。
-- 牌子含立柱约 ±(width/2)：「块只负责自己范围内的遮挡」，压在块边界上的牌子必须整块留在本块里，
-- 所以夹紧到本块内侧；区间判定仍用里程原值（半开区间 ⇒ 边界上的牌子只归一个块）。
-- 跳台管理器避让路牌也调这一份（含相邻两段），两处不会漂移。
function M.SignSlots(x0, x1, originX)
  local E = M.Entities.Sign
  local PX = M.Distance.pxPerMeter
  local margin = E.width * 0.5 + 5
  local out = {}
  local i = M.FirstMileIndexAtOrAbove((x0 - originX) / PX)
  while true do
    local mile = M.MileAt(i)
    local worldX = originX + mile * PX
    if worldX >= x1 then break end
    if worldX < x0 + margin then worldX = x0 + margin end
    if worldX > x1 - margin then worldX = x1 - margin end
    out[#out + 1] = { worldX = worldX, mile = mile }
    i = i + 1
  end
  return out
end

-- 某段地形上的房子位置（纯函数）：概率闸门 + 缓坡 + 避让路牌，全部由坐标哈希与地形决定。
-- 房子管理器自产、石头 / 跳台 / 金币避让它都调用这一份 ⇒ 位置计算只有一处，不会漂移。
-- 为什么必须做成纯函数：房子由某个块决策，但相邻块后几批的实体也要躲开它，
-- 而块的「已决定表」看不到邻块 —— 邻块按同一函数算出同一个位置即可（与 RampSlots 同一套思路）。
local function houseSlotRaw(x0, x1, originX)
  local E = M.Entities.House
  if M.RunHash(x0, E.seed + 5) > E.spawnChance then return nil end -- 这一段地形不出房子（本来就很稀有）；房子是实体摆放，每局要不同

  local halfW = E.width * 0.5
  local lo = math.max(x0, E.safeX) + halfW
  local hi = x1 - halfW
  if hi <= lo then return nil end

  -- 路牌不会给房子挪位置 ⇒ 房子自己躲开它（左/中/右三段一起算，块缝两侧也不会挨着）
  local w = x1 - x0
  local signs = {}
  if M.Entities.Sign.visual ~= nil then
    local windows = { { x0 - w, x0 }, { x0, x1 }, { x1, x1 + w } }
    for k = 1, #windows do
      local s = M.SignSlots(windows[k][1], windows[k][2], originX)
      for i = 1, #s do signs[#signs + 1] = s[i].worldX end
    end
  end

  -- 候选中心每 40px 一个；房基整块（宽度内每 30px 取样）都要 ≤ maxSlopeDeg（缓坡），且离路牌 ≥ clearRadius。
  -- 多个合法点时取「离路牌最远」的那个（确定性，不看 math.random）。
  local step = 40
  local n = math.floor((hi - lo) / step)
  local best, bestDist = nil, -1
  for k = 0, n do
    local x = lo + k * step
    local d = 1e18
    for i = 1, #signs do
      local dd = math.abs(signs[i] - x)
      if dd < d then d = dd end
    end
    if d >= E.clearRadius then
      local ok = true
      local m = math.ceil(E.width / 30)
      for i = 0, m do
        if M.SlopeDegAt(x - halfW + E.width * (i / m)) > E.maxSlopeDeg then
          ok = false
          break
        end
      end
      if ok and d > bestDist then best, bestDist = x, d end
    end
  end
  return best
end

-- 某段地形上房子的 X 坐标清单（0 或 1 个；全场上限由环境黑板管，这里只回答"本段地形允许在哪"）
function M.HouseSlots(x0, x1, originX)
  if M.IsOpeningLayout() then
    local hx = M.Terrain.runOriginX + M.Opening.houseOffsetX
    if hx >= x0 and hx < x1 then return { hx } end
  end
  local x = houseSlotRaw(x0, x1, originX or M.Terrain.runOriginX)
  return x ~= nil and { x } or {}
end

-- [a, b] 附近所有房子（纯函数）：把覆盖这段区间的每个地形块各算一遍 HouseSlots。
-- 为什么不能把 [a,b] 直接当一段传给 HouseSlots：房子的位置由「它所属的那个块」决定（概率哈希也按块号取），
-- 邻块必须按同样的块划分重算同一个位置，否则避让会漏掉缝对面的房子。
-- 块宽从跑图起点反推（originX = 块宽 × playerAnchorX），各脚本 SetRunOrigin 之后即可用。
function M.HouseXsNear(a, b, originX)
  local chunkW = M.Terrain.runOriginX / M.Terrain.playerAnchorX
  local out = {}
  for i = math.floor(a / chunkW), math.floor(b / chunkW) do
    local xs = M.HouseSlots(i * chunkW, (i + 1) * chunkW, originX)
    for k = 1, #xs do out[#out + 1] = xs[k] end
  end
  return out
end

-- 开头缓坡段：起点往里 300 米内强制用缓原型（存档与测试都依赖这一条）。
-- PROTOS 里最缓的是 shelf（5~11° 全程，末段才抬到 16~22°）。
local FIRST_SEG_PROTO = 'shelf'
local FIRST_FLAT_METERS = 300

local function protoByName(name)
  for n = 1, #PROTOS do
    if PROTOS[n][1] == name then return PROTOS[n] end
  end
  error('[WorldConfig] 原型名不存在: ' .. tostring(name))
end

-- 段起点 segX 是否落在「起点往里 N 米」的开头区内（按坐标判断：段长随机，按段数算不准）
local function inFirstFlatZone(segX)
  local origin = M.Terrain.runOriginX
  if origin == nil then return false end
  return segX < origin + FIRST_FLAT_METERS * M.Distance.pxPerMeter
end

local function pickProto(r, prevName, firstFlat)
  -- 开头区强制用缓原型：不受局种子影响，保证每局开头 300 米都是缓坡。
  if firstFlat then return protoByName(FIRST_SEG_PROTO) end
  local weights, wSum = activeProtoWeights()
  for n = 1, #PROTOS do
    if PROTOS[n][1] == prevName then
      wSum = wSum - weights[n]
      break
    end
  end
  local acc = 0
  local last = PROTOS[1]
  for n = 1, #PROTOS do
    local p = PROTOS[n]
    if p[1] ~= prevName then
      last = p
      acc = acc + weights[n] / wSum
      if r < acc then return p end
    end
  end
  return last
end

local function getSeg(idx)
  return segRing[((idx - 1) % SEG_CAP) + 1]
end

local function ensureSeg(x)
  -- 若发生重开一局（查询的 x 远早于环形窗口最旧段落），直接复位缓存从起点重算
  if segTail >= segHead then
    local oldest = getSeg(segHead)
    if oldest ~= nil and x < oldest.x0 then
      resetTerrainCache()
    end
  end
  while segEndX <= x do
    segIdx = segIdx + 1
    local i = segIdx
    local prevSeg = segTail >= segHead and getSeg(segTail) or nil
    local prevDeg = prevSeg and prevSeg.ds[#prevSeg.ds] or 0
    -- 原型选择用带局种子的 RunHash：每局段落顺序不同（地形要每局随机）。
    -- 开头 300 米内强制缓原型，由 pickProto 内部处理（不受局种子影响）。
    local proto = pickProto(M.RunHash(i, 1), prevSeg and prevSeg.k or '', inFirstFlatZone(segEndX))
    local slopeScale = M.Terrain.slopeScale
    if type(slopeScale) ~= 'number' or slopeScale <= 0 then
      error('[WorldConfig] 当前场景 terrain.slopeScale 缺失或非法')
    end
    local L = proto[2] + M.Hash(i, 2) * (proto[3] - proto[2])
    local pts = proto[5]
    local ts = { 0 }
    local ds = { prevDeg }
    for m = 1, #pts do
      ts[m + 1] = pts[m][1]
      ds[m + 1] = (pts[m][2] + M.Hash(i, 10 + m) * (pts[m][3] - pts[m][2])) * slopeScale
    end
    segTail = i
    segRing[((i - 1) % SEG_CAP) + 1] = { x0 = segEndX, L = L, k = proto[1], ts = ts, ds = ds }
    if segTail - segHead + 1 > SEG_CAP then
      segHead = segTail - SEG_CAP + 1
    end
    segEndX = segEndX + L
  end
end

-- 二分查找（O(log N)）：无论当前缓存多少段，或重开后回查起点，均最多 ~6 次比较直接命中
local function segAt(x)
  ensureSeg(x)
  local lo, hi = segHead, segTail
  local ans = lo
  while lo <= hi do
    local mid = math.floor((lo + hi) * 0.5)
    local sg = getSeg(mid)
    if sg.x0 <= x then
      ans = mid
      lo = mid + 1
    else
      hi = mid - 1
    end
  end
  return getSeg(ans)
end

-- 里程点缓坡窗口的压平程度：0 = 完全用原坡度，1 = 完全压到目标坡度（平台中心）。
-- 窗口中心 = 路牌世界 x = 起点 + 里程 × pxPerMeter；里程点改密导致窗口重叠时，取压得最狠的那一个。
local function flattenWeightAt(x)
  local level = M.Miles.FlatLevel
  if level == nil or level <= 0 then return 0 end
  local cfg = M.Miles.FlatLevels[level]
  local core, blend = cfg.coreHalfPx, cfg.blendHalfPx
  local PX = M.Distance.pxPerMeter
  local origin = M.Terrain.runOriginX
  local i = M.FirstMileIndexAtOrAbove((x - origin) / PX)
  local best = 0
  for j = i - 1, i do -- 最近的里程点只可能是 i-1 或 i（head 是固定点，尾段等差）
    if j >= 1 then
      local d = math.abs(x - (origin + M.MileAt(j) * PX))
      if d < blend then
        local w
        if d <= core then
          w = 1
        else
          local u = (d - core) / (blend - core)
          w = 1 - u * u * (3 - 2 * u) -- 平滑过渡：两端导数为 0 ⇒ 坡度与曲率都连续
        end
        if w > best then best = w end
      end
    end
  end
  return best
end

-- 查询 x 处地表下坡角（度，正值 = 向下倾斜，0 = 水平）
function M.SlopeDegAt(x)
  if x <= 0 then return 0 end
  local sg = segAt(x)
  local t = (x - sg.x0) / sg.L
  local deg
  if t <= 0 then
    deg = sg.ds[1]
  else
    local ts, ds = sg.ts, sg.ds
    deg = ds[#ds]
    for m = 1, #ts - 1 do
      if t <= ts[m + 1] then
        local u = (t - ts[m]) / (ts[m + 1] - ts[m])
        local su = u * u * (3 - 2 * u)
        deg = ds[m] + (ds[m + 1] - ds[m]) * su
        break
      end
    end
  end
  local w = flattenWeightAt(x)
  if w > 0 then
    local target = M.Miles.FlatLevels[M.Miles.FlatLevel].targetDeg
    -- 只封顶、不抬坡：本来就比目标缓的坡段原样保留（起点弯入段 / 天然 4° 缓段），避免反被压陡。
    -- u 在 0~1 之间用 smoothstep 软过渡（两端导数为 0）⇒ 封顶的起止都不留折点。
    local u = (deg - target) / FLAT_GATE_DEG
    if u > 0 then
      if u > 1 then u = 1 end
      deg = deg + (target - deg) * (w * u * u * (3 - 2 * u))
    end
  end
  return deg
end

-- 查询 x 处地表切线斜率 dh/dx（<= 0）
function M.SlopeAt(x)
  return -math.tan(math.rad(M.SlopeDegAt(x)))
end

-- 查询 x 处地表法线单位向量（向上偏右）
function M.SurfaceNormalAt(x)
  local rad = math.rad(M.SlopeDegAt(x))
  return math.sin(rad), math.cos(rad)
end

local function pushPoint()
  local i = ctrlMaxK
  local rad = math.rad(M.SlopeDegAt((i - 1) * STEP + STEP * 0.5))
  local nextH = ctrlLastH - math.tan(rad) * STEP
  ctrlMaxK = i + 1
  ctrlLastH = nextH
  ctrlRing[((ctrlMaxK - 1) % CTRL_CAP) + 1] = nextH
  if ctrlMaxK - ctrlMinK + 1 > CTRL_CAP then
    ctrlMinK = ctrlMaxK - CTRL_CAP + 1
  end
end

local function ensureCtrl(minNeeded, maxNeeded)
  -- 重开一局或回查窗口外旧控制点时自动复位从头推进
  if minNeeded < ctrlMinK then
    resetTerrainCache()
  end
  while ctrlMaxK < maxNeeded do
    pushPoint()
  end
end

local function getCtrl(k)
  return ctrlRing[((k - 1) % CTRL_CAP) + 1]
end

-- 重置地形缓存（供重开一局显式调用，避免跨局残留旧窗口）
function M.ResetTerrainCache()
  resetTerrainCache()
end

-- 设置跑图起点世界 x（= 画布宽 × playerAnchorX）。里程缓坡窗口与里程路牌共用它 ⇒ 两边必须同值。
-- 每个会查地形的脚本都在 OnInit 里调一次；值变了就复位地形缓存（同一值重复设置是空操作）。
function M.SetRunOrigin(originX)
  if M.Terrain.runOriginX == originX then return end
  M.Terrain.runOriginX = originX
  resetTerrainCache()
end

-- 查询 x 处世界绝对高度 h(x)（向下为负；x <= 0 恒为 0）
function M.HeightAt(x)
  if x <= 0 then return 0 end
  local fi = x / STEP
  local n = math.floor(fi)
  local t = fi - n
  local k = n + 1
  local k0 = k > 1 and k - 1 or 1
  ensureCtrl(k0, k + 2)
  local p0 = getCtrl(k0)
  local p1 = getCtrl(k)
  local p2 = getCtrl(k + 1)
  local p3 = getCtrl(k + 2)
  local t2 = t * t
  local t3 = t2 * t
  return 0.5 * (2 * p1 + (-p0 + p2) * t
    + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2
    + (-p0 + 3 * p1 - 3 * p2 + p3) * t3)
end

-- 根据坐骑位掩码取最靠前（最低位）坐骑配置
-- 按 level 从小到大遍历整张坐骑表：新增坐骑只写配置，不用改这段代码
function M.GetBottomMount(mountMask)
  if mountMask == 0 then return nil end
  local best, bestLevel = nil, 1e9
  for _, m in pairs(M.Mounts) do
    if m.level and m.level < bestLevel
        and (mountMask % (m.bit * 2)) >= m.bit then
      best, bestLevel = m, m.level
    end
  end
  return best
end

-- 按坐骑位号取配置（拾取时角色只知道「骑上的是哪一位」，用它查这只坐骑的冲刺力度等参数）
function M.GetMountByBit(bit)
  for _, m in pairs(M.Mounts) do
    if m.bit == bit then return m end
  end
  return nil
end

-- 根据坐骑位掩码取最靠前（最低位）能挡伤的坐骑配置（撞石头时优先消耗它）
-- 由配置的 canBlockDamage 决定，新增坐骑不用改这里的代码。
function M.GetBlockingMount(mountMask)
  if mountMask == 0 then return nil end
  local best, bestLevel = nil, 1e9
  for _, m in pairs(M.Mounts) do
    if m.canBlockDamage and m.level and m.level < bestLevel
        and (mountMask % (m.bit * 2)) >= m.bit then
      best, bestLevel = m, m.level
    end
  end
  return best
end

-- ===== 共用 2D SAT 碰撞数学工具（TerrainChunk 与 FrontRoot 共用，零重复）=====

local function projRange(p, nx, ny)
  local d = p[1] * nx + p[2] * ny
  local mn, mx = d, d
  for i = 3, 8, 2 do
    d = p[i] * nx + p[i + 1] * ny
    if d < mn then mn = d elseif d > mx then mx = d end
  end
  return mn, mx
end

-- 标准 2D SAT：两凸四边形（平铺 8 个数 {x1,y1,...,x4,y4}）是否相交
function M.SatHit(a, b)
  for k = 1, 2 do
    local p = k == 1 and a or b
    for i = 1, 7, 2 do
      local j = i + 2
      if j > 8 then j = 1 end
      local nx = -(p[j + 1] - p[i + 1])
      local ny = p[j] - p[i]
      if nx ~= 0 or ny ~= 0 then
        local a1, a2 = projRange(a, nx, ny)
        local b1, b2 = projRange(b, nx, ny)
        if a2 < b1 or b2 < a1 then return false end
      end
    end
  end
  return true
end

-- 最小穿透法线：返回「把 a 从 b 推开的单位法线 + 穿透深度」；两矩形分离时返回 nil。
-- 与 SatHit 的差别：分离轴**先归一化再比穿透深度**（SatHit 只比投影符号，不归一化）。
-- 仅在一次性的实体命中时调用（石头踩顶判定），每帧的布尔 SAT 热路径不用它。
function M.SatNormal(a, b)
  local acx = (a[1] + a[3] + a[5] + a[7]) * 0.25
  local acy = (a[2] + a[4] + a[6] + a[8]) * 0.25
  local bcx = (b[1] + b[3] + b[5] + b[7]) * 0.25
  local bcy = (b[2] + b[4] + b[6] + b[8]) * 0.25
  local bestDepth, bestNx, bestNy = math.huge, 0, 1
  for k = 1, 2 do
    local p = k == 1 and a or b
    for i = 1, 7, 2 do
      local j = i + 2
      if j > 8 then j = 1 end
      local nx = -(p[j + 1] - p[i + 1])
      local ny = p[j] - p[i]
      local len = math.sqrt(nx * nx + ny * ny)
      if len > 1e-9 then
        nx, ny = nx / len, ny / len
        local a1, a2 = projRange(a, nx, ny)
        local b1, b2 = projRange(b, nx, ny)
        local depth = math.min(a2, b2) - math.max(a1, b1)
        -- 与 SatHit 用同一个判据（严格分离才算没撞）：恰好相切时 SatHit 判「撞上」，这里也必须给得出法线
        if a2 < b1 or b2 < a1 then return nil end
        if depth < bestDepth then
          bestDepth = depth
          if nx * (acx - bcx) + ny * (acy - bcy) < 0 then nx, ny = -nx, -ny end -- 法线由 b 指向 a
          bestNx, bestNy = nx, ny
        end
      end
    end
  end
  return bestNx, bestNy, bestDepth
end

-- 构建旋转矩形 OBB 的 4 顶点平铺表（逆时针为正，y 向上）
function M.BuildOBB(cx, cy, halfW, halfH, rotDeg)
  local rad = math.rad(rotDeg)
  local co, si = math.cos(rad), math.sin(rad)
  return {
    cx - halfW * co + halfH * si, cy - halfW * si - halfH * co,
    cx + halfW * co + halfH * si, cy + halfW * si - halfH * co,
    cx + halfW * co - halfH * si, cy + halfW * si + halfH * co,
    cx - halfW * co - halfH * si, cy - halfW * si + halfH * co,
  }, co, si
end

-- 在控件上按脚本文件路径取脚本句柄（路径不带 .lua）。
-- 真机 GetScriptByPath 取不到（返回 nil），已验证可用的只有 GetScripts + 句柄 path 匹配。
function M.GetScript(control, path)
  local scripts = control:GetScripts()
  for i = 1, #scripts do
    if scripts[i].path == path then return scripts[i] end
  end
  return nil
end

return M

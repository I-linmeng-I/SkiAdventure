-- UI 配置表：所有界面 / 按钮的控件模板索引集中放在这里，逻辑代码只读表，不写死数字。
-- 掩码顺序 = 每个界面 Buttons 表的顺序：第 i 项就是掩码第 i 位，button 字段是按钮名。
-- 按钮名 = 界面控件模板里的子控件名（ButtonRouter 用 GetChild(名字) 去找）。
-- 模板索引由编辑器建好控件模板后填进来，填 0 表示未填（初始化会报错）。

local M = {}

-- 界面控件模板索引：界面根模板，运行期用 InstantiateClientUIControl 实例化，
-- 销毁时销毁这个实例（= 销毁整个界面的根容器，连同下面所有控件）。
-- 美术交付约定（只换模板索引 / 控件皮肤，不改逻辑脚本）：
--   ScreenHome 内容根：透明或留出中间地图可视区（游戏场景直接画在 UI 后面）；
--     必须保留名为 StartButton 的光标检测区按钮（点击开始）和 SwitchMapButton（一键切地图）；
--     点画面其余任意位置开局由全屏遮罩 UIMask 接管，美术不需要额外摆全屏点击区；
--     标题 / 装饰控件可自由增删（例如 Title），不接逻辑，不参与按钮掩码。
--   ScreenLoader 内容根：加载覆盖层（初始加载与死亡重载共用）；退出动画接口见 ScreenLoader.lua
--     的 OnOpen / OnReady，动画播完由脚本通知 UIRoot 销毁本次内容根。
M.Templates = {
  ScreenHome = 1073744836,       -- 开始页界面模板（美术接口：StartButton + 可选标题装饰）
  ScreenShop = 1073744742,       -- 商店页界面模板
  ScreenHUD = 1073744846,        -- HUD 界面模板
  ScreenPause = 1073744742,      -- 暂停页界面模板
  ScreenSettings = 1073744742,   -- 设置页界面模板
  ScreenLoader = 1073744742,     -- 全局加载层界面模板（初始加载 / 死亡重载共用）
}

-- 五个界面 + 加载层。字段含义：
--   script       挂在这个宿主容器上的脚本（界面脚本，负责生命周期）
--   template     取 M.Templates[名字]（界面根控件模板索引）
--   kind         primary 主界面 / modal 次级菜单 / overlay 加载层
--   blocksGameInput  该界面在最上层时是否用遮罩挡住游戏输入
--   Buttons      按钮表：顺序 = 掩码位顺序，每项 { name = 按钮名, template = 按钮控件模板索引 }
M.Screens = {
  ScreenHome = {
    script = 'UIScreens/ScreenHome',
    kind = 'primary',
    blocksGameInput = true,
    -- 开始页点击「开始按钮」或「画面任意位置（全屏遮罩）」都走 start 意图；模板必须保留 StartButton。
    Buttons = {
      { name = 'StartButton', template = 0 },
      { name = 'SwitchMapButton', template = 0 },
    },
  },
  ScreenShop = {
    script = 'UIScreens/ScreenShop',
    kind = 'primary',
    blocksGameInput = true,
    Buttons = {
      { name = 'BackButton', template = 0 },
    },
  },
  ScreenHUD = {
    script = 'UIScreens/ScreenHUD',
    kind = 'primary',
    blocksGameInput = false,
    pollInterval = 0.1, -- HUD 只读刷新间隔（秒）：稳态 0 写/帧，变化时才写控件
    Buttons = {
      { name = 'PauseButton', template = 0 },
    },
    -- 非按钮子控件名表：逻辑脚本只读这张表，美术改控件名只需改这里
    Controls = {
      avalancheWarn = 'AvalancheWarn', -- 雪崩警告图标
      coinText = 'CoinText',           -- 本局金币数量文本
    },
  },
  ScreenPause = {
    script = 'UIScreens/ScreenPause',
    kind = 'modal',
    blocksGameInput = true,
    Buttons = {
      { name = 'ResumeButton',  template = 0 },
      { name = 'RestartButton', template = 0 },
      { name = 'HomeButton',    template = 0 },
    },
  },
  ScreenSettings = {
    script = 'UIScreens/ScreenSettings',
    kind = 'modal',
    blocksGameInput = true,
    Buttons = {
      { name = 'BackButton', template = 0 },
    },
  },
}

-- 全局加载层：不属于普通界面栈，每次加载创建、退出动画结束后销毁。
M.Loader = {
  script = 'UIScreens/ScreenLoader',
  kind = 'overlay',
  blocksGameInput = true,
}

return M

/** 全局常量表（纯存储，编译期折叠为零节点；顶层不可调用节点图运行时 API） */

/** step 函数返回值：0 继续 / 1 任务结束 / 2 等玩家操作 / 3 等 N 秒（秒数由 arg 传入） */
export const StepResult = {
  Continue: 0n,
  Finish: 1n,
  WaitPlayer: 2n,
  WaitSeconds: 3n
} as const

export const GameSystems = {
  GameSystemManager: prefabGuid('1077936132'),
  TaskProcessor: prefabGuid('1077936132'),
} as const

/** 全局变量单例实体（必要的实体）的 GUID */
export const SingletonGuid = {
  /** 全局变量管理器 */
  VariableManager: 1077936133n
} as const

/** 任务分类实体（整个关卡各存在一个）的 GUID */
export const TaskCategoryGuid = {
  /** ① 游戏流程任务实体 */
  GameFlow: 0n,
  /** ② 玩家操作任务实体 */
  Player: 0n
} as const

/** 任务分类 ID */
export const TaskCategoryId = {
  GameFlow: 1n,
  Player: 2n
} as const

/** 任务名 → 任务 ID（ID 分配后不可改号） */
export const TaskId = {
  // 待定稿
} as const

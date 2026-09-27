/** 全局常量表（编译期折叠为零节点，顶层不可调用节点图运行时 API） */

/** step 返回值：0 继续 / 1 任务结束 / 2 等玩家操作 / 3 等 N 秒（秒数由 arg 传入） */
export const TaskProcessType = {
  Process: 0n,
  Finish: 1n,
  WaitPlayer: 2n,
  WaitSeconds: 3n
} as const

/** 编辑器摆放的实体 GUID（GameInit 用 self 寻址，不需列在这里） */
export const SingletonGuid = {
  VariableManager: 1077936133n
} as const

/**
 * 系统操作掩码（int32，位从两端向中间生长，互不冲突）
 *
 * | 位 | 含义 |
 * | --- | --- |
 * | bit31 | needWait —— 是否写调用方完成信号 |
 * | bit30 | 是否重建（旧实体自卸 + 新实体接管） |
 * | bit29 | 目标可访问性（1 启用 / 0 禁用） |
 * | bit28 起向下 | 预留：其他判断从后往前加 |
 * | bit0 起向上 | 系统位：系统从前往后加 |
 *
 * bit30 / bit29 组合出四种操作：`0` 启用 · `1` 禁用 ·
 * `reload` 重建后禁用 · `reload | on` 重建后启用。
 * 列表项为 `entity(0)`（尚无实体）时，重建**退化为净创建** —— 故无需单独的「创建」操作。
 *
 * 跨实体变量名（编辑器侧同名声明，改名须两处同步）：
 * `SystemCommand` 命令 · `SystemPending` 待回执数 · `SystemCaller` 调用方 ·
 * `SystemDone` 完成信号 · `SystemOp` 系统侧操作码
 */
export const GameSystemModifyMask = {
  /** bit31 —— 是否需要回调（0 = fire-and-forget，不写调用方变量） */
  needWait: 1n << 31n,
  /** bit30 —— 是否重建（对旧实体下发卸载命令，由它自卸） */
  reload: 1n << 30n,
  /** bit29 —— 目标可访问性 */
  on: 1n << 29n,
  /** bit0 起 —— 系统位，从前往后加 */
  taskSystem: 1n << 0n
} as const

/** 受管系统的列表槽位（= 掩码位号 = GameSystems 下标；新增系统时同步加一行） */
export const SystemSlot = {
  TaskSystem: 0n
} as const

/** 任务分类（值 = 该分类执行器在 TaskExecutors 列表中的槽位，与 TaskId 低 8 位对齐） */
export const TaskCategoryId = {
  GameFlow: 0n,
  PlayerOperation: 1n
} as const

/** 任务 ID 打包：高 24 位任务号 · 低 8 位分类槽位（任务号取十进制，无需按位编码） */
function packTaskId(taskNo: bigint, category: bigint): bigint {
  return (taskNo << 8n) | category
}

/** 任务名 → 任务 ID（分配后不可改号，存档与调试日志依赖它稳定；任务号从 1 起，0 留作空位） */
export const TaskId = {
  /** 全局初始化任务：等系统创建完再初始化全局世界状态 */
  GlobalInit: packTaskId(1n, TaskCategoryId.GameFlow)
} as const

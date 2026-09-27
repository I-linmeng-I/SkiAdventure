/** 任务栈操作（泵侧）：压入任务 —— 追加清单末尾，栈顶即新任务 */

import type { entity as EntityValue } from 'genshin-ts/runtime/value'

import { SingletonGuid } from '../constant'

/** 任务系统实体寻址：VariableManager → 管理器 → GameSystems 槽位 0 */
function gstsServerGetTaskSystem(): EntityValue {
  const variableManager = gsts.f.queryEntityByGuid(SingletonGuid.VariableManager)
  const manager = variableManager.getCustomVariable('GameSystemManager').asType('entity')
  return manager.getCustomVariable('GameSystems').asType('entity_list')[idx(0n)]
}

/**
 * 压入任务：追加到清单末尾。泵默认推进栈顶，故此函数不切游标、不回执。
 * 参数不随分发传递，执行器需要时按栈顶回读 task / step / arg1..4。
 */
export function gstsServerAddTask(
  taskId: bigint,
  step: bigint,
  arg1: bigint,
  arg2: bigint,
  arg3: bigint,
  arg4: bigint
): void {
  const taskSystem = gstsServerGetTaskSystem()
  const tasks = taskSystem.getCustomVariable('task').asType('int_list')
  const steps = taskSystem.getCustomVariable('step').asType('int_list')
  const arg1s = taskSystem.getCustomVariable('arg1').asType('int_list')
  const arg2s = taskSystem.getCustomVariable('arg2').asType('int_list')
  const arg3s = taskSystem.getCustomVariable('arg3').asType('int_list')
  const arg4s = taskSystem.getCustomVariable('arg4').asType('int_list')
  const newIndex = gsts.f.getListLength(tasks)

  gsts.f.insertValueIntoList(tasks, newIndex, taskId)
  gsts.f.insertValueIntoList(steps, newIndex, step)
  gsts.f.insertValueIntoList(arg1s, newIndex, arg1)
  gsts.f.insertValueIntoList(arg2s, newIndex, arg2)
  gsts.f.insertValueIntoList(arg3s, newIndex, arg3)
  gsts.f.insertValueIntoList(arg4s, newIndex, arg4)
}

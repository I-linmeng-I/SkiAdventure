/** 任务栈操作（泵侧）：压入任务 —— 追加清单末尾并切游标到新项 */

import type { entity as EntityValue } from 'genshin-ts/runtime/value'

/**
 * 压入任务：追加到清单末尾，新任务立即成为当前项并唤醒泵。
 * 参数不随分发传递，执行器需要时按 index 回读 task / step / arg1。
 */
export function gstsServerAddTask(taskSystem: EntityValue, taskId: bigint, arg1: bigint): bigint {
  const tasks = taskSystem.getCustomVariable('task').asType('int_list')
  const steps = taskSystem.getCustomVariable('step').asType('int_list')
  const args = taskSystem.getCustomVariable('arg1').asType('int_list')
  const newIndex = gsts.f.getListLength(tasks)

  gsts.f.insertValueIntoList(tasks, newIndex, taskId)
  gsts.f.insertValueIntoList(steps, newIndex, 0n)
  gsts.f.insertValueIntoList(args, newIndex, arg1)

  taskSystem.setCustomVariable('index', newIndex, true)
  return newIndex
}

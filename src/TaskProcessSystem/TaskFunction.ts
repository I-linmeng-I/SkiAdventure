/** 任务栈操作与推进泵：压任务、分发一步、消费 step 返回值 */

import { SystemSlot, TaskProcessType } from '../constant'
import { gstsServerGetSystem } from '../LocateFunction'

/**
 * 压入任务：追加到清单末尾，栈顶即新任务。泵默认推进栈顶，故不切游标。
 * 分发时只把任务 ID 传给执行器（按 ID 早退），step / arg1..4 由执行器按 index 回读。
 * 压栈后调用方唤醒泵（`gstsServerTaskProcess(TaskProcessType.Process, 0)`）。
 */
export function gstsServerAddTask(
  taskId: bigint,
  step: bigint,
  arg1: bigint,
  arg2: bigint,
  arg3: bigint,
  arg4: bigint
): void {
  const taskSystem = gstsServerGetSystem(SystemSlot.TaskSystem)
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

/**
 * 按 step 返回值做副作用并唤醒泵：Process / Finish 写回 `taskProcess` 自触发，
 * WaitSeconds 起定时器，WaitPlayer 无 case（什么都不做 = 停住）。
 */
export function gstsServerTaskProcess(type: bigint, waitTime: number): void {
  const taskSystem = gstsServerGetSystem(SystemSlot.TaskSystem)
  if (type == TaskProcessType.WaitSeconds) {
    gsts.f.startTimer(taskSystem, 'TaskPause', false, list('float', [waitTime]))
  } else {
    taskSystem.setCustomVariable('taskProcess', type, true)
  }
}

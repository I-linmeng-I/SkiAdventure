/** 推进泵的入口图（泵所在实体）：两条唤醒源 → 调泵推进 */

import { g } from 'genshin-ts/runtime/core'

import { SystemSlot, TaskProcessType } from '../constant'
import { gstsServerGetSystem, gstsServerGetTaskExecutor } from '../LocateFunction'
import { gstsServerTaskProcess } from './TaskFunction'

g.server({
  id: 1073741828
}).on('whenCustomVariableChanges', (evt, f) => {
  // 唤醒源一：任务回写（值即 TaskProcessType 协议）
  if (evt.variableName != 'taskProcess') {
    f.return()
  }

  const taskSystem = gstsServerGetSystem(SystemSlot.TaskSystem)

  // 任务结束：移除当前项（等待类不写本变量，故这里只会是 Finish）
  if (evt.postChangeValue.asType('int') != TaskProcessType.Process) {
    const current = taskSystem.getCustomVariable('index').asType('int')

    gsts.f.removeValueFromList(taskSystem.getCustomVariable('task').asType('int_list'), current)
    gsts.f.removeValueFromList(taskSystem.getCustomVariable('step').asType('int_list'), current)
    gsts.f.removeValueFromList(taskSystem.getCustomVariable('arg1').asType('int_list'), current)
    gsts.f.removeValueFromList(taskSystem.getCustomVariable('arg2').asType('int_list'), current)
    gsts.f.removeValueFromList(taskSystem.getCustomVariable('arg3').asType('int_list'), current)
    gsts.f.removeValueFromList(taskSystem.getCustomVariable('arg4').asType('int_list'), current)
  }

  // 设置 index：游标固定指向栈顶，出栈后长度减一，此处自动回退一格
  const tasks = taskSystem.getCustomVariable('task').asType('int_list')
  const steps = taskSystem.getCustomVariable('step').asType('int_list')
  const index = gsts.f.getListLength(tasks) - 1n
  taskSystem.setCustomVariable('index', index)

  // 清单空 ⇒ index 为 -1：只落游标，等下次压栈再唤醒
  if (index >= 0n) {
    // step+1
    gsts.f.modifyValueInList(steps, index, steps[idx(index)] + 1n)

    // 分发任务：cmd 直接带任务 ID → 执行器按 ID 早退，不必自己去读 task[index]
    // 低 8 位 = 执行器槽位，据此取出该分类的执行器
    const taskId = tasks[idx(index)]
    const executor = gstsServerGetTaskExecutor(gsts.f.bitwiseAnd(taskId, 0xffn))
    executor.setCustomVariable('cmd', taskId, true)
  }
})

g.server({
  id: 1073741828
}).on('whenTimerIsTriggered', (evt, f) => {
  // 唤醒源二：等待秒数到点。只认自己的定时器，输入采样的定时器叫别的名字
  if (evt.timerName != 'TaskPause') {
    f.return()
  }

  gstsServerTaskProcess(TaskProcessType.Process, 0)
})

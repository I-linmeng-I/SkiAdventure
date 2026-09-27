/** 全局引导入口（GameInit 实体 · 编辑器摆放）：创建骨架 → 落绑定 → 发首条命令 → 等回执 → 建执行器 → 压全局初始化任务 */

import { g } from 'genshin-ts/runtime/core'

import { GameSystemModifyMask, SingletonGuid, TaskId } from '../constant'
import { CustomPrefab } from '../resources/prefabs'
import { gstsServerAddTask } from '../TaskProcessSystem/TaskFunction'

g.server({
  id: 1073741825
}).on('whenEntityIsCreated', (evt, f) => {
  // 只处理自己的创建
  if (evt.eventSourceEntity != self) {
    f.return()
  }

  const variableManager = f.queryEntityByGuid(SingletonGuid.VariableManager)

  // 管理器不能创建自己，只能由引导器建
  const manager = f.createPrefab(
    CustomPrefab.GameSystemManager,
    vec3([0, 0, 0]),
    vec3([0, 0, 0]),
    entity(0),
    false,
    1n,
    list('int', [])
  )

  variableManager.setCustomVariable('GameSystemManager', manager)

  // caller 先写（不触发）：回执要写回 GameInit，由它接过后续初始化
  manager.setCustomVariable('SystemCaller', self)
  manager.setCustomVariable(
    'SystemCommand',
    GameSystemModifyMask.needWait |
      GameSystemModifyMask.reload |
      GameSystemModifyMask.on |
      GameSystemModifyMask.taskSystem,
    true
  )
})

g.server({
  id: 1073741825
}).on('whenCustomVariableChanges', (evt, f) => {
  // 首条命令的回执：此时任务处理系统的图已加载、初始化已跑完
  if (evt.variableName != 'SystemDone') {
    f.return()
  }

  const variableManager = f.queryEntityByGuid(SingletonGuid.VariableManager)
  const manager = variableManager.getCustomVariable('GameSystemManager').asType('entity')

  // 执行器创建后立刻登记：图加载窗口内的事件会丢，但列表是状态，执行器读得到
  const flow = f.createPrefab(
    CustomPrefab.TaskExecutorGameFlow,
    vec3([0, 0, 0]),
    vec3([0, 0, 0]),
    entity(0),
    false,
    1n,
    list('int', [])
  )

  const playerOp = f.createPrefab(
    CustomPrefab.TaskExecutorPlayerOperation,
    vec3([0, 0, 0]),
    vec3([0, 0, 0]),
    entity(0),
    false,
    1n,
    list('int', [])
  )

  // 槽位与 TaskCategoryId 一致
  const taskExecutors = list('entity', [flow, playerOp])

  variableManager.setCustomVariable('TaskExecutors', taskExecutors)

  // 压入全局初始化任务：收尾在 TaskProcessor 的 GlobalInit 分支
  gstsServerAddTask(TaskId.GlobalInit, 0n, 0n, 0n, 0n, 0n)
})

/** 任务处理系统的系统控制器：自触发初始化回执 + 卸载自卸（系统生命周期的最简范例） */

import { g } from 'genshin-ts/runtime/core'

import { SystemSlot } from '../../constant'
import { gstsServerGetManager } from '../../LocateFunction'
import { CustomPrefab } from '../../resources/prefabs'

g.server({
  id: 1073741826
}).on('whenEntityIsCreated', (evt, f) => {
  // 只处理自己的创建
  if (evt.eventSourceEntity != self) {
    f.return()
  }

  // 初始化：本系统无额外初始化工作，栈变量均取编辑器声明的初值（空列表 = 状态清零）

  // SystemPending = 0 表示调用方 needWait=0，不递减不触发
  const manager = gstsServerGetManager()
  const pending = manager.getCustomVariable('SystemPending').asType('int')
  if (pending == 0n) {
    f.return()
  }

  // 回执：递减待初始化计数，归零那次触发 —— 唤醒等回执的调用方
  const next = pending - 1n
  manager.setCustomVariable('SystemPending', next, next == 0n)
})

g.server({
  id: 1073741826
}).on('whenCustomVariableChanges', (evt, f) => {
  // 卸载命令入口：只认变量名（生命周期入口不查 enabled，否则禁用中的系统无法被重建）
  if (evt.variableName != 'SystemOp') {
    f.return()
  }

  const op = evt.postChangeValue.asType('int')

  // 非重建：可访问性已由管理器直接写 enabled，系统无需参与
  if (gsts.f.bitwiseAnd(op, 1n) == 0n) {
    f.return()
  }

  // 自卸：禁用自己 → 建新实体 → 列表切指针 → 销毁自己（新实体接管；旧实体不碰计数器）
  self.setCustomVariable('enabled', false)

  const created = f.createPrefab(
    CustomPrefab.TaskSystem,
    vec3([0, 0, 0]),
    vec3([0, 0, 0]),
    entity(0),
    false,
    1n,
    list('int', [])
  )
  created.setCustomVariable('enabled', gsts.f.bitwiseAnd(op, 2n) == 2n)

  const manager = gstsServerGetManager()
  const systemList = manager.getCustomVariable('GameSystems').asType('entity_list')
  f.modifyValueInList(systemList, SystemSlot.TaskSystem, created)

  f.removeEntity(self)
})

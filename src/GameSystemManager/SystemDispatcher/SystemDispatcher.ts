/** 系统管理器：读命令变量 → 逐位分发到各系统 → 维护待回执计数 */

import { g } from 'genshin-ts/runtime/core'
import type { entity as EntityValue } from 'genshin-ts/runtime/value'

import { GameSystemModifyMask } from '../../constant'
import { CustomPrefab } from '../../resources/prefabs'

/** 分发单个系统位：列表项为空则净创建，否则下发重建（旧实体自卸） */
function gstsServerDispatchSystem(
  systemList: EntityValue[],
  index: bigint,
  prefab: number,
  op: bigint
): void {
  const old = systemList[idx(index)]
  // op 是给系统的低位格式：bit0 是否重建 / bit1 目标可访问性
  const reload = gsts.f.bitwiseAnd(op, 1n)
  const on = gsts.f.bitwiseAnd(gsts.f.rightShiftOperation(op, 1n), 1n)

  if (reload == 0n) {
    // 改可访问性：同步写，无回执
    if (old != entity(0)) {
      old.setCustomVariable('enabled', on == 1n)
    }
  } else if (old == entity(0)) {
    // 首建：列表项为空，只有新实体一次回执
    const created = gsts.f.createPrefab(
      prefab,
      vec3([0, 0, 0]),
      vec3([0, 0, 0]),
      entity(0),
      false,
      1n,
      list('int', [])
    )
    gsts.f.modifyValueInList(systemList, index, created)
    created.setCustomVariable('enabled', on == 1n)
  } else {
    // 重建：命令旧实体自卸（它自己建新实体并交接），旧实体不回执
    old.setCustomVariable('SystemOp', op, true)
  }
}

g.server({
  id: 1073741827
}).on('whenCustomVariableChanges', (evt, f) => {
  // 指令入口
  if (evt.variableName != 'SystemCommand') {
    f.return()
  }

  const mask = evt.postChangeValue.asType('int')
  const systems = mask & 0x1fffffffn
  const reload = (mask >> 30n) & 1n
  const on = (mask >> 29n) & 1n
  const needWait = (mask >> 31n) & 1n
  // SystemOp 是给系统的低位格式：bit0 是否重建 / bit1 目标可访问性
  const op = reload | (on << 1n)
  // GameSystems 在管理器自己身上
  const systemList = self.getCustomVariable('GameSystems').asType('entity_list')
  // 系统位 = 列表序号（bit0 = 第 0 位），目前只有任务系统
  const hitTaskSystem = (systems & GameSystemModifyMask.taskSystem) != 0n

  // 待回执数必须在分发前落定：createPrefab 会同步触发新实体初始化，它读的就是这个值
  let pending = 0n
  if (hitTaskSystem) {
    pending = pending + 1n
  }
  // needWait=0 写 0 → 系统侧不递减不触发
  self.setCustomVariable('SystemPending', needWait == 1n ? pending : 0n)

  if (hitTaskSystem) {
    gstsServerDispatchSystem(systemList, 0n, CustomPrefab.TaskSystem, op)
  }
})

g.server({
  id: 1073741827
}).on('whenCustomVariableChanges', (evt, f) => {
  // 回执入口：归零那次才触发，故只认变量名
  if (evt.variableName != 'SystemPending') {
    f.return()
  }

  // 没人等时 caller 未写（entity(0)）
  const caller = self.getCustomVariable('SystemCaller').asType('entity')
  if (caller == entity(0)) {
    f.return()
  }

  caller.setCustomVariable('SystemDone', 1n, true)
})

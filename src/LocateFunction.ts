/** 单例寻址：VariableManager 登记表的读取入口（跨系统查找一律走这里） */

import type { entity as EntityValue } from 'genshin-ts/runtime/value'

import { SingletonGuid } from './constant'

/** 登记表本体（编辑器摆放 + GUID 绑定） */
export function gstsServerGetVariableManager(): EntityValue {
  return gsts.f.queryEntityByGuid(SingletonGuid.VariableManager)
}

/** 系统管理器 */
export function gstsServerGetManager(): EntityValue {
  const variableManager = gstsServerGetVariableManager()
  return variableManager.getCustomVariable('GameSystemManager').asType('entity')
}

/** 受管系统：槽位见 SystemSlot */
export function gstsServerGetSystem(slot: bigint): EntityValue {
  const systems = gstsServerGetManager().getCustomVariable('GameSystems').asType('entity_list')
  return systems[idx(slot)]
}

/** 任务执行器：槽位见 TaskCategoryId */
export function gstsServerGetTaskExecutor(slot: bigint): EntityValue {
  const executors = gstsServerGetVariableManager()
    .getCustomVariable('TaskExecutors')
    .asType('entity_list')
  return executors[idx(slot)]
}

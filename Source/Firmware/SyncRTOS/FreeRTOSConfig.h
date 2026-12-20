#pragma once
#include "../PlainRTOS/FreeRTOSConfig.h"
#define configUSE_COUNTING_SEMAPHORES 1
#define configUSE_TRACE_FACILITY 1
/* 仅同步教学固件启用。调度器切入高优先级任务时单独登记观测点。 */
#undef configUSE_TICK_HOOK
#define configUSE_TICK_HOOK 1
#ifndef __ASSEMBLER__
void studioSemaphoreSwitch(const void *task);
#define traceTASK_SWITCHED_IN() studioSemaphoreSwitch(pxCurrentTCB)
#endif

#define INCLUDE_uxTaskPriorityGet 1
#define INCLUDE_xSemaphoreGetMutexHolder 1

#define configTASK_NOTIFICATION_ARRAY_ENTRIES 2
#define INCLUDE_xTaskGetCurrentTaskHandle 1

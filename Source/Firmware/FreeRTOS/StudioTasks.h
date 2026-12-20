#pragma once
/* FreeRTOS-Kernel V11.1.0 single-core Cortex-M. Include from FreeRTOSConfig.h.
 * The paired freertos_tasks_c_additions.h is compiled at the end of tasks.c. */
#if defined(traceTASK_CREATE) || defined(traceTASK_DELETE) || defined(configINCLUDE_FREERTOS_TASK_C_ADDITIONS_H)
#error "Merge existing task hooks and additions before enabling StudioTasks."
#endif
#ifndef __ASSEMBLER__
#ifdef __cplusplus
extern "C" {
#endif
void studioRegisterTask(void *task);
void studioUnregisterTask(void *task);

#if defined(STUDIO_TASK_STACKS) && STUDIO_TASK_STACKS
#if defined(traceRETURN_xTaskCreateStatic) || defined(traceRETURN_xTaskCreate)
#error "Merge existing task return hooks before enabling Studio stack tracking."
#endif
#include <stdint.h>
void studioFinishStack(void *task, uint32_t depth);
/* FreeRTOS V11.1.0: uxStackDepth and pxNewTCB belong to these creation APIs. */
#define traceRETURN_xTaskCreateStatic(result) studioFinishStack((result), uxStackDepth)
#define traceRETURN_xTaskCreate(result) studioFinishStack(pxNewTCB, uxStackDepth)
#endif
#ifdef __cplusplus
}
#endif
#define configINCLUDE_FREERTOS_TASK_C_ADDITIONS_H 1
#define traceTASK_CREATE(task) studioRegisterTask(task)
#if defined(STUDIO_TASK_EVENTS) && STUDIO_TASK_EVENTS
#define traceTASK_DELETE(task) do { studioTaskEvent(5, (task), __LINE__); studioUnregisterTask(task); } while (0)
#else
#define traceTASK_DELETE(task) studioUnregisterTask(task)
#endif
#endif

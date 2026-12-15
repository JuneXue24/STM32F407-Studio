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
#ifdef __cplusplus
}
#endif
#define configINCLUDE_FREERTOS_TASK_C_ADDITIONS_H 1
#define traceTASK_CREATE(task) studioRegisterTask(task)
#define traceTASK_DELETE(task) studioUnregisterTask(task)
#endif

#pragma once
/* 单核 Cortex-M + FreeRTOS-Kernel V11.1.0，配合 StudioTasks 和 StudioRuntime。
 * 只在 tasks.c 的调用点展开。__LINE__ 指向相同版本的内核源码。 */
#ifndef __ASSEMBLER__
#include <stdint.h>
#if defined(traceMOVED_TASK_TO_READY_STATE) || defined(traceTASK_DELAY) || defined(traceTASK_SUSPEND)
#error "Merge existing task hooks before enabling StudioTaskEvents."
#endif
#ifdef __cplusplus
extern "C" {
#endif
void studioTaskEvent(unsigned op, const void *target, unsigned line);
#if defined(STUDIO_CPU_EVENTS) && STUDIO_CPU_EVENTS
void studioCPUEvent(unsigned op, unsigned exception, uint64_t stamp);
#endif
#ifdef __cplusplus
}
#endif
#define traceMOVED_TASK_TO_READY_STATE(task) studioTaskEvent(1, (task), __LINE__)
#define traceTASK_DELAY() studioTaskEvent(3, pxCurrentTCB, __LINE__)
#define traceTASK_SUSPEND(task) studioTaskEvent(4, (task), __LINE__)
#endif

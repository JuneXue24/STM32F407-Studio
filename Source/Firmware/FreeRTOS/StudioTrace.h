#pragma once
/* Single-core 32-bit FreeRTOS V11.1.0. Include last in FreeRTOSConfig.h.
 * Build StudioTrace.c once. Do not replace an existing trace recorder. */
#ifdef traceTASK_SWITCHED_IN
#error "Merge the existing switch hook before adding StudioTrace."
#endif
#ifndef __ASSEMBLER__
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
#ifdef STUDIO_RUNTIME_HZ
#ifdef traceTASK_SWITCHED_OUT
#error "Merge your switch-out hook before enabling Studio CPU statistics."
#endif
void studioBeginRuntime(void);
void studioEndRuntime(void);
#define traceTASK_SWITCHED_OUT() studioBeginRuntime()
#define STUDIO_ACCOUNTED() studioEndRuntime()
#else
#define STUDIO_ACCOUNTED() ((void)0)
#endif
void studioSwitch(uint32_t tick, const void *tcb, uint32_t priority,
                  const char *name, uint32_t hz);
#ifdef __cplusplus
}
#endif
#if defined(STUDIO_TASK_EVENTS) && STUDIO_TASK_EVENTS
#define STUDIO_TASK_IN() studioTaskEvent(2, pxCurrentTCB, __LINE__)
#else
#define STUDIO_TASK_IN() ((void)0)
#endif
#define traceTASK_SWITCHED_IN() \
    do { studioSwitch(xTickCount, pxCurrentTCB, pxCurrentTCB->uxPriority, \
                 (const char *)pxCurrentTCB->pcTaskName, configTICK_RATE_HZ); STUDIO_TASK_IN(); STUDIO_ACCOUNTED(); } while (0)
#endif

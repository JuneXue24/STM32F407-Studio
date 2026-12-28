#pragma once
/* Only for SmartLockF401.repl and its fixed 84 MHz SysTick. 200 us per tick. */
#define configCPU_CLOCK_HZ 84000000UL
#define configTICK_RATE_HZ 5000U
#define configUSE_16_BIT_TICKS 0
#define configUSE_PREEMPTION 1
#define configMAX_PRIORITIES 5
#define configMINIMAL_STACK_SIZE 256
#define configMAX_TASK_NAME_LEN 12
#define configSUPPORT_DYNAMIC_ALLOCATION 0
#define configSUPPORT_STATIC_ALLOCATION 1
#define configKERNEL_PROVIDED_STATIC_MEMORY 1
#define configUSE_IDLE_HOOK 1
#define configUSE_TICK_HOOK 0
#define configUSE_TIMERS 0
#define configTIMER_TASK_STACK_DEPTH configMINIMAL_STACK_SIZE
#ifdef SMARTLOCK_SYNC
#define configUSE_MUTEXES 1
#define INCLUDE_uxTaskPriorityGet 1
#define INCLUDE_eTaskGetState 1
#define INCLUDE_xSemaphoreGetMutexHolder 1
#define INCLUDE_xTaskGetCurrentTaskHandle 1
#else
#define configUSE_MUTEXES 0
#endif
#define configKERNEL_INTERRUPT_PRIORITY 0xf0
#define configMAX_SYSCALL_INTERRUPT_PRIORITY 0x50
#define INCLUDE_vTaskDelay 1
#define INCLUDE_vTaskSuspend 1

/* Separate instrumented build. Leave the six-case timing reference unchanged. */
#if defined(SMARTLOCK_TRACE) || defined(SMARTLOCK_STACK)
#define INCLUDE_uxTaskGetStackHighWaterMark 1
#endif
#ifdef SMARTLOCK_TRACE
#include "../FreeRTOS/StudioTrace.h"
#endif

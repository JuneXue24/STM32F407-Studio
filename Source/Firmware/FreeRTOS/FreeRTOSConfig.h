#pragma once
/* Renode's default stm32f4 platform uses a 72 MHz SysTick source. */
#define configCPU_CLOCK_HZ 72000000UL
#define configTICK_RATE_HZ 1000U
#define configUSE_16_BIT_TICKS 0
#define configUSE_PREEMPTION 1
#define configMAX_PRIORITIES 5
#define configMINIMAL_STACK_SIZE 256
#define configMAX_TASK_NAME_LEN 12
#define configSUPPORT_DYNAMIC_ALLOCATION 0
#define configSUPPORT_STATIC_ALLOCATION 1
#define configKERNEL_PROVIDED_STATIC_MEMORY 1
#define configUSE_IDLE_HOOK 0
#define configUSE_TICK_HOOK 0
#define configUSE_TIMERS 0
/* V11.1.0 builds the static timer memory provider even with timers disabled. */
#define configTIMER_TASK_STACK_DEPTH configMINIMAL_STACK_SIZE
#define configUSE_MUTEXES 0
#define configKERNEL_INTERRUPT_PRIORITY 0xf0
#define configMAX_SYSCALL_INTERRUPT_PRIORITY 0x50
#define INCLUDE_vTaskDelay 1
#include "StudioTrace.h"

/* Optional live task directory, independent of the FRT1 switch recorder. */
#define INCLUDE_vTaskSuspend 1
#define INCLUDE_uxTaskGetStackHighWaterMark 1
#define configRECORD_STACK_HIGH_ADDRESS 1
#define STUDIO_TASK_STACKS 1
#include "StudioTasks.h"

/* Compiled inside tasks.c. No changes to the upstream kernel or to TCB_t. */
#include <stddef.h>
#include <stdint.h>
#if configNUMBER_OF_CORES != 1
#error "StudioTasks requires a single-core scheduler."
#endif
_Static_assert(sizeof(void *) == 4 && sizeof(TickType_t) == 4 &&
               sizeof(UBaseType_t) == 4, "StudioTasks requires 32-bit pointers, ticks and priorities.");

enum { studioHeader = 20, studioSlots = 16 };
volatile uint32_t studioTasks[studioHeader + studioSlots];

/* FTM1. Publish layout once, using the actual types and lists in this build.
 * Only creation and deletion touch the directory, never the scheduler hot path. */
static void studioDescribeTasks(void)
{
    studioTasks[1] = studioSlots;
    studioTasks[3] = sizeof(TCB_t);
    studioTasks[4] = offsetof(TCB_t, pcTaskName);
    studioTasks[5] = configMAX_TASK_NAME_LEN;
    studioTasks[6] = offsetof(TCB_t, xStateListItem.pxContainer);
    studioTasks[7] = offsetof(TCB_t, xEventListItem.pxContainer);
    studioTasks[8] = offsetof(TCB_t, xStateListItem.xItemValue);
    studioTasks[9] = offsetof(TCB_t, uxPriority);
#if configUSE_TASK_NOTIFICATIONS == 1
    studioTasks[10] = offsetof(TCB_t, ucNotifyState);
    studioTasks[11] = configTASK_NOTIFICATION_ARRAY_ENTRIES;
    studioTasks[19] = taskWAITING_NOTIFICATION;
#endif
    studioTasks[12] = (uintptr_t)pxReadyTasksLists;
    studioTasks[13] = sizeof(List_t);
    studioTasks[14] = configMAX_PRIORITIES;
    studioTasks[15] = (uintptr_t)&xDelayedTaskList1;
    studioTasks[16] = (uintptr_t)&xDelayedTaskList2;
#if INCLUDE_vTaskSuspend == 1
    studioTasks[17] = (uintptr_t)&xSuspendedTaskList;
#endif
    studioTasks[18] = (uintptr_t)&xPendingReadyList;
    studioTasks[0] = 0x314D5446u;
}

void studioRegisterTask(void *task)
{
    studioTasks[2] = 1;
    if (!studioTasks[0]) studioDescribeTasks();
    for (unsigned i = studioHeader; i < studioHeader + studioSlots; ++i) {
        if (!studioTasks[i]) {
            studioTasks[i] = (uintptr_t)task;
            break;
        }
    }
    studioTasks[2] = 0;
}

void studioUnregisterTask(void *task)
{
    studioTasks[2] = 1;
    for (unsigned i = studioHeader; i < studioHeader + studioSlots; ++i)
        if (studioTasks[i] == (uintptr_t)task) studioTasks[i] = 0;
    studioTasks[2] = 0;
}

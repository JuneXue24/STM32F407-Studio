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

#ifdef STUDIO_RUNTIME_HZ
#if configGENERATE_RUN_TIME_STATS != 1 || STUDIO_RUNTIME_HZ == 0
#error "Studio CPU statistics require FreeRTOS run time stats and a clock frequency."
#endif
_Static_assert(sizeof(configRUN_TIME_COUNTER_TYPE) == 8, "Use a monotonic 64-bit counter.");
/* RUS1. Freeze the denominator at the very same switch as the TCB counters.
 * Slot generations distinguish a new task reusing a deleted task's TCB. */
enum { runtimeHeader = 8 };
volatile uint32_t studioRuntime[runtimeHeader + studioSlots];
static uint32_t lastGeneration;
void studioBeginRuntime(void)
{
    studioRuntime[1] = 1;
    __asm volatile ("" ::: "memory");
}

void studioEndRuntime(void)
{
    __asm volatile ("" ::: "memory");
    const uint64_t total = ulTotalRunTime[0];
    studioRuntime[2] = STUDIO_RUNTIME_HZ;
    studioRuntime[3] = offsetof(TCB_t, ulRunTimeCounter);
    studioRuntime[4] = (uintptr_t)xIdleTaskHandles[0];
    studioRuntime[5] = (uint32_t)total;
    studioRuntime[6] = (uint32_t)(total >> 32);
    studioRuntime[7] = xTickCount;
    studioRuntime[0] = 0x31535552u;
    studioRuntime[1] = 0;
}
#endif

#if defined(STUDIO_TASK_STACKS) && STUDIO_TASK_STACKS
#if portSTACK_GROWTH != -1 || configRECORD_STACK_HIGH_ADDRESS != 1 || tskSET_NEW_STACKS_TO_KNOWN_VALUE != 1
#error "Studio stacks require descending filled stacks and configRECORD_STACK_HIGH_ADDRESS."
#endif
_Static_assert(sizeof(StackType_t) == 4, "Studio stacks require 32-bit words.");
enum { stackHeader = 5, stackFields = 3 };
volatile uint32_t studioStacks[stackHeader + studioSlots * stackFields];

static unsigned studioStackSlot(unsigned index)
{
    return stackHeader + (index - studioHeader) * stackFields;
}

/* A higher-priority task may already have run by the return hook. Never
 * dereference its handle here. Check the registered range under the same lock. */
void studioFinishStack(void *task, uint32_t depth)
{
    if (!task || !depth) return;
    taskENTER_CRITICAL();
    for (unsigned i = studioHeader; i < studioHeader + studioSlots; ++i) {
        if (studioTasks[i] != (uintptr_t)task) continue;
        unsigned slot = studioStackSlot(i);
        uintptr_t last = studioStacks[slot] + (depth - 1u) * sizeof(StackType_t);
        if (!studioStacks[slot + 2] && (last & ~(uintptr_t)portBYTE_ALIGNMENT_MASK) == studioStacks[slot + 1])
            studioStacks[slot + 2] = depth;
        break;
    }
    taskEXIT_CRITICAL();
}
#endif

/* FTM1. Publish layout once, using the actual types and lists in this build.
 * Only creation and deletion touch the directory, never the scheduler hot path. */
static void studioDescribeTasks(void)
{
#if defined(STUDIO_TASK_STACKS) && STUDIO_TASK_STACKS
    studioStacks[0] = 0x31545346u; /* FST1 */
    studioStacks[1] = tskSTACK_FILL_BYTE;
    studioStacks[2] = sizeof(StackType_t);
    studioStacks[3] = offsetof(TCB_t, pxTopOfStack);
    studioStacks[4] = portBYTE_ALIGNMENT;
#endif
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
#if defined(STUDIO_TASK_STACKS) && STUDIO_TASK_STACKS
            TCB_t *tcb = (TCB_t *)task;
            unsigned slot = studioStackSlot(i);
            studioStacks[slot] = (uintptr_t)tcb->pxStack;
            studioStacks[slot + 1] = (uintptr_t)tcb->pxEndOfStack;
            studioStacks[slot + 2] = 0;
#endif
#ifdef STUDIO_RUNTIME_HZ
            studioRuntime[runtimeHeader + i - studioHeader] =
                lastGeneration == UINT32_MAX ? 0 : ++lastGeneration;
#endif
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
        if (studioTasks[i] == (uintptr_t)task) {
            studioTasks[i] = 0;
#ifdef STUDIO_RUNTIME_HZ
            studioRuntime[runtimeHeader + i - studioHeader] = 0;
#endif
#if defined(STUDIO_TASK_STACKS) && STUDIO_TASK_STACKS
            unsigned slot = studioStackSlot(i);
            for (unsigned j = 0; j < stackFields; ++j) studioStacks[slot + j] = 0;
#endif
        }
    studioTasks[2] = 0;
}

#if defined(STUDIO_TASK_EVENTS) && STUDIO_TASK_EVENTS
/* FSE1，保留最近 32 条。这里使用内核已有的任务槽位，绝不解引用外部地址。 */
volatile uint32_t studioTaskEvents[4 + 32 * 8];
static uint32_t studioTaskGeneration(const void *task)
{
    if (!task) return 0;
    for (unsigned i = 0; i < studioSlots; ++i)
        if (studioTasks[studioHeader+i] == (uintptr_t)task)
            return studioRuntime[runtimeHeader+i];
    return 0;
}

#if defined(STUDIO_CPU_EVENTS) && STUDIO_CPU_EVENTS
/* CPU1 记录虚拟时钟边界。每条带写入冲突累计值，跨缺口不分配时间。 */
volatile uint32_t studioCPUEvents[4 + 64 * 8];
void studioCPUEvent(unsigned op, unsigned exception, uint64_t stamp)
{
    static uint32_t nesting;
    if (__atomic_exchange_n(&studioCPUEvents[1], 1u, __ATOMIC_ACQUIRE)) {
        __atomic_fetch_add(&studioCPUEvents[3], 1u, __ATOMIC_RELAXED);
        return;
    }
    uint32_t n = studioCPUEvents[2];
    if (n != UINT32_MAX) {
        if (op == 2) nesting++;
        if (op == 3 && nesting) nesting--;
        volatile uint32_t *out = &studioCPUEvents[4 + (n % 64) * 8];
        out[0] = (uint32_t)stamp;
        out[1] = (uint32_t)(stamp >> 32);
        out[2] = (uintptr_t)pxCurrentTCB;
        out[3] = studioTaskGeneration(pxCurrentTCB);
        out[4] = op;
        out[5] = exception;
        out[6] = nesting;
        out[7] = studioCPUEvents[3];
        studioCPUEvents[0] = 0x31555043u;
        studioCPUEvents[2] = n + 1;
    }
    __atomic_store_n(&studioCPUEvents[1], 0u, __ATOMIC_RELEASE);
}
#endif

void studioTaskEvent(unsigned op, const void *target, unsigned line)
{
#if defined(STUDIO_CPU_EVENTS) && STUDIO_CPU_EVENTS
    if (op == 2) studioCPUEvent(1, 0, portGET_RUN_TIME_COUNTER_VALUE());
#endif
    /* 不屏蔽中断。嵌套记录遇到写入中标志时记一次缺口，不覆盖半条记录。 */
    if (__atomic_exchange_n(&studioTaskEvents[1], 1u, __ATOMIC_ACQUIRE)) {
        __atomic_fetch_add(&studioTaskEvents[3], 1u, __ATOMIC_RELAXED);
        return;
    }
    uint32_t n = studioTaskEvents[2];
    if (n != UINT32_MAX) {
        uint32_t ipsr;
        __asm volatile ("mrs %0, ipsr" : "=r"(ipsr));
#if defined(STUDIO_WAKE_EVENTS) && STUDIO_WAKE_EVENTS
        extern void studioWakeHook(unsigned, const void *, uint32_t);
        if (op == 1 || op == 2) studioWakeHook(op, target, ipsr);
#endif
        const void *actor = (ipsr || !xSchedulerRunning || op == 2) ? NULL : pxCurrentTCB;
        if (!target) target = pxCurrentTCB;
        volatile uint32_t *out = &studioTaskEvents[4 + (n % 32) * 8];
        out[0] = xTickCount;
        out[1] = op;
        out[2] = (uintptr_t)target;
        out[3] = studioTaskGeneration(target);
        out[4] = (uintptr_t)actor;
        out[5] = studioTaskGeneration(actor);
        out[6] = ipsr;
        out[7] = line;
        studioTaskEvents[0] = 0x31455346u;
        studioTaskEvents[2] = n + 1;
    }
    __atomic_store_n(&studioTaskEvents[1], 0u, __ATOMIC_RELEASE);
}
#endif

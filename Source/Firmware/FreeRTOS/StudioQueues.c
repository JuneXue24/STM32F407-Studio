#include "FreeRTOS.h"
#include "task.h"
#include "StudioQueues.h"

#if configNUMBER_OF_CORES != 1 || INCLUDE_xTaskGetCurrentTaskHandle != 1
#error "StudioQueues needs a single core and xTaskGetCurrentTaskHandle."
#endif
_Static_assert(sizeof(void *) == 4 && sizeof(TickType_t) == 4, "Use 32-bit pointers and ticks.");

/* FQU1: header[16], four registrations[8], sixteen recent task hooks[6].
 * History stores a lifetime id, not a potentially recycled queue address. */
enum { header = 16, slots = 4, fields = 8, history = 16, record = 6, ring = header + slots * fields };
volatile uint32_t studioQueues[ring + history * record];

/* 类型提示按创建序号关联，不能根据元素长度猜测一个整数是指针。 */
volatile uint32_t studioQueueKinds[slots * 2];

static volatile uint32_t *findQueue(void *address)
{
    for (unsigned i = header; i < ring; i += fields)
        if (studioQueues[i] == (uintptr_t)address) return studioQueues + i;
    return NULL;
}

static uint32_t preview(const uint8_t *p, uint32_t size)
{
    uint32_t word = 0;
    for (unsigned i = 0; i < size && i < 4; ++i) word |= (uint32_t)p[i] << (8*i);
    return word;
}

void studioQueueCreate(void *q, void *storage, uint32_t length, uint32_t width, const uint32_t *layout)
{
    taskENTER_CRITICAL();
    studioQueues[1] = 1;
    for (unsigned i = 0; i < 10; ++i) studioQueues[4+i] = layout[i];
    studioQueues[15] = layout[10];
    volatile uint32_t *row = findQueue(NULL);
    if (row && studioQueues[3] != UINT32_MAX) {
        row[0] = (uintptr_t)q;
        row[1] = (uintptr_t)storage;
        row[2] = length;
        row[3] = width;
        row[4] = ++studioQueues[3];
    } else if (studioQueues[14] != UINT32_MAX) ++studioQueues[14];
    studioQueues[0] = 0x31555146u;
    studioQueues[1] = 0;
    taskEXIT_CRITICAL();
}

void studioQueueName(void *q, const char *name)
{
    if (!q || !name) return;
    taskENTER_CRITICAL();
    volatile uint32_t *row = findQueue(q);
    if (row) {
        studioQueues[1] = 1;
        for (unsigned i = 5; i < fields; ++i) {
            uint32_t value = 0;
            for (unsigned j = 0; j < 4 && *name; ++j)
                value |= (uint32_t)(uint8_t)*name++ << (8*j);
            row[i] = value;
        }
        studioQueues[1] = 0;
    }
    taskEXIT_CRITICAL();
}

void studioQueueKind(void *q, unsigned kind)
{
    if (!q) return;
    taskENTER_CRITICAL();
    volatile uint32_t *row = findQueue(q);
    if (row && ((kind == studioByte && row[3] == 1) || (kind == studioPointer && row[3] == 4))) {
        unsigned offset = 2 * (unsigned)(row - studioQueues - header) / fields;
        studioQueues[1] = 1;
        studioQueueKinds[offset] = row[4];
        studioQueueKinds[offset + 1] = kind;
        studioQueues[1] = 0;
    }
    taskEXIT_CRITICAL();
}

void studioQueueDelete(void *q)
{
    taskENTER_CRITICAL();
    volatile uint32_t *row = findQueue(q);
    if (row) {
        studioQueues[1] = 1;
        unsigned offset = 2 * (unsigned)(row - studioQueues - header) / fields;
        studioQueueKinds[offset] = studioQueueKinds[offset + 1] = 0;
        for (unsigned i = 0; i < fields; ++i) row[i] = 0;
        studioQueues[1] = 0;
    }
    taskEXIT_CRITICAL();
}

void studioQueueEvent(void *q, unsigned op, const void *data, uint32_t level)
{
    taskENTER_CRITICAL();
    volatile uint32_t *row = findQueue(q);
    uint32_t n = studioQueues[2];
    if (row && n != UINT32_MAX) {
        studioQueues[1] = 1;
        volatile uint32_t *out = studioQueues + ring + (n % history) * record;
        out[0] = xTaskGetTickCount();
        out[1] = op;
        out[2] = (uintptr_t)xTaskGetCurrentTaskHandle();
        out[3] = row[4];
        out[4] = data ? preview(data, row[3]) : 0;
        out[5] = level;
        studioQueues[2] = n+1;
        studioQueues[1] = 0;
    }
    taskEXIT_CRITICAL();
}

/* queue.c 已进入 FromISR 临界区，不能调用任务上下文的临界区或 Tick 接口。 */
void studioQueueISR(void *q, unsigned op, uint32_t level)
{
    volatile uint32_t *row = findQueue(q);
    uint32_t n = studioQueues[2], ipsr;
    if (!row || n == UINT32_MAX) return;
    __asm volatile ("mrs %0, ipsr" : "=r"(ipsr));
    studioQueues[1] = 1;
    volatile uint32_t *out = studioQueues + ring + (n % history) * record;
    out[0] = xTaskGetTickCountFromISR();
    out[1] = op;
    out[2] = ipsr;
    out[3] = row[4];
    out[4] = 0;
    out[5] = level;
    studioQueues[2] = n + 1;
    studioQueues[1] = 0;
}

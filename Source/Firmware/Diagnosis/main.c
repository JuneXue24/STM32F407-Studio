#include "FreeRTOS.h"
#include "task.h"
#include "queue.h"

extern uint32_t _sbss, _ebss, _data, _sdata, _edata;
extern void vPortSVCHandler(void), xPortPendSVHandler(void), xPortSysTickHandler(void);
void Reset_Handler(void);
static void fault(void) { for (;;) {} }
__attribute__((section(".vectors"), used))
const uintptr_t vectors[16] = {
    0x20020000, (uintptr_t)Reset_Handler, (uintptr_t)fault, (uintptr_t)fault,
    (uintptr_t)fault, (uintptr_t)fault, (uintptr_t)fault, 0, 0, 0, 0,
    (uintptr_t)vPortSVCHandler, (uintptr_t)fault, 0,
    (uintptr_t)xPortPendSVHandler, (uintptr_t)xPortSysTickHandler
};

#include "semphr.h"
#include "event_groups.h"

#define REG(a) (*(volatile uint32_t *)(a))
SemaphoreHandle_t lockA, lockB, guardMutex, guardBinary;
static TaskHandle_t lowTask, highTask, mediumTask, firstTask, secondTask;
volatile uint32_t diagMode, diagBinaryTicks, diagMutexTicks;
/* 低两位表示尚未收尾的任务，高两位表示已发起第二次取锁。 */
volatile uint32_t diagCycleState;
static volatile uint32_t highDone, mediumDone;
static void *blocks[3];

static void busy(TickType_t period)
{
    TickType_t start = xTaskGetTickCount();
    while ((TickType_t)(xTaskGetTickCount() - start) < period) {}
}

static void low(void *unused)
{
    for (;;) {
        ulTaskNotifyTake(pdTRUE, portMAX_DELAY);
        SemaphoreHandle_t gate = diagMode == 1 ? guardBinary : guardMutex;
        xSemaphoreTake(gate, portMAX_DELAY);
        /* Make both competitors ready together. High attempts the gate first. */
        vTaskSuspendAll();
        xTaskNotifyGive(mediumTask);
        xTaskNotifyGive(highTask);
        xTaskResumeAll();
        busy(32);
        xSemaphoreGive(gate);
    }
}

static void medium(void *unused)
{
    for (;;) {
        ulTaskNotifyTake(pdTRUE, portMAX_DELAY);
        busy(75);
        mediumDone = 1;
    }
}

static void high(void *unused)
{
    for (;;) {
        ulTaskNotifyTake(pdTRUE, portMAX_DELAY);
        unsigned mode = diagMode;
        SemaphoreHandle_t gate = mode == 1 ? guardBinary : guardMutex;
        TickType_t start = xTaskGetTickCount();
        xSemaphoreTake(gate, portMAX_DELAY);
        TickType_t elapsed = xTaskGetTickCount() - start;
        if (mode == 1) diagBinaryTicks = elapsed;
        else diagMutexTicks = elapsed;
        xSemaphoreGive(gate);
        highDone = 1;
    }
}

/* K3 第二次按下只取消 Alpha 的等待。两把锁始终由持有者释放。 */
static void circular(void *reverse)
{
    SemaphoreHandle_t own = reverse ? lockB : lockA;
    SemaphoreHandle_t other = reverse ? lockA : lockB;
    uint32_t bit = reverse ? 2U : 1U;
    for (;;) {
        ulTaskNotifyTake(pdTRUE, portMAX_DELAY);
        if (xSemaphoreTake(own, portMAX_DELAY) != pdTRUE) fault();
        vTaskDelay(5);
        taskENTER_CRITICAL();
        diagCycleState |= bit << 2;
        taskEXIT_CRITICAL();
        if (xSemaphoreTake(other, portMAX_DELAY) == pdTRUE) {
            xSemaphoreGive(other);
        }
        xSemaphoreGive(own);
        taskENTER_CRITICAL();
        diagCycleState &= ~(bit | (bit << 2));
        taskEXIT_CRITICAL();
    }
}

/* 只在诊断固件主动执行。位 0、1 各表示对应的 pvPortMalloc 返回 NULL。
 * 位 2 仅在两个请求均已完成后发布，收回碎片时清空本轮结果。 */
volatile uint32_t diagAllocProbes;
static void probeAllocations(void)
{
    const size_t sizes[] = { 7168, 8192 };
    uint32_t result = 0;
    for (unsigned i = 0; i < 2; i++) {
        void *block = pvPortMalloc(sizes[i]);
        if (block) vPortFree(block);
        else result |= 1U << i;
    }
    diagAllocProbes = result | 4U;
}

static void changeHeap(void)
{
    if (blocks[0]) {
        diagAllocProbes = 0;
        vPortFree(blocks[0]);
        vPortFree(blocks[2]);
        blocks[0] = blocks[2] = NULL;
    } else {
        for (unsigned i = 0; i < 3; i++) {
            blocks[i] = pvPortMalloc(512);
            if (!blocks[i]) fault();
        }
        vPortFree(blocks[1]);
        blocks[1] = NULL;
        probeAllocations();
    }
}

static void keys(void *unused)
{
    unsigned previous = 0;
    for (;;) {
        unsigned down = (REG(0x40020010) & 1U) | ((~REG(0x40021010) >> 1) & 14U);
        unsigned edge = down & ~previous;
        previous = down;
        if (diagMode && highDone && mediumDone) diagMode = 0;
        if (!diagMode && (edge & 3)) {
            highDone = mediumDone = 0;
            diagMode = (edge & 1) ? 1 : 2;
            xTaskNotifyGive(lowTask);
        }
        if (edge & 4) {
            if (diagCycleState == 0) {
                diagCycleState = 3;
                xTaskNotifyGive(firstTask);
                xTaskNotifyGive(secondTask);
            } else if (diagCycleState == 15) {
                xTaskAbortDelay(firstTask);
            }
        }
        if (edge & 8) changeHeap();
        vTaskDelay(2);
    }
}

void Reset_Handler(void)
{
    uint32_t *src = &_data;
    for (uint32_t *dst = &_sdata; dst < &_edata;) *dst++ = *src++;
    for (uint32_t *dst = &_sbss; dst < &_ebss;) *dst++ = 0;
    REG(0x40023830) |= 0x11;
    REG(0x40021000) &= ~(0x3fU << 4);
    REG(0x40020000) &= ~3U;
    lockA = xSemaphoreCreateMutex();
    lockB = xSemaphoreCreateMutex();
    guardMutex = xSemaphoreCreateMutex();
    guardBinary = xSemaphoreCreateBinary();
    if (!lockA || !lockB || !guardMutex || !guardBinary) fault();
    xSemaphoreGive(guardBinary);
    if (xTaskCreate(low, "Low", 256, NULL, 1, &lowTask) != pdPASS ||
        xTaskCreate(medium, "Medium", 256, NULL, 2, &mediumTask) != pdPASS ||
        xTaskCreate(high, "High", 256, NULL, 4, &highTask) != pdPASS ||
        xTaskCreate(circular, "Alpha", 256, NULL, 5, &firstTask) != pdPASS ||
        xTaskCreate(circular, "Beta", 256, (void *)1, 5, &secondTask) != pdPASS ||
        xTaskCreate(keys, "Keys", 256, NULL, 6, NULL) != pdPASS) fault();
    vTaskStartScheduler();
    fault();
}

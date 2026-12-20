#include "FreeRTOS.h"
#include "task.h"
#include "queue.h"

extern uint32_t _sbss, _ebss, _data, _sdata, _edata;
extern void vPortSVCHandler(void), xPortPendSVHandler(void), xPortSysTickHandler(void);
void Reset_Handler(void);
static void studioSysTick(void);
static void fault(void) { for (;;) {} }
__attribute__((section(".vectors"), used))
const uintptr_t vectors[16] = {
    0x20020000, (uintptr_t)Reset_Handler, (uintptr_t)fault, (uintptr_t)fault,
    (uintptr_t)fault, (uintptr_t)fault, (uintptr_t)fault, 0, 0, 0, 0,
    (uintptr_t)vPortSVCHandler, (uintptr_t)fault, 0,
    (uintptr_t)xPortPendSVHandler, (uintptr_t)studioSysTick
};
#define REG(addr) (*(volatile uint32_t *)(addr))
static StaticTask_t tasks[3];
static StackType_t stacks[3][256];
static TaskHandle_t beaconTask;

/* The independent kernel result is sampled by Sensor while Beacon sleeps. */
volatile uint32_t studioBeaconWatermark;
volatile uint32_t studioBeaconDepth;
static volatile uint8_t checksum;
static volatile uint32_t studioLoggerWork = 4;

/* SysTick at core frequency, no tickless idle in this example. Both SysTick
 * and PendSV use the lowest priority. The hook accounts for completed periods,
 * VAL gives the fraction. Avoid CTRL reads (they would consume COUNTFLAG). */
#define PERIOD (configCPU_CLOCK_HZ / configTICK_RATE_HZ)
static volatile uint64_t tickCycles;
/* 单独加载的教学固件通过 K3+K4 启动一次，原有单键实验保持不变。 */
volatile uint32_t studioQueueDemo;
static QueueHandle_t mailbox;

/* WAK1 各阶段由执行它的上下文写入。两个独立样本不复用时间戳。 */
volatile uint32_t studioWakeEvents[4 + 2 * 12];
static StaticTask_t wakeTCB;
static StackType_t wakeStack[256];
static TaskHandle_t wakeTaskHandle;
static volatile uint32_t irqStart;
static volatile unsigned armed;
static volatile uint32_t *wakeRow(void)
{
    return &studioWakeEvents[4 + 12 * (studioWakeEvents[2] & 1U)];
}

static void wakeWorker(void *arg)
{
    for (unsigned round = 0; round < 2; ++round) {
        armed = 1;
        ulTaskNotifyTake(pdTRUE, portMAX_DELAY);
        volatile uint32_t *row = wakeRow();
        row[9] = (uint32_t)studioDemoClock();
        row[0] |= 64U;
        studioWakeEvents[2] = round + 1;
    }
    for (;;) vTaskSuspend(NULL);
}

void studioWakeHook(unsigned op, const void *task, uint32_t exception)
{
    if (!wakeTaskHandle || task != wakeTaskHandle || studioWakeEvents[2] >= 2) return;
    volatile uint32_t *row = wakeRow();
    if (!(row[0] & 1U)) return;
    if (op == 1 && !(row[0] & 4U)) {
        row[5] = (uint32_t)studioDemoClock();
        row[10] = exception;
        row[0] |= 4U;
    } else if (op == 2 && !(row[0] & 32U)) {
        row[8] = (uint32_t)studioDemoClock();
        row[11] = exception;
        row[0] |= 32U;
    }
}

static void wakeFromTick(void)
{
    if (!armed || !wakeTaskHandle || studioWakeEvents[2] >= 2) return;
    armed = 0;
    volatile uint32_t *row = wakeRow();
    BaseType_t higher = pdFALSE;
    row[1] = studioWakeEvents[2] == 0;
    row[3] = irqStart;
    row[4] = (uint32_t)studioDemoClock();
    row[0] = 3U;
    vTaskNotifyGiveFromISR(wakeTaskHandle, &higher);
    row[2] = higher != pdFALSE;
    row[6] = (uint32_t)studioDemoClock();
    row[0] |= 8U;
    if (row[1] && higher) {
        portYIELD_FROM_ISR(higher);
        row[7] = (uint32_t)studioDemoClock();
        row[0] |= 16U;
    }
}
void vApplicationTickHook(void)
{
    tickCycles += PERIOD;
    wakeFromTick();
    if (studioQueueDemo == 1) {
        uint32_t value = 0;
        if (xQueuePeekFromISR(mailbox, &value) == pdPASS && value == 2 &&
            xQueueReceiveFromISR(mailbox, &value, NULL) == pdPASS) {
            value = 3;
            studioQueueDemo = xQueueSendFromISR(mailbox, &value, NULL) == pdPASS ? 2 : 3;
        } else studioQueueDemo = 3;
    }
}

uint64_t studioDemoClock(void)
{
    const uint32_t pending = 1u << 26;
    uint32_t before, after, value;
    uint64_t base;
    do {
        base = tickCycles;
        before = REG(0xe000ed04) & pending;
        value = REG(0xe000e018);
        after = REG(0xe000ed04) & pending;
    } while (before != after || base != tickCycles);
    /* VAL == 0 occurs at the reload boundary. */
    return base + (after ? PERIOD : 0) + (value ? PERIOD - 1u - value : 0);
}

/* 异常入口已清 PENDSTSET，tickCycles 要到本次 Tick 钩子才加一个周期。
 * 片段边界取自目标时钟，暂停期间没有宿主时间参与。 */
static void studioSysTick(void)
{
#if defined(STUDIO_CPU_EVENTS) && STUDIO_CPU_EVENTS
    uint64_t stamp = studioDemoClock() + PERIOD;
    irqStart = (uint32_t)stamp;
    studioCPUEvent(2, 15, stamp);
#endif
    xPortSysTickHandler();
#if defined(STUDIO_CPU_EVENTS) && STUDIO_CPU_EVENTS
    studioCPUEvent(3, 15, studioDemoClock());
#endif
}

/* Write every byte, and use it after returning to keep each frame alive.
 * This is deliberately bounded; no intentional stack overflow. */
__attribute__((noinline)) static uint8_t stackLesson(unsigned depth)
{
    volatile uint8_t local[80];
    for (unsigned i = 0; i < sizeof(local); ++i) local[i] = (uint8_t)(depth + i);
    uint8_t result = 0;
    if (depth > 1) result = stackLesson(depth - 1);
    else vTaskDelay(50);
    return result ^ local[depth];
}

/* K1 wakes the suspended task. LED3 remains on during its timed wait. */
static void beacon(void *arg)
{
    (void)arg;
    for (;;) {
        vTaskSuspend(NULL);
        REG(0x40020818) = (1U << (6 + 16));
        studioBeaconDepth = (studioBeaconDepth == 0 || studioBeaconDepth >= 7) ? 1 : studioBeaconDepth + 2;
        checksum = stackLesson(studioBeaconDepth);
        REG(0x40020818) = (1U << 6);
    }
}

/* Create the workers only on the first queue request so the original
 * scheduling, stack and load experiments still start with four tasks. */
static StaticQueue_t sampleQueue;
static uint32_t sampleData[3];
static QueueHandle_t samples;
static StaticTask_t workerTCB[2];
/* 两个静态任务使用不同的真实分配长度，验证 FST1 按元素记录栈大小。 */
static StackType_t producerStack[192], consumerStack[256];
static TaskHandle_t workers[2];
static volatile uint8_t pending[2];
volatile uint32_t studioQueueCount[2]; /* Independent kernel API checks. */

static void queueWorker(void *arg)
{
    const unsigned receive = (unsigned)(uintptr_t)arg;
    uint32_t value = 101;
    for (;;) {
        ulTaskNotifyTake(pdTRUE, portMAX_DELAY);
        if (receive) {
            xQueueReceive(samples, &value, 300);
        } else if (xQueueSend(samples, &value, 300) == pdPASS) {
            ++value;
        }
        studioQueueCount[0] = uxQueueMessagesWaiting(samples);
        studioQueueCount[1] = uxQueueSpacesAvailable(samples);
        pending[receive] = 0;
    }
}

static void queueExamples(void)
{
    static StaticQueue_t charsTCB, ptrTCB, boxTCB;
    static uint8_t charData[2];
    static const char *ptrData[2];
    static uint32_t boxData;
    if (studioQueueDemo) return;
    QueueHandle_t chars = xQueueCreateStatic(2, 1, charData, &charsTCB);
    QueueHandle_t pointers = xQueueCreateStatic(2, sizeof(char *), (uint8_t *)ptrData, &ptrTCB);
    mailbox = xQueueCreateStatic(1, 4, (uint8_t *)&boxData, &boxTCB);
    if (!chars || !pointers || !mailbox) { studioQueueDemo = 3; return; }
    studioQueueName(chars, "Chars");
    studioQueueName(pointers, "Pointers");
    studioQueueName(mailbox, "Mailbox");
    studioQueueKind(chars, studioByte);
    studioQueueKind(pointers, studioPointer);
    uint8_t value = 'B', peek = 0;
    xQueueSend(chars, &value, 0);
    value = 'A';
    xQueueSendToFront(chars, &value, 0);
    xQueuePeek(chars, &peek, 0);
    value = 'C';
    if (peek != 'A' || xQueueSend(chars, &value, 0) != errQUEUE_FULL) { studioQueueDemo = 3; return; }
    xQueueReceive(chars, &peek, 0);
    xQueueSend(chars, &value, 0);
    xQueueReceive(chars, &peek, 0);
    value = 'D';
    xQueueSend(chars, &value, 0);
    const char *message = "Studio";
    xQueueSend(pointers, &message, 0);
    message = NULL;
    xQueueSend(pointers, &message, 0);
    xQueuePeek(pointers, &message, 0);
    uint32_t v = 1;
    xQueueOverwrite(mailbox, &v);
    v = 2;
    xQueueOverwrite(mailbox, &v);
    /* 复用 K3+K4 实验入口，单键操作不增加任务或改变原有负载。 */
    wakeTaskHandle = xTaskCreateStatic(wakeWorker, "IRQWorker", 256, NULL, 4, wakeStack, &wakeTCB);
    if (!wakeTaskHandle) { studioQueueDemo = 3; return; }
    studioWakeEvents[0] = 0x314b4157U;
    studioWakeEvents[1] = configCPU_CLOCK_HZ;
    studioWakeEvents[3] = (uintptr_t)wakeTaskHandle;
    studioQueueDemo = 1;
}

static void queueKeys(void)
{
    static unsigned previous;
    const unsigned keys = (~REG(0x40021010) >> 3) & 3U;
    const unsigned pressed = keys & ~previous;
    previous = keys;
    if (!pressed || !samples) return;
    if (keys == 3) { queueExamples(); return; }
    for (unsigned i = 0; i < 2; ++i) {
        if (!workers[i]) workers[i] = xTaskCreateStatic(queueWorker, i ? "Consumer" : "Producer",
            i ? sizeof(consumerStack)/sizeof(StackType_t) : sizeof(producerStack)/sizeof(StackType_t),
            (void *)(uintptr_t)i, 2, i ? consumerStack : producerStack, &workerTCB[i]);
        if (workers[i] && (pressed & (1U << i)) && !pending[i]) {
            pending[i] = 1;
            xTaskNotifyGive(workers[i]);
        }
    }
}

/* Busy work for teaching only. Sensor can preempt Logger during its busy interval. */
static void blink(void *arg)
{
    const unsigned id = (unsigned)(uintptr_t)arg;
    const uint32_t pin = 1U << (4 + id);
    unsigned on = 0, wasPressed = 0, wasK2 = 0;
    for (;;) {
        REG(0x40020818) = (on ^= 1) ? pin << 16 : pin;
        if (id == 0) {
            studioBeaconWatermark = uxTaskGetStackHighWaterMark(beaconTask);
            unsigned pressed = REG(0x40020010) & 1U;
            if (pressed && !wasPressed) vTaskResume(beaconTask);
            wasPressed = pressed;
            unsigned k2 = !(REG(0x40021010) & 4U); /* PE2, active low */
            if (k2 && !wasK2) studioLoggerWork = studioLoggerWork == 4 ? 1 : 4;
            wasK2 = k2;
            queueKeys();
        }
        const uint32_t work = id ? studioLoggerWork : 1U;
        TickType_t start = xTaskGetTickCount();
        while (xTaskGetTickCount() - start < work) {}
        vTaskDelay(id ? 8 : 4);
    }
}

void Reset_Handler(void)
{
    uint32_t *src = &_data;
    for (uint32_t *dst = &_sdata; dst < &_edata;) *dst++ = *src++;
    for (uint32_t *dst = &_sbss; dst < &_ebss;) *dst++ = 0;
    REG(0x40023830) |= 0x15;
    REG(0x40021000) &= ~(0x3fU << 4);
    REG(0x40020000) &= ~3U;
    REG(0x40020800) = (REG(0x40020800) & ~0x3f00U) | 0x1500;
    REG(0x40020818) = 0x70;
    xTaskCreateStatic(blink, "Sensor", 256, (void *)0, 3, stacks[0], &tasks[0]);
    xTaskCreateStatic(blink, "Logger", 256, (void *)1, 1, stacks[1], &tasks[1]);
    beaconTask = xTaskCreateStatic(beacon, "Beacon", 256, NULL, 2, stacks[2], &tasks[2]);
    samples = xQueueCreateStatic(3, sizeof(uint32_t), (uint8_t *)sampleData, &sampleQueue);
    if (!samples) fault();
    studioQueueName(samples, "Samples");
    studioQueueCount[1] = uxQueueSpacesAvailable(samples);
    vTaskStartScheduler();
    fault();
}

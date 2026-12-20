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
SemaphoreHandle_t busLock, startHigh, releaseLow, tokens;
EventGroupHandle_t inputs;
TaskHandle_t lowHandle;

/* 独立于原来的 tokens、startHigh 与 releaseLow，保留原有按键实验。
 * FSM1 头 8 字，随后是最多 16 条按时间先后写入的 6 字事件。
 * 第 3 字为操作码，第 4 字为返回值（2 表示此事件没有 API 返回值）。 */
SemaphoreHandle_t countProbe, binaryProbe;
static TaskHandle_t highHandle;
volatile uint32_t studioSemaphores[8 + 16 * 6];
static volatile uint32_t countdown, awaitingSwitch;

enum { takeNow = 1, takeTimed, giveTask, waitBegin, giveISR, switchedIn, acquired };

static void recordSem(uint32_t tick, SemaphoreHandle_t object, unsigned op,
                      unsigned result, unsigned count, unsigned woken)
{
    unsigned n = studioSemaphores[2];
    if (n >= 16) return;
    studioSemaphores[1] = 1;
    volatile uint32_t *row = studioSemaphores + 8 + 6 * n;
    row[0] = tick;
    row[1] = (uintptr_t)object;
    row[2] = op;
    row[3] = result;
    row[4] = count;
    row[5] = woken;
    studioSemaphores[2] = n + 1;
    studioSemaphores[1] = 0;
}

void vApplicationTickHook(void)
{
    if (!countdown || --countdown) return;
    BaseType_t woken = pdFALSE;
    BaseType_t ok = xSemaphoreGiveFromISR(binaryProbe, &woken);
    recordSem(xTaskGetTickCountFromISR(), binaryProbe, giveISR, ok == pdTRUE,
              uxQueueMessagesWaitingFromISR(binaryProbe), woken == pdTRUE);
    awaitingSwitch = ok == pdTRUE;
    portYIELD_FROM_ISR(woken);
}

void studioSemaphoreSwitch(const void *task)
{
    if (awaitingSwitch && task == highHandle) {
        awaitingSwitch = 0;
        /* 仅记录切入，不触碰队列。计数留空，避免把切入当成已取得。 */
        recordSem(xTaskGetTickCountFromISR(), binaryProbe, switchedIn, 2, UINT32_MAX, 2);
    }
}

static void runSemaphoreProbe(void)
{
    studioSemaphores[3] = (uintptr_t)highHandle;
    studioSemaphores[4] = (uintptr_t)countProbe;
    studioSemaphores[5] = uxSemaphoreGetCount(countProbe);
    studioSemaphores[6] = (uintptr_t)binaryProbe;
    studioSemaphores[7] = uxSemaphoreGetCount(binaryProbe);
    studioSemaphores[0] = 0x314d5346u;
    for (unsigned i = 0; i < 4; ++i) {
        BaseType_t ok = xSemaphoreTake(countProbe, i == 3 ? 3 : 0);
        recordSem(xTaskGetTickCount(), countProbe, i == 3 ? takeTimed : takeNow,
                  ok == pdTRUE, uxSemaphoreGetCount(countProbe), 2);
    }
    for (unsigned i = 0; i < 6; ++i) {
        BaseType_t ok = xSemaphoreGive(countProbe);
        recordSem(xTaskGetTickCount(), countProbe, giveTask, ok == pdTRUE,
                  uxSemaphoreGetCount(countProbe), 2);
    }
    recordSem(xTaskGetTickCount(), binaryProbe, waitBegin, 2, uxSemaphoreGetCount(binaryProbe), 2);
    countdown = 3;
    BaseType_t ok = xSemaphoreTake(binaryProbe, 12);
    recordSem(xTaskGetTickCount(), binaryProbe, acquired, ok == pdTRUE,
              uxSemaphoreGetCount(binaryProbe), 2);
}

/* 相同的 Low / High / Events 三个任务，依次对比单锁、二值信号量、双锁。
 * Events 在这里充当中优先级干扰任务。实验完成后继续原有的按键实验。 */
static TaskHandle_t mediumHandle;
static SemaphoreHandle_t studyGates[3];
volatile uint32_t studioLockStudy[8 + 24 * 8];
static volatile unsigned studyRound;

enum { held = 1, competing, mediumRuns, beforeRelease, returned, secondReturned, highTook };
static SemaphoreHandle_t studyGate(void)
{
    return studyGates[studyRound == 2 ? 1 : 0];
}

static void lockSample(unsigned step)
{
    taskENTER_CRITICAL();
    unsigned n = studioLockStudy[2];
    if (n < 24) {
        studioLockStudy[1] = 1;
        volatile uint32_t *row = studioLockStudy + 8 + 8 * n;
        row[0] = xTaskGetTickCount();
        row[1] = studyRound;
        row[2] = step;
        row[3] = uxTaskPriorityGet(lowHandle);
        row[4] = (uintptr_t)studyGate();
        /* 二值信号量没有互斥量持有者，不读取它的持有者字段。 */
        row[5] = studyRound == 2 ? 0 : (uintptr_t)xSemaphoreGetMutexHolder(studyGate());
        row[6] = (uintptr_t)xSemaphoreGetMutexHolder(studyGates[2]);
        row[7] = uxSemaphoreGetCount(studyGate());
        studioLockStudy[2] = n + 1;
        studioLockStudy[1] = 0;
    }
    taskEXIT_CRITICAL();
}

static void lowStudy(void)
{
    ulTaskNotifyTake(pdTRUE, portMAX_DELAY);
    studioLockStudy[3] = (uintptr_t)lowHandle;
    studioLockStudy[4] = (uintptr_t)mediumHandle;
    studioLockStudy[5] = (uintptr_t)highHandle;
    studioLockStudy[6] = uxTaskPriorityGet(lowHandle);
    studioLockStudy[7] = uxTaskPriorityGet(highHandle);
    studioLockStudy[0] = 0x314b434cu;
    for (studyRound = 1; studyRound <= 3; ++studyRound) {
        if (xSemaphoreTake(studyGate(), 0) != pdTRUE) fault();
        if (studyRound == 3 && xSemaphoreTake(studyGates[2], 0) != pdTRUE) fault();
        lockSample(held);
        /* 同一轮中两项通知都发出后才允许调度，避免引入发送时差。 */
        vTaskSuspendAll();
        xTaskNotifyGive(highHandle);
        xTaskNotifyGive(mediumHandle);
        xTaskResumeAll();
        lockSample(beforeRelease);
        if (xSemaphoreGive(studyGate()) != pdTRUE) fault();
        lockSample(returned);
        if (studyRound == 3) {
            if (xSemaphoreGive(studyGates[2]) != pdTRUE) fault();
            lockSample(secondReturned);
        }
    }
}

/* FSG1：每行记录 Tick、操作、执行任务、事件组或通知索引、操作数、
 * 操作前的值或 API 返回快照、操作后的值和结果。32 条独立环形记录。 */
volatile uint32_t studioSignals[4 + 32 * 8];
enum { postBits = 1, waitAllBegin, waitAnyResult, waitAllResult,
       incrementValue, setValueBits, noOverwrite, overwrite, notifyResult };
#define EVENT_MASK ((1u << 2) | (1u << 6))
static void signalEvent(unsigned op, uint32_t operand, uint32_t value,
                        uint32_t after, unsigned result)
{
    taskENTER_CRITICAL();
    unsigned n = studioSignals[2];
    if (n != UINT32_MAX) {
        studioSignals[1] = 1;
        volatile uint32_t *row = studioSignals + 4 + (n % 32) * 8;
        row[0] = xTaskGetTickCount();
        row[1] = op;
        row[2] = (uintptr_t)xTaskGetCurrentTaskHandle();
        row[3] = op <= waitAllResult ? (uintptr_t)inputs : 1;
        row[4] = operand;
        row[5] = value;
        row[6] = after;
        row[7] = result;
        studioSignals[0] = 0x31475346u;
        studioSignals[2] = n + 1;
        studioSignals[1] = 0;
    }
    taskEXIT_CRITICAL();
}

static void reportWait(BaseType_t all, TickType_t ticks)
{
    if (all) signalEvent(waitAllBegin, EVENT_MASK, xEventGroupGetBits(inputs), 0, 2);
    EventBits_t value = xEventGroupWaitBits(inputs, EVENT_MASK, pdTRUE, all, ticks);
    unsigned matched = all ? (value & EVENT_MASK) == EVENT_MASK : (value & EVENT_MASK) != 0;
    signalEvent(all ? waitAllResult : waitAnyResult, EVENT_MASK, value,
                xEventGroupGetBits(inputs), matched);
}

static void setInputs(EventBits_t mask)
{
    /* 先记录发起操作。事件组可能在 SetBits 返回前已被更高优先级任务清位。 */
    signalEvent(postBits, mask, xEventGroupGetBits(inputs), 0, 2);
    xEventGroupSetBits(inputs, mask);
}

static void sendNotice(unsigned op, uint32_t value, eNotifyAction action)
{
    uint32_t before;
    BaseType_t ok = xTaskNotifyAndQueryIndexed(highHandle, 1, value, action, &before);
    signalEvent(op, value, before, ulTaskNotifyValueClearIndexed(highHandle, 1, 0), ok == pdPASS);
}

static void runSignals(void)
{
    /* 仅操作 High 的索引 1，原有实验继续使用任务通知索引 0。 */
    setInputs(1u << 2);
    reportWait(pdFALSE, 0);
    reportWait(pdTRUE, 2);
    sendNotice(incrementValue, 0, eIncrement);
    sendNotice(incrementValue, 0, eIncrement);
    sendNotice(setValueBits, 0x40, eSetBits);
    sendNotice(noOverwrite, 0x99, eSetValueWithoutOverwrite);
    sendNotice(overwrite, 0x45, eSetValueWithOverwrite);
    uint32_t value = 0;
    BaseType_t ok = xTaskNotifyWaitIndexed(1, 0, EVENT_MASK, &value, 0);
    signalEvent(notifyResult, EVENT_MASK, value, ulTaskNotifyValueClearIndexed(highHandle, 1, 0), ok == pdTRUE);
    ok = xTaskNotifyWaitIndexed(1, 0, 0, &value, 2);
    signalEvent(notifyResult, 0, value, ulTaskNotifyValueClearIndexed(highHandle, 1, 0), ok == pdTRUE);
}

static void low(void *arg)
{
    lowStudy();
    for (;;) {
        xSemaphoreTake(busLock, portMAX_DELAY);
        /* Deliberate wait while holding a mutex for the inheritance exercise. */
        xSemaphoreTake(releaseLow, portMAX_DELAY);
        ulTaskNotifyTake(pdTRUE, 0);
        while (xSemaphoreTake(tokens, 0) == pdTRUE) {}
        xSemaphoreGive(busLock);
        vTaskDelay(100);
    }
}

static void high(void *arg)
{
    runSignals();
    runSemaphoreProbe();
    xTaskNotifyGive(lowHandle);
    for (unsigned i = 0; i < 3; ++i) {
        ulTaskNotifyTake(pdTRUE, portMAX_DELAY);
        lockSample(competing);
        if (xSemaphoreTake(studyGate(), portMAX_DELAY) != pdTRUE) fault();
        lockSample(highTook);
        if (xSemaphoreGive(studyGate()) != pdTRUE) fault();
    }
    for (;;) {
        xSemaphoreTake(startHigh, portMAX_DELAY);
        xSemaphoreTake(busLock, portMAX_DELAY);
        xSemaphoreGive(busLock);
    }
}

static void events(void *arg)
{
    for (unsigned i = 0; i < 3; ++i) {
        ulTaskNotifyTake(pdTRUE, portMAX_DELAY);
        lockSample(mediumRuns);
    }
    for (;;) {
        reportWait(pdTRUE, portMAX_DELAY);
        if (xSemaphoreGive(tokens) == pdTRUE) xTaskNotifyGive(lowHandle);
    }
}

static void keys(void *arg)
{
    unsigned previous = 0;
    for (;;) {
        unsigned down = (REG(0x40020010) & 1U) | ((~REG(0x40021010) >> 1) & 14U);
        unsigned edge = down & ~previous;
        previous = down;
        if (edge & 1) xSemaphoreGive(startHigh);
        if (edge & 2) xSemaphoreGive(releaseLow);
        if (edge & 4) setInputs(1U<<2);
        if (edge & 8) setInputs(1U<<6);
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
    studyGates[0] = xSemaphoreCreateMutex();
    studyGates[1] = xSemaphoreCreateBinary();
    studyGates[2] = xSemaphoreCreateMutex();
    if (!studyGates[0] || !studyGates[1] || !studyGates[2] ||
        xSemaphoreGive(studyGates[1]) != pdTRUE) fault();
    busLock = xSemaphoreCreateMutex();
    startHigh = xSemaphoreCreateBinary();
    releaseLow = xSemaphoreCreateBinary();
    tokens = xSemaphoreCreateCounting(3, 0);
    countProbe = xSemaphoreCreateCounting(5, 2);
    binaryProbe = xSemaphoreCreateBinary();
    if (!countProbe || !binaryProbe) fault();
    inputs = xEventGroupCreate();
    if (!busLock || !startHigh || !releaseLow || !tokens || !inputs) fault();
    if (xTaskCreate(low, "Low", 256, NULL, 1, &lowHandle) != pdPASS ||
        xTaskCreate(high, "High", 256, NULL, 4, &highHandle) != pdPASS ||
        xTaskCreate(events, "Events", 256, NULL, 3, &mediumHandle) != pdPASS ||
        xTaskCreate(keys, "Keys", 256, NULL, 2, NULL) != pdPASS) fault();
    vTaskStartScheduler();
    fault();
}

/* Alternate F401 teaching build. No voice commands or credential processing. */
#include "FreeRTOS.h"
#include "task.h"
#include "queue.h"
#include "semphr.h"
#include "event_groups.h"

#define REG(a) (*(volatile uint32_t *)(a))
#define REQUIRE(ok) do { if (!(ok)) fail(); } while (0)
static StaticTask_t taskMemory[2];
static StackType_t stacks[2][256];
static TaskHandle_t producer, consumer;
static QueueHandle_t queue;
static StaticQueue_t queueMemory;
static uint8_t slot[1];
static SemaphoreHandle_t lock, gate;
static StaticSemaphore_t lockMemory, gateMemory;
static EventGroupHandle_t flags;
static StaticEventGroup_t flagMemory;

void *memcpy(void *dst, const void *src, size_t bytes) {
    unsigned char *out = dst;
    const unsigned char *in = src;
    while (bytes--) *out++ = *in++;
    return dst;
}

static void send(uint8_t value) {
    while (!(REG(0x40011000) & 0x80)) {}
    REG(0x40011004) = value;
}

static void fail(void) {
    taskDISABLE_INTERRUPTS();
    send(0xff);
    for (;;) __asm__ volatile("wfi");
}

/* Seven bytes per record. One task evaluates the peer at a fixed observation point. */
static void record(uint8_t event, uint8_t value) {
    taskENTER_CRITICAL();
    BaseType_t high = xTaskGetCurrentTaskHandle() == consumer;
    TickType_t tick = xTaskGetTickCount();
    send(event);
    send(high ? 2 : 1);
    send(uxTaskPriorityGet(NULL));
    send(eTaskGetState(high ? producer : consumer));
    send(tick);
    send(tick >> 8);
    send(value);
    taskEXIT_CRITICAL();
}

static void produce(void *unused) {
    (void)unused;
    uint8_t item = 42;
    REQUIRE(xSemaphoreTake(lock, 0) == pdTRUE);
    record(2, uxQueueMessagesWaiting(queue));
    REQUIRE(xQueueSend(queue, &item, 0) == pdPASS);
    REQUIRE(xSemaphoreGetMutexHolder(lock) == producer);
    record(4, uxQueueMessagesWaiting(queue));
    vTaskDelay(2);
    REQUIRE(xSemaphoreGive(lock) == pdTRUE);
    record(6, xEventGroupGetBits(flags));
    xEventGroupSetBits(flags, 4);
    record(8, xEventGroupGetBits(flags));
    REQUIRE(xSemaphoreGive(gate) == pdTRUE);
    REQUIRE(uxSemaphoreGetCount(gate) == 0);
    record(10, uxQueueMessagesWaiting(queue));
    for (;;) vTaskSuspend(NULL);
}

static void consume(void *unused) {
    (void)unused;
    uint8_t item = 0;
    record(1, uxQueueMessagesWaiting(queue));
    REQUIRE(xQueueReceive(queue, &item, 50) == pdPASS);
    record(3, item);
    REQUIRE(xSemaphoreTake(lock, 50) == pdTRUE);
    REQUIRE(xSemaphoreGetMutexHolder(lock) == consumer);
    record(5, uxQueueMessagesWaiting(queue));
    REQUIRE(xSemaphoreGive(lock) == pdTRUE);
    EventBits_t result = xEventGroupWaitBits(flags, 4, pdTRUE, pdTRUE, 50);
    record(7, result);
    REQUIRE(xSemaphoreTake(gate, 50) == pdTRUE);
    record(9, uxSemaphoreGetCount(gate));
    TickType_t start = xTaskGetTickCount();
    REQUIRE(xQueueReceive(queue, &item, 5) == errQUEUE_EMPTY);
    record(11, xTaskGetTickCount() - start);
    for (;;) vTaskSuspend(NULL);
}

void createSyncTasks(void) {
    queue = xQueueCreateStatic(1, 1, slot, &queueMemory);
    lock = xSemaphoreCreateMutexStatic(&lockMemory);
    gate = xSemaphoreCreateBinaryStatic(&gateMemory);
    flags = xEventGroupCreateStatic(&flagMemory);
    REQUIRE(queue && lock && gate && flags);
    producer = xTaskCreateStatic(produce, "Produce", 256, NULL, 1, stacks[0], &taskMemory[0]);
    consumer = xTaskCreateStatic(consume, "Consume", 256, NULL, 3, stacks[1], &taskMemory[1]);
    REQUIRE(producer && consumer);
}

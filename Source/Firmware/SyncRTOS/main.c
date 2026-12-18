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

static void low(void *arg)
{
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
    for (;;) {
        xSemaphoreTake(startHigh, portMAX_DELAY);
        xSemaphoreTake(busLock, portMAX_DELAY);
        xSemaphoreGive(busLock);
    }
}

static void events(void *arg)
{
    for (;;) {
        xEventGroupWaitBits(inputs, (1U<<2) | (1U<<6), pdTRUE, pdTRUE, portMAX_DELAY);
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
        if (edge & 4) xEventGroupSetBits(inputs, 1U<<2);
        if (edge & 8) xEventGroupSetBits(inputs, 1U<<6);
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
    busLock = xSemaphoreCreateMutex();
    startHigh = xSemaphoreCreateBinary();
    releaseLow = xSemaphoreCreateBinary();
    tokens = xSemaphoreCreateCounting(3, 0);
    inputs = xEventGroupCreate();
    if (!busLock || !startHigh || !releaseLow || !tokens || !inputs) fault();
    if (xTaskCreate(low, "Low", 256, NULL, 1, &lowHandle) != pdPASS ||
        xTaskCreate(high, "High", 256, NULL, 4, NULL) != pdPASS ||
        xTaskCreate(events, "Events", 256, NULL, 3, NULL) != pdPASS ||
        xTaskCreate(keys, "Keys", 256, NULL, 2, NULL) != pdPASS) fault();
    vTaskStartScheduler();
    fault();
}

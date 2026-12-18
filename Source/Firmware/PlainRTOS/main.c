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

QueueHandle_t xQueue1;
static void task(void *arg)
{
    for (;;) {
        TickType_t start = xTaskGetTickCount();
        while (xTaskGetTickCount() == start) {}
        vTaskDelay((TickType_t)(uintptr_t)arg);
    }
}

void Reset_Handler(void)
{
    uint32_t *src = &_data;
    for (uint32_t *dst = &_sdata; dst < &_edata;) *dst++ = *src++;
    for (uint32_t *dst = &_sbss; dst < &_ebss;) *dst++ = 0;
    xQueue1 = xQueueCreate(5, sizeof(uint32_t));
    uint32_t value = 407;
    xQueueSend(xQueue1, &value, 0);
    xTaskCreate(task, "Task1", 256, (void *)4, 3, NULL);
    xTaskCreate(task, "Task2", 512, (void *)9, 2, NULL);
    vTaskStartScheduler();
    fault();
}

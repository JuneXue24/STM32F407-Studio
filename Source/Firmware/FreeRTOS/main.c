#include "FreeRTOS.h"
#include "task.h"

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
#define REG(addr) (*(volatile uint32_t *)(addr))
static StaticTask_t tasks[2];
static StackType_t stacks[2][256];

/* Busy work for teaching only. Sensor can preempt Logger during its four ticks. */
static void blink(void *arg)
{
    const unsigned id = (unsigned)(uintptr_t)arg;
    const uint32_t pin = 1U << (4 + id);
    unsigned on = 0;
    for (;;) {
        REG(0x40020818) = (on ^= 1) ? pin << 16 : pin;
        TickType_t start = xTaskGetTickCount();
        while (xTaskGetTickCount() - start < (id ? 4U : 1U)) {}
        vTaskDelay(id ? 8 : 4);
    }
}

void Reset_Handler(void)
{
    uint32_t *src = &_data;
    for (uint32_t *dst = &_sdata; dst < &_edata;) *dst++ = *src++;
    for (uint32_t *dst = &_sbss; dst < &_ebss;) *dst++ = 0;
    REG(0x40023830) |= 4;
    REG(0x40020800) = (REG(0x40020800) & ~0xf00U) | 0x500;
    REG(0x40020818) = 0x30;
    xTaskCreateStatic(blink, "Sensor", 256, (void *)0, 3, stacks[0], &tasks[0]);
    xTaskCreateStatic(blink, "Logger", 256, (void *)1, 1, stacks[1], &tasks[1]);
    vTaskStartScheduler();
    fault();
}

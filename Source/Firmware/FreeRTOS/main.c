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
void vApplicationTickHook(void)
{
    tickCycles += PERIOD;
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
    REG(0x40021000) &= ~(3U << 4);
    REG(0x40020000) &= ~3U;
    REG(0x40020800) = (REG(0x40020800) & ~0x3f00U) | 0x1500;
    REG(0x40020818) = 0x70;
    xTaskCreateStatic(blink, "Sensor", 256, (void *)0, 3, stacks[0], &tasks[0]);
    xTaskCreateStatic(blink, "Logger", 256, (void *)1, 1, stacks[1], &tasks[1]);
    beaconTask = xTaskCreateStatic(beacon, "Beacon", 256, NULL, 2, stacks[2], &tasks[2]);
    vTaskStartScheduler();
    fault();
}

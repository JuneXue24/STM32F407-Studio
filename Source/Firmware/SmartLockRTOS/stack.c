/* Bounded F401 exercise. Sample the task PSP, not the handler MSP. */
#include "FreeRTOS.h"
#include "task.h"

#define REG(a) (*(volatile uint32_t *)(a))
enum { capacity = 384, localWords = 24, levels = 3 };
_Static_assert(sizeof(StackType_t) == 4, "This lesson counts 32-bit stack words.");
static StaticTask_t task;
static StackType_t storage[capacity];
static uint8_t sequence;

static void send(uint8_t value) {
    while (!(REG(0x40011000) & 0x80)) {}
    REG(0x40011004) = value;
}

static void word(uint16_t value) {
    send(value);
    send(value >> 8);
}

__attribute__((noipa)) static void sample(unsigned depth) {
    uintptr_t psp;
    __asm__ volatile("mrs %0, psp" : "=r"(psp) :: "memory");
    uintptr_t base = (uintptr_t)storage;
    if (psp < base || psp >= base + sizeof(storage) || (psp - base) % 4) {
        send(0xff);
        for (;;) vTaskSuspend(NULL);
    }
    unsigned minimum = uxTaskGetStackHighWaterMark(NULL);
    send(++sequence);
    send(depth);
    word((psp - base) / sizeof(StackType_t));
    word(minimum);
}

/* Touch every word and verify it after returning from the inner call. */
__attribute__((noipa)) static void nested(unsigned depth) {
    volatile StackType_t local[localWords];
    for (unsigned i = 0; i < localWords; ++i) local[i] = depth * 256 + i;
    sample(depth);
    if (depth < levels) {
        nested(depth + 1);
        sample(depth);
    }
    for (unsigned i = 0; i < localWords; ++i)
        if (local[i] != depth * 256 + i) send(0xff);
}

static void inspect(void *unused) {
    (void)unused;
    send('S'); send('T'); send('K'); send('1');
    word(capacity);
    word(localWords);
    sample(0);
    nested(1);
    sample(0);
    for (;;) vTaskSuspend(NULL);
}

void createStackTask(void) {
    if (!xTaskCreateStatic(inspect, "Frames", capacity, NULL, 2, storage, &task))
        for (;;) __asm__ volatile("wfi");
}

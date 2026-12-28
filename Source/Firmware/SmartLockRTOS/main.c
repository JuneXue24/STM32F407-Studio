/* Original teaching fixture. Only GPIOC 4/5, USART1 TX and the kernel tick. */
#include "FreeRTOS.h"
#include "task.h"

/* xTaskCreateStatic clears its TCB. No C library is linked. */
void *memset(void *dst, int value, size_t bytes) {
    unsigned char *p = dst;
    while (bytes--) *p++ = (unsigned char)value;
    return dst;
}

#define REG(a) (*(volatile uint32_t *)(a))
extern uint32_t _sbss, _ebss, _data, _sdata, _edata;
extern void vPortSVCHandler(void), xPortPendSVHandler(void), xPortSysTickHandler(void);
void Reset_Handler(void);
static void fault(void) { for (;;) __asm__ volatile("wfi"); }
__attribute__((section(".vectors"), used))
const uintptr_t vectors[16] = {
    0x20018000, (uintptr_t)Reset_Handler, (uintptr_t)fault, (uintptr_t)fault,
    (uintptr_t)fault, (uintptr_t)fault, (uintptr_t)fault, 0, 0, 0, 0,
    (uintptr_t)vPortSVCHandler, (uintptr_t)fault, 0,
    (uintptr_t)xPortPendSVHandler, (uintptr_t)xPortSysTickHandler
};
static StaticTask_t tasks[3];
static StackType_t stacks[3][256];
static TaskHandle_t second;

#ifdef SMARTLOCK_TRACE
/* Completion reason, minimum unused stack words per task, sends and takes. */
volatile uint32_t lessonStats[6];
#define REPORT(i, value) (lessonStats[i] = (value))
#define STACK(i) REPORT(i, uxTaskGetStackHighWaterMark(NULL))
#else
#define REPORT(i, value) ((void)0)
#define STACK(i) ((void)0)
#endif
void vApplicationIdleHook(void) { __asm__ volatile("wfi"); }

static void line(const char *s) {
    while (*s) {
        while (!(REG(0x40011000) & 0x80)) {}
        REG(0x40011004) = *s++;
    }
}
static unsigned pc4(void) { return (REG(0x40020810) >> 4) & 1; }
static void pc5(unsigned high) { REG(0x40020818) = 1u << (high ? 5 : 21); }

/* Preserve the named entry even at -Os for the read-only CPU observer. */
__attribute__((noipa)) void NV400_SendCMD(unsigned command) {
    pc5(0);
    vTaskDelay(75);
    for (unsigned i = 0; i < 8; i++, command >>= 1) {
        pc5(1);
        vTaskDelay(command & 1 ? 6 : 2);
        pc5(0);
        vTaskDelay(command & 1 ? 2 : 6);
    }
    pc5(1);
}

static void stop(const char *message) {
    line(message);
    for (;;) vTaskSuspend(NULL);
}
void Task2(void *unused) {
    (void)unused;
    if (ulTaskNotifyTake(pdTRUE, pdMS_TO_TICKS(20)) != 1) stop("MissedNotify\n");
    REPORT(5, 1);
    STACK(3);
    stop("Task2\n");
}
void Task1(void *unused) {
    (void)unused;
    line("Task1\n");
    if (xTaskNotifyGive(second) == pdPASS) REPORT(4, 1);
    STACK(2);
    stop("");
}
void Start_TaskFunction(void *unused) {
    (void)unused;
    line("Start\n");
    vTaskDelay(pdMS_TO_TICKS(1));
    unsigned idle = pc4();
    NV400_SendCMD(0x12);
    for (unsigned i = 0; pc4() == idle; i++) {
        if (i == 10) { REPORT(0, 2); STACK(1); stop("NoBusy\n"); }
        vTaskDelay(pdMS_TO_TICKS(1));
    }
    line("Busy\n");
    for (unsigned i = 0; pc4() != idle; i++) {
        if (i == 100) { REPORT(0, 3); STACK(1); stop("Timeout\n"); }
        vTaskDelay(pdMS_TO_TICKS(1));
    }
    line("Idle\n");
    second = xTaskCreateStatic(Task2, "Second", 256, NULL, 1, stacks[2], &tasks[2]);
    if (!second || !xTaskCreateStatic(Task1, "First", 256, NULL, 2, stacks[1], &tasks[1]))
        stop("CreateFailed\n");
    REPORT(0, 1);
    STACK(1);
    stop("");
}
void Reset_Handler(void) {
    uint32_t *src = &_data;
    for (uint32_t *dst = &_sdata; dst < &_edata;) *dst++ = *src++;
    for (uint32_t *dst = &_sbss; dst < &_ebss;) *dst++ = 0;
    /* Same 25 MHz HSE / 25 * 336 / 4 as the existing F401 clock probe. */
    REG(0x40023800) |= 1u << 16;
    while (!(REG(0x40023800) & (1u << 17))) {}
    REG(0x40023c00) = 2;
    REG(0x40023804) = 0x07415419;
    REG(0x40023800) |= 1u << 24;
    while (!(REG(0x40023800) & (1u << 25))) {}
    REG(0x40023808) = 0x1002;
    while ((REG(0x40023808) & 12) != 8) {}
    REG(0x40023830) |= 4;
    REG(0x40023844) |= 1u << 4;
    REG(0x40020800) = 1u << 10;
    REG(0x40011008) = 729;
    REG(0x4001100c) = 0x2008;
    pc5(1);
#ifdef SMARTLOCK_SYNC
    extern void createSyncTasks(void);
    createSyncTasks();
#elif defined(SMARTLOCK_STACK)
    extern void createStackTask(void);
    createStackTask();
#else
    TaskHandle_t start = xTaskCreateStatic(Start_TaskFunction, "Start", 256, NULL, 3, stacks[0], &tasks[0]);
    if (!start) fault();
#ifdef SMARTLOCK_HOLD
    /* Keep the scheduler symbols linked, but never pass this gate in the fixture. */
    static volatile unsigned hold = 1;
    line("BeforeScheduler\n");
    while (hold) __asm__ volatile("wfi");
#elif defined(SMARTLOCK_SUSPENDED)
    vTaskSuspend(start);
    line("StartSuspended\n");
#endif
#endif
    vTaskStartScheduler();
    fault();
}

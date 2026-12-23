#include <stdint.h>

/*
 * IndustrialEdge-F407-Pro 最小可验证子工程固件（v0.42.0 · Build 170）
 *
 * 说明：
 * - 用于在尚无外部完整 IndustrialEdge-F407-Pro 源码仓库可构建前，验证从 0x08000000
 *   复位向量启动至项目初始化里程碑、USART2 项目特有日志输出与 SRAM 身份遥测标记。
 * - 不冒充完整生产固件（milestoneFlags 明确置位 SUBPROJECT_MIN 标志）。
 */

#define REG32(addr) (*(volatile uint32_t *)(addr))

/* RCC / GPIOA / USART2 / SysTick (STM32F407 RM0090) */
#define RCC_AHB1ENR    REG32(0x40023830U)
#define RCC_APB1ENR    REG32(0x40023840U)
#define GPIOA_MODER    REG32(0x40020000U)
#define GPIOA_AFRL     REG32(0x40020020U)

#define USART2_SR      REG32(0x40004400U)
#define USART2_DR      REG32(0x40004404U)
#define USART2_BRR     REG32(0x40004408U)
#define USART2_CR1     REG32(0x4000440CU)

#define SYST_CSR       REG32(0xE000E010U)
#define SYST_RVR       REG32(0xE000E014U)
#define SYST_CVR       REG32(0xE000E018U)

/* 固定 SRAM 身份与初始化里程碑遥测区（0x20000000，16 字 = 64 字节） */
#define IE_TELEMETRY_BASE 0x20000000U
#define IE_MAGIC          0x49454447U /* "IEDG" */
#define IE_SCHEMA_VERSION 1U
#define IE_BOARD_F407     0x0407U

/* 里程碑位定义 */
#define IE_MS_CLOCK_READY      (1U << 0)
#define IE_MS_GPIO_READY       (1U << 1)
#define IE_MS_UART_READY       (1U << 2)
#define IE_MS_SYSTICK_READY    (1U << 3)
#define IE_MS_SUBPROJECT_MIN   (1U << 8)
#define IE_MS_INIT_COMPLETE    (1U << 15)

typedef struct {
    uint32_t magic;
    uint32_t schema_version;
    uint32_t version_major;
    uint32_t version_minor;
    uint32_t version_patch;
    uint32_t board_code;
    uint32_t milestone_flags;
    uint32_t systick_ticks;
    uint32_t banner_bytes_sent;
    uint32_t heartbeat_loops;
    uint32_t reserved[6];
} IndustrialEdgeTelemetry;

#define IE_TEL ((volatile IndustrialEdgeTelemetry *)IE_TELEMETRY_BASE)

static void usart2_putc(uint8_t ch) {
    while ((USART2_SR & (1U << 7)) == 0U) {
        /* wait TXE */
    }
    USART2_DR = ch;
}

static uint32_t usart2_puts(const char *s) {
    uint32_t count = 0U;
    while (*s != '\0') {
        usart2_putc((uint8_t)(*s));
        s++;
        count++;
    }
    return count;
}

void Default_Handler(void) {
    for (;;) {
        __asm__ volatile("wfi");
    }
}

void SysTick_Handler(void) {
    IE_TEL->systick_ticks = IE_TEL->systick_ticks + 1U;
}

void Reset_Handler(void) {
    /* 清零遥测区并写入项目身份头 */
    for (uint32_t i = 0U; i < 16U; i++) {
        REG32(IE_TELEMETRY_BASE + i * 4U) = 0U;
    }
    IE_TEL->magic = IE_MAGIC;
    IE_TEL->schema_version = IE_SCHEMA_VERSION;
    IE_TEL->version_major = 0U;
    IE_TEL->version_minor = 42U;
    IE_TEL->version_patch = 0U;
    IE_TEL->board_code = IE_BOARD_F407;
    IE_TEL->milestone_flags = IE_MS_SUBPROJECT_MIN;

    /* 1. 使能 GPIOA 与 USART2 时钟 */
    RCC_AHB1ENR |= (1U << 0);  /* GPIOAEN */
    RCC_APB1ENR |= (1U << 17); /* USART2EN */
    IE_TEL->milestone_flags |= IE_MS_CLOCK_READY;

    /* 2. 配置 PA2(TX) / PA3(RX) 为 AF7 */
    GPIOA_MODER = (GPIOA_MODER & ~((3U << 4) | (3U << 6))) | ((2U << 4) | (2U << 6));
    GPIOA_AFRL = (GPIOA_AFRL & ~((0xFU << 8) | (0xFU << 12))) | ((7U << 8) | (7U << 12));
    IE_TEL->milestone_flags |= IE_MS_GPIO_READY;

    /* 3. 初始化 USART2 115200 8N1 (APB1=42MHz -> BRR=0x16D) */
    USART2_BRR = 0x016DU;
    USART2_CR1 = (1U << 13) | (1U << 3) | (1U << 2); /* UE | TE | RE */
    IE_TEL->milestone_flags |= IE_MS_UART_READY;

    /* 4. 配置 SysTick 1 ms 中断 */
    SYST_RVR = 168000U - 1U;
    SYST_CVR = 0U;
    SYST_CSR = 7U; /* CLKSOURCE | TICKINT | ENABLE */
    IE_TEL->milestone_flags |= IE_MS_SYSTICK_READY;

    /* 5. 输出项目特有启动身份横幅并置位初始化里程碑完成 */
    IE_TEL->banner_bytes_sent = usart2_puts("IE-F407-PRO:MIN-SUBPROJECT:v0.42.0:INIT_OK\r\n");
    IE_TEL->milestone_flags |= IE_MS_INIT_COMPLETE;

    for (;;) {
        IE_TEL->heartbeat_loops = IE_TEL->heartbeat_loops + 1U;
        __asm__ volatile("wfi");
    }
}

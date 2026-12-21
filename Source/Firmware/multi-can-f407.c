/* STM32F407 Multi-MCU Shared CAN1 Bus Initiator Firmware (v0.37.1)
 * Sends standard ID 0x101 every 5 ms over CAN1 @ 0x40006400 and receives
 * STM32F103 replies on ID 0x201 via CAN1_RX0_IRQHandler (NVIC IRQ 20).
 */
#include <stdint.h>

#define REG32(addr) (*(volatile uint32_t *)(addr))

#define SYST_CSR    REG32(0xE000E010u)
#define SYST_RVR    REG32(0xE000E014u)
#define SYST_CVR    REG32(0xE000E018u)
#define NVIC_ISER0  REG32(0xE000E100u)

#define RCC_AHB1ENR REG32(0x40023830u)
#define GPIOC_MODER REG32(0x40020800u)
#define GPIOC_ODR   REG32(0x40020814u)

#define CAN1_MCR    REG32(0x40006400u)
#define CAN1_MSR    REG32(0x40006404u)
#define CAN1_TSR    REG32(0x40006408u)
#define CAN1_RF0R   REG32(0x4000640Cu)
#define CAN1_IER    REG32(0x40006414u)
#define CAN1_ESR    REG32(0x40006418u)
#define CAN1_BTR    REG32(0x4000641Cu)
#define CAN1_TI0R   REG32(0x40006580u)
#define CAN1_TDT0R  REG32(0x40006584u)
#define CAN1_TDL0R  REG32(0x40006588u)
#define CAN1_TDH0R  REG32(0x4000658Cu)
#define CAN1_RI0R   REG32(0x400065B0u)
#define CAN1_RDT0R  REG32(0x400065B4u)
#define CAN1_RDL0R  REG32(0x400065B8u)
#define CAN1_RDH0R  REG32(0x400065BCu)
#define CAN1_FMR    REG32(0x40006600u)
#define CAN1_FM1R   REG32(0x40006604u)
#define CAN1_FS1R   REG32(0x4000660Cu)
#define CAN1_FFA1R  REG32(0x40006614u)
#define CAN1_FA1R   REG32(0x4000661Cu)
#define CAN1_F0R1   REG32(0x40006640u)
#define CAN1_F0R2   REG32(0x40006644u)

typedef struct {
    uint32_t magic;
    uint32_t role;
    uint32_t nodeAddress;
    uint32_t busKindCode;
    uint32_t txFrames;
    uint32_t rxFrames;
    uint32_t validResponses;
    uint32_t crcErrors;
    uint32_t timeoutErrors;
    uint32_t lastRxId;
    uint32_t lastRxWord0;
    uint32_t lastRxWord1;
    uint32_t lastSeq;
    uint32_t flags;
    uint32_t irqCount;
    uint32_t reserved;
} Telemetry;

#define TELEM ((volatile Telemetry *)0x20000000u)

static volatile uint32_t g_ms;

void Default_Handler(void) {
    while (1) { __asm__ volatile ("wfi"); }
}

void SysTick_Handler(void) {
    g_ms++;
}

void CAN1_RX0_IRQHandler(void) {
    while ((CAN1_RF0R & 0x3u) != 0u) {
        uint32_t rir = CAN1_RI0R;
        uint32_t rdl = CAN1_RDL0R;
        uint32_t rdh = CAN1_RDH0R;
        CAN1_RF0R = (1u << 5); // RFOM0 release
        TELEM->irqCount++;
        TELEM->rxFrames++;
        uint32_t stdId = (rir >> 21) & 0x7FFu;
        TELEM->lastRxId = stdId;
        TELEM->lastRxWord0 = rdl;
        TELEM->lastRxWord1 = rdh;
        if (stdId == 0x201u && (rdl & 0x00FFFFFFu) == 0x00C803F1u) {
            TELEM->validResponses++;
            TELEM->lastSeq = (rdl >> 24) & 0xFFu;
            TELEM->flags |= 0x8u;
            GPIOC_ODR = 0u; // PC4 low -> LED lit
        }
    }
}

void CAN1_SCE_IRQHandler(void) {
    uint32_t esr = CAN1_ESR;
    if (((esr >> 4) & 0x7u) == 6u) {
        TELEM->crcErrors++;
    }
    CAN1_MSR = (1u << 2); // Clear ERRI
}

static void delay_ms(uint32_t ms) {
    uint32_t start = g_ms;
    while ((uint32_t)(g_ms - start) < ms) {
        __asm__ volatile ("nop");
    }
}

void Reset_Handler(void) {
    for (uint32_t i = 0; i < 16u; i++) {
        REG32(0x20000000u + i * 4u) = 0u;
    }
    g_ms = 0u;

    TELEM->magic = 0x4D435542u;
    TELEM->role = 1u;
    TELEM->nodeAddress = 0x101u;
    TELEM->busKindCode = 2u; // CAN1

    RCC_AHB1ENR |= (1u << 2);
    GPIOC_ODR = (1u << 4);
    GPIOC_MODER = (1u << 8);

    // CAN1 init mode
    CAN1_MCR = 1u;
    while ((CAN1_MSR & 1u) == 0u) {}
    CAN1_BTR = 0x001C0005u; // nominal 500 kbps

    // Filter bank 0: 32-bit mask accept-all -> FIFO0
    CAN1_FMR = 1u;
    CAN1_FM1R = 0u;
    CAN1_FS1R = 1u;
    CAN1_FFA1R = 0u;
    CAN1_F0R1 = 0u;
    CAN1_F0R2 = 0u;
    CAN1_FA1R = 1u;
    CAN1_FMR = 0u;

    // Enable FMPIE0 (bit 1) + ERRIE (bit 15)
    CAN1_IER = (1u << 1) | (1u << 15);
    NVIC_ISER0 = (1u << 20) | (1u << 22);

    // Leave init mode -> Normal mode
    CAN1_MCR = 0u;
    while ((CAN1_MSR & 1u) != 0u) {}

    SYST_RVR = 16000u - 1u;
    SYST_CVR = 0u;
    SYST_CSR = 7u;

    TELEM->flags = 1u;
    delay_ms(3u);

    uint32_t seq = 0u;
    while (1) {
        seq++;
        uint32_t prevValid = TELEM->validResponses;
        CAN1_TDT0R = 4u;
        CAN1_TDL0R = 0x00073446u | ((seq & 0xFFu) << 24);
        CAN1_TDH0R = 0u;
        CAN1_TI0R = (0x101u << 21) | 1u; // Std ID 0x101 + TXRQ
        TELEM->txFrames++;
        delay_ms(5u);
        if (TELEM->validResponses == prevValid) {
            TELEM->timeoutErrors++;
        }
    }
}

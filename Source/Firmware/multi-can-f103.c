/* STM32F103C8T6 Multi-MCU Shared CAN1 Bus Responder Firmware (v0.37.1)
 * Receives ID 0x101 via CAN1_RX0_IRQHandler (NVIC IRQ 20) and replies
 * with standard ID 0x201 carrying [0xF1, 0x03, 0xC8, seq].
 */
#include <stdint.h>

#define REG32(addr) (*(volatile uint32_t *)(addr))

#define NVIC_ISER0  REG32(0xE000E100u)
#define RCC_APB2ENR REG32(0x40021018u)
#define GPIOC_CRH   REG32(0x40011004u)
#define GPIOC_ODR   REG32(0x4001100Cu)

#define CAN1_MCR    REG32(0x40006400u)
#define CAN1_MSR    REG32(0x40006404u)
#define CAN1_RF0R   REG32(0x4000640Cu)
#define CAN1_IER    REG32(0x40006414u)
#define CAN1_ESR    REG32(0x40006418u)
#define CAN1_BTR    REG32(0x4000641Cu)
#define CAN1_TI0R   REG32(0x40006580u)
#define CAN1_TDT0R  REG32(0x40006584u)
#define CAN1_TDL0R  REG32(0x40006588u)
#define CAN1_TDH0R  REG32(0x4000658Cu)
#define CAN1_RI0R   REG32(0x400065B0u)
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

static volatile uint32_t g_pending_reply;
static volatile uint32_t g_reply_seq;

void Default_Handler(void) {
    while (1) { __asm__ volatile ("wfi"); }
}

void CAN1_RX0_IRQHandler(void) {
    while ((CAN1_RF0R & 0x3u) != 0u) {
        uint32_t rir = CAN1_RI0R;
        uint32_t rdl = CAN1_RDL0R;
        uint32_t rdh = CAN1_RDH0R;
        CAN1_RF0R = (1u << 5);
        TELEM->irqCount++;
        TELEM->rxFrames++;
        uint32_t stdId = (rir >> 21) & 0x7FFu;
        TELEM->lastRxId = stdId;
        TELEM->lastRxWord0 = rdl;
        TELEM->lastRxWord1 = rdh;
        if (stdId == 0x101u) {
            g_reply_seq = (rdl >> 24) & 0xFFu;
            TELEM->lastSeq = g_reply_seq;
            g_pending_reply = 1u;
        }
    }
}

void CAN1_SCE_IRQHandler(void) {
    uint32_t esr = CAN1_ESR;
    if (((esr >> 4) & 0x7u) == 6u) {
        TELEM->crcErrors++;
    }
    CAN1_MSR = (1u << 2);
}

void Reset_Handler(void) {
    for (uint32_t i = 0; i < 16u; i++) {
        REG32(0x20000000u + i * 4u) = 0u;
    }
    g_pending_reply = 0u;
    g_reply_seq = 0u;

    TELEM->magic = 0x4D435542u;
    TELEM->role = 2u;
    TELEM->nodeAddress = 0x201u;
    TELEM->busKindCode = 2u; // CAN1

    RCC_APB2ENR |= (1u << 4);
    GPIOC_CRH = 0x44244444u;
    GPIOC_ODR = (1u << 13);

    CAN1_MCR = 1u;
    while ((CAN1_MSR & 1u) == 0u) {}
    CAN1_BTR = 0x001C0005u;

    CAN1_FMR = 1u;
    CAN1_FM1R = 0u;
    CAN1_FS1R = 1u;
    CAN1_FFA1R = 0u;
    CAN1_F0R1 = 0u;
    CAN1_F0R2 = 0u;
    CAN1_FA1R = 1u;
    CAN1_FMR = 0u;

    CAN1_IER = (1u << 1) | (1u << 15);
    NVIC_ISER0 = (1u << 20) | (1u << 22);

    CAN1_MCR = 0u;
    while ((CAN1_MSR & 1u) != 0u) {}

    TELEM->flags = 1u;

    while (1) {
        if (g_pending_reply != 0u) {
            uint32_t seq = g_reply_seq;
            g_pending_reply = 0u;
            CAN1_TDT0R = 4u;
            CAN1_TDL0R = 0x00C803F1u | ((seq & 0xFFu) << 24);
            CAN1_TDH0R = 0u;
            CAN1_TI0R = (0x201u << 21) | 1u;
            TELEM->txFrames++;
            TELEM->validResponses++;
            TELEM->flags |= 0x8u;
            GPIOC_ODR = 0u; // PC13 low -> LED lit
        }
    }
}

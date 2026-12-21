/* STM32F407 Multi-MCU Shared RS485 Bus Master Firmware (v0.37.1)
 * Polls Slave 1 (0x01) and Slave 2 (0x02) over USART1 with 8-byte CRC-16/Modbus frames.
 * Writes 16-word MultiMCUNodeTelemetry (magic = 0x4D435542) at 0x20000000.
 */
#include <stdint.h>

#define REG32(addr) (*(volatile uint32_t *)(addr))

#define SYST_CSR    REG32(0xE000E010u)
#define SYST_RVR    REG32(0xE000E014u)
#define SYST_CVR    REG32(0xE000E018u)

#define RCC_AHB1ENR REG32(0x40023830u)
#define RCC_APB2ENR REG32(0x40023844u)

#define GPIOA_MODER REG32(0x40020000u)
#define GPIOA_AFRH  REG32(0x40020024u)
#define GPIOC_MODER REG32(0x40020800u)
#define GPIOC_ODR   REG32(0x40020814u)

#define USART1_SR   REG32(0x40011000u)
#define USART1_DR   REG32(0x40011004u)
#define USART1_BRR  REG32(0x40011008u)
#define USART1_CR1  REG32(0x4001100Cu)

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
    TELEM->irqCount = g_ms;
}

static uint16_t crc16_modbus(const uint8_t *buf, uint32_t len) {
    uint16_t crc = 0xFFFFu;
    for (uint32_t i = 0; i < len; i++) {
        crc ^= buf[i];
        for (uint32_t b = 0; b < 8; b++) {
            if (crc & 1u) crc = (uint16_t)((crc >> 1) ^ 0xA001u);
            else crc >>= 1;
        }
    }
    return crc;
}

static void uart1_send_frame(const uint8_t *buf, uint32_t len) {
    for (uint32_t i = 0; i < len; i++) {
        while ((USART1_SR & (1u << 7)) == 0u) {}
        USART1_DR = buf[i];
    }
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
    TELEM->nodeAddress = 0u;
    TELEM->busKindCode = 1u; // RS485

    // Enable GPIOA, GPIOC, USART1 clocks
    RCC_AHB1ENR |= (1u << 0) | (1u << 2);
    RCC_APB2ENR |= (1u << 4);

    // PC4 LED output, initially off (high)
    GPIOC_ODR = (1u << 4);
    GPIOC_MODER = (1u << 8);

    // PA9/PA10 AF7 for USART1
    GPIOA_MODER = 0x00280000u;
    GPIOA_AFRH = 0x00000770u;

    USART1_BRR = 139u; // 16 MHz / 115200
    USART1_CR1 = 0x200Cu; // UE | TE | RE

    // SysTick 1 ms @ 16 MHz HSI
    SYST_RVR = 16000u - 1u;
    SYST_CVR = 0u;
    SYST_CSR = 7u;

    TELEM->flags = 1u; // ready

    // Allow F103 slaves to finish boot
    delay_ms(3u);

    uint32_t seq = 0u;
    while (1) {
        for (uint8_t addr = 1u; addr <= 2u; addr++) {
            // Drain any stale RX bytes before new request
            while ((USART1_SR & (1u << 5)) != 0u) {
                (void)USART1_DR;
            }

            seq++;
            uint8_t req[8];
            req[0] = addr;
            req[1] = 0x03u;
            req[2] = (uint8_t)(seq & 0xFFu);
            req[3] = 0xA5u;
            req[4] = 0x00u;
            req[5] = 0x01u;
            uint16_t crc = crc16_modbus(req, 6u);
            req[6] = (uint8_t)(crc & 0xFFu);
            req[7] = (uint8_t)(crc >> 8);

            uart1_send_frame(req, 8u);
            TELEM->txFrames++;

            uint8_t rx[8];
            uint32_t got = 0u;
            uint32_t start = g_ms;
            while (got < 8u && (uint32_t)(g_ms - start) < 8u) {
                if ((USART1_SR & (1u << 5)) != 0u) {
                    rx[got++] = (uint8_t)(USART1_DR & 0xFFu);
                }
            }

            if (got < 8u) {
                TELEM->timeoutErrors++;
            } else {
                TELEM->rxFrames++;
                uint16_t expected = crc16_modbus(rx, 6u);
                uint16_t actual = (uint16_t)rx[6] | ((uint16_t)rx[7] << 8);
                if (expected != actual) {
                    TELEM->crcErrors++;
                } else if (rx[0] == addr && rx[1] == 0x03u && rx[3] == 0x5Au) {
                    TELEM->validResponses++;
                    TELEM->lastRxId = rx[0];
                    TELEM->lastSeq = rx[2];
                    uint32_t packed = ((uint32_t)rx[0] << 24) | ((uint32_t)rx[2] << 16)
                                    | ((uint32_t)rx[4] << 8) | (uint32_t)rx[5];
                    if (addr == 1u) {
                        TELEM->lastRxWord0 = packed;
                        TELEM->flags |= 0x2u;
                    } else {
                        TELEM->lastRxWord1 = packed;
                        TELEM->flags |= 0x4u;
                    }
                    if ((TELEM->flags & 0x6u) == 0x6u) {
                        GPIOC_ODR = 0u; // PC4 low -> LED lit
                    }
                }
            }

            delay_ms(3u);
        }
    }
}

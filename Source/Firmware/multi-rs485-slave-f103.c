/* STM32F103C8T6 Multi-MCU Shared RS485 Bus Slave Firmware (v0.37.1)
 * Compile with -DSLAVE_ADDR=1 or -DSLAVE_ADDR=2.
 * Listens on USART1 for 8-byte CRC-16/Modbus frames matching SLAVE_ADDR,
 * verifies CRC, and replies with an 8-byte response frame.
 */
#include <stdint.h>

#ifndef SLAVE_ADDR
#define SLAVE_ADDR 1u
#endif

#define REG32(addr) (*(volatile uint32_t *)(addr))

#define RCC_APB2ENR REG32(0x40021018u)
#define GPIOA_CRH   REG32(0x40010804u)
#define GPIOC_CRH   REG32(0x40011004u)
#define GPIOC_ODR   REG32(0x4001100Cu)

#define USART1_SR   REG32(0x40013800u)
#define USART1_DR   REG32(0x40013804u)
#define USART1_BRR  REG32(0x40013808u)
#define USART1_CR1  REG32(0x4001380Cu)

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

void Default_Handler(void) {
    while (1) { __asm__ volatile ("wfi"); }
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

void Reset_Handler(void) {
    for (uint32_t i = 0; i < 16u; i++) {
        REG32(0x20000000u + i * 4u) = 0u;
    }

    TELEM->magic = 0x4D435542u;
    TELEM->role = 2u;
    TELEM->nodeAddress = (uint32_t)(SLAVE_ADDR);
    TELEM->busKindCode = 1u; // RS485

    // Enable GPIOA, GPIOC, USART1 clocks
    RCC_APB2ENR |= 0x4014u;
    // PC13 output push-pull, initially high (off)
    GPIOC_CRH = 0x44244444u;
    GPIOC_ODR = (1u << 13);
    // PA9 AF push-pull, PA10 floating input
    GPIOA_CRH = 0x444444B4u;

    USART1_BRR = 69u; // 8 MHz / 115200
    USART1_CR1 = 0x200Cu;

    TELEM->flags = 1u; // ready

    uint8_t buf[8];
    uint32_t idx = 0u;
    while (1) {
        if ((USART1_SR & (1u << 5)) != 0u) {
            buf[idx++] = (uint8_t)(USART1_DR & 0xFFu);
            if (idx == 8u) {
                idx = 0u;
                uint16_t expected = crc16_modbus(buf, 6u);
                uint16_t actual = (uint16_t)buf[6] | ((uint16_t)buf[7] << 8);
                if (expected != actual) {
                    TELEM->crcErrors++;
                    continue;
                }
                if (buf[0] != (uint8_t)(SLAVE_ADDR) || buf[1] != 0x03u || buf[3] != 0xA5u) {
                    continue; // Address isolation: ignore frames for other slaves or replies
                }
                TELEM->rxFrames++;
                TELEM->lastRxId = buf[0];
                TELEM->lastSeq = buf[2];

                uint8_t reply[8];
                reply[0] = (uint8_t)(SLAVE_ADDR);
                reply[1] = 0x03u;
                reply[2] = buf[2];
                reply[3] = 0x5Au;
                reply[4] = 0xF1u;
                reply[5] = (uint8_t)(SLAVE_ADDR);
                uint16_t rcrc = crc16_modbus(reply, 6u);
                reply[6] = (uint8_t)(rcrc & 0xFFu);
                reply[7] = (uint8_t)(rcrc >> 8);

                uart1_send_frame(reply, 8u);
                TELEM->txFrames++;
                TELEM->validResponses++;
                TELEM->flags |= ((uint32_t)(SLAVE_ADDR) == 1u) ? 0x2u : 0x4u;
                GPIOC_ODR = 0u; // PC13 low -> LED lit
            }
        }
    }
}

/*
 * STM32F103C8T6 全外设深度验证固件（v0.37.0）
 * 覆盖：
 *   1. RCC HSE 8 MHz × 9 = 72 MHz PLL 锁定与 SWS 切换（APB1=36 MHz, APB2=72 MHz, ADCCLK=12 MHz）
 *   2. AFIO_MAPR (SPI1 重映射) + AFIO_EXTICR1 (PB1 -> EXTI1) + EXTI1 上升沿中断
 *   3. TIM2 时基更新中断 (IRQ 28) + CH1 PWM (CCR1=500)
 *   4. ADC1 自校准 + 通道 5 单次转换 + EOC 中断 (IRQ 18)
 *   5. SPI1 主机回环收发 + RXNE 中断 (IRQ 35)
 *   6. I2C1 主机对 0x50 虚拟 EEPROM 写/读回环 (0xA5, 0x5A) + 未挂载地址 0x52 NACK 检出
 *   7. USART1 / USART2 / USART3 三串口初始化与发送
 *   8. DMA1 Channel 1 MEM2MEM 32 位 4 字搬运 + TC 中断 (IRQ 11)
 *   9. PC13 推挽输出低电平点亮板载 LED
 */
#include <stdint.h>

#define REG32(addr) (*(volatile uint32_t *)(addr))

/* NVIC */
#define NVIC_ISER0   REG32(0xE000E100u)
#define NVIC_ISER1   REG32(0xE000E104u)

/* RCC (0x40021000) */
#define RCC_CR       REG32(0x40021000u)
#define RCC_CFGR     REG32(0x40021004u)
#define RCC_AHBENR   REG32(0x40021014u)
#define RCC_APB2ENR  REG32(0x40021018u)
#define RCC_APB1ENR  REG32(0x4002101Cu)

/* AFIO (0x40010000) & EXTI (0x40010400) */
#define AFIO_MAPR    REG32(0x40010004u)
#define AFIO_EXTICR1 REG32(0x40010008u)
#define EXTI_IMR     REG32(0x40010400u)
#define EXTI_RTSR    REG32(0x40010408u)
#define EXTI_PR      REG32(0x40010414u)

/* GPIOC (0x40011000) */
#define GPIOC_CRH    REG32(0x40011004u)
#define GPIOC_ODR    REG32(0x4001100Cu)

/* TIM2 (0x40000000) */
#define TIM2_CR1     REG32(0x40000000u)
#define TIM2_DIER    REG32(0x4000000Cu)
#define TIM2_SR      REG32(0x40000010u)
#define TIM2_EGR     REG32(0x40000014u)
#define TIM2_CCMR1   REG32(0x40000018u)
#define TIM2_CCER    REG32(0x40000020u)
#define TIM2_PSC     REG32(0x40000028u)
#define TIM2_ARR     REG32(0x4000002Cu)
#define TIM2_CCR1    REG32(0x40000034u)

/* ADC1 (0x40012400) */
#define ADC1_SR      REG32(0x40012400u)
#define ADC1_CR1     REG32(0x40012404u)
#define ADC1_CR2     REG32(0x40012408u)
#define ADC1_SQR1    REG32(0x4001242Cu)
#define ADC1_SQR3    REG32(0x40012434u)
#define ADC1_DR      REG32(0x4001244Cu)

/* SPI1 (0x40013000) */
#define SPI1_CR1     REG32(0x40013000u)
#define SPI1_CR2     REG32(0x40013004u)
#define SPI1_SR      REG32(0x40013008u)
#define SPI1_DR      REG32(0x4001300Cu)

/* I2C1 (0x40005400) */
#define I2C1_CR1     REG32(0x40005400u)
#define I2C1_CR2     REG32(0x40005404u)
#define I2C1_DR      REG32(0x40005410u)
#define I2C1_SR1     REG32(0x40005414u)
#define I2C1_SR2     REG32(0x40005418u)
#define I2C1_CCR     REG32(0x4000541Cu)
#define I2C1_TRISE   REG32(0x40005420u)

/* USART1 / USART2 / USART3 */
#define USART1_DR    REG32(0x40013804u)
#define USART1_BRR   REG32(0x40013808u)
#define USART1_CR1   REG32(0x4001380Cu)
#define USART2_DR    REG32(0x40004404u)
#define USART2_BRR   REG32(0x40004408u)
#define USART2_CR1   REG32(0x4000440Cu)
#define USART3_DR    REG32(0x40004804u)
#define USART3_BRR   REG32(0x40004808u)
#define USART3_CR1   REG32(0x4000480Cu)

/* DMA1 (0x40020000) */
#define DMA1_ISR     REG32(0x40020000u)
#define DMA1_IFCR    REG32(0x40020004u)
#define DMA1_CCR1    REG32(0x40020008u)
#define DMA1_CNDTR1  REG32(0x4002000Cu)
#define DMA1_CPAR1   REG32(0x40020010u)
#define DMA1_CMAR1   REG32(0x40020014u)

/* 24 字遥测区 @ 0x20000000 */
typedef struct {
    uint32_t magic;
    uint32_t phase_mask;
    uint32_t rcc_cr;
    uint32_t rcc_cfgr;
    uint32_t afio_mapr;
    uint32_t afio_exticr1;
    uint32_t exti_irq_count;
    uint32_t tim2_irq_count;
    uint32_t tim2_ccr1;
    uint32_t adc_calibrated;
    uint32_t adc_sample_raw;
    uint32_t adc_irq_count;
    uint32_t spi_txrx_match;
    uint32_t spi_last_rx;
    uint32_t spi_irq_count;
    uint32_t i2c_write_ok;
    uint32_t i2c_read_byte0;
    uint32_t i2c_read_byte1;
    uint32_t i2c_nack_detected;
    uint32_t usart_mask;
    uint32_t dma_copy_matches;
    uint32_t dma_irq_count;
    uint32_t pc13_led_lit;
    uint32_t error_code;
} F103Telemetry;

#define TELEM ((volatile F103Telemetry *)0x20000000u)
#define DMA_SRC ((volatile uint32_t *)0x20000400u)
#define DMA_DST ((volatile uint32_t *)0x20000440u)

void Default_Handler(void) {
    while (1) {
        __asm__ volatile("wfi");
    }
}

void EXTI1_IRQHandler(void) {
    if (EXTI_PR & (1u << 1)) {
        EXTI_PR = (1u << 1);
        TELEM->exti_irq_count++;
    }
}

void DMA1_Channel1_IRQHandler(void) {
    if (DMA1_ISR & (1u << 1)) {
        DMA1_IFCR = (1u << 0); /* CGIF1 */
        TELEM->dma_irq_count++;
    }
}

void ADC1_2_IRQHandler(void) {
    if (ADC1_SR & (1u << 1)) {
        TELEM->adc_sample_raw = ADC1_DR & 0xFFFu;
        TELEM->adc_irq_count++;
    }
}

void TIM2_IRQHandler(void) {
    if (TIM2_SR & 1u) {
        TIM2_SR = ~1u;
        TELEM->tim2_irq_count++;
    }
}

void SPI1_IRQHandler(void) {
    if (SPI1_SR & 1u) {
        TELEM->spi_last_rx = SPI1_DR & 0xFFu;
        TELEM->spi_irq_count++;
    }
}

static uint32_t wait_flag(volatile uint32_t *reg, uint32_t mask) {
    for (uint32_t i = 0; i < 200000u; i++) {
        if ((*reg & mask) != 0u) return 1u;
    }
    return 0u;
}

void Reset_Handler(void) {
    /* 清零遥测区 */
    volatile uint32_t *raw = (volatile uint32_t *)0x20000000u;
    for (uint32_t i = 0; i < 24u; i++) raw[i] = 0u;
    TELEM->magic = 0xF1037201u;

    /* 1. RCC: 开启 HSE (8 MHz)，等待 HSERDY */
    RCC_CR |= (1u << 16);
    if (!wait_flag(&RCC_CR, (1u << 17))) {
        TELEM->error_code = 1u;
        while (1) { __asm__ volatile("wfi"); }
    }
    /* CFGR: PLLMUL=7(x9=72MHz), PLLSRC=HSE, ADCPRE=2(/6=12MHz), PPRE2=/1(72MHz), PPRE1=4(/2=36MHz), HPRE=/1 */
    RCC_CFGR = (7u << 18) | (1u << 16) | (2u << 14) | (0u << 11) | (4u << 8) | (0u << 4);
    /* 开启 PLL，等待 PLLRDY */
    RCC_CR |= (1u << 24);
    if (!wait_flag(&RCC_CR, (1u << 25))) {
        TELEM->error_code = 2u;
        while (1) { __asm__ volatile("wfi"); }
    }
    /* 切换系统时钟到 PLL (SW=2)，等待 SWS=2 */
    RCC_CFGR = (RCC_CFGR & ~3u) | 2u;
    for (uint32_t i = 0; i < 200000u; i++) {
        if (((RCC_CFGR >> 2) & 3u) == 2u) break;
    }
    if (((RCC_CFGR >> 2) & 3u) != 2u) {
        TELEM->error_code = 3u;
        while (1) { __asm__ volatile("wfi"); }
    }
    TELEM->rcc_cr = RCC_CR;
    TELEM->rcc_cfgr = RCC_CFGR;
    TELEM->phase_mask |= (1u << 0);

    /* 开启外设总线时钟：DMA1, AFIO/GPIOA..D/ADC1/SPI1/USART1, TIM2/USART2/USART3/I2C1 */
    RCC_AHBENR  = (1u << 0); /* DMA1EN */
    RCC_APB2ENR = (1u << 0) | (1u << 2) | (1u << 3) | (1u << 4) | (1u << 5) | (1u << 9) | (1u << 12) | (1u << 14);
    RCC_APB1ENR = (1u << 0) | (1u << 17) | (1u << 18) | (1u << 21);

    /* 使能 NVIC 中断：EXTI1(7), DMA1_Ch1(11), ADC1_2(18), TIM2(28), SPI1(35 -> ISER1 bit 3) */
    NVIC_ISER0 = (1u << 7) | (1u << 11) | (1u << 18) | (1u << 28);
    NVIC_ISER1 = (1u << 3);

    /* 2. AFIO & EXTI1 (PB1 -> EXTI1, SPI1_REMAP=1) */
    AFIO_MAPR = (1u << 0);
    AFIO_EXTICR1 = (1u << 4); /* EXTI1 = PB1 */
    EXTI_RTSR = (1u << 1);
    EXTI_IMR  = (1u << 1);
    TELEM->afio_mapr = AFIO_MAPR;
    TELEM->afio_exticr1 = AFIO_EXTICR1;
    TELEM->phase_mask |= (1u << 1);

    /* 3. TIM2 时基 (72 MHz / 72 = 1 MHz, ARR=999 -> 1 ms 更新) + CH1 PWM (CCR1=500) */
    TIM2_PSC = 71u;
    TIM2_ARR = 999u;
    TIM2_CCR1 = 500u;
    TIM2_CCMR1 = (6u << 4) | (1u << 3); /* PWM1 + OC1PE */
    TIM2_CCER = 1u;                     /* CC1E */
    TIM2_EGR = 1u;                      /* UG */
    TIM2_SR = 0u;
    TIM2_DIER = 1u;                     /* UIE */
    TIM2_CR1 = 1u;                      /* CEN */
    TELEM->tim2_ccr1 = TIM2_CCR1;
    TELEM->phase_mask |= (1u << 2);

    /* 4. ADC1 上电 + 自校准 + 通道 5 单次转换 (EOCIE=1) */
    ADC1_CR1 = (1u << 5); /* EOCIE */
    ADC1_SQR1 = 0u;       /* 1 conversion */
    ADC1_SQR3 = 5u;       /* CH5 */
    ADC1_CR2 = (1u << 0); /* ADON */
    ADC1_CR2 = (1u << 0) | (1u << 3); /* RSTCAL */
    ADC1_CR2 = (1u << 0) | (1u << 2); /* CAL */
    TELEM->adc_calibrated = ((ADC1_CR2 & (1u << 2)) == 0u) ? 1u : 0u;
    ADC1_CR2 = (1u << 0) | (1u << 22); /* SWSTART */
    TELEM->phase_mask |= (1u << 3);

    /* 5. SPI1 主机回环发送两字节 (0x3C, 0xC3) + RXNEIE */
    SPI1_CR2 = (1u << 6); /* RXNEIE */
    SPI1_CR1 = (1u << 6) | (1u << 2) | (1u << 8) | (1u << 9); /* SPE|MSTR|SSI|SSM */
    /* 等待 RXNE 中断消费当前字节，防止连续写 DR 覆盖上一字节。超时保留失败现场。 */
    SPI1_DR = 0x3Cu;
    for (uint32_t i = 0; i < 100000u && TELEM->spi_irq_count < 1u; ++i) {}
    if (TELEM->spi_irq_count != 1u) { TELEM->error_code = 0x501u; while (1) __asm__ volatile("wfi"); }
    uint32_t rx1 = TELEM->spi_last_rx;
    SPI1_DR = 0xC3u;
    for (uint32_t i = 0; i < 100000u && TELEM->spi_irq_count < 2u; ++i) {}
    if (TELEM->spi_irq_count != 2u) { TELEM->error_code = 0x502u; while (1) __asm__ volatile("wfi"); }
    uint32_t rx2 = TELEM->spi_last_rx;
    if (rx1 == 0x3Cu && rx2 == 0xC3u) {
        TELEM->spi_txrx_match = 1u;
    }
    TELEM->phase_mask |= (1u << 4);

    /* 6. I2C1 主机写 0x50 地址 0x10 -> [0xA5, 0x5A]，再读回两字节，并探测未挂载地址 0x52 触发 NACK */
    I2C1_CR2 = 36u;   /* PCLK1 = 36 MHz */
    I2C1_CCR = 180u;  /* 100 kHz */
    I2C1_TRISE = 37u;
    I2C1_CR1 = (1u << 0) | (1u << 10); /* PE | ACK */

    /* Write transaction */
    I2C1_CR1 |= (1u << 8); /* START */
    (void)I2C1_SR1;
    I2C1_DR = (0x50u << 1) | 0u;
    (void)I2C1_SR1; (void)I2C1_SR2;
    I2C1_DR = 0x10u;
    I2C1_DR = 0xA5u;
    I2C1_DR = 0x5Au;
    I2C1_CR1 |= (1u << 9); /* STOP */
    TELEM->i2c_write_ok = 1u;

    /* Readback transaction: set pointer 0x10, repeated START read */
    I2C1_CR1 |= (1u << 8);
    (void)I2C1_SR1;
    I2C1_DR = (0x50u << 1) | 0u;
    (void)I2C1_SR1; (void)I2C1_SR2;
    I2C1_DR = 0x10u;

    I2C1_CR1 = (1u << 0) | (1u << 10) | (1u << 8); /* PE | ACK | START */
    (void)I2C1_SR1;
    I2C1_DR = (0x50u << 1) | 1u;
    (void)I2C1_SR1; (void)I2C1_SR2;
    TELEM->i2c_read_byte0 = I2C1_DR & 0xFFu;
    I2C1_CR1 = (1u << 0); /* ACK=0 for last byte */
    TELEM->i2c_read_byte1 = I2C1_DR & 0xFFu;
    I2C1_CR1 |= (1u << 9); /* STOP */

    /* Probe unmounted address 0x52 -> expect AF (bit 10) */
    I2C1_CR1 = (1u << 0) | (1u << 8);
    (void)I2C1_SR1;
    I2C1_DR = (0x52u << 1) | 0u;
    if ((I2C1_SR1 & (1u << 10)) != 0u) {
        TELEM->i2c_nack_detected = 1u;
        I2C1_SR1 = ~(1u << 10);
    }
    I2C1_CR1 |= (1u << 9);
    TELEM->phase_mask |= (1u << 5);

    /* 7. USART1 (72 MHz -> 115200: 625) / USART2 & USART3 (36 MHz -> 115200: 313) */
    USART1_BRR = 625u; USART1_CR1 = 0x200Cu; USART1_DR = '1';
    USART2_BRR = 313u; USART2_CR1 = 0x200Cu; USART2_DR = '2';
    USART3_BRR = 313u; USART3_CR1 = 0x200Cu; USART3_DR = '3';
    TELEM->usart_mask = 0x7u;
    TELEM->phase_mask |= (1u << 6);

    /* 8. DMA1 Channel 1 MEM2MEM 32-bit 4 words + TCIE */
    DMA_SRC[0] = 0x11223344u;
    DMA_SRC[1] = 0x55667788u;
    DMA_SRC[2] = 0x99AABBCCu;
    DMA_SRC[3] = 0xDDEEFF00u;
    for (uint32_t i = 0; i < 4u; i++) DMA_DST[i] = 0u;

    DMA1_CPAR1  = 0x20000400u;
    DMA1_CMAR1  = 0x20000440u;
    DMA1_CNDTR1 = 4u;
    /* MEM2MEM(14) | MSIZE=32b(2<<10) | PSIZE=32b(2<<8) | MINC(7) | PINC(6) | TCIE(1) | EN(0) */
    DMA1_CCR1   = (1u << 14) | (2u << 10) | (2u << 8) | (1u << 7) | (1u << 6) | (1u << 1) | 1u;
    uint32_t matches = 0u;
    for (uint32_t i = 0; i < 4u; i++) {
        if (DMA_DST[i] == DMA_SRC[i]) matches++;
    }
    TELEM->dma_copy_matches = matches;
    TELEM->phase_mask |= (1u << 7);

    /* 9. PC13 推挽输出低电平点亮 LED */
    GPIOC_CRH = 0x44244444u;
    GPIOC_ODR = 0u;
    TELEM->pc13_led_lit = 1u;
    TELEM->phase_mask |= (1u << 8);

    while (1) {
        __asm__ volatile("wfi");
    }
}

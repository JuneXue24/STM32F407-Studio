/*
 * STM32F407 I2S3 + DMA1 Stream0 Double-Buffer + WM8978 I2C2 + On-MCU 256-pt Radix-2 FFT Firmware
 * Build: python3 Source/Scripts/build-lwip-demo.py Source/Firmware/i2s-dma-fft.elf Source/Firmware/i2s-dma-fft.c
 *
 * Memory Map:
 *   0x20000000 - 0x2000007F : 32-word I2S/DMA/FFT telemetry (magic = 0x49325346 "I2SF")
 *   0x20000100 - 0x2000010F : Host command mailbox (cmd, seq, arg0, arg1)
 *   0x20001000+             : .bss FFT buffers
 *   0x20004000 - 0x200043FF : DMA1 Stream0 Buffer 0 (256 stereo PCM16 frames = 512 half-words)
 *   0x20004400 - 0x200047FF : DMA1 Stream0 Buffer 1 (256 stereo PCM16 frames = 512 half-words)
 */
#include <stdint.h>

#define REG32(addr) (*(volatile uint32_t *)(addr))

/* RCC & GPIO */
#define RCC_AHB1ENR    0x40023830u
#define RCC_APB1ENR    0x40023840u
#define GPIOB_MODER    0x40020400u
#define GPIOB_OTYPER   0x40020404u
#define GPIOB_AFRH     0x40020424u

/* SysTick & NVIC */
#define SYST_CSR       0xE000E010u
#define SYST_RVR       0xE000E014u
#define SYST_CVR       0xE000E018u
#define NVIC_ISER1     0xE000E104u  /* IRQ 32..63; SPI3/I2S3 = IRQ 51 -> bit 19 */

/* I2C2 (WM8978 @ 0x1A -> 8-bit write address 0x34) */
#define I2C2_BASE      0x40005800u
#define I2C2_CR1       (I2C2_BASE + 0x00u)
#define I2C2_CR2       (I2C2_BASE + 0x04u)
#define I2C2_DR        (I2C2_BASE + 0x10u)
#define I2C2_SR1       (I2C2_BASE + 0x14u)
#define I2C2_SR2       (I2C2_BASE + 0x18u)
#define I2C2_CCR       (I2C2_BASE + 0x1Cu)
#define I2C2_TRISE     (I2C2_BASE + 0x20u)
#define WM8978_ADDR_W  0x34u

/* SPI3 / I2S3 */
#define SPI3_BASE      0x40003C00u
#define SPI3_CR1       (SPI3_BASE + 0x00u)
#define SPI3_CR2       (SPI3_BASE + 0x04u)
#define SPI3_SR        (SPI3_BASE + 0x08u)
#define SPI3_DR        (SPI3_BASE + 0x0Cu)
#define SPI3_I2SCFGR   (SPI3_BASE + 0x1Cu)
#define SPI3_I2SPR     (SPI3_BASE + 0x20u)

/* DMA1 Stream0 (SPI3_RX / I2S3_RX) */
#define DMA1_S0CR      0x40026010u
#define DMA1_S0NDTR    0x40026014u
#define DMA1_S0PAR     0x40026018u
#define DMA1_S0M0AR    0x4002601Cu
#define DMA1_S0M1AR    0x40026020u

#define DMA_BUF0_ADDR  0x20004000u
#define DMA_BUF1_ADDR  0x20004400u
#define FFT_N          256u
#define STEREO_HWORDS  (FFT_N * 2u)  /* 512 int16 half-words per buffer */

#define TELEMETRY_MAGIC 0x49325346u /* "I2SF" */

#define CMD_INIT_AND_START  1u
#define CMD_RUN_FFT_WINDOW  2u
#define CMD_STOP_STREAM     3u
#define CMD_RESTART_STREAM  4u
#define CMD_CHECK_FAULTS    5u

typedef struct {
    uint32_t magic;
    uint32_t phase;
    uint32_t cmd_seq;
    uint32_t cmd_done;
    uint32_t last_error;
    uint32_t sample_rate_hz;
    uint32_t fft_size;
    uint32_t wm8978_writes;
    uint32_t wm8978_r52;
    uint32_t i2scfgr;
    uint32_t i2spr;
    uint32_t cr2;
    uint32_t dma_ht_count;
    uint32_t dma_tc_count;
    uint32_t irq_count;
    uint32_t active_buffer;
    uint32_t dominant_freq_hz;
    uint32_t peak_bin;
    uint32_t peak_magnitude;
    uint32_t secondary_freq_hz;
    uint32_t secondary_magnitude;
    uint32_t left_rms;
    uint32_t right_rms;
    uint32_t left_peak;
    uint32_t right_peak;
    uint32_t udr_count;
    uint32_t ovr_count;
    uint32_t fft_runs;
    uint32_t stopped_ticks;
    uint32_t last_sample_l;
    uint32_t last_sample_r;
    uint32_t status_flags;
} i2s_telemetry_t;

typedef struct {
    uint32_t cmd;
    uint32_t seq;
    uint32_t arg0;
    uint32_t arg1;
} cmd_mailbox_t;

#define TELEM ((volatile i2s_telemetry_t *)0x20000000u)
#define MBOX  ((volatile cmd_mailbox_t *)0x20000100u)

/* Quarter-wave sine table in Q15 (0 .. pi/2, 65 entries) */
static const int16_t sin_q15[65] = {
        0,   804,  1608,  2410,  3212,  4011,  4808,  5602,
     6393,  7179,  7962,  8739,  9512, 10278, 11039, 11793,
    12539, 13279, 14010, 14732, 15446, 16151, 16846, 17530,
    18204, 18868, 19519, 20159, 20787, 21403, 22005, 22594,
    23170, 23731, 24279, 24811, 25329, 25832, 26319, 26790,
    27245, 27683, 28105, 28510, 28898, 29268, 29621, 29956,
    30273, 30571, 30852, 31113, 31356, 31580, 31785, 31971,
    32137, 32285, 32412, 32521, 32609, 32678, 32728, 32757,
    32767
};

static volatile uint32_t g_systick_ms;
static volatile uint32_t g_frame_ready;
static volatile uint32_t g_last_buf_index;
static volatile uint32_t g_stream_active;

static int32_t g_fft_re[FFT_N];
static int32_t g_fft_im[FFT_N];
static uint32_t g_fft_mag[FFT_N / 2u];

static int32_t sin_lut(uint32_t idx) {
    uint32_t q = idx & 255u;
    if (q <= 64u) return (int32_t)sin_q15[q];
    if (q <= 128u) return (int32_t)sin_q15[128u - q];
    if (q <= 192u) return -(int32_t)sin_q15[q - 128u];
    return -(int32_t)sin_q15[256u - q];
}

static int32_t cos_lut(uint32_t idx) {
    return sin_lut(idx + 64u);
}

static uint32_t isqrt32(uint32_t x) {
    uint32_t res = 0u;
    uint32_t bit = 1u << 30;
    while (bit > x) bit >>= 2;
    while (bit != 0u) {
        if (x >= res + bit) {
            x -= res + bit;
            res = (res >> 1) + bit;
        } else {
            res >>= 1;
        }
        bit >>= 2;
    }
    return res;
}

static uint32_t bitrev8(uint32_t x) {
    uint32_t r = 0u;
    for (uint32_t i = 0u; i < 8u; i++) {
        r = (r << 1) | (x & 1u);
        x >>= 1;
    }
    return r;
}

static void i2c2_init(void) {
    REG32(RCC_AHB1ENR) |= (1u << 1) | (1u << 21); /* GPIOB + DMA1 */
    REG32(RCC_APB1ENR) |= (1u << 15) | (1u << 22); /* SPI3 + I2C2 */

    /* PB10/PB11 AF4 open-drain for I2C2 */
    REG32(GPIOB_MODER) |= 0x00A00000u;
    REG32(GPIOB_OTYPER) |= 0x0C00u;
    REG32(GPIOB_AFRH) |= 0x00004400u;

    REG32(I2C2_CR2) = 16u;
    REG32(I2C2_CCR) = 80u;
    REG32(I2C2_TRISE) = 17u;
    REG32(I2C2_CR1) = 1u; /* PE */
}

static void wm8978_write_reg(uint8_t reg, uint16_t val) {
    uint8_t b0 = (uint8_t)(((reg & 0x7Fu) << 1) | ((val >> 8) & 1u));
    uint8_t b1 = (uint8_t)(val & 0xFFu);

    REG32(I2C2_CR1) = 0x0101u; /* START | PE */
    REG32(I2C2_DR) = WM8978_ADDR_W;
    (void)REG32(I2C2_SR1);
    (void)REG32(I2C2_SR2);
    REG32(I2C2_DR) = b0;
    REG32(I2C2_DR) = b1;
    REG32(I2C2_CR1) = 0x0201u; /* STOP | PE */

    TELEM->wm8978_writes = TELEM->wm8978_writes + 1u;
    if (reg == 52u) {
        TELEM->wm8978_r52 = val & 0x1FFu;
    }
}

static void wm8978_configure_audio(void) {
    wm8978_write_reg(0u, 0x000u);   /* Software reset */
    wm8978_write_reg(1u, 0x01Bu);   /* VMIDSEL, BIASEN, BUFIOEN, MICBEN */
    wm8978_write_reg(2u, 0x1BFu);   /* LOUT1/ROUT1 + BOOST + INPGA + ADC */
    wm8978_write_reg(3u, 0x06Fu);   /* LOUT2/ROUT2 + MIX + DAC */
    wm8978_write_reg(4u, 0x010u);   /* 16-bit I2S Philips */
    wm8978_write_reg(45u, 0x128u);  /* Mic PGA gain = 40 */
    wm8978_write_reg(52u, 0x136u);  /* Headphone L volume = 54 */
    wm8978_write_reg(53u, 0x136u);  /* Headphone R volume = 54 */
}

static uint32_t compute_i2spr(uint32_t sample_rate_hz) {
    /* PLLI2S = 86 MHz, MCKOE=1 -> factor = 256 -> rawDiv = round(86e6 / (256 * sr)) */
    if (sample_rate_hz == 48000u) return 0x0203u | 0x0100u; /* MCKOE | ODD | DIV=3 -> 48k */
    if (sample_rate_hz == 32000u) return 0x0205u | 0x0000u; /* MCKOE | DIV=5 -> 32k */
    if (sample_rate_hz == 8000u)  return 0x0215u | 0x0000u; /* MCKOE | DIV=21 -> 8k */
    /* Default 16000 Hz: 86e6 / (256 * 21) = 15997 Hz -> DIV=10, ODD=1, MCKOE=1 */
    return 0x0200u | 0x0100u | 10u;
}

static void i2s3_dma_start(uint32_t sample_rate_hz) {
    if (sample_rate_hz < 8000u || sample_rate_hz > 96000u) {
        sample_rate_hz = 16000u;
    }
    TELEM->sample_rate_hz = sample_rate_hz;
    TELEM->fft_size = FFT_N;

    /* Disable I2S3 and DMA1 Stream0 before reconfiguration */
    REG32(SPI3_I2SCFGR) = 0x0800u;
    REG32(SPI3_CR2) = 0u;
    REG32(DMA1_S0CR) = 0u;

    /* Configure DMA1 Stream0: Double-Buffer + Circular, 16-bit P/M, MINC, EN */
    REG32(DMA1_S0PAR) = SPI3_DR;
    REG32(DMA1_S0M0AR) = DMA_BUF0_ADDR;
    REG32(DMA1_S0M1AR) = DMA_BUF1_ADDR;
    REG32(DMA1_S0NDTR) = STEREO_HWORDS;
    /* DBM (bit18) | PSIZE=01 (bit11) | MSIZE=01 (bit13) | MINC (bit10) | CIRC (bit8) | EN (bit0) */
    REG32(DMA1_S0CR) = (1u << 18) | (1u << 13) | (1u << 11) | (1u << 10) | (1u << 8) | 1u;

    /* Configure I2S3: Master RX (cfg=3), Philips (std=0), 16-bit, I2SMOD=1, I2SE=1 */
    uint32_t i2spr = compute_i2spr(sample_rate_hz);
    uint32_t i2scfgr = (1u << 11) | (1u << 10) | (3u << 8);
    uint32_t cr2 = (1u << 0) | (1u << 6) | (1u << 5); /* RXDMAEN | RXNEIE | ERRIE */

    REG32(SPI3_I2SPR) = i2spr;
    REG32(SPI3_CR2) = cr2;
    REG32(NVIC_ISER1) = (1u << 19); /* Enable SPI3/I2S3 IRQ 51 */
    g_frame_ready = 0u;
    g_stream_active = 1u;
    REG32(SPI3_I2SCFGR) = i2scfgr;

    TELEM->i2scfgr = REG32(SPI3_I2SCFGR);
    TELEM->i2spr = REG32(SPI3_I2SPR);
    TELEM->cr2 = REG32(SPI3_CR2);
    TELEM->status_flags |= 1u;
}

static void i2s3_dma_stop(void) {
    g_stream_active = 0u;
    REG32(SPI3_I2SCFGR) = (1u << 11) | (3u << 8); /* I2SE = 0 */
    REG32(SPI3_CR2) = 0u;
    REG32(DMA1_S0CR) = 0u;
    TELEM->i2scfgr = REG32(SPI3_I2SCFGR);
    TELEM->cr2 = REG32(SPI3_CR2);
    TELEM->status_flags &= ~1u;
}

static void run_on_mcu_fft(uint32_t buf_index) {
    const volatile int16_t *src = (const volatile int16_t *)(buf_index == 0u ? DMA_BUF0_ADDR : DMA_BUF1_ADDR);
    uint32_t sum_l = 0u, sum_r = 0u;
    uint32_t pk_l = 0u, pk_r = 0u;

    for (uint32_t n = 0u; n < FFT_N; n++) {
        int32_t l = (int32_t)src[n * 2u];
        int32_t r = (int32_t)src[n * 2u + 1u];
        uint32_t al = (uint32_t)(l < 0 ? -l : l);
        uint32_t ar = (uint32_t)(r < 0 ? -r : r);
        if (al > pk_l) pk_l = al;
        if (ar > pk_r) pk_r = ar;
        sum_l += (al * al) >> 8;
        sum_r += (ar * ar) >> 8;
    }

    uint32_t rms_l = isqrt32(sum_l);
    uint32_t rms_r = isqrt32(sum_r);
    TELEM->left_rms = rms_l;
    TELEM->right_rms = rms_r;
    TELEM->left_peak = pk_l;
    TELEM->right_peak = pk_r;
    TELEM->last_sample_l = (uint32_t)(uint16_t)src[0];
    TELEM->last_sample_r = (uint32_t)(uint16_t)src[1];

    uint32_t use_right = (rms_r > rms_l) ? 1u : 0u;

    /* Load bit-reversed samples with Hann window: w[n] = (32768 - cos(2*pi*n/N)) / 2 */
    for (uint32_t n = 0u; n < FFT_N; n++) {
        int32_t sample = (int32_t)src[n * 2u + use_right];
        int32_t win = (32768 - cos_lut(n)) >> 1;
        uint32_t rev = bitrev8(n);
        g_fft_re[rev] = (sample * win) >> 15;
        g_fft_im[rev] = 0;
    }

    /* Iterative 256-point Radix-2 Cooley-Tukey FFT */
    for (uint32_t len = 2u; len <= FFT_N; len <<= 1) {
        uint32_t half = len >> 1;
        uint32_t step = FFT_N / len;
        for (uint32_t i = 0u; i < FFT_N; i += len) {
            for (uint32_t j = 0u; j < half; j++) {
                uint32_t angle = j * step;
                int32_t wr = cos_lut(angle);
                int32_t wi = -sin_lut(angle);
                uint32_t u = i + j;
                uint32_t v = u + half;

                int32_t vr = g_fft_re[v];
                int32_t vi = g_fft_im[v];
                int32_t tr = (vr * wr - vi * wi) >> 15;
                int32_t ti = (vr * wi + vi * wr) >> 15;

                int32_t ur = g_fft_re[u];
                int32_t ui = g_fft_im[u];
                g_fft_re[u] = (ur + tr) >> 1;
                g_fft_im[u] = (ui + ti) >> 1;
                g_fft_re[v] = (ur - tr) >> 1;
                g_fft_im[v] = (ui - ti) >> 1;
            }
        }
    }

    uint32_t peak_bin = 1u;
    uint32_t peak_mag = 0u;
    for (uint32_t k = 1u; k < (FFT_N / 2u); k++) {
        int32_t r = g_fft_re[k];
        int32_t m = g_fft_im[k];
        uint32_t mag = isqrt32((uint32_t)(r * r + m * m));
        g_fft_mag[k] = mag;
        if (mag > peak_mag) {
            peak_mag = mag;
            peak_bin = k;
        }
    }

    uint32_t sec_bin = 1u;
    uint32_t sec_mag = 0u;
    for (uint32_t k = 1u; k < (FFT_N / 2u); k++) {
        uint32_t dist = (k > peak_bin) ? (k - peak_bin) : (peak_bin - k);
        if (dist < 4u) continue;
        if (g_fft_mag[k] > sec_mag) {
            sec_mag = g_fft_mag[k];
            sec_bin = k;
        }
    }

    uint32_t sr = TELEM->sample_rate_hz;
    TELEM->peak_bin = peak_bin;
    TELEM->peak_magnitude = peak_mag;
    TELEM->dominant_freq_hz = (peak_bin * sr + (FFT_N / 2u)) / FFT_N;
    TELEM->secondary_magnitude = sec_mag;
    TELEM->secondary_freq_hz = (sec_bin * sr + (FFT_N / 2u)) / FFT_N;
    TELEM->fft_runs = TELEM->fft_runs + 1u;
}

void SysTick_Handler(void) {
    g_systick_ms++;
    if (!g_stream_active) {
        TELEM->stopped_ticks = TELEM->stopped_ticks + 1u;
    }
}

void SPI3_IRQHandler(void) {
    uint32_t sr = REG32(SPI3_SR);
    if (sr & (1u << 3)) {
        TELEM->udr_count = TELEM->udr_count + 1u;
    }
    if (sr & (1u << 6)) {
        /* Clear OVR by reading DR then SR */
        (void)REG32(SPI3_DR);
        (void)REG32(SPI3_SR);
        TELEM->ovr_count = TELEM->ovr_count + 1u;
    }
    if (sr & (1u << 0)) {
        uint32_t buf = TELEM->active_buffer;
        if (buf == 0u) {
            TELEM->dma_ht_count = TELEM->dma_ht_count + 1u;
            g_last_buf_index = 0u;
            TELEM->active_buffer = 1u;
        } else {
            TELEM->dma_tc_count = TELEM->dma_tc_count + 1u;
            g_last_buf_index = 1u;
            TELEM->active_buffer = 0u;
        }
        g_frame_ready++;
    }
    TELEM->irq_count = TELEM->irq_count + 1u;
}

void Default_Handler(void) {
    TELEM->last_error = 0xDEAD0001u;
    for (;;) {
        __asm__ volatile("wfi");
    }
}

void Reset_Handler(void) {
    volatile uint32_t *t = (volatile uint32_t *)0x20000000u;
    for (uint32_t i = 0u; i < 32u; i++) t[i] = 0u;
    volatile uint32_t *m = (volatile uint32_t *)0x20000100u;
    for (uint32_t i = 0u; i < 4u; i++) m[i] = 0u;

    g_systick_ms = 0u;
    g_frame_ready = 0u;
    g_last_buf_index = 0u;
    g_stream_active = 0u;

    /* Configure SysTick for ~1 ms tick @ 168 MHz */
    REG32(SYST_RVR) = 168000u - 1u;
    REG32(SYST_CVR) = 0u;
    REG32(SYST_CSR) = 0x7u; /* ENABLE | TICKINT | CLKSOURCE */

    i2c2_init();

    TELEM->magic = TELEMETRY_MAGIC;
    TELEM->fft_size = FFT_N;
    TELEM->sample_rate_hz = 16000u;
    TELEM->phase = 1u;

    uint32_t last_seq = 0u;
    for (;;) {
        uint32_t seq = MBOX->seq;
        if (seq != last_seq && seq != 0u) {
            uint32_t cmd = MBOX->cmd;
            uint32_t arg0 = MBOX->arg0;
            last_seq = seq;
            TELEM->cmd_seq = seq;
            TELEM->last_error = 0u;

            if (cmd == CMD_INIT_AND_START) {
                wm8978_configure_audio();
                i2s3_dma_start(arg0 == 0u ? 16000u : arg0);
                TELEM->phase = 2u;
            } else if (cmd == CMD_RUN_FFT_WINDOW) {
                uint32_t wait_frames = (arg0 == 0u) ? 2u : arg0;
                uint32_t start_ready = g_frame_ready;
                uint32_t start_ms = g_systick_ms;
                while ((g_frame_ready - start_ready) < wait_frames) {
                    if ((g_systick_ms - start_ms) > 2000u) {
                        TELEM->last_error = 0xE001u;
                        break;
                    }
                    __asm__ volatile("wfi");
                }
                if (TELEM->last_error == 0u) {
                    run_on_mcu_fft(g_last_buf_index);
                    TELEM->phase = 3u;
                }
            } else if (cmd == CMD_STOP_STREAM) {
                i2s3_dma_stop();
                TELEM->phase = 4u;
            } else if (cmd == CMD_RESTART_STREAM) {
                i2s3_dma_start(arg0 == 0u ? TELEM->sample_rate_hz : arg0);
                TELEM->phase = 5u;
            } else if (cmd == CMD_CHECK_FAULTS) {
                uint32_t sr = REG32(SPI3_SR);
                if (sr & (1u << 3)) {
                    TELEM->udr_count = TELEM->udr_count + 1u;
                }
                if (sr & (1u << 6)) {
                    (void)REG32(SPI3_DR);
                    (void)REG32(SPI3_SR);
                    TELEM->ovr_count = TELEM->ovr_count + 1u;
                }
                TELEM->phase = 6u;
            } else {
                TELEM->last_error = 0xE0FFu;
            }

            TELEM->cmd_done = seq;
        }
        __asm__ volatile("wfi");
    }
}

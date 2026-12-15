#include "StudioTrace.h"

/* FRT1, Hz, total switches, writing, then 32 records of 6 words.
 * All fields are little endian. A halted core may be inside this hook. */
volatile uint32_t studioRTOS[4 + 32 * 6];

void studioSwitch(uint32_t tick, const void *tcb, uint32_t priority,
                  const char *name, uint32_t hz)
{
    uint32_t n = studioRTOS[2];
    if (n == UINT32_MAX) return; /* report saturation, never roll back to empty */
    studioRTOS[3] = 1;
    studioRTOS[0] = 0x31545246u;
    studioRTOS[1] = hz;
    volatile uint32_t *row = &studioRTOS[4 + (n % 32) * 6];
    row[0] = tick;
    row[1] = (uint32_t)(uintptr_t)tcb;
    row[2] = priority;
    for (unsigned i = 0; i < 3; ++i) {
        uint32_t word = 0;
        for (unsigned j = 0; j < 4 && *name; ++j)
            word |= (uint32_t)(uint8_t)*name++ << (8 * j);
        row[3 + i] = word;
    }
    studioRTOS[2] = n + 1;
    studioRTOS[3] = 0;
}

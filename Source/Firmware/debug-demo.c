// Inspect the three 32-bit words at 0x20000000 while stepping.
static unsigned add_five(unsigned value) __attribute__((noinline));

void reset(void) {
    volatile unsigned *words = (volatile unsigned *)0x20000000u;
    words[0] = 7;
    unsigned sum = add_five(words[0]);
    words[1] = sum;
    for (;;) {
        words[2] = words[1] * 2;
    }
}

static unsigned add_five(unsigned value) {
    return value + 5;
}

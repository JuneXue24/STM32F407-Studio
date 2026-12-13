// Follow the stores at 0x20000000 and 0x20000004 in the firmware debugger.
void reset(void) {
    volatile unsigned *words = (volatile unsigned *)0x20000000u;
    words[0] = 7;
    words[1] = words[0] + 5;
    for (;;) {
        words[2] = words[1] * 2;
    }
}

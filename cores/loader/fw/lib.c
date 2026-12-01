/* The processor has no divide instruction and there is no C library: the
 * compiler calls this when it needs to divide. */
unsigned int __udivsi3(unsigned int value, unsigned int by)
{
    unsigned int result = 0, rest = 0;
    for (int bit = 31; bit >= 0; bit--) {
        rest = rest << 1 | (value >> bit & 1);
        if (rest >= by) {
            rest -= by;
            result |= 1u << bit;
        }
    }
    return result;
}

/* and these where it saves room by calling out */
unsigned int __umodsi3(unsigned int value, unsigned int by)
{
    unsigned int rest = 0;
    for (int bit = 31; bit >= 0; bit--) {
        rest = rest << 1 | (value >> bit & 1);
        if (rest >= by)
            rest -= by;
    }
    return rest;
}

unsigned int __mulsi3(unsigned int a, unsigned int b)
{
    unsigned int result = 0;
    for (; a; a >>= 1, b <<= 1)
        if (a & 1)
            result += b;
    return result;
}

int __divsi3(int a, int b)
{
    unsigned int q = __udivsi3(a < 0 ? -(unsigned)a : (unsigned)a,
                               b < 0 ? -(unsigned)b : (unsigned)b);
    return (int)((a < 0) != (b < 0) ? -q : q);
}

/* and this to copy a structure */
void *memcpy(void *to, const void *from, __SIZE_TYPE__ size)
{
    unsigned char *t = to;
    const unsigned char *f = from;
    while (size--)
        *t++ = *f++;
    return to;
}

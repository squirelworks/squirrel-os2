/* Called by lmtest using the System V AMD64 ABI. */
unsigned long long kernel_c_probe(unsigned long long value)
{
    return (value << 1) | (value >> 63);
}

#include "sqgui.h"

enum {
    SYS_PUTS = 1, SYS_WINOPEN = 37, SYS_WINCLOSE = 38, SYS_WINDRAW = 41,
    SYS_WINFLUSH = 42, SYS_WINEVENT = 43, SYS_WININFO = 44,
    WD_BLIT = 4, WD_PIXEL = 7, WE_KEY = 1, WE_CLOSE = 6, WE_PAINT = 8,
    WIDTH = 112, HEIGHT = 32, BLUE = 0x01, WHITE = 0x3f
};

static uint32_t pixels[WIDTH * HEIGHT];
static uint8_t indices[WIDTH * HEIGHT];

static int native_call(unsigned number, uintptr_t arg1, uintptr_t arg2)
{
    __asm__ volatile ("int $0x80" : "+a" (number) : "b" (arg1), "c" (arg2) : "memory", "cc");
    return (int)number;
}

static int redraw(int window, int saw_key)
{
    sqg_canvas canvas;
    sqg_canvas_init(&canvas, pixels, WIDTH, HEIGHT, WIDTH);
    sqg_fill(&canvas, (sqg_rect){0, 0, WIDTH, HEIGHT}, 0xff0000ffu);
    sqg_text(&canvas, 5, 5, "sqgui native", 0xffffffffu, 1);
    sqg_text(&canvas, 5, 17, saw_key ? "Key received" : "Press x", 0xffffffffu, 1);

    for (size_t i = 0; i < WIDTH * HEIGHT; i++)
        indices[i] = pixels[i] == 0xffffffffu ? WHITE : BLUE;

    const uint32_t blit[] = { WD_BLIT, 0, 0, WIDTH, HEIGHT, UINT32_MAX, (uintptr_t)indices };
    const uint32_t background[] = { WD_PIXEL, 0, 0, 0, 0, 0, 0 };
    /* A set pixel in the first 's' of the pinned 5x7 font. */
    const uint32_t glyph[] = { WD_PIXEL, 6, 7, 0, 0, 0, 0 };
    return native_call(SYS_WINDRAW, window, (uintptr_t)blit) == 0 &&
           native_call(SYS_WINFLUSH, window, 0) == 0 &&
           native_call(SYS_WINDRAW, window, (uintptr_t)background) == BLUE &&
           native_call(SYS_WINDRAW, window, (uintptr_t)glyph) == WHITE;
}

int demo_main(void)
{
    const uint32_t open[] = { 24, 24, WIDTH + 8, HEIGHT + 28, (uintptr_t)"sqgui smoke", 0 };
    int window = native_call(SYS_WINOPEN, (uintptr_t)open, 0);
    int saw_key = 0;
    int passed = 0;
    if (window >= 0) {
        uint32_t area[4];
        if (native_call(SYS_WININFO, window, (uintptr_t)area) == 0 &&
            area[2] >= WIDTH && area[3] >= HEIGHT && redraw(window, saw_key)) {
            uint32_t event[4];
            while (native_call(SYS_WINEVENT, (uintptr_t)event, 0) == 0) {
                if (event[1] != (uint32_t)window)
                    continue;
                if (event[0] == WE_CLOSE) {
                    passed = saw_key;
                    break;
                }
                if (event[0] == WE_KEY && event[2] == 'x') {
                    saw_key = 1;
                    if (!redraw(window, saw_key))
                        break;
                } else if (event[0] == WE_PAINT && !redraw(window, saw_key)) {
                    break;
                }
            }
        }
        if (native_call(SYS_WINCLOSE, window, 0) != 0)
            passed = 0;
    }
    native_call(SYS_PUTS, (uintptr_t)(passed ? "sqgui-native: PASS\n" : "sqgui-native: FAIL\n"), 0);
    return !passed;
}

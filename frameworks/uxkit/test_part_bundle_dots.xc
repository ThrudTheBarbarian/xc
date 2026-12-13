// test_part_bundle_dots.xc — the bundle run_part_bundle.sh builds (xcc --bundle) and test_part_bundle.xc
// loads: a small kind of part, "dots", provided through UXPartPlugin.  Its source is "dots <n>"; its
// picture is filled with its colour (red, or blue once "blue" arrives at its colour input); its output
// "count" is n as text; its ports are its own lines, not its source's.
#import "UXPartPlugin.xc"

u32[16] gViews;  // a view's number, 0: free
u32[16] gCount;  // its source's n
u32[16] gBlue;   // whether "blue" arrived at its colour input

u32 dotsPut(u8* s, u8* out, u32 cap)
    {
    u32 n = (u32)0;
    while (s[n] != (u8)0)
        {
        if (n < cap)
            {
            out[n] = s[n];
            }
        n = n + (u32)1;
        }
    return n;
    }
i32 dotsSlot(u32 view, bool make)
    {
    for (i32 i = (i32)0; i < (i32)16; i = i + (i32)1)
        {
        if (gViews[i] == view)
            {
            return i;
            }
        }
    if (!make)
        {
        return (i32)-1;
        }
    for (i32 i = (i32)0; i < (i32)16; i = i + (i32)1)
        {
        if (gViews[i] == (u32)0)
            {
            gViews[i] = view;
            return i;
            }
        }
    return (i32)-1;
    }

class DotsKind : Object <UXPartPlugin>
    {
    static u32 abi(void)
        {
        return (UXPartPlugin.versionMajor() << (u32)16) | UXPartPlugin.versionMinor();
        }
    static u32 info(u32 what, u8* out, u32 cap)
        {
        if (what == (u32)UX_PLUGIN_TYPE)
            {
            return dotsPut((u8*)"application/x-dots", out, cap);
            }
        if (what == (u32)UX_PLUGIN_NAME)
            {
            return dotsPut((u8*)"Dots", out, cap);
            }
        if (what == (u32)UX_PLUGIN_VERSION)
            {
            return dotsPut((u8*)"1.2", out, cap);
            }
        if (what == (u32)UX_PLUGIN_GRAMMAR)
            {
            return dotsPut((u8*)"dots 1.0", out, cap);
            }
        if (what == (u32)UX_PLUGIN_SUMMARY)
            {
            // longer than the host's first buffer: asked again with room
            return dotsPut((u8*)"Insert a field of dots, coloured by whatever is wired to it; a test kind whose summary is deliberately long enough not to fit in the two hundred and fifty six bytes the host offers first, so that it has to ask a second time with a buffer as large as the answer said it needed.", out, cap);
            }
        return (u32)0;
        }
    static u32 newSource(u8* out, u32 cap)
        {
        return dotsPut((u8*)"dots 3", out, cap);
        }
    static i32 height(u8* src, u32 n, i32 width)
        {
        return width / (i32)4;
        }
    static void open(u32 view, u8* src, u32 n)
        {
        i32 s = dotsSlot(view, true);
        if (s < (i32)0)
            {
            return;
            }
        u32 v = (u32)0;
        for (u32 i = (u32)5; i < n; i = i + (u32)1)
            {
            if (src[i] >= (u8)48 && src[i] <= (u8)57)
                {
                v = v * (u32)10 + (u32)(src[i] - (u8)48);
                }
            }
        gCount[s] = v;
        }
    static void close(u32 view)
        {
        i32 s = dotsSlot(view, false);
        if (s >= (i32)0)
            {
            gViews[s] = (u32)0;
            gBlue[s] = (u32)0;
            }
        }
    static u32 render(u32 view, i32 w, i32 h, u8* rgba, u32 n)
        {
        i32 s = dotsSlot(view, false);
        if (s < (i32)0)
            {
            return (u32)0;
            }
        for (i32 i = (i32)0; i < w * h; i = i + (i32)1)
            {
            rgba[i * (i32)4] = gBlue[s] != (u32)0 ? (u8)0 : (u8)255;
            rgba[i * (i32)4 + (i32)1] = (u8)0;
            rgba[i * (i32)4 + (i32)2] = gBlue[s] != (u32)0 ? (u8)255 : (u8)0;
            rgba[i * (i32)4 + (i32)3] = (u8)255;
            }
        return (u32)1;
        }
    static u32 text(u8* src, u32 n, u8* out, u32 cap)
        {
        return dotsPut((u8*)"some dots", out, cap);
        }
    static u32 ports(u8* src, u32 n, u8* out, u32 cap)
        {
        return dotsPut((u8*)"import colour scalar optional \"Colour\"\nexport count scalar n\n", out, cap);
        }
    static u32 output(u32 view, u8* port, u32 pn, u8* out, u32 cap)
        {
        i32 s = dotsSlot(view, false);
        if (s < (i32)0 || pn != (u32)5 || port[0] != (u8)99) // "count"
            {
            return (u32)0;
            }
        if (cap > (u32)0)
            {
            out[0] = (u8)48 + (u8)(gCount[s] % (u32)10);
            }
        return (u32)1;
        }
    static void input(u32 view, u8* port, u32 pn, u8* value, u32 n)
        {
        i32 s = dotsSlot(view, false);
        if (s >= (i32)0)
            {
            gBlue[s] = n == (u32)4 && value[0] == (u8)98 ? (u32)1 : (u32)0; // "blue"
            }
        }
    }

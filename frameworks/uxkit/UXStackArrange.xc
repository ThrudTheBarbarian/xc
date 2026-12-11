// UXStackArrange.xc — the arithmetic of a stack: n items in a row or a column, each with its size
// along the stack and across it, placed inside a w x h box.  Shared by UXStack (a live container that
// lays out again when it changes) and by a JSON form's layout (UXRscLayout), so a stack in a form and a
// stack built in code arrange their children the same way.  Pure integer arithmetic, no views.
//
// Along the stack, `distribute` says where the room goes:
//   natural  each item its own size, packed from the start, `spacing` apart;
//   equal    the room shared equally (spacing still between them);
//   fill     each its own size, and the room left over to the items marked to grow (shared equally),
//            else to the last item;
//   spaced   each its own size, the first at the start and the last at the end, the gaps equal (never
//            less than `spacing`).
// Across the stack, `align` says where each item sits: filling it, or at its start, centre or end.

#define UX_STACK_ROW 0
#define UX_STACK_COLUMN 1

#define UX_STACK_ALIGN_FILL 0
#define UX_STACK_ALIGN_START 1
#define UX_STACK_ALIGN_CENTRE 2
#define UX_STACK_ALIGN_END 3

#define UX_STACK_DIST_NATURAL 0
#define UX_STACK_DIST_EQUAL 1
#define UX_STACK_DIST_FILL 2
#define UX_STACK_DIST_SPACED 3

class UXStackArrange
    {
    // Place n items (hidden ones already left out by the caller).  main[i] is item i's size along the
    // stack, cross[i] across it, grow[i] non-zero for an item that takes the room left over (fill).
    // The insets are the box's top, left, bottom and right margins.  Writes each item's frame,
    // relative to the box, into ox, oy, ow and oh.
    static void arrange(bool row, i32 spacing, i32 top, i32 left, i32 bottom, i32 right, i32 align, i32 distribute,
                        i32 w, i32 h, i32 n, i32* main, i32* cross, i32* grow, i32* ox, i32* oy, i32* ow, i32* oh)
        {
        if (n <= (i32)0)
            {
            return;
            }
        i32 along = row ? w - left - right : h - top - bottom;
        i32 across = row ? h - top - bottom : w - left - right;
        i32 start = row ? left : top;
        i32 base = row ? top : left;
        i32 room = along - spacing * (n - (i32)1);
        i32* sizes = row ? ow : oh; // each item's size along the stack, worked out in place
        i32 used = (i32)0;
        i32 growers = (i32)0;
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            sizes[i] = main[i];
            used = used + main[i];
            if (grow[i] != (i32)0)
                {
                growers = growers + (i32)1;
                }
            }
        i32 gap = spacing;
        if (distribute == (i32)UX_STACK_DIST_EQUAL)
            {
            for (i32 i = (i32)0; i < n; i = i + (i32)1)
                {
                sizes[i] = room / n;
                }
            }
        else if (distribute == (i32)UX_STACK_DIST_FILL && room > used)
            {
            i32 slack = room - used;
            if (growers == (i32)0)
                {
                sizes[n - (i32)1] = sizes[n - (i32)1] + slack;
                }
            else
                {
                i32 each = slack / growers;
                for (i32 i = (i32)0; i < n; i = i + (i32)1)
                    {
                    if (grow[i] != (i32)0)
                        {
                        sizes[i] = sizes[i] + each;
                        }
                    }
                }
            }
        else if (distribute == (i32)UX_STACK_DIST_SPACED && n > (i32)1)
            {
            i32 g = (along - used) / (n - (i32)1);
            gap = g > spacing ? g : spacing;
            }
        i32 at = start;
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            i32 c = cross[i];
            i32 off = base;
            if (align == (i32)UX_STACK_ALIGN_FILL)
                {
                c = across;
                }
            else if (align == (i32)UX_STACK_ALIGN_CENTRE)
                {
                off = base + (across - c) / (i32)2;
                }
            else if (align == (i32)UX_STACK_ALIGN_END)
                {
                off = base + across - c;
                }
            if (row)
                {
                ox[i] = at;
                oy[i] = off;
                oh[i] = c;
                }
            else
                {
                oy[i] = at;
                ox[i] = off;
                ow[i] = c;
                }
            at = at + sizes[i] + gap;
            }
        }
    }

// test_stackview.xc — the arithmetic of a stack (UXStackArrange), headless: every distribution and
// alignment, spacing and insets, in a row and a column, with exact frames.  UXStack and a JSON form's
// stack both place their views by it; test_stackview_views covers the live container.
#import <Stdio.xc>
#import "UXStackArrange.xc"

i32 gFails;
i32 gX[8];
i32 gY[8];
i32 gW[8];
i32 gH[8];
i32 gMain[8];
i32 gCross[8];
i32 gGrow[8];

void items3(void)
    {
    gMain[0] = (i32)30;
    gMain[1] = (i32)40;
    gMain[2] = (i32)50;
    gCross[0] = (i32)20;
    gCross[1] = (i32)10;
    gCross[2] = (i32)30;
    for (i32 i = (i32)0; i < (i32)8; i = i + (i32)1)
        {
        gGrow[i] = (i32)0;
        }
    }
// A row in a 200 x 100 box, insets top 2, left 4, bottom 6, right 8, spacing 10: 188 along, 92 across.
void row(i32 align, i32 dist, i32 w)
    {
    UXStackArrange.arrange(true, (i32)10, (i32)2, (i32)4, (i32)6, (i32)8, align, dist, w, (i32)100, (i32)3,
                           &gMain[0], &gCross[0], &gGrow[0], &gX[0], &gY[0], &gW[0], &gH[0]);
    }
void frame(u8* what, i32 i, i32 x, i32 y, i32 w, i32 h)
    {
    if (gX[i] == x && gY[i] == y && gW[i] == w && gH[i] == h)
        {
        Stdio.printf("  ok   %s = %d,%d %dx%d\n", what, gX[i], gY[i], gW[i], gH[i]);
        }
    else
        {
        Stdio.printf("  FAIL %s = %d,%d %dx%d (want %d,%d %dx%d)\n", what, gX[i], gY[i], gW[i], gH[i], x, y, w, h);
        gFails = gFails + (i32)1;
        }
    }

void main(void)
    {
    gFails = (i32)0;
    items3();

    // natural: packed from the left inset, spacing apart; fill across (the default alignment)
    row((i32)UX_STACK_ALIGN_FILL, (i32)UX_STACK_DIST_NATURAL, (i32)200);
    frame("natural, fill: first", (i32)0, (i32)4, (i32)2, (i32)30, (i32)92);
    frame("natural, fill: second", (i32)1, (i32)44, (i32)2, (i32)40, (i32)92);
    frame("natural, fill: third", (i32)2, (i32)94, (i32)2, (i32)50, (i32)92);

    // alignment across the row
    row((i32)UX_STACK_ALIGN_START, (i32)UX_STACK_DIST_NATURAL, (i32)200);
    frame("start: at the top inset, own height", (i32)1, (i32)44, (i32)2, (i32)40, (i32)10);
    row((i32)UX_STACK_ALIGN_CENTRE, (i32)UX_STACK_DIST_NATURAL, (i32)200);
    frame("centre: first", (i32)0, (i32)4, (i32)38, (i32)30, (i32)20);
    frame("centre: third", (i32)2, (i32)94, (i32)33, (i32)50, (i32)30);
    row((i32)UX_STACK_ALIGN_END, (i32)UX_STACK_DIST_NATURAL, (i32)200);
    frame("end: on the bottom inset", (i32)1, (i32)44, (i32)84, (i32)40, (i32)10);

    // equal: the 168 left after spacing, shared
    row((i32)UX_STACK_ALIGN_FILL, (i32)UX_STACK_DIST_EQUAL, (i32)200);
    frame("equal: first", (i32)0, (i32)4, (i32)2, (i32)56, (i32)92);
    frame("equal: second", (i32)1, (i32)70, (i32)2, (i32)56, (i32)92);
    frame("equal: third", (i32)2, (i32)136, (i32)2, (i32)56, (i32)92);

    // fill: the 48 left over goes to the last view, or to the views that grow
    row((i32)UX_STACK_ALIGN_FILL, (i32)UX_STACK_DIST_FILL, (i32)200);
    frame("fill, none grow: the last takes the rest", (i32)2, (i32)94, (i32)2, (i32)98, (i32)92);
    gGrow[1] = (i32)1;
    row((i32)UX_STACK_ALIGN_FILL, (i32)UX_STACK_DIST_FILL, (i32)200);
    frame("fill, the second grows: second", (i32)1, (i32)44, (i32)2, (i32)88, (i32)92);
    frame("...the third after it", (i32)2, (i32)142, (i32)2, (i32)50, (i32)92);
    gGrow[1] = (i32)0;
    gGrow[0] = (i32)1;
    gGrow[2] = (i32)1;
    row((i32)UX_STACK_ALIGN_FILL, (i32)UX_STACK_DIST_FILL, (i32)200);
    frame("fill, two grow: first", (i32)0, (i32)4, (i32)2, (i32)54, (i32)92);
    frame("fill, two grow: second", (i32)1, (i32)68, (i32)2, (i32)40, (i32)92);
    frame("fill, two grow: third", (i32)2, (i32)118, (i32)2, (i32)74, (i32)92);
    items3();

    // spaced: own sizes, first at the left inset, last at the right, equal gaps (34)
    row((i32)UX_STACK_ALIGN_FILL, (i32)UX_STACK_DIST_SPACED, (i32)200);
    frame("spaced: first", (i32)0, (i32)4, (i32)2, (i32)30, (i32)92);
    frame("spaced: second", (i32)1, (i32)68, (i32)2, (i32)40, (i32)92);
    frame("spaced: third, ending on the right inset", (i32)2, (i32)142, (i32)2, (i32)50, (i32)92);
    // too narrow for the views: the gaps keep the spacing
    row((i32)UX_STACK_ALIGN_FILL, (i32)UX_STACK_DIST_SPACED, (i32)130);
    frame("spaced, too narrow: spacing kept", (i32)2, (i32)94, (i32)2, (i32)50, (i32)92);

    // a column: 92 along (top 2, bottom 6), 188 across (left 4, right 8), spacing 5, centred
    gMain[0] = (i32)20;
    gMain[1] = (i32)30;
    gCross[0] = (i32)50;
    gCross[1] = (i32)60;
    UXStackArrange.arrange(false, (i32)5, (i32)2, (i32)4, (i32)6, (i32)8, (i32)UX_STACK_ALIGN_CENTRE, (i32)UX_STACK_DIST_NATURAL,
                           (i32)200, (i32)100, (i32)2, &gMain[0], &gCross[0], &gGrow[0], &gX[0], &gY[0], &gW[0], &gH[0]);
    frame("column, centred: first", (i32)0, (i32)73, (i32)2, (i32)50, (i32)20);
    frame("column, centred: second", (i32)1, (i32)68, (i32)27, (i32)60, (i32)30);
    // one view, spaced: at the start
    UXStackArrange.arrange(false, (i32)5, (i32)0, (i32)0, (i32)0, (i32)0, (i32)UX_STACK_ALIGN_FILL, (i32)UX_STACK_DIST_SPACED,
                           (i32)200, (i32)100, (i32)1, &gMain[0], &gCross[0], &gGrow[0], &gX[0], &gY[0], &gW[0], &gH[0]);
    frame("one view, spaced: at the start", (i32)0, (i32)0, (i32)0, (i32)200, (i32)20);

    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: UXStackArrange -- natural, equal, fill, spaced; fill, start, centre, end; insets; rows and columns\n");
        }
    else
        {
        Stdio.printf("FAIL: %d\n", gFails);
        }
    }

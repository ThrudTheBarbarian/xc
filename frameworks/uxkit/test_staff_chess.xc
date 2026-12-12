// test_staff_chess.xc — UXScore (ABC read and laid out) and UXChessPosition / UXChessBoardView (FEN,
// input, keyboard), headless.  The "HASH" lines are the drawings as images and SVGs: run_staff_chess.sh
// checks they are the same bytes on every target.
#import <Stdio.xc>
#import "UXScore.xc"
#import "UXChess.xc"

i32 gFails;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool same(u8* a, u8* b)
    {
    i32 i = 0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + 1;
        }
    return a[i] == b[i];
    }

void testABC()
    {
    Stdio.printf("-- ABC\n");
    UXScore* s = UXScore.parse((u8*)"X:7\nT:Test tune\nT:Second title\nM:4/4\nL:1/8\nQ:1/4=120\nK:Bb\n% a comment\nC D3/2 E/ F// G3 | [CEG]2 (3ABc z2 ^f _g =a ^^b __c' | c'' C,, A>B c<d e>>f g-g |] \"Am\"!trill!a{g}b .c ~d x2 Z |: a :| b :: c [| d || e [K:D] f |1 g\n");
    ck(same(s.title, (u8*)"Test tune") && s.refNumber == 7 && same(s.tempo, (u8*)"1/4=120"), "the first title, the number and the tempo");
    ck(s.fifths == 2 && same(s.keyName, (u8*)"D major"), "an inline [K:D] sets the score's key (one key a score)");
    UXScore* bb = UXScore.parse((u8*)"K:Bb\nB|\n");
    ck(bb.fifths == -2 && same(bb.keyName, (u8*)"B flat major"), "K:Bb is two flats");
    ck(s.eventAt(0).steps.at(0) == 28 && s.eventAt(0).ticks == 48 && s.eventAt(0).base == 48, "C: middle C (step 28), an eighth (L:1/8)");
    ck(s.eventAt(1).ticks == 72 && s.eventAt(1).base == 48 && s.eventAt(1).dots == 1, "D3/2: a dotted eighth");
    ck(s.eventAt(2).ticks == 24 && s.eventAt(3).ticks == 12, "E/ a sixteenth, F// a thirty-second");
    ck(s.eventAt(4).ticks == 144 && s.eventAt(4).base == 96 && s.eventAt(4).dots == 1, "G3: a dotted quarter");
    ck(s.eventAt(5).kind == UX_SCORE_BAR && s.eventAt(5).bar == UX_BAR_SINGLE, "| a bar line");
    UXScoreEvent* ch = s.eventAt(6);
    ck(ch.steps.n == 3 && ch.steps.at(0) == 28 && ch.steps.at(1) == 30 && ch.steps.at(2) == 32 && ch.ticks == 96, "[CEG]2: a chord of three, a quarter");
    UXScoreEvent* t0 = s.eventAt(7);
    ck(t0.tuplet == 3 && t0.tupletFirst && t0.ticks == 32 && t0.base == 48 && s.eventAt(9).tupletLast, "(3ABc: three eighths in the time of two");
    ck(s.eventAt(10).kind == UX_SCORE_REST && s.eventAt(10).ticks == 96, "z2: a quarter rest");
    ck(s.eventAt(11).accs.at(0) == 1 && s.eventAt(12).accs.at(0) == -1 && s.eventAt(13).accs.at(0) == 3 && s.eventAt(14).accs.at(0) == 2
       && s.eventAt(15).accs.at(0) == -2, "^ _ = ^^ __: sharp, flat, natural, double sharp, double flat");
    ck(s.eventAt(15).steps.at(0) == 42, "c' is C6 (step 42)");
    ck(s.eventAt(17).steps.at(0) == 49 && s.eventAt(18).steps.at(0) == 14, "c'' is C7, C,, is C2");
    ck(s.eventAt(19).ticks == 72 && s.eventAt(20).ticks == 24 && s.eventAt(21).ticks == 24 && s.eventAt(22).ticks == 72, "A>B and c<d: broken rhythm");
    ck(s.eventAt(23).ticks == 84 && s.eventAt(24).ticks == 12, "e>>f: twice broken");
    ck(s.eventAt(25).tie && !s.eventAt(26).tie, "g-g: the first tied to the next");
    ck(s.eventAt(27).bar == UX_BAR_FINAL, "|] the final bar");
    ck(s.eventAt(28).steps.at(0) == 40 && s.eventAt(29).steps.at(0) == 41, "chord symbols, decorations and grace notes skipped (a and b: A5, B5)");
    ck(s.eventAt(32).kind == UX_SCORE_SPACE && s.eventAt(33).kind == UX_SCORE_REST && s.eventAt(33).ticks == 384, "x an unseen rest; Z a whole bar");
    i32 kinds[7];
    i32 found = 0;
    for (i32 i = 34; i < s.count() && found < 7; i = i + 1)
        {
        if (s.eventAt(i).kind == UX_SCORE_BAR)
            {
            kinds[found] = s.eventAt(i).bar;
            found = found + 1;
            }
        }
    ck(found == 6 && kinds[0] == UX_BAR_REPEAT_START && kinds[1] == UX_BAR_REPEAT_END && kinds[2] == UX_BAR_REPEAT_BOTH && kinds[3] == UX_BAR_THICK_START
       && kinds[4] == UX_BAR_DOUBLE && kinds[5] == UX_BAR_SINGLE, "|: :| :: [| || and a volta |1");
    ck(s.eventAt(1).gap && !s.eventAt(20).gap && s.eventAt(21).gap, "a space before a note marks it, for beaming");

    UXScore* m = UXScore.parse((u8*)"M:6/8\nK:F#m\nABc|\n");
    ck(m.unitDen == 8 && m.fifths == 3 && same(m.keyName, (u8*)"F sharp minor"), "M:6/8 keeps L:1/8; K:F#m three sharps");
    UXScore* m2 = UXScore.parse((u8*)"M:2/4\nK:A dor clef=bass\nA|\n");
    ck(m2.unitDen == 16 && m2.eventAt(0).ticks == 24 && m2.fifths == 1 && same(m2.keyName, (u8*)"A dorian") && m2.bass,
       "M:2/4 makes the unit 1/16; K:A dor one sharp, the bass clef");
    UXScore* m3 = UXScore.parse((u8*)"M:C|\nK:Ebm\nA|\n");
    ck(m3.cut && m3.meterNum == 2 && m3.meterDen == 2 && m3.fifths == -6, "M:C| cut time; K:Ebm six flats");
    UXScore* m4 = UXScore.parse((u8*)"T:Air\nM:3/4\nK:G\nGAB|c2d|e3|]\n");
    ck(same(m4.summary().cString(), (u8*)"Air, 3/4, G major, 3 bars"), "the summary: title, metre, key and bars");
    UXScore* m5 = UXScore.parse((u8*)"M:none\nK:C\nCDE\n");
    ck(same(m5.summary().cString(), (u8*)"free time, C major, 1 bar"), "a tune with no bar lines is one bar");
    }

UXScore* gTune;
void testLayout()
    {
    Stdio.printf("-- layout\n");
    gTune = UXScore.parse((u8*)"X:1\nT:Speed the Plough\nM:4/4\nL:1/8\nK:G\n|:GABc dedB|dedB dedB|c2ec B2dB|c2A2 A2BA|\nGABc dedB|dedB dedB|c2ec B2dB|A2F2 G4:|\n(3cBA ^c=c _B2 [GBd]2|z4 z2 g'2-|g'2 C,2 z G,, x2|]\n");
    UXVecCanvas* c = gTune.layout(640, 8);
    ck(c.width == 640 && c.height == gTune.heightFor(640, 8), "the canvas is the width asked, and the height heightFor says");
    bool inside = true;
    i32 systems = 0;
    for (i32 i = 0; i < gTune.count(); i = i + 1)
        {
        UXScoreEvent* e = gTune.eventAt(i);
        inside = inside && e.x + e.w <= 640 * UXV - 8 * UXV + 1;
        systems = e.system + 1 > systems ? e.system + 1 : systems;
        }
    ck(inside, "every event inside the width, less the margin");
    UXScore* again = UXScore.parse((u8*)"K:C\nCDEF GABc|CDEF GABc|CDEF GABc|CDEF GABc|CDEF GABc|CDEF GABc|\n");
    UXVecCanvas* wide = again.layout(1200, 8);
    i32 wideSys = again.eventAt(again.count() - 1).system;
    UXVecCanvas* narrow = again.layout(300, 8);
    i32 narrowSys = again.eventAt(again.count() - 1).system;
    ck(wideSys < narrowSys && narrow.height > wide.height, "narrower, more systems and taller");
    ck(again.eventAt(again.count() - 1).kind == UX_SCORE_BAR, "a system breaks after a whole bar");
    // positions, exact (a change to spacing shows here first)
    UXScore* p = UXScore.parse((u8*)"K:C\nC D E F|\n");
    p.layout(400, 8);
    Stdio.printf("  (x: %d %d %d %d bar %d; w %d)\n", p.eventAt(0).x, p.eventAt(1).x, p.eventAt(2).x, p.eventAt(3).x, p.eventAt(4).x, p.eventAt(0).w);
    ck(p.eventAt(0).x == 128 + 128 * 32 / 10 + 128 * 24 / 10 && p.eventAt(0).w == 2 * 128 + 128 * 48 / 96, "the first note after the clef and the time signature; an eighth 2.5 spaces");
    ck(p.eventAt(1).x == p.eventAt(0).x + p.eventAt(0).w, "the next starts where it ends (the last system is not stretched)");
    Stdio.printf("  (systems %d, height %d, shapes %d)\n", systems, c.height, c.count());
    ck(systems == 4 && c.height == 408, "the tune at 640: four systems, 408 high");
    }

class Recorder : Object<UXChessBoardDelegate>
    {
    i32 from;
    i32 to;
    u8 promo;
    i32 moves;
    i32 sel;
    u8 choose;
    void chessBoardMove(UXChessBoardView* b, i32 f, i32 t, u8 p)
        {
        from = f;
        to = t;
        promo = p;
        moves = moves + 1;
        }
    void chessBoardSelected(UXChessBoardView* b, i32 s)
        {
        sel = s;
        }
    u8 chessBoardPromotion(UXChessBoardView* b, i32 f, i32 t)
        {
        return choose;
        }
    }

void testChess()
    {
    Stdio.printf("-- chess\n");
    UXChessPosition* st = UXChessPosition.start();
    ck(same(st.toFEN().cString(), (u8*)"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"), "the start position round trips");
    u8* fens[4];
    fens[0] = (u8*)"rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq e6 0 2";
    fens[1] = (u8*)"r3k2r/8/8/8/8/8/8/R3K2R b Kq - 12 40";
    fens[2] = (u8*)"8/8/8/3k4/8/8/8/4K3 w - - 0 1";
    fens[3] = (u8*)"rnbqkbnr/ppp1pppp/8/8/3pP3/8/PPP2PPP/RNBQKBNR b KQkq e3 0 3";
    bool all = true;
    for (i32 i = 0; i < 4; i = i + 1)
        {
        UXChessPosition* q = UXChessPosition.fromFEN(fens[i]);
        all = all && q != (UXChessPosition*)0 && same(q.toFEN().cString(), fens[i]);
        }
    ck(all, "four positions round trip: en passant, part castling, no castling, counters");
    UXChessPosition* ep = UXChessPosition.fromFEN(fens[0]);
    ck(ep.enPassant == 44 && ep.turn == (u8)119 && ep.halfmove == 0 && ep.fullmove == 2 && ep.pieceAt(28) == (u8)80 && ep.pieceAt(36) == (u8)112,
       "its fields: e6 is 44, white to move, the e-pawns on e4 and e5");
    UXChessPosition* short4 = UXChessPosition.fromFEN((u8*)"8/8/8/8/8/8/8/K6k w - -");
    ck(short4 != (UXChessPosition*)0 && short4.halfmove == 0 && short4.fullmove == 1, "the move counters may be left off");
    u8* bad[7];
    bad[0] = (u8*)"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP w KQkq - 0 1"; // seven ranks
    bad[1] = (u8*)"rnbqkbnr/pppppppp/9/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1";
    bad[2] = (u8*)"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNX w KQkq - 0 1";
    bad[3] = (u8*)"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR x KQkq - 0 1";
    bad[4] = (u8*)"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq e4 0 1"; // en passant on the 4th rank
    bad[5] = (u8*)"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 0";
    bad[6] = (u8*)"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1 x";
    bool none = true;
    for (i32 j = 0; j < 7; j = j + 1)
        {
        none = none && UXChessPosition.fromFEN(bad[j]) == (UXChessPosition*)0;
        }
    ck(none, "seven bad FENs refused (ranks, a 9, a bad piece, the turn, en passant, move 0, a trailing field)");
    u8 nm[3];
    UXChessPosition.squareName(28, &nm[0]);
    ck(same(&nm[0], (u8*)"e4") && UXChessPosition.squareIndex((u8*)"h8") == 63 && UXChessPosition.squareIndex((u8*)"i1") == -1, "squares by name");
    ck(same(st.squareWords(6), (u8*)"g1, white knight") && same(st.squareWords(28), (u8*)"e4, empty") && same(st.squareWords(59), (u8*)"d8, black queen"),
       "a square in words");

    UXChessBoardView* b = new UXChessBoardView();
    Recorder* r = new Recorder();
    b.delegate = (UXChessBoardDelegate*)r;
    b.setInteractive(true);
    b.pressSquare(12);
    ck(b.selected == 12 && r.sel == 12, "a press on e2 selects it");
    b.pressSquare(28);
    ck(r.moves == 1 && r.from == 12 && r.to == 28 && r.promo == (u8)0 && b.selected == -1, "a press on e4 reports e2-e4 and clears the selection");
    b.pressSquare(36);
    ck(b.selected == -1 && r.moves == 1, "a press on an empty square with nothing selected does nothing");
    b.setFEN((u8*)"8/4P3/8/8/8/8/8/K6k w - - 0 1");
    b.pressSquare(52);
    b.pressSquare(60);
    ck(r.moves == 2 && r.promo == (u8)0, "a promotion asks the delegate: its answer (none here) is passed on");
    r.choose = (u8)110;
    b.pressSquare(52);
    b.pressSquare(60);
    ck(r.moves == 3 && r.promo == (u8)110, "...and a knight when it says so");
    b.pressSquare(52);
    b.pressSquare(52);
    ck(b.selected == -1 && r.moves == 3, "a second press on the selected square deselects it");
    // the keyboard: arrows move the focus as it looks; flipped, the other way
    b.setFlipped(false);
    b.focus = 12;
    UXEvent* e = new UXEvent();
    e.key = (u16)UX_KEY_UP;
    b.keyDown(e);
    e.key = (u16)UX_KEY_RIGHT;
    b.keyDown(e);
    ck(b.focus == 21, "Up then Right from e2: f3");
    b.setFlipped(true);
    b.focus = 21;
    e.key = (u16)UX_KEY_UP;
    b.keyDown(e);
    ck(b.focus == 13, "flipped, Up goes towards white: f3 to f2");
    b.setFlipped(false);
    b.setFEN((u8*)"8/8/8/8/8/8/4P3/K6k w - - 0 1");
    b.focus = 12;
    e.key = (u16)32;
    b.keyDown(e);
    e.key = (u16)UX_KEY_UP;
    b.keyDown(e);
    b.keyDown(e);
    e.key = (u16)UX_KEY_RETURN;
    b.keyDown(e);
    ck(r.moves == 4 && r.from == 12 && r.to == 28, "Space on e2, Up twice, Return: e2-e4 from the keyboard");
    b.pressSquare(12);
    e.key = (u16)UX_KEY_ESCAPE;
    b.keyDown(e);
    ck(b.selected == -1, "Escape clears the selection");
    }

void testRender()
    {
    Stdio.printf("-- the drawings (compared across targets)\n");
    UXVecCanvas* c = gTune.layout(640, 8);
    UXImage* im = c.toImage();
    ck(im.w == 640 && im.h == 408, "the tune as an image, 640 x 408");
    // a notehead is ink, the paper is white
    ck(im.pixelRaw(5, 5) == 0xFFFFFFFF, "the margin is white");
    Stdio.printf("HASH staff png %u svg %u\n", UXVecCanvas.hashImage(im), UXVecCanvas.hashString(c.toSVG()));
    UXChessBoardView* b = new UXChessBoardView();
    b.setFEN((u8*)"rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2");
    b.setLastMove(6, 21);
    b.addArrow(57, 42, 0xB0159F3C);
    b.addMark(36, 0x60E03C3C);
    b.setSelected(52);
    UXImage* bi = b.toImage(320);
    ck(bi.w == 320 && bi.h == 320, "the board as an image, 320 square");
    ck(bi.pixelRaw(60, 140) == 0xFFF0D9B5 || bi.pixelRaw(60, 140) == 0xFFB58863, "an empty square is its colour");
    Stdio.printf("HASH board png %u svg %u\n", UXVecCanvas.hashImage(bi), UXVecCanvas.hashString(b.toSVG(320)));
    b.setFlipped(true);
    Stdio.printf("HASH flipped png %u svg %u\n", UXVecCanvas.hashImage(b.toImage(320)), UXVecCanvas.hashString(b.toSVG(320)));
    Data* png = b.toPNG(160);
    ck(png != (Data*)0 && png.length() > (u32)100 && png.bytes()[1] == (u8)80, "a PNG of it");
    String* svg = b.toSVG(320);
    ck(svg.byteLength() > (u32)1000 && svg.cString()[0] == (u8)60 && svg.cString()[1] == (u8)115, "an SVG of it");
    }

void main(void)
    {
    gFails = 0;
    testABC();
    testLayout();
    testChess();
    testRender();
    Stdio.printf(gFails == 0 ? "PASS: staff and chess\n" : "FAIL: %d check(s)\n", gFails);
    }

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


bool decoIs(UXScoreEvent* e, i32 d)
    {
    return e.decos != (UXVecInts*)0 && e.decos.n == 1 && e.decos.at(0) == d;
    }
UXScoreLyric* sung(UXScore* s, i32 i, i32 verse)
    {
    return s.eventAt(i).lyric(verse);
    }
void testMore()
    {
    Stdio.printf("-- ABC: words, marks, grace notes, slurs, endings, lyrics\n");
    UXScore* w = UXScore.parse((u8*)"K:C\n\"G7\"G \"^above\"A \"_below\"B \"<left\"c \">right\"d \"@at\"e|\n");
    ck(same(w.eventAt(0).chordSym, (u8*)"G7") && w.eventAt(0).above == (u8*)0, "\"G7\": a chord symbol");
    ck(same(w.eventAt(1).above, (u8*)"above") && same(w.eventAt(2).below, (u8*)"below") && same(w.eventAt(3).left, (u8*)"left")
       && same(w.eventAt(4).right, (u8*)"right") && same(w.eventAt(5).above, (u8*)"at") && w.eventAt(1).chordSym == (u8*)0,
       "annotations: ^ above, _ below, < left, > right, @ above");
    UXScore* d = UXScore.parse((u8*)"K:C\n.c ~c Hc Lc Mc Oc Pc Sc Tc uc vc !tenuto!c +marcato+c !p!c !mf!c !sfz!c !breath!c !nonsense!c !trill!!fermata!c .(c)|\n");
    ck(decoIs(d.eventAt(0), UX_DECO_STACCATO) && decoIs(d.eventAt(1), UX_DECO_ROLL) && decoIs(d.eventAt(2), UX_DECO_FERMATA)
       && decoIs(d.eventAt(3), UX_DECO_ACCENT) && decoIs(d.eventAt(4), UX_DECO_MORDENT) && decoIs(d.eventAt(5), UX_DECO_CODA)
       && decoIs(d.eventAt(6), UX_DECO_UPPERMORDENT) && decoIs(d.eventAt(7), UX_DECO_SEGNO) && decoIs(d.eventAt(8), UX_DECO_TRILL)
       && decoIs(d.eventAt(9), UX_DECO_UPBOW) && decoIs(d.eventAt(10), UX_DECO_DOWNBOW), ". ~ H L M O P S T u v: the letter decorations");
    ck(decoIs(d.eventAt(11), UX_DECO_TENUTO) && decoIs(d.eventAt(12), UX_DECO_MARCATO) && decoIs(d.eventAt(13), UX_DECO_PPP + 2)
       && decoIs(d.eventAt(14), UX_DECO_PPP + 4) && decoIs(d.eventAt(15), UX_DECO_SFZ) && decoIs(d.eventAt(16), UX_DECO_BREATH),
       "!tenuto! +marcato+ !p! !mf! !sfz! !breath!: by name");
    ck(d.eventAt(17).decos == (UXVecInts*)0 && d.eventAt(18).decos.n == 2 && d.eventAt(18).hasDeco(UX_DECO_TRILL) && d.eventAt(18).hasDeco(UX_DECO_FERMATA),
       "an unknown name is ignored; two on one note");
    ck(d.eventAt(19).decos == (UXVecInts*)0 && d.eventAt(19).slurStarts == 1 && d.eventAt(19).slurEnds == 1 && d.count() == 21,
       ".( a dotted slur: no staccato, and no events added for any mark");
    UXScore* g = UXScore.parse((u8*)"K:C\n{g}a {/ga}b {^f}c d|\n");
    ck(g.eventAt(0).graceCount() == 1 && g.eventAt(0).graceSteps.at(0) == 39 && !g.eventAt(0).graceSlash, "{g}a: one grace note, G5");
    ck(g.eventAt(1).graceCount() == 2 && g.eventAt(1).graceSlash && g.eventAt(2).graceAccs.at(0) == 1 && g.eventAt(3).graceCount() == 0,
       "{/ga}: an acciaccatura of two; {^f}: a sharp; the grace notes are the note's, not events");
    UXScore* sl = UXScore.parse((u8*)"K:C\n(abc) (d e)f ((ga)b)|\n");
    ck(sl.eventAt(0).slurStarts == 1 && sl.eventAt(2).slurEnds == 1 && sl.eventAt(3).slurStarts == 1 && sl.eventAt(4).slurEnds == 1
       && sl.eventAt(6).slurStarts == 2 && sl.eventAt(7).slurEnds == 1 && sl.eventAt(8).slurEnds == 1, "slurs: ( ) and nested");
    UXScore* v = UXScore.parse((u8*)"K:C\n|:ab|1c:|2d|]\n|:e [1 f :| [2 g |1,3 a|]\n");
    ck(same(v.eventAt(4).volta, (u8*)"1") && same(v.eventAt(6).volta, (u8*)"2") && v.eventAt(4).kind == UX_SCORE_NOTE && v.eventAt(5).bar == UX_BAR_REPEAT_END,
       "|1 c :|2 d: the endings start at their notes");
    ck(same(v.eventAt(10).volta, (u8*)"1") && same(v.eventAt(12).volta, (u8*)"2") && same(v.eventAt(14).volta, (u8*)"1,3"), "[1 [2 and |1,3");
    UXScore* cm = UXScore.parse((u8*)"%%MIDI program 1\n%%pagewidth 21cm\nK:C\nab % a comment\n%%vskip 1\ncd\n");
    ck(cm.count() == 4 && cm.order.count() == (u32)0, "% comments and %% directives are read past");
    Stdio.printf("-- ABC: lyrics\n");
    UXScore* ly = UXScore.parse((u8*)"K:C\nC D E F|G2 G2|C-C D z E|F G A B|\nw:Hel-lo my dear-est friend, a _ | mu~sic * end\nw:Sec-ond\n");
    ck(same(sung(ly, 0, 0).text, (u8*)"Hel") && sung(ly, 0, 0).hyphen && same(sung(ly, 1, 0).text, (u8*)"lo") && !sung(ly, 1, 0).hyphen,
       "Hel-lo: a syllable with a hyphen to the next");
    ck(same(sung(ly, 2, 0).text, (u8*)"my") && same(sung(ly, 3, 0).text, (u8*)"dear") && same(sung(ly, 5, 0).text, (u8*)"est")
       && same(sung(ly, 6, 0).text, (u8*)"friend,"), "one syllable a note, across a bar line");
    ck(same(sung(ly, 8, 0).text, (u8*)"a") && sung(ly, 9, 0) == (UXScoreLyric*)0 && sung(ly, 10, 0).extend,
       "a tie's second note is skipped; _ holds the syllable over the next note");
    ck(sung(ly, 11, 0) == (UXScoreLyric*)0 && sung(ly, 12, 0) == (UXScoreLyric*)0 && same(sung(ly, 14, 0).text, (u8*)"mu sic")
       && same(sung(ly, 15, 0).text, (u8*)"") && same(sung(ly, 16, 0).text, (u8*)"end") && sung(ly, 17, 0) == (UXScoreLyric*)0,
       "| goes to the next bar; ~ a space in a syllable; * a note with none");
    ck(same(sung(ly, 0, 1).text, (u8*)"Sec") && same(sung(ly, 1, 1).text, (u8*)"ond") && sung(ly, 2, 1) == (UXScoreLyric*)0,
       "a second w: line is the second verse, from the same notes");
    UXVecCanvas* lc = ly.layout(400, 8);
    ck(lc.height == ly.heightFor(400, 8) && ly.heightFor(400, 8) > UXScore.parse((u8*)"K:C\nC D E F|G2 G2|C-C D z E|F G A B|\n").heightFor(400, 8),
       "lyrics make the systems taller");

    Stdio.printf("-- ABC: layout of the marks (exact)\n");
    UXScore* pg = UXScore.parse((u8*)"K:C\nc {g}c {^f}c|\n");
    pg.layout(400, 8);
    Stdio.printf("  (graces: w %d %d %d; x %d %d %d)\n", pg.eventAt(0).w, pg.eventAt(1).w, pg.eventAt(2).w, pg.eventAt(0).x, pg.eventAt(1).x, pg.eventAt(2).x);
    ck(pg.eventAt(1).w == pg.eventAt(0).w + 128 * 11 / 10 + 128 * 4 / 10 && pg.eventAt(2).w == pg.eventAt(1).w + 128 * 8 / 10,
       "a grace note widens its note by 1.5 spaces, its accidental by 0.8 more");
    UXScore* pc = UXScore.parse((u8*)"K:C\n\"Cmaj7sus4\"c c|\n");
    pc.layout(400, 8);
    ck(pc.eventAt(0).w == UXVecCanvas.textWidth((u8*)"Cmaj7sus4", 9) + 128 * 8 / 10 && pc.eventAt(1).w == 2 * 128 + 128 * 48 / 96,
       "a long chord symbol widens its note to the words");

    Stdio.printf("-- ABC: voices\n");
    u8* duet = (u8*)"X:2\nT:Duet\nM:4/4\nL:1/4\n%%score {RH LH}\nV:RH clef=treble name=\"Right\"\nV:LH clef=bass\nK:G\n[V:RH] \"G\"!p!B (c/d/ e) d|1 g4:|2 g2 !fermata!g2|]\nw:la la-la la la la\n[V:LH] G,2 D,2|G,,4:|G,,2 G,,2|]\n";
    UXScore* du = UXScore.parse(duet);
    ck(du.voiceCount() == 2 && same(du.voiceAt(0).id, (u8*)"RH") && same(du.voiceAt(0).name, (u8*)"Right") && !du.voiceAt(0).bass
       && same(du.voiceAt(1).id, (u8*)"LH") && du.voiceAt(1).bass, "V:RH and V:LH, their clefs and name");
    Array* st = du.staves();
    ck(st.count() == (u32)2 && du.braceEnd(st, 0) == 1 && du.braceEnd(st, 1) == -1, "%%score {RH LH}: two staves, braced");
    ck(same(du.summary().cString(), (u8*)"Duet, 4/4, G major, 3 bars, 2 voices"), "the summary counts the voices");
    UXScore* swap = UXScore.parse((u8*)"%%score LH RH\nV:RH\nV:LH clef=bass\nK:C\n[V:RH]c4|\n[V:LH]C4|\n");
    Array* st2 = swap.staves();
    ck(same(((UXScoreVoice*)st2.get((u32)0)).id, (u8*)"LH") && swap.braceEnd(st2, 0) == -1, "%%score sets the staves' order; no brace without { }");
    UXVecCanvas* dc = du.layout(640, 8);
    UXScoreVoice* rh = du.voiceAt(0);
    UXScoreVoice* lh = du.voiceAt(1);
    Stdio.printf("  (RH x: %d %d %d %d bar %d; LH x: %d %d bar %d)\n", rh.eventAt(0).x, rh.eventAt(1).x, rh.eventAt(2).x, rh.eventAt(3).x,
                 rh.eventAt(5).x, lh.eventAt(0).x, lh.eventAt(1).x, lh.eventAt(2).x);
    ck(rh.eventAt(0).x == lh.eventAt(0).x && rh.eventAt(3).x == lh.eventAt(1).x && rh.eventAt(5).x == lh.eventAt(2).x,
       "what sounds together lines up: beat 1, beat 3 and the bar line");
    ck(rh.eventAt(1).x < rh.eventAt(2).x && rh.eventAt(2).x < rh.eventAt(3).x && rh.eventAt(0).x == 128 + 128 * 32 / 10 + 128 * 11 / 10 + 128 * 6 / 10 + 128 * 24 / 10,
       "the right hand's eighths take their own columns, after the clef, the key and the time");
    ck(dc.height == du.heightFor(640, 8) && dc.height == (128 * 4 + (128 * 8 + 128 * 3) + 128 * 8 + 128 * 3) / 16,
       "one system of two staves; the lyrics under the first make room");
    ck(same(rh.eventAt(0).chordSym, (u8*)"G") && rh.eventAt(0).hasDeco(UX_DECO_PPP + 2) && rh.eventAt(1).slurStarts == 1
       && same(sung(du, 0, 0).text, (u8*)"la") && same(rh.eventAt(6).volta, (u8*)"1"), "a voice carries its own words, marks, slurs, lyrics and endings");
    }

void testRenderMore()
    {
    Stdio.printf("-- the drawings of the rest of ABC (compared across targets)\n");
    u8* duet = (u8*)"X:2\nT:Duet\nM:4/4\nL:1/4\n%%score {RH LH}\nV:RH clef=treble name=\"Right\"\nV:LH clef=bass\nK:G\n[V:RH] \"G\"!p!B (c/d/ e) d|\"C\"{/g}e .f ~g Ta|1 g4:|2 g2 !fermata!g2|]\nw:la la-la la la, the song goes _ on | end\n[V:LH] G,2 D,2|C,2 E,2|G,,4:|G,,2 G,,2|]\n";
    UXVecCanvas* c = UXScore.parse(duet).layout(640, 8);
    UXImage* im = c.toImage();
    ck(im.w == 640 && c.count() > 300, "two staves, braced, with lyrics, marks, a slur and endings");
    Stdio.printf("HASH duet png %u svg %u\n", UXVecCanvas.hashImage(im), UXVecCanvas.hashString(c.toSVG()));
    }

void main(void)
    {
    gFails = 0;
    testABC();
    testLayout();
    testChess();
    testRender();
    testMore();
    testRenderMore();
    Stdio.printf(gFails == 0 ? "PASS: staff and chess\n" : "FAIL: %d check(s)\n", gFails);
    }

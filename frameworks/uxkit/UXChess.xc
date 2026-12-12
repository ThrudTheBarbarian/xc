// UXChess.xc — a chess position read from and written as FEN, and a board view that draws it with
// pieces of its own (vector shapes, no font), highlights and arrows, and lets the user move a piece by
// two clicks or a drag.  The view only reports a move: the app decides whether it is legal and sets
// the next position.  UXKit does not play chess.
//
//     UXChessBoardView* b = new UXChessBoardView();
//     b.setFEN((u8*)"rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1");
//     b.setLastMove(UXChessPosition.squareIndex((u8*)"e2"), UXChessPosition.squareIndex((u8*)"e4"));
//     b.setInteractive(true);
//     b.delegate = (UXChessBoardDelegate*)self;   // chessBoardMove(b, from, to, promotion)
//
// Squares are 0..63: a1 = 0, b1 = 1 .. h8 = 63 (file + 8 * rank).
#import "UXVecCanvas.xc"
#import "UXPngEncode.xc"
#import "UXEvent.xc"
#import "UXApplication.xc"

class UXChessPosition : Object
    {
    u8* board;     // 64 squares: '.' empty, or P N B R Q K (white), p n b r q k (black)
    u8 turn;       // 'w' or 'b'
    u8 castling[5]; // "KQkq", a subset, or "-"
    i32 enPassant; // the square a pawn passing may be taken on, or -1
    i32 halfmove;
    i32 fullmove;
    void init(void)
        {
        board = (u8*)malloc((u32)65);
        for (i32 i = 0; i < 64; i = i + 1)
            {
            board[i] = (u8)46;
            }
        board[64] = (u8)0;
        turn = (u8)119;
        castling[0] = (u8)45;
        castling[1] = (u8)0;
        enPassant = -1;
        fullmove = 1;
        }
    void dealloc(void)
        {
        free((pointer)board);
        }
    static UXChessPosition* start(void)
        {
        return UXChessPosition.fromFEN((u8*)"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1");
        }
    u8 pieceAt(i32 sq)
        {
        return sq >= 0 && sq < 64 ? board[sq] : (u8)46;
        }
    void setPiece(i32 sq, u8 p)
        {
        if (sq >= 0 && sq < 64)
            {
            board[sq] = p;
            }
        }
    static bool isPiece(u8 c)
        {
        return c == (u8)80 || c == (u8)78 || c == (u8)66 || c == (u8)82 || c == (u8)81 || c == (u8)75 || c == (u8)112 || c == (u8)110
               || c == (u8)98 || c == (u8)114 || c == (u8)113 || c == (u8)107;
        }
    static bool isWhite(u8 c)
        {
        return c >= (u8)65 && c <= (u8)90;
        }
    // "e4" -> 28, or -1.
    static i32 squareIndex(u8* s)
        {
        if (s == (u8*)0 || s[0] < (u8)97 || s[0] > (u8)104 || s[1] < (u8)49 || s[1] > (u8)56)
            {
            return -1;
            }
        return (i32)(s[0] - (u8)97) + 8 * (i32)(s[1] - (u8)49);
        }
    // 28 -> "e4", into out (3 bytes).
    static void squareName(i32 sq, u8* out)
        {
        out[0] = (u8)(97 + (sq & 7));
        out[1] = (u8)(49 + (sq >> 3));
        out[2] = (u8)0;
        }
    static u8* pieceWords(u8 c)
        {
        bool w = UXChessPosition.isWhite(c);
        u8 l = w ? c + (u8)32 : c;
        u8* kind = l == (u8)112 ? (u8*)"pawn" : l == (u8)110 ? (u8*)"knight" : l == (u8)98 ? (u8*)"bishop" : l == (u8)114 ? (u8*)"rook"
                   : l == (u8)113 ? (u8*)"queen" : (u8*)"king";
        return UXStr.append(w ? (u8*)"white " : (u8*)"black ", kind);
        }
    // "e4, white knight" or "e4, empty": a square for a screen reader (the caller frees it).
    u8* squareWords(i32 sq)
        {
        u8 nm[3];
        UXChessPosition.squareName(sq, &nm[0]);
        u8 p = self.pieceAt(sq);
        u8* what = p == (u8)46 ? UXStr.dup((u8*)"empty") : UXChessPosition.pieceWords(p);
        u8* pre = UXStr.append(&nm[0], (u8*)", ");
        u8* r = UXStr.append(pre, what);
        free((pointer)pre);
        free((pointer)what);
        return r;
        }
    static i32 numberAt(u8* s, i32* at)
        {
        if (s[*at] < (u8)48 || s[*at] > (u8)57)
            {
            return -1;
            }
        i32 v = 0;
        while (s[*at] >= (u8)48 && s[*at] <= (u8)57)
            {
            v = v * 10 + (i32)(s[*at] - (u8)48);
            *at = *at + 1;
            }
        return v;
        }
    // All six fields; the move counters may be left off (0 and 1).  Nil for anything else.
    static UXChessPosition* fromFEN(u8* fen)
        {
        if (fen == (u8*)0)
            {
            return (UXChessPosition*)0;
            }
        UXChessPosition* p = new UXChessPosition();
        i32 i = 0;
        while (fen[i] == (u8)32)
            {
            i = i + 1;
            }
        i32 rank = 7;
        i32 file = 0;
        while (fen[i] != (u8)0 && fen[i] != (u8)32)
            {
            u8 c = fen[i];
            if (c == (u8)47)
                {
                if (file != 8 || rank == 0)
                    {
                    return (UXChessPosition*)0;
                    }
                rank = rank - 1;
                file = 0;
                }
            else if (c >= (u8)49 && c <= (u8)56)
                {
                file = file + (i32)(c - (u8)48);
                if (file > 8)
                    {
                    return (UXChessPosition*)0;
                    }
                }
            else if (UXChessPosition.isPiece(c))
                {
                if (file > 7)
                    {
                    return (UXChessPosition*)0;
                    }
                p.board[file + 8 * rank] = c;
                file = file + 1;
                }
            else
                {
                return (UXChessPosition*)0;
                }
            i = i + 1;
            }
        if (rank != 0 || file != 8 || fen[i] != (u8)32)
            {
            return (UXChessPosition*)0;
            }
        i = i + 1;
        if (fen[i] != (u8)119 && fen[i] != (u8)98)
            {
            return (UXChessPosition*)0;
            }
        p.turn = fen[i];
        i = i + 1;
        if (fen[i] != (u8)32)
            {
            return (UXChessPosition*)0;
            }
        i = i + 1;
        i32 n = 0;
        if (fen[i] == (u8)45)
            {
            p.castling[0] = (u8)45;
            n = 1;
            i = i + 1;
            }
        else
            {
            while (fen[i] == (u8)75 || fen[i] == (u8)81 || fen[i] == (u8)107 || fen[i] == (u8)113)
                {
                if (n >= 4)
                    {
                    return (UXChessPosition*)0;
                    }
                p.castling[n] = fen[i];
                n = n + 1;
                i = i + 1;
                }
            if (n == 0)
                {
                return (UXChessPosition*)0;
                }
            }
        p.castling[n] = (u8)0;
        if (fen[i] != (u8)32)
            {
            return (UXChessPosition*)0;
            }
        i = i + 1;
        if (fen[i] == (u8)45)
            {
            p.enPassant = -1;
            i = i + 1;
            }
        else
            {
            u8 sq[3];
            sq[0] = fen[i];
            sq[1] = fen[i] != (u8)0 ? fen[i + 1] : (u8)0;
            sq[2] = (u8)0;
            i32 e = UXChessPosition.squareIndex(&sq[0]);
            if (e < 0 || ((e >> 3) != 2 && (e >> 3) != 5))
                {
                return (UXChessPosition*)0;
                }
            p.enPassant = e;
            i = i + 2;
            }
        p.halfmove = 0;
        p.fullmove = 1;
        if (fen[i] == (u8)32)
            {
            i = i + 1;
            p.halfmove = UXChessPosition.numberAt(fen, &i);
            if (p.halfmove < 0 || fen[i] != (u8)32)
                {
                return (UXChessPosition*)0;
                }
            i = i + 1;
            p.fullmove = UXChessPosition.numberAt(fen, &i);
            if (p.fullmove < 1)
                {
                return (UXChessPosition*)0;
                }
            }
        while (fen[i] == (u8)32 || fen[i] == (u8)10 || fen[i] == (u8)13)
            {
            i = i + 1;
            }
        return fen[i] == (u8)0 ? p : (UXChessPosition*)0;
        }
    String* toFEN(void)
        {
        String* s = String.withCString((u8*)"");
        for (i32 rank = 7; rank >= 0; rank = rank - 1)
            {
            i32 empty = 0;
            for (i32 file = 0; file < 8; file = file + 1)
                {
                u8 c = board[file + 8 * rank];
                if (c == (u8)46)
                    {
                    empty = empty + 1;
                    }
                else
                    {
                    if (empty > 0)
                        {
                        s.appendFormat("%d", empty);
                        empty = 0;
                        }
                    s.appendBytes(&board[file + 8 * rank], (u32)1);
                    }
                }
            if (empty > 0)
                {
                s.appendFormat("%d", empty);
                }
            if (rank > 0)
                {
                s.appendCString((u8*)"/");
                }
            }
        s.appendCString(turn == (u8)98 ? (u8*)" b " : (u8*)" w ");
        s.appendCString(&castling[0]);
        if (enPassant >= 0)
            {
            u8 nm[3];
            UXChessPosition.squareName(enPassant, &nm[0]);
            s.appendCString((u8*)" ");
            s.appendCString(&nm[0]);
            }
        else
            {
            s.appendCString((u8*)" -");
            }
        s.appendFormat(" %d %d", halfmove, fullmove);
        return s;
        }
    }

// The pieces, drawn in a 100 x 100 box: each a body filled and outlined, and a few details.
i32 gUXChessPawn[8] = {40, 50, 60, 50, 68, 82, 32, 82};
i32 gUXChessRookBody[8] = {33, 40, 67, 40, 70, 82, 30, 82};
i32 gUXChessRookTop[28] = {28, 16, 37, 16, 37, 25, 45, 25, 45, 16, 55, 16, 55, 25, 63, 25, 63, 16, 72, 16, 72, 32, 66, 40, 34, 40, 28, 32};
i32 gUXChessKnight[30] = {32, 82, 72, 82, 70, 60, 74, 42, 68, 26, 58, 16, 54, 8, 48, 16, 38, 20, 26, 38, 20, 50, 26, 56, 34, 52, 44, 46, 38, 62};
i32 gUXChessBishop[8] = {40, 66, 60, 66, 66, 82, 34, 82};
i32 gUXChessCollar[8] = {36, 60, 64, 60, 64, 68, 36, 68};
i32 gUXChessQueen[18] = {30, 74, 70, 74, 78, 32, 64, 52, 58, 24, 50, 50, 42, 24, 36, 52, 22, 32};
i32 gUXChessKing[14] = {30, 74, 70, 74, 78, 48, 62, 40, 50, 50, 38, 40, 22, 48};
i32 gUXChessBand[8] = {30, 74, 70, 74, 72, 82, 28, 82};
i32 gUXChessBase[8] = {24, 82, 76, 82, 76, 90, 24, 90};
i32 gUXChessCrossV[8] = {47, 6, 53, 6, 53, 32, 47, 32};
i32 gUXChessCrossH[8] = {40, 13, 60, 13, 60, 19, 40, 19};

class UXChessPieces : Object
    {
    static UXVecInts* poly(i32* a, i32 n, i32 x, i32 y, i32 s)
        {
        UXVecInts* p = new UXVecInts();
        for (i32 i = 0; i < n; i = i + 2)
            {
            p.addPoint(x + a[i] * s / 100, y + a[i + 1] * s / 100);
            }
        return p;
        }
    static void part(UXVecCanvas* c, i32* a, i32 n, i32 x, i32 y, i32 s, u32 body, u32 line)
        {
        UXVecInts* p = UXChessPieces.poly(a, n, x, y, s);
        c.fillPolygon(p, body);
        c.stroke(p, s * 3 / 100, true, line);
        }
    static void ball(UXVecCanvas* c, i32 cx, i32 cy, i32 rx, i32 ry, i32 x, i32 y, i32 s, u32 body, u32 line)
        {
        i32 w = s * 3 / 100;
        c.ellipse(x + cx * s / 100, y + cy * s / 100, rx * s / 100 + w / 2, ry * s / 100 + w / 2, 0, line);
        c.ellipse(x + cx * s / 100, y + cy * s / 100, rx * s / 100 - w / 2, ry * s / 100 - w / 2, 0, body);
        }
    // Piece p in the square at (x, y), s across (fixed point).
    static void draw(UXVecCanvas* c, u8 p, i32 x, i32 y, i32 s)
        {
        bool white = UXChessPosition.isWhite(p);
        u32 body = white ? 0xFFFFFFFF : 0xFF262626;
        u32 line = 0xFF1A1A1A;
        u32 detail = white ? 0xFF1A1A1A : 0xFFE6E6E6;
        u8 k = white ? p + (u8)32 : p;
        UXChessPieces.part(c, &gUXChessBase[0], 8, x, y, s, body, line);
        if (k == (u8)112)
            {
            UXChessPieces.part(c, &gUXChessPawn[0], 8, x, y, s, body, line);
            UXChessPieces.ball(c, 50, 50, 16, 5, x, y, s, body, line);
            UXChessPieces.ball(c, 50, 33, 12, 12, x, y, s, body, line);
            }
        else if (k == (u8)114)
            {
            UXChessPieces.part(c, &gUXChessRookBody[0], 8, x, y, s, body, line);
            UXChessPieces.part(c, &gUXChessRookTop[0], 28, x, y, s, body, line);
            }
        else if (k == (u8)110)
            {
            UXChessPieces.part(c, &gUXChessKnight[0], 30, x, y, s, body, line);
            c.disc(x + 46 * s / 100, y + 28 * s / 100, s * 3 / 100, detail);
            c.disc(x + 27 * s / 100, y + 47 * s / 100, s * 2 / 100, detail);
            }
        else if (k == (u8)98)
            {
            UXChessPieces.part(c, &gUXChessBishop[0], 8, x, y, s, body, line);
            UXChessPieces.part(c, &gUXChessCollar[0], 8, x, y, s, body, line);
            UXChessPieces.ball(c, 50, 42, 14, 20, x, y, s, body, line);
            UXChessPieces.ball(c, 50, 17, 5, 5, x, y, s, body, line);
            c.line(x + 44 * s / 100, y + 34 * s / 100, x + 56 * s / 100, y + 46 * s / 100, s * 4 / 100, detail);
            }
        else if (k == (u8)113)
            {
            UXChessPieces.part(c, &gUXChessBand[0], 8, x, y, s, body, line);
            UXChessPieces.part(c, &gUXChessQueen[0], 18, x, y, s, body, line);
            UXChessPieces.ball(c, 22, 30, 5, 5, x, y, s, body, line);
            UXChessPieces.ball(c, 42, 22, 5, 5, x, y, s, body, line);
            UXChessPieces.ball(c, 58, 22, 5, 5, x, y, s, body, line);
            UXChessPieces.ball(c, 78, 30, 5, 5, x, y, s, body, line);
            }
        else
            {
            UXChessPieces.part(c, &gUXChessBand[0], 8, x, y, s, body, line);
            UXChessPieces.part(c, &gUXChessKing[0], 14, x, y, s, body, line);
            UXChessPieces.ball(c, 50, 40, 10, 10, x, y, s, body, line);
            UXChessPieces.part(c, &gUXChessCrossV[0], 8, x, y, s, body, line);
            UXChessPieces.part(c, &gUXChessCrossH[0], 8, x, y, s, body, line);
            }
        }
    }

// The app hears what the user did on the board; it decides what happens.
protocol UXChessBoardDelegate
    {
    // A piece moved from one square to another (promotion: 'q' 'r' 'b' 'n', or 0).
    optional void chessBoardMove(UXChessBoardView * b, i32 from, i32 to, u8 promotion);
    // A pawn reaching the last rank: which piece ('q' 'r' 'b' 'n'); without it, a queen.
    optional u8 chessBoardPromotion(UXChessBoardView * b, i32 from, i32 to);
    // A square selected (or -1, the selection cleared).
    optional void chessBoardSelected(UXChessBoardView * b, i32 square);
    }

class UXChessBoardView : UXView
    {
    UXChessPosition* position;
    UXChessBoardDelegate* delegate;
    bool flipped;      // black's side at the bottom
    bool interactive;  // pieces can be moved
    bool coordinates;  // files and ranks on the edge squares
    u32 light;
    u32 dark;
    i32 lastFrom;
    i32 lastTo;
    i32 selected;
    i32 focus;         // the keyboard's square
    UXVecInts* marks;  // square, colour pairs
    UXVecInts* arrows; // from, to, colour triples
    bool dragging;
    bool dragMoved;
    i32 dragFrom;
    i32 dragX;         // the pointer, view pixels
    i32 dragY;
    void init(void)
        {
        super.init();
        position = UXChessPosition.start();
        coordinates = true;
        light = 0xFFF0D9B5;
        dark = 0xFFB58863;
        lastFrom = -1;
        lastTo = -1;
        selected = -1;
        focus = 12;
        marks = new UXVecInts();
        arrows = new UXVecInts();
        self.setAccessibilityRole(UX_ROLE_GROUP);
        self.setAccessibilityLabel((u8*)"Chess board");
        }
    void setPosition(UXChessPosition* p)
        {
        position = p != (UXChessPosition*)0 ? p : new UXChessPosition();
        self.setNeedsDisplay();
        }
    // False (and nothing changed) for a FEN that does not read.
    bool setFEN(u8* fen)
        {
        UXChessPosition* p = UXChessPosition.fromFEN(fen);
        if (p == (UXChessPosition*)0)
            {
            return false;
            }
        self.setPosition(p);
        return true;
        }
    void setFlipped(bool f)
        {
        flipped = f;
        focus = f ? 52 : 12;
        self.setNeedsDisplay();
        }
    void setColours(u32 lightSquares, u32 darkSquares)
        {
        light = lightSquares | 0xFF000000;
        dark = darkSquares | 0xFF000000;
        self.setNeedsDisplay();
        }
    void setShowsCoordinates(bool on)
        {
        coordinates = on;
        self.setNeedsDisplay();
        }
    void setInteractive(bool on)
        {
        interactive = on;
        self.setAccessibilityRole(UX_ROLE_GROUP);
        self.setNeedsDisplay();
        }
    void setLastMove(i32 from, i32 to)
        {
        lastFrom = from;
        lastTo = to;
        self.setNeedsDisplay();
        }
    void setSelected(i32 sq)
        {
        selected = sq;
        self.setNeedsDisplay();
        }
    // A square tinted (colour 0xAARRGGBB: give it some transparency).
    void addMark(i32 sq, u32 colour)
        {
        marks.add(sq);
        marks.add((i32)colour);
        self.setNeedsDisplay();
        }
    void clearMarks(void)
        {
        marks = new UXVecInts();
        self.setNeedsDisplay();
        }
    void addArrow(i32 from, i32 to, u32 colour)
        {
        arrows.add(from);
        arrows.add(to);
        arrows.add((i32)colour);
        self.setNeedsDisplay();
        }
    void clearArrows(void)
        {
        arrows = new UXVecInts();
        self.setNeedsDisplay();
        }
    bool acceptsFirstResponder(void)
        {
        return interactive;
        }

    // ---- geometry: a board of side `side` pixels at the view's top-left ----
    static i32 sideOf(i32 w, i32 h)
        {
        i32 s = w < h ? w : h;
        return s - s % 8;
        }
    // A square's top-left in fixed point.
    void squareOrigin(i32 sq, i32 side, i32* x, i32* y)
        {
        i32 f = sq & 7;
        i32 r = sq >> 3;
        i32 col = flipped ? 7 - f : f;
        i32 row = flipped ? r : 7 - r;
        i32 s = side * UXV / 8;
        *x = col * s;
        *y = row * s;
        }
    // The square under a point (view pixels), or -1.
    i32 squareAt(i32 px, i32 py, i32 side)
        {
        if (px < 0 || py < 0 || px >= side || py >= side || side < 8)
            {
            return -1;
            }
        i32 col = px * 8 / side;
        i32 row = py * 8 / side;
        i32 f = flipped ? 7 - col : col;
        i32 r = flipped ? row : 7 - row;
        return f + 8 * r;
        }
    bool focused(void)
        {
        return owner != (UXViewTree*)0 && interactive && self.isFirstResponder();
        }
    bool isFirstResponder(void)
        {
        UXApplication* app = UXApplication.shared();
        if (app == (UXApplication*)0)
            {
            return false;
            }
        for (u32 i = 0; i < app.windows.count(); i = i + 1)
            {
            UXWindow* w = (UXWindow*)app.windows.get(i);
            if (w.firstResponder == (UXResponder*)self)
                {
                return true;
                }
            }
        return false;
        }

    // ---- drawing ----
    UXVecCanvas* canvasFor(i32 side)
        {
        UXVecCanvas* c = UXVecCanvas.make(side, side);
        i32 s = side * UXV / 8;
        for (i32 sq = 0; sq < 64; sq = sq + 1)
            {
            i32 x = 0;
            i32 y = 0;
            self.squareOrigin(sq, side, &x, &y);
            bool isDark = ((sq & 7) + (sq >> 3)) % 2 == 0;
            c.rect(x, y, s, s, isDark ? dark : light);
            if (sq == lastFrom || sq == lastTo)
                {
                c.rect(x, y, s, s, 0x66FFD200);
                }
            for (i32 m = 0; m + 1 < marks.n; m = m + 2)
                {
                if (marks.at(m) == sq)
                    {
                    c.rect(x, y, s, s, (u32)marks.at(m + 1));
                    }
                }
            if (sq == selected)
                {
                c.rect(x, y, s, s, 0x803C8CF0);
                }
            }
        if (coordinates)
            {
            i32 size = side / 8 / 5;
            size = size < 7 ? 7 : size;
            for (i32 k = 0; k < 8; k = k + 1)
                {
                // files along the bottom row, ranks down the left column
                i32 fsq = flipped ? (7 - k) + 56 : k;
                i32 rsq = flipped ? 7 + 8 * k : 8 * k;
                i32 x = 0;
                i32 y = 0;
                u8 t[2];
                t[1] = (u8)0;
                self.squareOrigin(fsq, side, &x, &y);
                t[0] = (u8)(97 + (fsq & 7));
                bool fd = ((fsq & 7) + (fsq >> 3)) % 2 == 0;
                c.text(&t[0], x + s - s / 16, y + s - size * UXV - s / 32, size, 2, true, fd ? light : dark);
                self.squareOrigin(rsq, side, &x, &y);
                t[0] = (u8)(49 + (rsq >> 3));
                bool rd = ((rsq & 7) + (rsq >> 3)) % 2 == 0;
                c.text(&t[0], x + s / 16, y + s / 32, size, 0, true, rd ? light : dark);
                }
            }
        for (i32 sq2 = 0; sq2 < 64; sq2 = sq2 + 1)
            {
            u8 p = position.pieceAt(sq2);
            if (p == (u8)46 || (dragging && dragMoved && sq2 == dragFrom))
                {
                continue;
                }
            i32 x2 = 0;
            i32 y2 = 0;
            self.squareOrigin(sq2, side, &x2, &y2);
            UXChessPieces.draw(c, p, x2, y2, s);
            }
        for (i32 a = 0; a + 2 < arrows.n; a = a + 3)
            {
            self.drawArrow(c, arrows.at(a), arrows.at(a + 1), (u32)arrows.at(a + 2), side);
            }
        if (self.focused() && focus >= 0)
            {
            i32 fx = 0;
            i32 fy = 0;
            self.squareOrigin(focus, side, &fx, &fy);
            i32 w = s / 16;
            c.rect(fx, fy, s, w, 0xFF2F80ED);
            c.rect(fx, fy + s - w, s, w, 0xFF2F80ED);
            c.rect(fx, fy, w, s, 0xFF2F80ED);
            c.rect(fx + s - w, fy, w, s, 0xFF2F80ED);
            }
        if (dragging && dragMoved && dragFrom >= 0)
            {
            UXChessPieces.draw(c, position.pieceAt(dragFrom), dragX * UXV - s / 2, dragY * UXV - s / 2, s);
            }
        return c;
        }
    void drawArrow(UXVecCanvas* c, i32 from, i32 to, u32 colour, i32 side)
        {
        i32 s = side * UXV / 8;
        i32 x0 = 0;
        i32 y0 = 0;
        i32 x1 = 0;
        i32 y1 = 0;
        self.squareOrigin(from, side, &x0, &y0);
        self.squareOrigin(to, side, &x1, &y1);
        x0 = x0 + s / 2;
        y0 = y0 + s / 2;
        x1 = x1 + s / 2;
        y1 = y1 + s / 2;
        i64 dx = (i64)(x1 - x0);
        i64 dy = (i64)(y1 - y0);
        i64 len = UXVecCanvas.isqrt(dx * dx + dy * dy);
        if (len == (i64)0)
            {
            return;
            }
        i32 head = s * 4 / 10;
        // the shaft stops where the head starts, so the two do not overlap and darken
        i32 bx = x1 - (i32)(dx * (i64)head / len);
        i32 by = y1 - (i32)(dy * (i64)head / len);
        c.line(x0, y0, bx, by, s * 18 / 100, colour);
        i32 nx = (i32)(-dy * (i64)head / ((i64)2 * len));
        i32 ny = (i32)(dx * (i64)head / ((i64)2 * len));
        UXVecInts* p = new UXVecInts();
        p.addPoint(x1, y1);
        p.addPoint(bx + nx, by + ny);
        p.addPoint(bx - nx, by - ny);
        c.fillPolygon(p, colour);
        }
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        i32 side = UXChessBoardView.sideOf((i32)b.w, (i32)b.h);
        if (side >= 8)
            {
            self.canvasFor(side).draw(g, 0, 0);
            }
        }
    String* toSVG(i32 side)
        {
        return self.canvasFor(side - side % 8).toSVG();
        }
    UXImage* toImage(i32 side)
        {
        return self.canvasFor(side - side % 8).toImage();
        }
    Data* toPNG(i32 side)
        {
        return UXPngEncode.encode(self.toImage(side));
        }

    // ---- input ----
    i32 viewSide(void)
        {
        UXRect b = self.bounds();
        return UXChessBoardView.sideOf((i32)b.w, (i32)b.h);
        }
    // A press on a square: select a piece, or move the selected one there.
    void pressSquare(i32 sq)
        {
        if (sq < 0)
            {
            return;
            }
        focus = sq;
        if (selected >= 0 && sq != selected)
            {
            self.commitMove(selected, sq);
            return;
            }
        if (sq == selected)
            {
            self.select(-1);
            return;
            }
        if (position.pieceAt(sq) != (u8)46)
            {
            self.select(sq);
            }
        }
    void select(i32 sq)
        {
        selected = sq;
        self.setNeedsDisplay();
        if (delegate != (UXChessBoardDelegate*)0)
            {
            callback f void(UXChessBoardView* b, i32 s) = &delegate.chessBoardSelected;
            if (f)
                {
                f(self, sq);
                }
            }
        }
    void commitMove(i32 from, i32 to)
        {
        u8 p = position.pieceAt(from);
        u8 promo = (u8)0;
        if ((p == (u8)80 && (to >> 3) == 7) || (p == (u8)112 && (to >> 3) == 0))
            {
            promo = (u8)113;
            if (delegate != (UXChessBoardDelegate*)0)
                {
                callback pf u8(UXChessBoardView* b, i32 f, i32 t) = &delegate.chessBoardPromotion;
                if (pf)
                    {
                    promo = pf(self, from, to);
                    }
                }
            }
        selected = -1;
        self.setNeedsDisplay();
        if (delegate != (UXChessBoardDelegate*)0)
            {
            callback f void(UXChessBoardView* b, i32 a, i32 z, u8 pr) = &delegate.chessBoardMove;
            if (f)
                {
                f(self, from, to, promo);
                }
            }
        }
    void mouseDown(UXEvent* e)
        {
        if (!interactive)
            {
            super.mouseDown(e);
            return;
            }
        UXRect a = self.absoluteFrame();
        i32 side = self.viewSide();
        i32 px = (i32)e.x - (i32)a.x;
        i32 py = (i32)e.y - (i32)a.y;
        i32 sq = self.squareAt(px, py, side);
        if (sq < 0)
            {
            return;
            }
        bool startDrag = position.pieceAt(sq) != (u8)46 && (selected < 0 || sq == selected);
        if (!startDrag)
            {
            self.pressSquare(sq);
            return;
            }
        if (selected != sq)
            {
            self.select(sq);
            }
        focus = sq;
        dragging = true;
        dragMoved = false;
        dragFrom = sq;
        dragX = px;
        dragY = py;
        // where the driver follows a drag itself (the desktops), the moves and the release come here
        self.trackMouse(e);
        }
    void dragTo(i32 px, i32 py)
        {
        if (!dragging)
            {
            return;
            }
        i32 s = self.viewSide() / 8;
        if (px - dragX > s / 4 || dragX - px > s / 4 || py - dragY > s / 4 || dragY - py > s / 4)
            {
            dragMoved = true;
            }
        if (dragMoved)
            {
            dragX = px;
            dragY = py;
            self.setNeedsDisplay();
            }
        }
    void endDrag(i32 px, i32 py)
        {
        if (!dragging)
            {
            return;
            }
        dragging = false;
        if (dragMoved)
            {
            i32 to = self.squareAt(px, py, self.viewSide());
            if (to >= 0 && to != dragFrom)
                {
                self.commitMove(dragFrom, to);
                }
            }
        self.setNeedsDisplay();
        }
    void mouseDragged(UXEvent* e)
        {
        UXRect a = self.absoluteFrame();
        self.dragTo((i32)e.x - (i32)a.x, (i32)e.y - (i32)a.y);
        }
    void mouseUp(UXEvent* e)
        {
        UXRect a = self.absoluteFrame();
        self.endDrag((i32)e.x - (i32)a.x, (i32)e.y - (i32)a.y);
        }
    // Arrows move the keyboard's square as they look on screen; Return or Space press it; Escape clears.
    void keyDown(UXEvent* e)
        {
        if (!interactive)
            {
            super.keyDown(e);
            return;
            }
        u16 k = e.key;
        i32 f = focus & 7;
        i32 r = focus >> 3;
        i32 dir = flipped ? -1 : 1;
        if (k == (u16)UX_KEY_LEFT || k == (u16)UX_KEY_RIGHT || k == (u16)UX_KEY_UP || k == (u16)UX_KEY_DOWN)
            {
            if (k == (u16)UX_KEY_LEFT)
                {
                f = f - dir;
                }
            else if (k == (u16)UX_KEY_RIGHT)
                {
                f = f + dir;
                }
            else if (k == (u16)UX_KEY_UP)
                {
                r = r + dir;
                }
            else
                {
                r = r - dir;
                }
            if (f >= 0 && f < 8 && r >= 0 && r < 8)
                {
                focus = f + 8 * r;
                self.setNeedsDisplay();
                }
            return;
            }
        u16 a = k & (u16)UX_KEY_ASCII;
        if (a == (u16)UX_KEY_RETURN || a == (u16)32)
            {
            self.pressSquare(focus);
            return;
            }
        if (k == (u16)UX_KEY_ESCAPE && selected >= 0)
            {
            self.select(-1);
            return;
            }
        super.keyDown(e);
        }

    // ---- for a screen reader: every square, read as its piece ----
    void accessibilityItems(Array* out)
        {
        UXRect a = self.absoluteFrame();
        i32 side = self.viewSide();
        i32 s = side / 8;
        for (i32 row = 0; row < 8; row = row + 1)
            {
            for (i32 col = 0; col < 8; col = col + 1)
                {
                i32 f = flipped ? 7 - col : col;
                i32 r = flipped ? row : 7 - row;
                i32 sq = f + 8 * r;
                u8* w = position.squareWords(sq);
                if (sq == selected)
                    {
                    u8* w2 = UXStr.append(w, (u8*)", selected");
                    free((pointer)w);
                    w = w2;
                    }
                if (sq == lastFrom || sq == lastTo)
                    {
                    u8* w3 = UXStr.append(w, (u8*)", last move");
                    free((pointer)w);
                    w = w3;
                    }
                out.add(UXAccItem.withWords(interactive ? UX_ROLE_BUTTON : UX_ROLE_TEXT, w, (i32)a.x + col * s, (i32)a.y + row * s, s, s));
                }
            }
        }
    }

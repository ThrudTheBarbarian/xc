// UXScore.xc — music written in ABC notation (abcnotation.com), read into a list of events and laid out
// as staves on a UXVecCanvas: what UXStaffView draws and exports.
//
//     UXScore* s = UXScore.parse((u8*)"X:1\nT:Scale\nM:4/4\nL:1/8\nK:G\nGABc dedc|B4 G4|]\n");
//     UXVecCanvas* c = s.layout(600, 8);   // 600 px wide, 8 px between staff lines
//
// The ABC read: the header fields X (number), T (title, the first one), M (metre: 4/4, 6/8, C, C|, none),
// L (the unit note), K (key: a tonic with # or b and a mode, maj, m, min, dor, phr, lyd, mix, aeo, loc;
// "clef=bass" or "bass" for the bass clef) and Q (tempo, kept as written).  In the tune: notes A-G and
// a-g with ' and , for octaves; accidentals ^ ^^ _ __ =; lengths (2, /, //, /4, 3/2); rests z, x
// (unseen) and Z (a whole bar); bar lines | || |] [| |: :| ::; ties (-); chords [CEG]; triplets and
// other tuplets ((2 (3 (4 ... (9); broken rhythm > < >> <<; inline fields [K:..] [M:..] [L:..]; and
// notes written together (no space) are beamed together within a beat.  Read and skipped: chord
// symbols and annotations ("..."), decorations (!..! +..+ . ~ and the letter ones), grace notes {..},
// slurs ( ), volta numbers, comments (%) and other fields (w:, V:, ...).
#import "UXVecCanvas.xc"
#import "UXPngEncode.xc"

#define UX_SCORE_NOTE 0
#define UX_SCORE_REST 1
#define UX_SCORE_BAR 2
#define UX_SCORE_SPACE 3 // an unseen rest (x): it takes its time and its room, and nothing is drawn

#define UX_BAR_SINGLE 1
#define UX_BAR_DOUBLE 2
#define UX_BAR_FINAL 3      // |]
#define UX_BAR_REPEAT_START 4 // |:
#define UX_BAR_REPEAT_END 5   // :|
#define UX_BAR_REPEAT_BOTH 6  // ::
#define UX_BAR_THICK_START 7  // [|

#define UX_SCORE_WHOLE 384 // ticks in a whole note: halves to 1/64, and thirds for triplets

// One thing in the tune: a note or chord, a rest, or a bar line.
class UXScoreEvent : Object
    {
    i32 kind;
    UXVecInts* steps; // a note's pitches as diatonic steps (C4 = 28: octave * 7 + C D E F G A B)
    UXVecInts* accs;  // per pitch: 0 none, 1 sharp, 2 double sharp, -1 flat, -2 double flat, 3 natural
    i32 ticks;        // how long it sounds (UX_SCORE_WHOLE a whole note)
    i32 base;         // the written value: 384 whole, 192 half, 96 quarter, 48 eighth, 24, 12, 6
    i32 dots;
    bool tie;         // tied to the next note
    bool gap;         // written after a space: not beamed to what comes before
    i32 tuplet;       // p of a (p tuplet, or 0
    i32 tupletQ;      // in the time of q
    bool tupletFirst;
    bool tupletLast;
    i32 bar;          // UX_BAR_*
    i32 x;            // laid out: its left, fixed point, within its system
    i32 w;            // its width
    i32 system;
    void init(void)
        {
        steps = new UXVecInts();
        accs = new UXVecInts();
        }
    }

class UXScore : Object
    {
    u8* title;
    i32 refNumber;
    i32 meterNum; // 0: free
    i32 meterDen;
    bool common;  // M:C
    bool cut;     // M:C|
    i32 unitNum;  // L
    i32 unitDen;
    bool unitSet;
    i32 fifths;   // the key: sharps (> 0) or flats (< 0)
    u8* keyName;  // "G major"
    bool bass;    // the bass clef
    u8* tempo;    // Q as written
    Array* events;
    void init(void)
        {
        events = new Array();
        meterNum = 4;
        meterDen = 4;
        unitNum = 1;
        unitDen = 8;
        keyName = UXStr.dup((u8*)"C major");
        }
    void dealloc(void)
        {
        if (title != (u8*)0)
            {
            free((pointer)title);
            }
        if (keyName != (u8*)0)
            {
            free((pointer)keyName);
            }
        if (tempo != (u8*)0)
            {
            free((pointer)tempo);
            }
        }
    i32 count(void)
        {
        return (i32)events.count();
        }
    UXScoreEvent* eventAt(i32 i)
        {
        return (UXScoreEvent*)events.get((u32)i);
        }

    // ---- reading ----
    static bool isLetter(u8 c)
        {
        return (c >= (u8)65 && c <= (u8)90) || (c >= (u8)97 && c <= (u8)122);
        }
    static bool isDigit(u8 c)
        {
        return c >= (u8)48 && c <= (u8)57;
        }
    static u8* trimmed(u8* s, i32 a, i32 b)
        {
        while (a < b && (s[a] == (u8)32 || s[a] == (u8)9))
            {
            a = a + 1;
            }
        while (b > a && (s[b - 1] == (u8)32 || s[b - 1] == (u8)9 || s[b - 1] == (u8)13))
            {
            b = b - 1;
            }
        u8* r = (u8*)malloc((u32)(b - a + 1));
        for (i32 i = a; i < b; i = i + 1)
            {
            r[i - a] = s[i];
            }
        r[b - a] = (u8)0;
        return r;
        }
    static i32 number(u8* s, i32* at)
        {
        i32 v = 0;
        while (UXScore.isDigit(s[*at]))
            {
            v = v * 10 + (i32)(s[*at] - (u8)48);
            *at = *at + 1;
            }
        return v;
        }
    static UXScore* parse(u8* abc)
        {
        UXScore* sc = new UXScore();
        if (abc == (u8*)0)
            {
            return sc;
            }
        UXScoreReader* r = new UXScoreReader();
        r.score = sc;
        i32 i = 0;
        while (abc[i] != (u8)0)
            {
            i32 end = i;
            while (abc[end] != (u8)0 && abc[end] != (u8)10)
                {
                end = end + 1;
                }
            // a comment runs to the end of its line
            i32 stop = i;
            while (stop < end && !(abc[stop] == (u8)37 && (stop == i || abc[stop - 1] != (u8)92)))
                {
                stop = stop + 1;
                }
            if (stop - i >= 2 && UXScore.isLetter(abc[i]) && abc[i + 1] == (u8)58)
                {
                u8* v = UXScore.trimmed(abc, i + 2, stop);
                sc.field(abc[i], v);
                free((pointer)v);
                }
            else
                {
                r.line(abc, i, stop);
                }
            i = abc[end] == (u8)0 ? end : end + 1;
            }
        r.finish();
        return sc;
        }
    // A header or inline field.
    void field(u8 f, u8* v)
        {
        if (f == (u8)84) // T
            {
            if (title == (u8*)0 && v[0] != (u8)0)
                {
                title = UXStr.dup(v);
                }
            }
        else if (f == (u8)88) // X
            {
            i32 at = 0;
            refNumber = UXScore.number(v, &at);
            }
        else if (f == (u8)77) // M
            {
            self.setMeter(v);
            }
        else if (f == (u8)76) // L
            {
            i32 at = 0;
            i32 n = UXScore.number(v, &at);
            if (n > 0 && v[at] == (u8)47)
                {
                at = at + 1;
                i32 d = UXScore.number(v, &at);
                if (d > 0)
                    {
                    unitNum = n;
                    unitDen = d;
                    unitSet = true;
                    }
                }
            }
        else if (f == (u8)75) // K
            {
            self.setKey(v);
            }
        else if (f == (u8)81) // Q
            {
            if (tempo != (u8*)0)
                {
                free((pointer)tempo);
                }
            tempo = UXStr.dup(v);
            }
        }
    void setMeter(u8* v)
        {
        common = false;
        cut = false;
        if (v[0] == (u8)67) // C or C|
            {
            meterNum = v[1] == (u8)124 ? 2 : 4;
            meterDen = meterNum;
            common = v[1] != (u8)124;
            cut = v[1] == (u8)124;
            }
        else if (UXScore.isDigit(v[0]))
            {
            i32 at = 0;
            meterNum = UXScore.number(v, &at);
            if (v[at] == (u8)47)
                {
                at = at + 1;
                meterDen = UXScore.number(v, &at);
                }
            }
        else
            {
            meterNum = 0;
            meterDen = 4;
            }
        if (!unitSet)
            {
            // the default unit: 1/16 under 3/4 of a whole note a bar, else 1/8
            bool small = meterNum > 0 && meterNum * 4 < meterDen * 3;
            unitNum = 1;
            unitDen = small ? 16 : 8;
            }
        }
    void setKey(u8* v)
        {
        fifths = 0;
        bass = false;
        i32 at = 0;
        u8* tonicWords = (u8*)"C";
        u8* modeWords = (u8*)"major";
        if (v[0] >= (u8)65 && v[0] <= (u8)71)
            {
            u8 t = v[0];
            i32 f = t == (u8)67 ? 0 : t == (u8)71 ? 1 : t == (u8)68 ? 2 : t == (u8)65 ? 3 : t == (u8)69 ? 4 : t == (u8)66 ? 5 : -1;
            at = 1;
            i32 shift = 0;
            if (v[at] == (u8)35)
                {
                shift = 7;
                at = at + 1;
                }
            else if (v[at] == (u8)98)
                {
                shift = -7;
                at = at + 1;
                }
            while (v[at] == (u8)32)
                {
                at = at + 1;
                }
            i32 mode = 0;
            u8 m0 = v[at] >= (u8)65 && v[at] <= (u8)90 ? v[at] + (u8)32 : v[at];
            u8 m1 = v[at + 1] >= (u8)65 && v[at + 1] <= (u8)90 ? v[at + 1] + (u8)32 : v[at + 1];
            u8 m2 = m1 != (u8)0 && v[at + 2] >= (u8)65 && v[at + 2] <= (u8)90 ? v[at + 2] + (u8)32 : (m1 != (u8)0 ? v[at + 2] : (u8)0);
            if (m0 == (u8)109 && !(m1 == (u8)97 && m2 == (u8)106)) // m, min, minor (not maj)
                {
                mode = -3;
                modeWords = (u8*)"minor";
                }
            else if (m0 == (u8)97 && m1 == (u8)101)
                {
                mode = -3;
                modeWords = (u8*)"aeolian";
                }
            else if (m0 == (u8)100 && m1 == (u8)111)
                {
                mode = -2;
                modeWords = (u8*)"dorian";
                }
            else if (m0 == (u8)112 && m1 == (u8)104)
                {
                mode = -4;
                modeWords = (u8*)"phrygian";
                }
            else if (m0 == (u8)108 && m1 == (u8)121)
                {
                mode = 1;
                modeWords = (u8*)"lydian";
                }
            else if (m0 == (u8)109 && m1 == (u8)105)
                {
                mode = -1;
                modeWords = (u8*)"mixolydian";
                }
            else if (m0 == (u8)108 && m1 == (u8)111)
                {
                mode = -5;
                modeWords = (u8*)"locrian";
                }
            fifths = f + shift + mode;
            u8 tn[2];
            tn[0] = t;
            tn[1] = (u8)0;
            u8* sh = shift > 0 ? (u8*)" sharp" : shift < 0 ? (u8*)" flat" : (u8*)"";
            tonicWords = UXStr.append(&tn[0], sh);
            u8* sp = UXStr.append(tonicWords, (u8*)" ");
            free((pointer)tonicWords);
            if (keyName != (u8*)0)
                {
                free((pointer)keyName);
                }
            keyName = UXStr.append(sp, modeWords);
            free((pointer)sp);
            }
        // a clef anywhere in the field
        for (i32 k = 0; v[k] != (u8)0; k = k + 1)
            {
            if (v[k] == (u8)98 && v[k + 1] == (u8)97 && v[k + 2] == (u8)115 && v[k + 3] == (u8)115)
                {
                bass = true;
                }
            }
        }
    // A written length in ticks, from a note's own length marks.
    i32 unitTicks(void)
        {
        return UX_SCORE_WHOLE * unitNum / unitDen;
        }
    // The written value and dots for a sounding length (a tuplet's notes are written longer).
    static void shape(UXScoreEvent* e)
        {
        i32 t = e.ticks;
        if (e.tuplet > 0 && e.tupletQ > 0)
            {
            t = t * e.tuplet / e.tupletQ;
            }
        e.base = UX_SCORE_WHOLE;
        e.dots = 0;
        i32 b = UX_SCORE_WHOLE;
        while (b >= 6)
            {
            if (t >= b)
                {
                e.base = b;
                e.dots = t * 2 == b * 3 ? 1 : t * 4 == b * 7 ? 2 : 0;
                return;
                }
            b = b / 2;
            }
        e.base = 6;
        }

    // ---- what it says ----
    i32 barCount(void)
        {
        i32 n = 0;
        bool notes = false;
        for (i32 i = 0; i < self.count(); i = i + 1)
            {
            UXScoreEvent* e = self.eventAt(i);
            if (e.kind == UX_SCORE_BAR)
                {
                if (notes)
                    {
                    n = n + 1;
                    }
                notes = false;
                }
            else
                {
                notes = true;
                }
            }
        return notes ? n + 1 : n;
        }
    // "Title, 4/4, G major, 16 bars": for a screen reader.
    String* summary(void)
        {
        String* s = String.withCString((u8*)"");
        if (title != (u8*)0)
            {
            s.appendCString(title);
            s.appendCString((u8*)", ");
            }
        if (meterNum > 0)
            {
            s.appendFormat("%d/%d, ", meterNum, meterDen);
            }
        else
            {
            s.appendCString((u8*)"free time, ");
            }
        s.appendCString(keyName);
        i32 n = self.barCount();
        s.appendFormat(n == 1 ? ", %d bar" : ", %d bars", n);
        return s;
        }

    // ---- laying out ----
    // The height laid out for a width (pixels), staff lines `space` pixels apart.
    i32 heightFor(i32 width, i32 space)
        {
        UXScoreLayout* l = UXScoreLayout.make(self, width, space);
        l.measure();
        return l.height();
        }
    UXVecCanvas* layout(i32 width, i32 space)
        {
        UXScoreLayout* l = UXScoreLayout.make(self, width, space);
        l.measure();
        UXVecCanvas* c = UXVecCanvas.make(width, l.height());
        l.draw(c);
        return c;
        }
    }

// The reader's state across a tune's lines.
class UXScoreReader : Object
    {
    UXScore* score;
    bool gap;
    i32 tupletLeft;
    i32 tupletP;
    i32 tupletQ;
    i32 broken;   // the next note's length: 0 as written, else times this /4 (2: halved, 1: quartered, 6: x1.5)
    UXScoreEvent* last; // the last note or rest, for ties and broken rhythm
    UXScoreEvent* firstOfTuplet;
    void add(UXScoreEvent* e)
        {
        e.gap = gap;
        gap = false;
        if (e.kind != UX_SCORE_BAR)
            {
            if (broken != 0)
                {
                e.ticks = e.ticks * broken / 4;
                broken = 0;
                }
            if (tupletLeft > 0)
                {
                e.tuplet = tupletP;
                e.tupletQ = tupletQ;
                e.ticks = e.ticks * tupletQ / tupletP;
                if (firstOfTuplet == (UXScoreEvent*)0)
                    {
                    e.tupletFirst = true;
                    firstOfTuplet = e;
                    }
                tupletLeft = tupletLeft - 1;
                if (tupletLeft == 0)
                    {
                    e.tupletLast = true;
                    firstOfTuplet = (UXScoreEvent*)0;
                    }
                }
            UXScore.shape(e);
            last = e;
            }
        score.events.add(e);
        }
    // A note's length marks after it: a multiplier and a divisor.
    i32 lengthAt(u8* s, i32* at)
        {
        i32 num = 1;
        i32 den = 1;
        if (UXScore.isDigit(s[*at]))
            {
            num = UXScore.number(s, at);
            }
        while (s[*at] == (u8)47)
            {
            *at = *at + 1;
            if (UXScore.isDigit(s[*at]))
                {
                den = den * UXScore.number(s, at);
                }
            else
                {
                den = den * 2;
                }
            }
        return score.unitTicks() * num / den;
        }
    // One pitch: accidentals, a letter, octave marks.  Returns false at anything else.
    bool pitchAt(u8* s, i32* at, i32* step, i32* acc)
        {
        i32 i = *at;
        i32 a = 0;
        if (s[i] == (u8)94)
            {
            a = 1;
            i = i + 1;
            if (s[i] == (u8)94)
                {
                a = 2;
                i = i + 1;
                }
            }
        else if (s[i] == (u8)95)
            {
            a = -1;
            i = i + 1;
            if (s[i] == (u8)95)
                {
                a = -2;
                i = i + 1;
                }
            }
        else if (s[i] == (u8)61)
            {
            a = 3;
            i = i + 1;
            }
        u8 c = s[i];
        i32 idx = -1;
        i32 oct = 4;
        if (c >= (u8)65 && c <= (u8)71)
            {
            idx = (i32)(c - (u8)65);
            }
        else if (c >= (u8)97 && c <= (u8)103)
            {
            idx = (i32)(c - (u8)97);
            oct = 5;
            }
        if (idx < 0)
            {
            return false;
            }
        // A..G as C-based scale degrees: C0 D1 E2 F3 G4 A5 B6
        i32 deg = idx >= 2 ? idx - 2 : idx + 5;
        i = i + 1;
        while (s[i] == (u8)39 || s[i] == (u8)44)
            {
            oct = s[i] == (u8)39 ? oct + 1 : oct - 1;
            i = i + 1;
            }
        *step = oct * 7 + deg;
        *acc = a;
        *at = i;
        return true;
        }
    static i32 skipTo(u8* s, i32 i, i32 end, u8 close)
        {
        i = i + 1;
        while (i < end && s[i] != close)
            {
            i = i + 1;
            }
        return i < end ? i + 1 : end;
        }
    void barAt(i32 kind)
        {
        UXScoreEvent* e = new UXScoreEvent();
        e.kind = UX_SCORE_BAR;
        e.bar = kind;
        self.add(e);
        gap = true;
        }
    void line(u8* s, i32 i, i32 end)
        {
        while (i < end)
            {
            u8 c = s[i];
            if (c == (u8)32 || c == (u8)9 || c == (u8)13)
                {
                gap = true;
                i = i + 1;
                }
            else if (c == (u8)124 || (c == (u8)58 && (s[i + 1] == (u8)124 || s[i + 1] == (u8)58))) // | :| ::
                {
                i32 kind = UX_BAR_SINGLE;
                if (c == (u8)58 && s[i + 1] == (u8)58)
                    {
                    kind = UX_BAR_REPEAT_BOTH;
                    i = i + 2;
                    }
                else if (c == (u8)58)
                    {
                    kind = UX_BAR_REPEAT_END;
                    i = i + 2;
                    if (s[i] == (u8)58)
                        {
                        kind = UX_BAR_REPEAT_BOTH;
                        i = i + 1;
                        }
                    }
                else if (s[i + 1] == (u8)93)
                    {
                    kind = UX_BAR_FINAL;
                    i = i + 2;
                    }
                else if (s[i + 1] == (u8)124)
                    {
                    kind = UX_BAR_DOUBLE;
                    i = i + 2;
                    }
                else if (s[i + 1] == (u8)58)
                    {
                    kind = UX_BAR_REPEAT_START;
                    i = i + 2;
                    }
                else
                    {
                    i = i + 1;
                    }
                while (i < end && UXScore.isDigit(s[i])) // a volta number
                    {
                    i = i + 1;
                    }
                self.barAt(kind);
                }
            else if (c == (u8)91) // [
                {
                if (s[i + 1] == (u8)124)
                    {
                    i = i + 2;
                    self.barAt(UX_BAR_THICK_START);
                    }
                else if (UXScore.isDigit(s[i + 1]))
                    {
                    i = i + 2;
                    }
                else if (UXScore.isLetter(s[i + 1]) && s[i + 2] == (u8)58)
                    {
                    i32 close = UXScoreReader.skipTo(s, i, end, (u8)93);
                    u8* v = UXScore.trimmed(s, i + 3, close - 1);
                    score.field(s[i + 1], v);
                    free((pointer)v);
                    i = close;
                    }
                else
                    {
                    i = self.chordAt(s, i + 1, end);
                    }
                }
            else if (c == (u8)40) // ( a tuplet, or a slur
                {
                if (UXScore.isDigit(s[i + 1]))
                    {
                    i = i + 1;
                    i32 p = UXScore.number(s, &i);
                    i32 q = p == 3 || p == 6 ? 2 : p == 2 || p == 4 || p == 8 ? 3 : (score.meterNum % 3 == 0 && score.meterNum > 3 ? 3 : 2);
                    i32 r = p;
                    if (s[i] == (u8)58)
                        {
                        i = i + 1;
                        if (UXScore.isDigit(s[i]))
                            {
                            q = UXScore.number(s, &i);
                            }
                        if (s[i] == (u8)58)
                            {
                            i = i + 1;
                            if (UXScore.isDigit(s[i]))
                                {
                                r = UXScore.number(s, &i);
                                }
                            }
                        }
                    if (p > 1)
                        {
                        tupletP = p;
                        tupletQ = q;
                        tupletLeft = r;
                        firstOfTuplet = (UXScoreEvent*)0;
                        }
                    }
                else
                    {
                    i = i + 1;
                    }
                }
            else if (c == (u8)34)
                {
                i = UXScoreReader.skipTo(s, i, end, (u8)34);
                }
            else if (c == (u8)33)
                {
                i = UXScoreReader.skipTo(s, i, end, (u8)33);
                }
            else if (c == (u8)43)
                {
                i = UXScoreReader.skipTo(s, i, end, (u8)43);
                }
            else if (c == (u8)123)
                {
                i = UXScoreReader.skipTo(s, i, end, (u8)125);
                }
            else if (c == (u8)45) // a tie
                {
                if (last != (UXScoreEvent*)0 && last.kind == UX_SCORE_NOTE)
                    {
                    last.tie = true;
                    }
                i = i + 1;
                }
            else if (c == (u8)62 || c == (u8)60) // broken rhythm
                {
                i32 n = 1;
                while (s[i + n] == c)
                    {
                    n = n + 1;
                    }
                // > : this x3/2, the next /2;  >> : x7/4 and /4
                i32 longer = n >= 2 ? 7 : 6;
                i32 shorter = n >= 2 ? 1 : 2;
                if (last != (UXScoreEvent*)0)
                    {
                    last.ticks = last.ticks * (c == (u8)62 ? longer : shorter) / 4;
                    UXScore.shape(last);
                    }
                broken = c == (u8)62 ? shorter : longer;
                i = i + n;
                }
            else if (c == (u8)122 || c == (u8)120 || c == (u8)90) // z x Z
                {
                i = i + 1;
                UXScoreEvent* e = new UXScoreEvent();
                if (c == (u8)90)
                    {
                    e.kind = UX_SCORE_REST;
                    i32 bars = UXScore.isDigit(s[i]) ? UXScore.number(s, &i) : 1;
                    i32 bar = score.meterNum > 0 ? UX_SCORE_WHOLE * score.meterNum / score.meterDen : UX_SCORE_WHOLE;
                    e.ticks = bar * bars;
                    self.add(e);
                    e.base = UX_SCORE_WHOLE;
                    e.dots = 0;
                    }
                else
                    {
                    e.kind = c == (u8)122 ? UX_SCORE_REST : UX_SCORE_SPACE;
                    e.ticks = self.lengthAt(s, &i);
                    self.add(e);
                    }
                }
            else
                {
                i32 step = 0;
                i32 acc = 0;
                i32 at = i;
                if (self.pitchAt(s, &at, &step, &acc))
                    {
                    UXScoreEvent* e = new UXScoreEvent();
                    e.kind = UX_SCORE_NOTE;
                    e.steps.add(step);
                    e.accs.add(acc);
                    e.ticks = self.lengthAt(s, &at);
                    self.add(e);
                    i = at;
                    }
                else
                    {
                    i = i + 1; // decorations, slurs' ends, anything else
                    }
                }
            }
        gap = true;
        }
    // [CEG]2: a chord's notes to ], then its length.
    i32 chordAt(u8* s, i32 i, i32 end)
        {
        UXScoreEvent* e = new UXScoreEvent();
        e.kind = UX_SCORE_NOTE;
        i32 first = 0;
        while (i < end && s[i] != (u8)93)
            {
            i32 step = 0;
            i32 acc = 0;
            if (self.pitchAt(s, &i, &step, &acc))
                {
                i32 len = self.lengthAt(s, &i);
                if (e.steps.n == 0)
                    {
                    first = len;
                    }
                e.steps.add(step);
                e.accs.add(acc);
                }
            else
                {
                i = i + 1;
                }
            }
        if (i < end)
            {
            i = i + 1;
            }
        i32 mul = self.lengthAt(s, &i);
        if (e.steps.n == 0)
            {
            return i;
            }
        // the chord's own length marks scale its first note's
        e.ticks = first * mul / score.unitTicks();
        self.add(e);
        return i;
        }
    void finish(void)
        {
        }
    }

// Laying a score out: systems of whole bars across a width, each starting with a clef and a key.
class UXScoreLayout : Object
    {
    UXScore* score;
    i32 width;  // pixels
    i32 sp;     // a staff space, fixed point
    i32 titleH;
    i32 systems;
    UXVecInts* sysStart; // each system's first event
    UXVecInts* sysEnd;   // one past its last
    static UXScoreLayout* make(UXScore* s, i32 width, i32 space)
        {
        UXScoreLayout* l = new UXScoreLayout();
        l.score = s;
        l.width = width;
        l.sp = (space < 4 ? 4 : space) * UXV;
        l.sysStart = new UXVecInts();
        l.sysEnd = new UXVecInts();
        return l;
        }
    i32 margin(void)
        {
        return sp;
        }
    i32 systemHeight(void)
        {
        return sp * 12;
        }
    i32 height(void)
        {
        i32 h = titleH + (systems == 0 ? 1 : systems) * self.systemHeight();
        return (h + UXV - 1) / UXV;
        }
    i32 prelude(bool first)
        {
        i32 f = score.fifths < 0 ? -score.fifths : score.fifths;
        i32 w = sp * 32 / 10 + f * sp * 11 / 10 + (f > 0 ? sp * 6 / 10 : 0);
        if (first && score.meterNum > 0)
            {
            w = w + sp * 24 / 10;
            }
        return w;
        }
    i32 naturalWidth(UXScoreEvent* e)
        {
        if (e.kind == UX_SCORE_BAR)
            {
            return e.bar == UX_BAR_SINGLE ? sp * 12 / 10 : e.bar == UX_BAR_REPEAT_BOTH ? sp * 26 / 10 : sp * 2;
            }
        i32 extra = sp * e.ticks / 96;
        extra = extra > sp * 4 ? sp * 4 : extra;
        i32 w = sp * 2 + extra + e.dots * sp * 6 / 10;
        for (i32 k = 0; k < e.accs.n; k = k + 1)
            {
            if (e.accs.at(k) != 0)
                {
                w = w + sp * 13 / 10;
                k = e.accs.n;
                }
            }
        return w;
        }
    // Systems: whole bars while they fit; each but the last stretched to the width.
    void measure(void)
        {
        titleH = score.title != (u8*)0 ? sp * 3 : 0;
        i32 n = score.count();
        i32 avail = width * UXV - self.margin() * 2;
        i32 i = 0;
        systems = 0;
        while (i < n)
            {
            i32 room = avail - self.prelude(systems == 0);
            i32 used = 0;
            i32 j = i;
            i32 lastBreak = i;
            i32 usedAtBreak = 0;
            while (j < n)
                {
                UXScoreEvent* e = score.eventAt(j);
                e.w = self.naturalWidth(e);
                if (used + e.w > room && lastBreak > i)
                    {
                    break;
                    }
                used = used + e.w;
                j = j + 1;
                if (e.kind == UX_SCORE_BAR)
                    {
                    lastBreak = j;
                    usedAtBreak = used;
                    }
                }
            i32 stop = j >= n ? n : (lastBreak > i ? lastBreak : j);
            i32 natural = stop == j ? used : usedAtBreak;
            // stretch the notes and rests of every system but the last
            i32 notes = 0;
            for (i32 k = i; k < stop; k = k + 1)
                {
                notes = notes + (score.eventAt(k).kind == UX_SCORE_BAR ? 0 : 1);
                }
            i32 extra = stop < n && notes > 0 && room > natural ? (room - natural) / notes : 0;
            i32 x = self.margin() + self.prelude(systems == 0);
            for (i32 k2 = i; k2 < stop; k2 = k2 + 1)
                {
                UXScoreEvent* e2 = score.eventAt(k2);
                if (e2.kind != UX_SCORE_BAR)
                    {
                    e2.w = e2.w + extra;
                    }
                e2.x = x;
                e2.system = systems;
                x = x + e2.w;
                }
            sysStart.add(i);
            sysEnd.add(stop);
            systems = systems + 1;
            i = stop;
            }
        }

    // ---- drawing ----
    i32 staffTop(i32 system)
        {
        return titleH + system * self.systemHeight() + sp * 4;
        }
    // A staff position (0 the bottom line, 8 the top) as a y.
    i32 posY(i32 top, i32 p)
        {
        return top + (8 - p) * sp / 2;
        }
    i32 posOf(i32 step)
        {
        return step - (score.bass ? 18 : 30);
        }
    i32 lineW(void)
        {
        i32 w = sp / 10;
        return w < UXV ? UXV : w;
        }
    i32 headX(UXScoreEvent* e)
        {
        i32 x = e.x + sp * 8 / 10;
        for (i32 k = 0; k < e.accs.n; k = k + 1)
            {
            if (e.accs.at(k) != 0)
                {
                return x + sp * 13 / 10;
                }
            }
        return x;
        }
    void draw(UXVecCanvas* c)
        {
        u32 ink = 0xFF000000;
        if (score.title != (u8*)0)
            {
            c.text(score.title, width * UXV / 2, sp / 2, sp * 2 / UXV, 1, true, ink);
            }
        for (i32 s = 0; s < systems; s = s + 1)
            {
            i32 top = self.staffTop(s);
            i32 left = self.margin();
            i32 right = width * UXV - self.margin();
            if (s == systems - 1 && sysEnd.at(s) > sysStart.at(s))
                {
                UXScoreEvent* lastE = score.eventAt(sysEnd.at(s) - 1);
                right = lastE.x + lastE.w;
                }
            for (i32 k = 0; k < 5; k = k + 1)
                {
                c.rect(left, top + k * sp - self.lineW() / 2, right - left, self.lineW(), ink);
                }
            i32 x = left + sp / 5;
            if (score.bass)
                {
                UXScoreGlyphs.bassClef(c, x, self.posY(top, 6), sp, ink);
                }
            else
                {
                UXScoreGlyphs.trebleClef(c, x + sp * 12 / 10, self.posY(top, 2), sp, ink);
                }
            x = left + sp * 32 / 10;
            i32 f = score.fifths < 0 ? -score.fifths : score.fifths;
            for (i32 a = 0; a < f; a = a + 1)
                {
                i32 p = UXScoreLayout.keyPos(score.fifths > 0, a) - (score.bass ? 2 : 0);
                i32 ax = x + a * sp * 11 / 10 + sp / 2;
                if (score.fifths > 0)
                    {
                    UXScoreGlyphs.sharp(c, ax, self.posY(top, p), sp, ink);
                    }
                else
                    {
                    UXScoreGlyphs.flat(c, ax, self.posY(top, p), sp, ink);
                    }
                }
            x = x + f * sp * 11 / 10 + (f > 0 ? sp * 6 / 10 : 0);
            if (s == 0 && score.meterNum > 0)
                {
                i32 tx = x + sp;
                i32 size = sp * 22 / 10 / UXV;
                if (score.common || score.cut)
                    {
                    c.text((u8*)"C", tx, self.posY(top, 6) - sp / 6, size, 1, true, ink);
                    if (score.cut)
                        {
                        c.rect(tx - sp / 16, self.posY(top, 9), sp / 8, sp * 5, ink);
                        }
                    }
                else
                    {
                    u8 num[12];
                    u8 den[12];
                    UXScoreLayout.intText(&num[0], score.meterNum);
                    UXScoreLayout.intText(&den[0], score.meterDen);
                    c.text(&num[0], tx, self.posY(top, 8) + sp / 12, size, 1, true, ink);
                    c.text(&den[0], tx, self.posY(top, 4) + sp / 12, size, 1, true, ink);
                    }
                }
            for (i32 i = sysStart.at(s); i < sysEnd.at(s); i = i + 1)
                {
                self.drawEvent(c, i, top, ink);
                }
            self.drawBeams(c, s, top, ink);
            }
        }
    static void intText(u8* out, i32 v)
        {
        u8 tmp[12];
        i32 n = 0;
        if (v == 0)
            {
            tmp[0] = (u8)48;
            n = 1;
            }
        while (v > 0 && n < 10)
            {
            tmp[n] = (u8)(48 + v % 10);
            v = v / 10;
            n = n + 1;
            }
        for (i32 k = 0; k < n; k = k + 1)
            {
            out[k] = tmp[n - 1 - k];
            }
        out[n] = (u8)0;
        }
    // The staff position of the a-th sharp or flat of a key, on the treble staff.
    static i32 keyPos(bool sharps, i32 a)
        {
        if (sharps)
            {
            return a == 0 ? 8 : a == 1 ? 5 : a == 2 ? 9 : a == 3 ? 6 : a == 4 ? 3 : a == 5 ? 7 : 4;
            }
        return a == 0 ? 4 : a == 1 ? 7 : a == 2 ? 3 : a == 3 ? 6 : a == 4 ? 2 : a == 5 ? 5 : 1;
        }
    // Beamed: a note of an eighth or shorter.
    static bool beamable(UXScoreEvent* e)
        {
        return e.kind == UX_SCORE_NOTE && e.base <= 48;
        }
    i32 beatTicks(void)
        {
        if (score.meterNum > 3 && score.meterNum % 3 == 0 && score.meterDen == 8)
            {
            return UX_SCORE_WHOLE * 3 / 8;
            }
        return score.meterDen > 0 ? UX_SCORE_WHOLE / score.meterDen : 96;
        }
    // The groups of a system: runs of beamable notes written together, within a beat.  For each note,
    // the index of its group's first note, or -1.
    void groupsOf(i32 s, UXVecInts* out)
        {
        i32 first = -1;
        i32 pos = 0; // ticks into the bar
        i32 beat = self.beatTicks();
        // ticks before this system's first event, within its bar
        for (i32 k = 0; k < sysStart.at(s); k = k + 1)
            {
            UXScoreEvent* p = score.eventAt(k);
            pos = p.kind == UX_SCORE_BAR ? 0 : pos + p.ticks;
            }
        for (i32 i = sysStart.at(s); i < sysEnd.at(s); i = i + 1)
            {
            UXScoreEvent* e = score.eventAt(i);
            bool can = UXScoreLayout.beamable(e);
            bool newBeat = beat > 0 && pos % beat == 0;
            if (!can || e.gap || newBeat)
                {
                first = -1;
                }
            if (can)
                {
                if (first < 0)
                    {
                    first = i;
                    }
                out.add(first);
                }
            else
                {
                out.add(-1);
                }
            pos = e.kind == UX_SCORE_BAR ? 0 : pos + e.ticks;
            }
        }
    bool inGroup(i32 s, i32 i)
        {
        UXVecInts* g = new UXVecInts();
        self.groupsOf(s, g);
        i32 at = i - sysStart.at(s);
        i32 f = g.at(at);
        if (f < 0)
            {
            return false;
            }
        // a group of one is no group
        i32 size = 0;
        for (i32 k = 0; k < g.n; k = k + 1)
            {
            size = size + (g.at(k) == f ? 1 : 0);
            }
        return size > 1;
        }
    i32 stemDir(UXScoreEvent* e)
        {
        i32 sum = 0;
        for (i32 k = 0; k < e.steps.n; k = k + 1)
            {
            sum = sum + self.posOf(e.steps.at(k));
            }
        return sum * 2 >= 8 * e.steps.n ? -1 : 1; // -1 down, 1 up
        }
    void drawEvent(UXVecCanvas* c, i32 i, i32 top, u32 ink)
        {
        UXScoreEvent* e = score.eventAt(i);
        if (e.kind == UX_SCORE_SPACE)
            {
            return;
            }
        if (e.kind == UX_SCORE_BAR)
            {
            self.drawBar(c, e, top, ink);
            return;
            }
        i32 hx = self.headX(e);
        if (e.kind == UX_SCORE_REST)
            {
            UXScoreGlyphs.rest(c, hx, top, sp, e.base, ink);
            self.drawDots(c, e, hx, self.posY(top, 5), ink);
            return;
            }
        i32 lo = 999;
        i32 hi = -999;
        for (i32 k = 0; k < e.steps.n; k = k + 1)
            {
            i32 p = self.posOf(e.steps.at(k));
            lo = p < lo ? p : lo;
            hi = p > hi ? p : hi;
            i32 y = self.posY(top, p);
            // ledger lines
            for (i32 l = -2; l >= p; l = l - 2)
                {
                c.rect(hx - sp * 8 / 10, self.posY(top, l) - self.lineW() / 2, sp * 16 / 10, self.lineW(), ink);
                }
            for (i32 l2 = 10; l2 <= p; l2 = l2 + 2)
                {
                c.rect(hx - sp * 8 / 10, self.posY(top, l2) - self.lineW() / 2, sp * 16 / 10, self.lineW(), ink);
                }
            UXScoreGlyphs.head(c, hx, y, sp, e.base, ink);
            i32 a = e.accs.at(k);
            if (a != 0)
                {
                UXScoreGlyphs.accidental(c, hx - sp * 15 / 10, y, sp, a, ink);
                }
            self.drawDots(c, e, hx, y + ((p & 1) == 0 ? -sp / 2 : 0), ink);
            }
        // the stem and flags, unless beamed
        if (e.base < UX_SCORE_WHOLE && !self.inGroup(e.system, i))
            {
            i32 dir = self.stemDir(e);
            i32 sx = dir > 0 ? hx + sp * 58 / 100 - sp / 8 : hx - sp * 58 / 100;
            i32 y0 = dir > 0 ? self.posY(top, lo) : self.posY(top, hi);
            i32 tip = dir > 0 ? self.posY(top, hi) - sp * 35 / 10 : self.posY(top, lo) + sp * 35 / 10;
            if (dir > 0 && tip > self.posY(top, 4))
                {
                tip = self.posY(top, 4);
                }
            if (dir < 0 && tip < self.posY(top, 4))
                {
                tip = self.posY(top, 4);
                }
            c.rect(sx, dir > 0 ? tip : y0, sp / 8, dir > 0 ? y0 - tip : tip - y0, ink);
            i32 flags = e.base == 48 ? 1 : e.base == 24 ? 2 : e.base == 12 ? 3 : e.base == 6 ? 4 : 0;
            for (i32 f = 0; f < flags; f = f + 1)
                {
                UXScoreGlyphs.flag(c, sx + (dir > 0 ? sp / 8 : 0), tip + (dir > 0 ? f * sp * 8 / 10 : -f * sp * 8 / 10), sp, dir, ink);
                }
            }
        if (e.tie)
            {
            self.drawTie(c, i, top, ink);
            }
        if (e.tupletFirst)
            {
            self.drawTuplet(c, i, top, ink);
            }
        }
    void drawDots(UXVecCanvas* c, UXScoreEvent* e, i32 hx, i32 y, u32 ink)
        {
        for (i32 d = 0; d < e.dots; d = d + 1)
            {
            c.disc(hx + sp + d * sp / 2, y, sp * 18 / 100, ink);
            }
        }
    void drawTie(UXVecCanvas* c, i32 i, i32 top, u32 ink)
        {
        UXScoreEvent* e = score.eventAt(i);
        i32 hx = self.headX(e);
        i32 p = self.posOf(e.steps.at(0));
        i32 dir = self.stemDir(e);
        i32 y = self.posY(top, p) + (dir > 0 ? sp * 6 / 10 : -sp * 6 / 10);
        i32 x0 = hx + sp / 2;
        i32 x1 = x0 + sp * 2;
        for (i32 j = i + 1; j < score.count(); j = j + 1)
            {
            UXScoreEvent* n = score.eventAt(j);
            if (n.kind == UX_SCORE_NOTE)
                {
                x1 = n.system == e.system ? self.headX(n) - sp / 2 : width * UXV - self.margin();
                break;
                }
            }
        if (x1 <= x0)
            {
            return;
            }
        i32 h = dir > 0 ? sp * 6 / 10 : -sp * 6 / 10;
        i32 d = (x1 - x0) / 4;
        UXVecInts* pts = new UXVecInts();
        pts.addPoint(x0, y);
        UXVecCanvas.cubic(pts, x0, y, x0 + d, y + h, x1 - d, y + h, x1, y);
        UXVecCanvas.cubic(pts, x1, y, x1 - d, y + h * 6 / 10, x0 + d, y + h * 6 / 10, x0, y);
        c.fillPolygon(pts, ink);
        }
    void drawTuplet(UXVecCanvas* c, i32 i, i32 top, u32 ink)
        {
        UXScoreEvent* e = score.eventAt(i);
        i32 j = i;
        while (j < score.count() && !score.eventAt(j).tupletLast)
            {
            j = j + 1;
            }
        UXScoreEvent* l = score.eventAt(j < score.count() ? j : i);
        i32 mid = (self.headX(e) + self.headX(l)) / 2;
        i32 dir = e.kind == UX_SCORE_NOTE ? self.stemDir(e) : 1;
        i32 y = dir > 0 ? self.posY(top, 8) - sp * 35 / 10 : self.posY(top, 0) + sp * 2;
        u8 t[12];
        UXScoreLayout.intText(&t[0], e.tuplet);
        c.text(&t[0], mid, y, sp * 13 / 10 / UXV, 1, true, ink);
        }
    void drawBar(UXVecCanvas* c, UXScoreEvent* e, i32 top, u32 ink)
        {
        i32 x = e.x + e.w / 2;
        i32 thin = sp / 8;
        i32 thick = sp * 45 / 100;
        i32 h = sp * 4;
        i32 k = e.bar;
        if (k == UX_BAR_SINGLE)
            {
            c.rect(x - thin / 2, top, thin, h, ink);
            }
        else if (k == UX_BAR_DOUBLE)
            {
            c.rect(x - sp / 3, top, thin, h, ink);
            c.rect(x + sp / 3 - thin, top, thin, h, ink);
            }
        else if (k == UX_BAR_FINAL || k == UX_BAR_REPEAT_END)
            {
            c.rect(x - sp / 2, top, thin, h, ink);
            c.rect(x - sp / 4, top, thick, h, ink);
            if (k == UX_BAR_REPEAT_END)
                {
                c.disc(x - sp, self.posY(top, 5), sp / 5, ink);
                c.disc(x - sp, self.posY(top, 3), sp / 5, ink);
                }
            }
        else if (k == UX_BAR_REPEAT_START || k == UX_BAR_THICK_START)
            {
            c.rect(x - sp / 2, top, thick, h, ink);
            c.rect(x + sp / 6, top, thin, h, ink);
            if (k == UX_BAR_REPEAT_START)
                {
                c.disc(x + sp * 7 / 10, self.posY(top, 5), sp / 5, ink);
                c.disc(x + sp * 7 / 10, self.posY(top, 3), sp / 5, ink);
                }
            }
        else
            {
            c.rect(x - sp / 4, top, thin, h, ink);
            c.rect(x + sp / 4 - thin, top, thin, h, ink);
            c.disc(x - sp * 8 / 10, self.posY(top, 5), sp / 5, ink);
            c.disc(x - sp * 8 / 10, self.posY(top, 3), sp / 5, ink);
            c.disc(x + sp * 8 / 10, self.posY(top, 5), sp / 5, ink);
            c.disc(x + sp * 8 / 10, self.posY(top, 3), sp / 5, ink);
            }
        }
    // Each beamed group of a system: stems to one straight beam, and a second beam between 16ths.
    void drawBeams(UXVecCanvas* c, i32 s, i32 top, u32 ink)
        {
        UXVecInts* g = new UXVecInts();
        self.groupsOf(s, g);
        i32 base = sysStart.at(s);
        i32 k = 0;
        while (k < g.n)
            {
            i32 f = g.at(k);
            if (f < 0)
                {
                k = k + 1;
                continue;
                }
            i32 end = k;
            while (end < g.n && g.at(end) == f)
                {
                end = end + 1;
                }
            if (end - k >= 2)
                {
                self.drawGroup(c, base + k, base + end, top, ink);
                }
            k = end;
            }
        }
    void drawGroup(UXVecCanvas* c, i32 from, i32 to, i32 top, u32 ink)
        {
        // the direction by the group's notes on average
        i32 sum = 0;
        i32 cnt = 0;
        for (i32 i = from; i < to; i = i + 1)
            {
            UXScoreEvent* e = score.eventAt(i);
            for (i32 k = 0; k < e.steps.n; k = k + 1)
                {
                sum = sum + self.posOf(e.steps.at(k));
                cnt = cnt + 1;
                }
            }
        i32 dir = sum * 2 >= 8 * cnt ? -1 : 1;
        UXScoreEvent* a = score.eventAt(from);
        UXScoreEvent* b = score.eventAt(to - 1);
        i32 xa = dir > 0 ? self.headX(a) + sp * 58 / 100 - sp / 8 : self.headX(a) - sp * 58 / 100;
        i32 xb = dir > 0 ? self.headX(b) + sp * 58 / 100 : self.headX(b) - sp * 58 / 100 + sp / 8;
        i32 ya = self.tipOf(a, top, dir);
        i32 yb = self.tipOf(b, top, dir);
        // at most a space of slope, and every stem at least its length
        if (yb - ya > sp)
            {
            yb = ya + sp;
            }
        if (ya - yb > sp)
            {
            yb = ya - sp;
            }
        i32 shift = 0;
        for (i32 i2 = from; i2 < to; i2 = i2 + 1)
            {
            UXScoreEvent* e2 = score.eventAt(i2);
            i32 x = self.headX(e2);
            i32 y = xb == xa ? ya : ya + (i32)((i64)(yb - ya) * (i64)(x - xa) / (i64)(xb - xa));
            i32 want = self.tipOf(e2, top, dir);
            i32 d = dir > 0 ? y - want : want - y;
            shift = d > shift ? d : shift;
            }
        ya = dir > 0 ? ya - shift : ya + shift;
        yb = dir > 0 ? yb - shift : yb + shift;
        i32 thick = sp * 48 / 100;
        for (i32 i3 = from; i3 < to; i3 = i3 + 1)
            {
            UXScoreEvent* e3 = score.eventAt(i3);
            i32 hx = self.headX(e3);
            i32 sx = dir > 0 ? hx + sp * 58 / 100 - sp / 8 : hx - sp * 58 / 100;
            i32 y = xb == xa ? ya : ya + (i32)((i64)(yb - ya) * (i64)(sx - xa) / (i64)(xb - xa));
            i32 lo = 999;
            i32 hi = -999;
            for (i32 k2 = 0; k2 < e3.steps.n; k2 = k2 + 1)
                {
                i32 p = self.posOf(e3.steps.at(k2));
                lo = p < lo ? p : lo;
                hi = p > hi ? p : hi;
                }
            i32 y0 = dir > 0 ? self.posY(top, lo) : self.posY(top, hi);
            c.rect(sx, dir > 0 ? y : y0, sp / 8, dir > 0 ? y0 - y : y - y0, ink);
            }
        self.beamSegment(c, xa, ya, xb, yb, dir, 0, thick, ink);
        // second (and third) beams between consecutive notes that have them
        for (i32 level = 1; level < 4; level = level + 1)
            {
            i32 need = level == 1 ? 24 : level == 2 ? 12 : 6;
            i32 run = -1;
            for (i32 i4 = from; i4 <= to; i4 = i4 + 1)
                {
                bool has = i4 < to && score.eventAt(i4).base <= need;
                if (has && run < 0)
                    {
                    run = i4;
                    }
                if (!has && run >= 0)
                    {
                    i32 last = i4 - 1;
                    i32 x0 = self.stemX(score.eventAt(run), dir);
                    i32 x1 = self.stemX(score.eventAt(last), dir) + sp / 8;
                    if (last == run)
                        {
                        // a lone 16th: a stub towards its neighbour
                        x1 = run > from ? x0 + sp / 8 : x0 + sp;
                        x0 = run > from ? x0 - sp + sp / 8 : x0;
                        }
                    i32 y0 = ya + (i32)((i64)(yb - ya) * (i64)(x0 - xa) / (i64)(xb == xa ? 1 : xb - xa));
                    i32 y1 = ya + (i32)((i64)(yb - ya) * (i64)(x1 - xa) / (i64)(xb == xa ? 1 : xb - xa));
                    self.beamSegment(c, x0, y0, x1, y1, dir, level, thick, ink);
                    run = -1;
                    }
                }
            }
        }
    i32 stemX(UXScoreEvent* e, i32 dir)
        {
        i32 hx = self.headX(e);
        return dir > 0 ? hx + sp * 58 / 100 - sp / 8 : hx - sp * 58 / 100;
        }
    void beamSegment(UXVecCanvas* c, i32 x0, i32 y0, i32 x1, i32 y1, i32 dir, i32 level, i32 thick, u32 ink)
        {
        i32 off = level * sp * 75 / 100 * dir; // up stems: the next beam is below
        UXVecInts* p = new UXVecInts();
        i32 t = dir > 0 ? thick : -thick;
        p.addPoint(x0, y0 + off);
        p.addPoint(x1, y1 + off);
        p.addPoint(x1, y1 + off + t);
        p.addPoint(x0, y0 + off + t);
        c.fillPolygon(p, ink);
        }
    // Where a note's stem would end on its own.
    i32 tipOf(UXScoreEvent* e, i32 top, i32 dir)
        {
        i32 lo = 999;
        i32 hi = -999;
        for (i32 k = 0; k < e.steps.n; k = k + 1)
            {
            i32 p = self.posOf(e.steps.at(k));
            lo = p < lo ? p : lo;
            hi = p > hi ? p : hi;
            }
        return dir > 0 ? self.posY(top, hi) - sp * 35 / 10 : self.posY(top, lo) + sp * 35 / 10;
        }
    }

// The glyphs, as filled paths: the same shapes everywhere, with no music font.
class UXScoreGlyphs : Object
    {
    // A point sp-relative: v tenths of a space.
    static i32 t(i32 sp, i32 v)
        {
        return sp * v / 100;
        }
    static void head(UXVecCanvas* c, i32 x, i32 y, i32 sp, i32 base, u32 ink)
        {
        if (base >= UX_SCORE_WHOLE)
            {
            c.ellipse(x, y, sp * 78 / 100, sp * 50 / 100, 0, ink);
            c.ellipse(x, y, sp * 30 / 100, sp * 36 / 100, 56, 0xFFFFFFFF);
            return;
            }
        c.ellipse(x, y, sp * 62 / 100, sp * 44 / 100, 60, ink);
        if (base >= 192)
            {
            c.ellipse(x, y, sp * 46 / 100, sp * 18 / 100, 57, 0xFFFFFFFF);
            }
        }
    static void flag(UXVecCanvas* c, i32 sx, i32 ty, i32 sp, i32 dir, u32 ink)
        {
        i32 d = dir > 0 ? 1 : -1;
        UXVecInts* p = new UXVecInts();
        p.addPoint(sx, ty);
        UXVecCanvas.cubic(p, sx, ty, sx + sp / 10, ty + d * sp, sx + sp * 13 / 10, ty + d * sp * 13 / 10, sx + sp * 9 / 10, ty + d * sp * 26 / 10);
        UXVecCanvas.cubic(p, sx + sp * 9 / 10, ty + d * sp * 26 / 10, sx + sp * 9 / 10, ty + d * sp * 19 / 10, sx + sp / 5,
                          ty + d * sp * 14 / 10, sx, ty + d * sp);
        c.fillPolygon(p, ink);
        }
    static void accidental(UXVecCanvas* c, i32 x, i32 y, i32 sp, i32 a, u32 ink)
        {
        if (a == 1)
            {
            UXScoreGlyphs.sharp(c, x, y, sp, ink);
            }
        else if (a == -1)
            {
            UXScoreGlyphs.flat(c, x, y, sp, ink);
            }
        else if (a == -2)
            {
            UXScoreGlyphs.flat(c, x - sp * 4 / 10, y, sp, ink);
            UXScoreGlyphs.flat(c, x + sp * 4 / 10, y, sp, ink);
            }
        else if (a == 2)
            {
            i32 r = sp * 35 / 100;
            c.line(x - r, y - r, x + r, y + r, sp / 6, ink);
            c.line(x - r, y + r, x + r, y - r, sp / 6, ink);
            }
        else
            {
            UXScoreGlyphs.natural(c, x, y, sp, ink);
            }
        }
    static void sharp(UXVecCanvas* c, i32 x, i32 y, i32 sp, u32 ink)
        {
        i32 w = sp / 10;
        c.rect(x - sp / 4 - w / 2, y - sp * 13 / 10, w, sp * 26 / 10, ink);
        c.rect(x + sp / 4 - w / 2, y - sp * 15 / 10, w, sp * 26 / 10, ink);
        c.line(x - sp * 55 / 100, y - sp * 25 / 100, x + sp * 55 / 100, y - sp * 55 / 100, sp * 28 / 100, ink);
        c.line(x - sp * 55 / 100, y + sp * 45 / 100, x + sp * 55 / 100, y + sp * 15 / 100, sp * 28 / 100, ink);
        }
    static void flat(UXVecCanvas* c, i32 x, i32 y, i32 sp, u32 ink)
        {
        i32 w = sp / 8;
        i32 lx = x - sp * 35 / 100;
        c.rect(lx - w / 2, y - sp * 2, w, sp * 25 / 10, ink);
        UXVecInts* p = new UXVecInts();
        p.addPoint(lx, y + sp / 2);
        UXVecCanvas.cubic(p, lx, y + sp / 2, x + sp * 6 / 10, y - sp / 10, x + sp * 4 / 10, y - sp * 9 / 10, lx, y - sp / 4);
        UXVecCanvas.cubic(p, lx, y - sp / 4, lx + sp * 5 / 10, y - sp * 5 / 10, lx + sp * 5 / 10, y - sp / 10, lx, y + sp * 3 / 10);
        c.fillPolygon(p, ink);
        }
    static void natural(UXVecCanvas* c, i32 x, i32 y, i32 sp, u32 ink)
        {
        i32 w = sp / 10;
        c.rect(x - sp * 3 / 10 - w / 2, y - sp * 14 / 10, w, sp * 19 / 10, ink);
        c.rect(x + sp * 3 / 10 - w / 2, y - sp / 2, w, sp * 19 / 10, ink);
        c.line(x - sp * 3 / 10, y - sp * 35 / 100, x + sp * 3 / 10, y - sp * 55 / 100, sp / 4, ink);
        c.line(x - sp * 3 / 10, y + sp * 45 / 100, x + sp * 3 / 10, y + sp * 25 / 100, sp / 4, ink);
        }
    static void rest(UXVecCanvas* c, i32 x, i32 top, i32 sp, i32 base, u32 ink)
        {
        i32 mid = top + sp * 2;
        if (base >= UX_SCORE_WHOLE)
            {
            c.rect(x - sp * 6 / 10, top + sp, sp * 12 / 10, sp / 2, ink);
            }
        else if (base >= 192)
            {
            c.rect(x - sp * 6 / 10, mid - sp / 2, sp * 12 / 10, sp / 2, ink);
            }
        else if (base >= 96)
            {
            UXVecInts* z = new UXVecInts();
            z.addPoint(x - sp * 3 / 10, mid - sp * 15 / 10);
            z.addPoint(x + sp * 3 / 10, mid - sp * 7 / 10);
            z.addPoint(x - sp / 4, mid);
            z.addPoint(x + sp * 35 / 100, mid + sp * 7 / 10);
            z.addPoint(x - sp / 5, mid + sp * 8 / 10);
            z.addPoint(x + sp / 10, mid + sp * 15 / 10);
            c.stroke(z, sp * 22 / 100, false, ink);
            }
        else
            {
            i32 flags = base == 48 ? 1 : base == 24 ? 2 : base == 12 ? 3 : 4;
            i32 y0 = mid - sp * 6 / 10;
            i32 x0 = x + sp * 4 / 10;
            c.line(x0, y0 - sp / 5, x0 - sp * 3 / 10 * flags, y0 + sp * flags + sp / 2, sp * 14 / 100, ink);
            for (i32 f = 0; f < flags; f = f + 1)
                {
                i32 fy = y0 + f * sp;
                i32 fx = x0 - sp * 3 / 10 * f;
                c.disc(fx - sp * 6 / 10, fy, sp / 5, ink);
                c.line(fx - sp * 6 / 10, fy + sp / 10, fx, fy - sp / 5, sp / 8, ink);
                }
            }
        }
    // The treble clef about its G line (gy), x its centre: one stroked path and a dot.
    static void trebleClef(UXVecCanvas* c, i32 x, i32 gy, i32 sp, u32 ink)
        {
        UXVecInts* p = new UXVecInts();
        i32 s = sp;
        p.addPoint(x + s / 4, gy + s / 4);
        UXVecCanvas.cubic(p, x + s / 4, gy + s / 4, x + s * 9 / 10, gy + s / 5, x + s * 7 / 10, gy - s * 3 / 4, x - s / 10, gy - s * 3 / 4);
        UXVecCanvas.cubic(p, x - s / 10, gy - s * 3 / 4, x - s * 7 / 10, gy - s * 3 / 4, x - s, gy - s * 3 / 10, x - s * 95 / 100, gy + s * 15 / 100);
        UXVecCanvas.cubic(p, x - s * 95 / 100, gy + s * 15 / 100, x - s * 9 / 10, gy + s * 3 / 4, x - s * 4 / 10, gy + s * 11 / 10, x + s / 5, gy + s * 105 / 100);
        UXVecCanvas.cubic(p, x + s / 5, gy + s * 105 / 100, x + s * 8 / 10, gy + s, x + s * 11 / 10, gy + s / 2, x + s, gy + s / 10);
        UXVecCanvas.cubic(p, x + s, gy + s / 10, x + s * 9 / 10, gy - s * 8 / 10, x + s / 5, gy - s * 16 / 10, x + s * 45 / 100, gy - s * 26 / 10);
        UXVecCanvas.cubic(p, x + s * 45 / 100, gy - s * 26 / 10, x + s * 6 / 10, gy - s * 31 / 10, x + s * 9 / 10, gy - s * 36 / 10, x + s * 55 / 100, gy - s * 38 / 10);
        UXVecCanvas.cubic(p, x + s * 55 / 100, gy - s * 38 / 10, x + s / 5, gy - s * 40 / 10, x, gy - s * 33 / 10, x + s / 20, gy - s * 28 / 10);
        UXVecCanvas.cubic(p, x + s / 20, gy - s * 28 / 10, x + s / 10, gy - s * 15 / 10, x + s / 4, gy + s / 2, x + s * 3 / 10, gy + s * 19 / 10);
        UXVecCanvas.cubic(p, x + s * 3 / 10, gy + s * 19 / 10, x + s * 35 / 100, gy + s * 24 / 10, x - s / 10, gy + s * 25 / 10, x - s * 35 / 100, gy + s * 21 / 10);
        c.stroke(p, sp * 17 / 100, false, ink);
        c.disc(x - s * 3 / 10, gy + s * 195 / 100, sp / 4, ink);
        }
    // The bass clef about its F line (fy), from x.
    static void bassClef(UXVecCanvas* c, i32 x, i32 fy, i32 sp, u32 ink)
        {
        i32 s = sp;
        i32 ox = x + s / 5;
        c.disc(ox + s * 35 / 100, fy, s * 3 / 10, ink);
        UXVecInts* p = new UXVecInts();
        p.addPoint(ox + s * 15 / 100, fy - s * 15 / 100);
        UXVecCanvas.cubic(p, ox + s * 15 / 100, fy - s * 15 / 100, ox + s * 4 / 10, fy - s, ox + s * 16 / 10, fy - s * 9 / 10, ox + s * 16 / 10, fy);
        UXVecCanvas.cubic(p, ox + s * 16 / 10, fy, ox + s * 16 / 10, fy + s * 11 / 10, ox + s * 9 / 10, fy + s * 19 / 10, ox + s / 10, fy + s * 24 / 10);
        c.stroke(p, sp * 22 / 100, false, ink);
        c.disc(ox + s * 21 / 10, fy - s / 2, s * 15 / 100, ink);
        c.disc(ox + s * 21 / 10, fy + s / 2, s * 15 / 100, ink);
        }
    }

// A score drawn: it lays itself out at its width, and grows to the height that takes.
class UXStaffView : UXView
    {
    UXScore* score;
    i32 space; // pixels between staff lines
    UXVecCanvas* cached;
    i32 cachedW;
    void init(void)
        {
        super.init();
        space = 8;
        cachedW = -1;
        self.setAccessibilityRole(UX_ROLE_IMAGE);
        }
    void setABC(u8* abc)
        {
        self.setScore(UXScore.parse(abc));
        }
    void setScore(UXScore* s)
        {
        score = s;
        cached = (UXVecCanvas*)0;
        cachedW = -1;
        if (s != (UXScore*)0)
            {
            self.setAccessibilityLabel(s.summary().cString());
            }
        self.setNeedsDisplay();
        }
    void setStaffSpace(i32 px)
        {
        space = px < 4 ? 4 : px;
        cached = (UXVecCanvas*)0;
        cachedW = -1;
        self.setNeedsDisplay();
        }
    i32 preferredHeightFor(i32 w)
        {
        return score != (UXScore*)0 ? score.heightFor(w, space) : 0;
        }
    UXVecCanvas* canvasFor(i32 w)
        {
        if (score == (UXScore*)0)
            {
            return UXVecCanvas.make(w, 1);
            }
        if (cached == (UXVecCanvas*)0 || cachedW != w)
            {
            cached = score.layout(w, space);
            cachedW = w;
            }
        return cached;
        }
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        g.fillRectRGB(b, 255, 255, 255);
        self.canvasFor((i32)b.w).draw(g, 0, 0);
        }
    String* toSVG(i32 w)
        {
        return self.canvasFor(w).toSVG();
        }
    UXImage* toImage(i32 w)
        {
        return self.canvasFor(w).toImage();
        }
    Data* toPNG(i32 w)
        {
        return UXPngEncode.encode(self.toImage(w));
        }
    }

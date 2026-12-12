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
// notes written together (no space) are beamed together within a beat.
//
// Also read and drawn: chord symbols ("G7", above the staff) and annotations ("^.." above, "_.." below,
// "<.." and ">.." beside the note); decorations: . ~ H L M O P S T u v and !name! or +name+ (staccato,
// accent, emphasis, tenuto, marcato, fermata, trill, roll, mordent, lowermordent, uppermordent,
// pralltriller, upbow, downbow, coda, segno, breath, and the dynamics ppp pp p mp mf f ff fff sfz; an
// unknown name is ignored); grace notes {..} ({/..} an acciaccatura); slurs ( ); first and second
// endings (|1 :|2 [1 [2, and lists like 1,3); lyrics (w: lines under the notes before them: - between
// syllables, _ to hold a syllable over the next note, * for a note with none, | to the next bar, ~ a
// space within a syllable; one w: line a verse); and voices (V:id with clef= and name=, and [V:id]
// inline), each on its own staff of a system with the bars aligned across them.  %%score names the
// staves' order, and { a b } braces a group (a grand staff: treble and bass joined by a brace and bar
// lines).  Comments (%) and other %% directives are ignored.  Voices sharing one staff are drawn on
// staves of their own.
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

// Decorations (UXScoreEvent.decos): marks above or below a note, and dynamics under the staff.
#define UX_DECO_STACCATO 1
#define UX_DECO_ACCENT 2
#define UX_DECO_FERMATA 3
#define UX_DECO_TRILL 4
#define UX_DECO_TENUTO 5
#define UX_DECO_MARCATO 6
#define UX_DECO_ROLL 7
#define UX_DECO_MORDENT 8
#define UX_DECO_UPPERMORDENT 9
#define UX_DECO_UPBOW 10
#define UX_DECO_DOWNBOW 11
#define UX_DECO_CODA 12
#define UX_DECO_SEGNO 13
#define UX_DECO_BREATH 14
#define UX_DECO_PPP 20 // the dynamics: 20 + their place in ppp pp p mp mf f ff fff sfz
#define UX_DECO_SFZ 28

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
    i32 voice;        // its voice's index in the score
    u8* chordSym;     // a chord symbol over it ("G7"), or 0
    u8* above;        // annotations: "^.." (and "@..") above, "_.." below, "<.." left, ">.." right
    u8* below;
    u8* left;
    u8* right;
    UXVecInts* decos;      // UX_DECO_*, or 0
    UXVecInts* graceSteps; // grace notes before it, or 0
    UXVecInts* graceAccs;
    bool graceSlash;       // {/..}: an acciaccatura
    i32 slurStarts;        // slurs that begin at it, and end at it
    i32 slurEnds;
    u8* volta;             // an ending starts here: its numbers ("1", "2", "1,3"), or 0
    Array* lyrics;         // UXScoreLyric, a verse each, or 0
    i32 lyricRoom;         // laid out: the width its syllables need, centred, before the next ones
    void init(void)
        {
        steps = new UXVecInts();
        accs = new UXVecInts();
        }
    void dealloc(void)
        {
        UXScoreEvent.drop(chordSym);
        UXScoreEvent.drop(above);
        UXScoreEvent.drop(below);
        UXScoreEvent.drop(left);
        UXScoreEvent.drop(right);
        UXScoreEvent.drop(volta);
        }
    static void drop(u8* t)
        {
        if (t != (u8*)0)
            {
            free((pointer)t);
            }
        }
    bool hasDeco(i32 d)
        {
        if (decos == (UXVecInts*)0)
            {
            return false;
            }
        for (i32 k = 0; k < decos.n; k = k + 1)
            {
            if (decos.at(k) == d)
                {
                return true;
                }
            }
        return false;
        }
    i32 graceCount(void)
        {
        return graceSteps != (UXVecInts*)0 ? graceSteps.n : 0;
        }
    // Its syllable in a verse, or 0.
    UXScoreLyric* lyric(i32 verse)
        {
        if (lyrics == (Array*)0)
            {
            return (UXScoreLyric*)0;
            }
        for (u32 k = (u32)0; k < lyrics.count(); k = k + (u32)1)
            {
            UXScoreLyric* l = (UXScoreLyric*)lyrics.get(k);
            if (l.verse == verse)
                {
                return l;
                }
            }
        return (UXScoreLyric*)0;
        }
    }

// A syllable of a lyric under a note: its text, a hyphen to the next syllable, or (extend) the note
// holds the syllable before it.
class UXScoreLyric : Object
    {
    i32 verse;
    u8* text;
    bool hyphen;
    bool extend;
    void dealloc(void)
        {
        UXScoreEvent.drop(text);
        }
    }

// One voice: its own events, clef and reading state.
class UXScoreVoice : Object
    {
    u8* id;       // as V: names it, or 0 for the tune's own
    u8* name;     // name="..", or 0
    bool bass;
    i32 index;
    Array* events;
    UXScoreReader* reader;
    weak : UXScoreVoice* host; // drawn on that voice's staff (an & overlay, or a %%score (a b) partner), or 0
    UXScoreVoice* overlay;     // its & overlay voice, made the first time one is read, or 0
    UXVecInts* sysStart; // laid out: each system's first event in this voice, and one past its last
    UXVecInts* sysEnd;
    void init(void)
        {
        events = new Array();
        sysStart = new UXVecInts();
        sysEnd = new UXVecInts();
        }
    void dealloc(void)
        {
        UXScoreEvent.drop(id);
        UXScoreEvent.drop(name);
        }
    i32 count(void)
        {
        return (i32)events.count();
        }
    UXScoreEvent* eventAt(i32 i)
        {
        return (UXScoreEvent*)events.get((u32)i);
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
    Array* events; // the first voice's
    Array* voices; // UXScoreVoice
    weak : UXScoreVoice* cur; // the voice being read into; the score owns it in voices
    Array* order;     // %%score: the voices' ids in staff order (String), or empty
    Array* braceFrom; // %%score { a b }: each braced group's first and last ids (String)
    Array* braceTo;
    Array* shareWho;  // %%score (a b): each voice drawn on another's staff, and that staff's voice (String)
    Array* shareHost;
    void init(void)
        {
        voices = new Array();
        order = new Array();
        braceFrom = new Array();
        braceTo = new Array();
        shareWho = new Array();
        shareHost = new Array();
        cur = self.newVoice();
        events = cur.events;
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
    i32 voiceCount(void)
        {
        return (i32)voices.count();
        }
    UXScoreVoice* voiceAt(i32 i)
        {
        return (UXScoreVoice*)voices.get((u32)i);
        }
    UXScoreVoice* newVoice(void)
        {
        UXScoreVoice* v = new UXScoreVoice();
        v.index = (i32)voices.count();
        UXScoreReader* r = new UXScoreReader();
        r.score = self;
        r.voice = v;
        r.home = v;
        v.reader = r;
        voices.add(v);
        return v;
        }
    // V:id clef=bass name="..": the voice of that id (a new one the first time), now the one read.
    void selectVoice(u8* v)
        {
        i32 a = 0;
        while (v[a] != (u8)0 && v[a] != (u8)32)
            {
            a = a + 1;
            }
        u8* ident = UXScore.trimmed(v, 0, a);
        UXScoreVoice* found = (UXScoreVoice*)0;
        for (i32 k = 0; k < self.voiceCount(); k = k + 1)
            {
            UXScoreVoice* w = self.voiceAt(k);
            if (w.id != (u8*)0 && UXScore.sameText(w.id, ident))
                {
                found = w;
                }
            }
        UXScoreVoice* first = self.voiceAt(0);
        if (found == (UXScoreVoice*)0 && first.id == (u8*)0 && first.count() == 0)
            {
            found = first; // the tune's own voice, unused yet, takes the first name
            first.id = UXStr.dup(ident);
            }
        if (found == (UXScoreVoice*)0)
            {
            found = self.newVoice();
            found.id = UXStr.dup(ident);
            }
        free((pointer)ident);
        // its settings: clef= (or a bare clef name), name= (or nm=)
        for (i32 k2 = a; v[k2] != (u8)0; k2 = k2 + 1)
            {
            if (UXScore.startsWith(v, k2, (u8*)"bass"))
                {
                found.bass = true;
                }
            else if (UXScore.startsWith(v, k2, (u8*)"treble"))
                {
                found.bass = false;
                }
            else if ((UXScore.startsWith(v, k2, (u8*)"name=\"") || UXScore.startsWith(v, k2, (u8*)"nm=\"")) && found.name == (u8*)0)
                {
                i32 b = k2 + (v[k2] == (u8)110 && v[k2 + 1] == (u8)97 ? 6 : 4);
                i32 e = b;
                while (v[e] != (u8)0 && v[e] != (u8)34)
                    {
                    e = e + 1;
                    }
                found.name = UXScore.trimmed(v, b, e);
                }
            }
        cur = found;
        }
    static bool sameText(u8* a, u8* b)
        {
        i32 i = 0;
        while (a[i] != (u8)0 && a[i] == b[i])
            {
            i = i + 1;
            }
        return a[i] == b[i];
        }
    static bool startsWith(u8* s, i32 at, u8* w)
        {
        i32 i = 0;
        while (w[i] != (u8)0)
            {
            if (s[at + i] != w[i])
                {
                return false;
                }
            i = i + 1;
            }
        return true;
        }
    // %%score: ids in order; { .. } braces a group.  ( ) and [ ] and | are read past.
    void scoreLine(u8* s, i32 i, i32 end)
        {
        order = new Array();
        braceFrom = new Array();
        braceTo = new Array();
        shareWho = new Array();
        shareHost = new Array();
        String* open = (String*)0;
        String* lastId = (String*)0;
        bool inShare = false;      // within ( ): the voices share one staff, the first one's
        String* shareFirst = (String*)0;
        while (i < end)
            {
            u8 c = s[i];
            if (c == (u8)40)
                {
                inShare = true;
                shareFirst = (String*)0;
                i = i + 1;
                }
            else if (c == (u8)41)
                {
                inShare = false;
                i = i + 1;
                }
            else if (c == (u8)123)
                {
                open = String.withCString((u8*)"");
                i = i + 1;
                }
            else if (c == (u8)125)
                {
                if (open != (String*)0 && open.byteLength() > (u32)0 && lastId != (String*)0)
                    {
                    braceFrom.add((Object*)open);
                    braceTo.add((Object*)lastId);
                    }
                open = (String*)0;
                i = i + 1;
                }
            else if (c == (u8)32 || c == (u8)9 || c == (u8)40 || c == (u8)41 || c == (u8)91 || c == (u8)93 || c == (u8)124 || c == (u8)13)
                {
                i = i + 1;
                }
            else
                {
                i32 b = i;
                while (i < end && s[i] != (u8)32 && s[i] != (u8)9 && s[i] != (u8)123 && s[i] != (u8)125 && s[i] != (u8)40 && s[i] != (u8)41
                       && s[i] != (u8)91 && s[i] != (u8)93 && s[i] != (u8)124 && s[i] != (u8)13)
                    {
                    i = i + 1;
                    }
                u8* t = UXScore.trimmed(s, b, i);
                String* ident = String.withCString(t);
                free((pointer)t);
                order.add((Object*)ident);
                if (inShare && shareFirst == (String*)0)
                    {
                    shareFirst = ident;
                    }
                else if (inShare)
                    {
                    shareWho.add((Object*)ident);
                    shareHost.add((Object*)shareFirst);
                    }
                if (open != (String*)0 && open.byteLength() == (u32)0)
                    {
                    open = ident;
                    }
                lastId = ident;
                }
            }
        }
    // The voices with notes, in staff order: %%score's, then any it leaves out in the order met.
    Array* staves(void)
        {
        self.resolveShares();
        Array* out = new Array();
        for (u32 k = (u32)0; k < order.count(); k = k + (u32)1)
            {
            String* want = (String*)order.get(k);
            for (i32 v = 0; v < self.voiceCount(); v = v + 1)
                {
                UXScoreVoice* w = self.voiceAt(v);
                if (w.id != (u8*)0 && w.count() > 0 && w.host == (UXScoreVoice*)0 && UXScore.sameText(w.id, want.cString()) && !UXScore.holds(out, w))
                    {
                    out.add((Object*)w);
                    }
                }
            }
        for (i32 v2 = 0; v2 < self.voiceCount(); v2 = v2 + 1)
            {
            UXScoreVoice* w2 = self.voiceAt(v2);
            if (w2.count() > 0 && w2.host == (UXScoreVoice*)0 && !UXScore.holds(out, w2))
                {
                out.add((Object*)w2);
                }
            }
        if (out.count() == (u32)0)
            {
            out.add((Object*)self.voiceAt(0));
            }
        return out;
        }
    // %%score (a b): b (and any after it) is drawn on a's staff, when both are voices with notes.
    void resolveShares(void)
        {
        for (u32 k = (u32)0; k < shareWho.count(); k = k + (u32)1)
            {
            UXScoreVoice* who = self.voiceById(((String*)shareWho.get(k)).cString());
            UXScoreVoice* on = self.voiceById(((String*)shareHost.get(k)).cString());
            if (who != (UXScoreVoice*)0 && on != (UXScoreVoice*)0 && who != on && on.host == (UXScoreVoice*)0 && who.count() > 0)
                {
                who.host = on;
                }
            }
        }
    UXScoreVoice* voiceById(u8* ident)
        {
        for (i32 v = 0; v < self.voiceCount(); v = v + 1)
            {
            UXScoreVoice* w = self.voiceAt(v);
            if (w.id != (u8*)0 && UXScore.sameText(w.id, ident))
                {
                return w;
                }
            }
        return (UXScoreVoice*)0;
        }
    // The voices drawn on a staff: its own, then its & overlay, then its %%score partners.
    Array* lanesOf(UXScoreVoice* staff)
        {
        Array* out = new Array();
        out.add((Object*)staff);
        if (staff.overlay != (UXScoreVoice*)0 && staff.overlay.count() > 0)
            {
            out.add((Object*)staff.overlay);
            }
        for (i32 v = 0; v < self.voiceCount(); v = v + 1)
            {
            UXScoreVoice* w = self.voiceAt(v);
            if (w.host == staff && w != staff.overlay && w.count() > 0)
                {
                out.add((Object*)w);
                if (w.overlay != (UXScoreVoice*)0 && w.overlay.count() > 0)
                    {
                    out.add((Object*)w.overlay);
                    }
                }
            }
        return out;
        }
    // The voice an & overlay of `home` is read into: no id of its own, drawn on home's staff.
    UXScoreVoice* overlayOf(UXScoreVoice* home)
        {
        if (home.overlay == (UXScoreVoice*)0)
            {
            UXScoreVoice* o = self.newVoice();
            o.host = home;
            o.bass = home.bass;
            home.overlay = o;
            }
        return home.overlay;
        }
    static bool holds(Array* a, Object* o)
        {
        for (u32 k = (u32)0; k < a.count(); k = k + (u32)1)
            {
            if (a.get(k) == o)
                {
                return true;
                }
            }
        return false;
        }
    // Is the voice the first of a braced group, and which staff (in `staves`) ends it: -1 if none.
    i32 braceEnd(Array* staves, i32 at)
        {
        UXScoreVoice* v = (UXScoreVoice*)staves.get((u32)at);
        for (u32 k = (u32)0; k < braceFrom.count(); k = k + (u32)1)
            {
            String* f = (String*)braceFrom.get(k);
            if (v.id != (u8*)0 && UXScore.sameText(v.id, f.cString()))
                {
                String* t = (String*)braceTo.get(k);
                for (u32 j = (u32)(at + 1); j < staves.count(); j = j + (u32)1)
                    {
                    UXScoreVoice* w = (UXScoreVoice*)staves.get(j);
                    if (w.id != (u8*)0 && UXScore.sameText(w.id, t.cString()))
                        {
                        return (i32)j;
                        }
                    }
                }
            }
        return -1;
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
        i32 i = 0;
        while (abc[i] != (u8)0)
            {
            i32 end = i;
            while (abc[end] != (u8)0 && abc[end] != (u8)10)
                {
                end = end + 1;
                }
            if (UXScore.startsWith(abc, i, (u8*)"%%score") || UXScore.startsWith(abc, i, (u8*)"%%staves"))
                {
                sc.scoreLine(abc, i + (abc[i + 3] == (u8)99 ? 7 : 8), end);
                i = abc[end] == (u8)0 ? end : end + 1;
                continue;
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
                if (abc[i] == (u8)119) // w: the words under the notes before
                    {
                    sc.cur.reader.lyricLine(v);
                    }
                else if (abc[i] == (u8)86) // V:
                    {
                    sc.selectVoice(v);
                    }
                else
                    {
                    sc.field(abc[i], v);
                    }
                free((pointer)v);
                }
            else
                {
                sc.cur.reader.line(abc, i, stop);
                }
            i = abc[end] == (u8)0 ? end : end + 1;
            }
        sc.bass = sc.voiceAt(0).bass;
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
        // a clef anywhere in the field: the voice read now takes it
        for (i32 k = 0; v[k] != (u8)0; k = k + 1)
            {
            if (v[k] == (u8)98 && v[k + 1] == (u8)97 && v[k + 2] == (u8)115 && v[k + 3] == (u8)115)
                {
                bass = true;
                }
            }
        if (cur != (UXScoreVoice*)0)
            {
            if (bass)
                {
                cur.bass = true;
                }
            else if (UXScore.contains(v, (u8*)"treble"))
                {
                cur.bass = false;
                }
            }
        }
    static bool contains(u8* s, u8* w)
        {
        for (i32 k = 0; s[k] != (u8)0; k = k + 1)
            {
            if (UXScore.startsWith(s, k, w))
                {
                return true;
                }
            }
        return false;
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
        i32 staves = (i32)self.staves().count();
        for (i32 v = 0; v < self.voiceCount(); v = v + 1)
            {
            UXScoreVoice* w = self.voiceAt(v);
            staves = staves + (w.host != (UXScoreVoice*)0 && w.id != (u8*)0 && w.count() > 0 ? 1 : 0); // a voice sharing a staff (not an & overlay)
            }
        if (staves > 1)
            {
            s.appendFormat(", %d voices", staves);
            }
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
    weak : UXScore* score;       // the score that owns this reader's voice
    weak : UXScoreVoice* voice;        // where what is read goes: home, or its & overlay until the bar line
    weak : UXScoreVoice* home;  // this reader's voice
    UXScoreEvent* homeLast;     // home's last note, kept while an overlay is read
    bool gap;
    // what the next note or rest takes: slurs begun, decorations, words over it, grace notes, an ending
    i32 pendingSlurs;
    UXVecInts* pendingDecos;
    u8* pendingChord;
    u8* pendingAbove;
    u8* pendingBelow;
    u8* pendingLeft;
    u8* pendingRight;
    UXVecInts* pendingGrace;
    UXVecInts* pendingGraceAccs;
    bool pendingSlash;
    u8* pendingVolta;
    // lyrics: the first event of the music since the last w: line, and the verse a w: line is
    i32 lyricFrom;
    i32 verse;
    bool afterLyrics;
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
        e.voice = voice.index;
        if (e.kind != UX_SCORE_BAR)
            {
            e.slurStarts = pendingSlurs;
            pendingSlurs = 0;
            e.decos = pendingDecos;
            pendingDecos = (UXVecInts*)0;
            e.chordSym = pendingChord;
            e.above = pendingAbove;
            e.below = pendingBelow;
            e.left = pendingLeft;
            e.right = pendingRight;
            pendingChord = (u8*)0;
            pendingAbove = (u8*)0;
            pendingBelow = (u8*)0;
            pendingLeft = (u8*)0;
            pendingRight = (u8*)0;
            e.graceSteps = pendingGrace;
            e.graceAccs = pendingGraceAccs;
            e.graceSlash = pendingSlash;
            pendingGrace = (UXVecInts*)0;
            pendingGraceAccs = (UXVecInts*)0;
            pendingSlash = false;
            e.volta = pendingVolta;
            pendingVolta = (u8*)0;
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
        voice.events.add(e);
        }
    void decorate(i32 d)
        {
        if (d <= 0)
            {
            return;
            }
        if (pendingDecos == (UXVecInts*)0)
            {
            pendingDecos = new UXVecInts();
            }
        pendingDecos.add(d);
        }
    // A decoration by name (!trill!), or 0 for one not drawn.
    static i32 decoNamed(u8* n)
        {
        u8* names[24];
        i32 codes[24];
        names[0] = (u8*)"staccato"; codes[0] = UX_DECO_STACCATO;
        names[1] = (u8*)"accent"; codes[1] = UX_DECO_ACCENT;
        names[2] = (u8*)"emphasis"; codes[2] = UX_DECO_ACCENT;
        names[3] = (u8*)">"; codes[3] = UX_DECO_ACCENT;
        names[4] = (u8*)"fermata"; codes[4] = UX_DECO_FERMATA;
        names[5] = (u8*)"trill"; codes[5] = UX_DECO_TRILL;
        names[6] = (u8*)"tenuto"; codes[6] = UX_DECO_TENUTO;
        names[7] = (u8*)"marcato"; codes[7] = UX_DECO_MARCATO;
        names[8] = (u8*)"^"; codes[8] = UX_DECO_MARCATO;
        names[9] = (u8*)"roll"; codes[9] = UX_DECO_ROLL;
        names[10] = (u8*)"mordent"; codes[10] = UX_DECO_MORDENT;
        names[11] = (u8*)"lowermordent"; codes[11] = UX_DECO_MORDENT;
        names[12] = (u8*)"uppermordent"; codes[12] = UX_DECO_UPPERMORDENT;
        names[13] = (u8*)"pralltriller"; codes[13] = UX_DECO_UPPERMORDENT;
        names[14] = (u8*)"upbow"; codes[14] = UX_DECO_UPBOW;
        names[15] = (u8*)"downbow"; codes[15] = UX_DECO_DOWNBOW;
        names[16] = (u8*)"coda"; codes[16] = UX_DECO_CODA;
        names[17] = (u8*)"segno"; codes[17] = UX_DECO_SEGNO;
        names[18] = (u8*)"breath"; codes[18] = UX_DECO_BREATH;
        for (i32 k = 0; k < 19; k = k + 1)
            {
            if (UXScore.sameText(n, names[k]))
                {
                return codes[k];
                }
            }
        i32 d = UXScoreReader.dynamicNamed(n);
        return d >= 0 ? UX_DECO_PPP + d : 0;
        }
    static u8* dynamicText(i32 k)
        {
        return k == 0 ? (u8*)"ppp" : k == 1 ? (u8*)"pp" : k == 2 ? (u8*)"p" : k == 3 ? (u8*)"mp" : k == 4 ? (u8*)"mf" : k == 5 ? (u8*)"f"
               : k == 6 ? (u8*)"ff" : k == 7 ? (u8*)"fff" : (u8*)"sfz";
        }
    static i32 dynamicNamed(u8* n)
        {
        for (i32 k = 0; k < 9; k = k + 1)
            {
            if (UXScore.sameText(n, UXScoreReader.dynamicText(k)))
                {
                return k;
                }
            }
        return -1;
        }
    // The one-letter decorations: H fermata, L accent, M lowermordent, O coda, P uppermordent, S segno,
    // T trill, u upbow, v downbow (and . staccato, ~ roll, read where they are met).
    static i32 decoLetter(u8 c)
        {
        return c == (u8)72 ? UX_DECO_FERMATA : c == (u8)76 ? UX_DECO_ACCENT : c == (u8)77 ? UX_DECO_MORDENT : c == (u8)79 ? UX_DECO_CODA
               : c == (u8)80 ? UX_DECO_UPPERMORDENT : c == (u8)83 ? UX_DECO_SEGNO : c == (u8)84 ? UX_DECO_TRILL
               : c == (u8)117 ? UX_DECO_UPBOW : c == (u8)118 ? UX_DECO_DOWNBOW : 0;
        }
    // "..": a chord symbol, or an annotation by its first character.
    void words(u8* s, i32 from, i32 to)
        {
        u8 c = from < to ? s[from] : (u8)0;
        bool placed = c == (u8)94 || c == (u8)95 || c == (u8)60 || c == (u8)62 || c == (u8)64;
        u8* t = UXScore.trimmed(s, placed ? from + 1 : from, to);
        if (t[0] == (u8)0)
            {
            free((pointer)t);
            return;
            }
        if (!placed)
            {
            UXScoreEvent.drop(pendingChord);
            pendingChord = t;
            }
        else if (c == (u8)95)
            {
            UXScoreEvent.drop(pendingBelow);
            pendingBelow = t;
            }
        else if (c == (u8)60)
            {
            UXScoreEvent.drop(pendingLeft);
            pendingLeft = t;
            }
        else if (c == (u8)62)
            {
            UXScoreEvent.drop(pendingRight);
            pendingRight = t;
            }
        else
            {
            UXScoreEvent.drop(pendingAbove);
            pendingAbove = t;
            }
        }
    // {..}: grace notes for the next note ({/..} an acciaccatura); their lengths are read past.
    i32 graceAt(u8* s, i32 i, i32 end)
        {
        i = i + 1;
        pendingGrace = new UXVecInts();
        pendingGraceAccs = new UXVecInts();
        pendingSlash = false;
        if (i < end && s[i] == (u8)47)
            {
            pendingSlash = true;
            i = i + 1;
            }
        while (i < end && s[i] != (u8)125)
            {
            i32 step = 0;
            i32 acc = 0;
            if (self.pitchAt(s, &i, &step, &acc))
                {
                self.lengthAt(s, &i);
                pendingGrace.add(step);
                pendingGraceAccs.add(acc);
                }
            else
                {
                i = i + 1;
                }
            }
        if (pendingGrace.n == 0)
            {
            pendingGrace = (UXVecInts*)0;
            pendingGraceAccs = (UXVecInts*)0;
            }
        return i < end ? i + 1 : end;
        }
    // An ending's numbers after a bar line or [: digits, commas and dashes.
    i32 voltaAt(u8* s, i32 i, i32 end)
        {
        i32 b = i;
        while (i < end && (UXScore.isDigit(s[i]) || ((s[i] == (u8)44 || s[i] == (u8)45) && UXScore.isDigit(s[i + 1]))))
            {
            i = i + 1;
            }
        if (i > b)
            {
            UXScoreEvent.drop(pendingVolta);
            pendingVolta = UXScore.trimmed(s, b, i);
            }
        return i;
        }

    // ---- lyrics: a w: line's syllables on the notes read since the last w: lines ----
    i32 lyricCursor;
    // The next note a syllable goes on from j: not a rest, nor the second of a tie.
    i32 nextSung(i32 j)
        {
        i32 n = voice.count();
        while (j < n)
            {
            UXScoreEvent* e = voice.eventAt(j);
            if (e.kind == UX_SCORE_NOTE)
                {
                bool tiedIn = false;
                for (i32 k = j - 1; k >= 0; k = k - 1)
                    {
                    UXScoreEvent* p = voice.eventAt(k);
                    if (p.kind == UX_SCORE_NOTE)
                        {
                        tiedIn = p.tie;
                        k = -1;
                        }
                    else if (p.kind == UX_SCORE_BAR)
                        {
                        // a tie runs across a bar line too
                        }
                    }
                if (!tiedIn)
                    {
                    return j;
                    }
                }
            j = j + 1;
            }
        return n;
        }
    void sing(u8* text, bool hyphen, bool extend)
        {
        i32 j = self.nextSung(lyricCursor);
        if (j >= voice.count())
            {
            return;
            }
        UXScoreEvent* e = voice.eventAt(j);
        if (e.lyrics == (Array*)0)
            {
            e.lyrics = new Array();
            }
        UXScoreLyric* l = new UXScoreLyric();
        l.verse = verse;
        l.text = UXStr.dup(text);
        l.hyphen = hyphen;
        l.extend = extend;
        e.lyrics.add((Object*)l);
        lyricCursor = j + 1;
        }
    void lyricLine(u8* w)
        {
        if (!afterLyrics)
            {
            verse = 0;
            }
        lyricCursor = lyricFrom;
        u8 buf[256];
        i32 n = 0;
        i32 i = 0;
        u8 prev = (u8)32;
        while (true)
            {
            u8 c = w[i];
            bool flush = c == (u8)0 || c == (u8)32 || c == (u8)9 || c == (u8)45 || c == (u8)95 || c == (u8)42 || c == (u8)124;
            if (c == (u8)92 && w[i + 1] == (u8)45) // \- a hyphen in the word
                {
                if (n < 255)
                    {
                    buf[n] = (u8)45;
                    n = n + 1;
                    }
                i = i + 2;
                prev = (u8)97;
                continue;
                }
            if (flush)
                {
                buf[n] = (u8)0;
                if (c == (u8)45)
                    {
                    if (n > 0 || prev == (u8)45)
                        {
                        self.sing(&buf[0], true, false);
                        }
                    }
                else if (n > 0)
                    {
                    self.sing(&buf[0], false, false);
                    }
                n = 0;
                if (c == (u8)95)
                    {
                    self.sing((u8*)"", false, true);
                    }
                else if (c == (u8)42)
                    {
                    self.sing((u8*)"", false, false);
                    }
                else if (c == (u8)124)
                    {
                    i32 m = voice.count();
                    while (lyricCursor < m && voice.eventAt(lyricCursor).kind != UX_SCORE_BAR)
                        {
                        lyricCursor = lyricCursor + 1;
                        }
                    lyricCursor = lyricCursor + 1;
                    }
                if (c == (u8)0)
                    {
                    break;
                    }
                }
            else if (n < 255)
                {
                buf[n] = c == (u8)126 ? (u8)32 : c; // ~ a space within a syllable
                n = n + 1;
                }
            prev = c;
            i = i + 1;
            }
        verse = verse + 1;
        afterLyrics = true;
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
    // & in a bar: what follows, to the bar line, is a second voice on the same staff from the bar's
    // start.  The overlay voice is given an unseen rest for each bar it has not had, as long as that
    // bar is in this voice, so its bars line up with this voice's.  One overlay a bar.
    void startOverlay(void)
        {
        if (voice != home)
            {
            return;
            }
        UXScoreVoice* o = score.overlayOf(home);
        i32 hb = UXScoreReader.barsIn(home);
        i32 ob = UXScoreReader.barsIn(o);
        while (ob < hb)
            {
            i32 t = UXScoreReader.barTicks(home, ob);
            if (t > 0)
                {
                UXScoreEvent* sp = new UXScoreEvent();
                sp.kind = UX_SCORE_SPACE;
                sp.ticks = t;
                sp.voice = o.index;
                UXScore.shape(sp);
                o.events.add(sp);
                }
            UXScoreEvent* b = new UXScoreEvent();
            b.kind = UX_SCORE_BAR;
            b.bar = UXScoreReader.barKind(home, ob);
            b.voice = o.index;
            o.events.add(b);
            ob = ob + 1;
            }
        homeLast = last;
        last = (UXScoreEvent*)0;
        broken = 0;
        voice = o;
        gap = true;
        }
    static i32 barsIn(UXScoreVoice* v)
        {
        i32 n = 0;
        for (i32 i = 0; i < v.count(); i = i + 1)
            {
            n = n + (v.eventAt(i).kind == UX_SCORE_BAR ? 1 : 0);
            }
        return n;
        }
    // The time in bar k of a voice (k from 0), and the kind of the bar line that ends it.
    static i32 barTicks(UXScoreVoice* v, i32 k)
        {
        i32 bar = 0;
        i32 t = 0;
        for (i32 i = 0; i < v.count() && bar <= k; i = i + 1)
            {
            UXScoreEvent* e = v.eventAt(i);
            if (e.kind == UX_SCORE_BAR)
                {
                bar = bar + 1;
                }
            else if (bar == k)
                {
                t = t + e.ticks;
                }
            }
        return t;
        }
    static i32 barKind(UXScoreVoice* v, i32 k)
        {
        i32 bar = 0;
        for (i32 i = 0; i < v.count(); i = i + 1)
            {
            UXScoreEvent* e = v.eventAt(i);
            if (e.kind == UX_SCORE_BAR)
                {
                if (bar == k)
                    {
                    return e.bar;
                    }
                bar = bar + 1;
                }
            }
        return UX_BAR_SINGLE;
        }
    void barAt(i32 kind)
        {
        if (voice != home)
            {
            // the bar line ends the overlay's bar too; then back to this voice
            UXScoreEvent* ob = new UXScoreEvent();
            ob.kind = UX_SCORE_BAR;
            ob.bar = kind;
            self.add(ob);
            voice = home;
            last = homeLast;
            homeLast = (UXScoreEvent*)0;
            }
        UXScoreEvent* e = new UXScoreEvent();
        e.kind = UX_SCORE_BAR;
        e.bar = kind;
        self.add(e);
        gap = true;
        }
    void line(u8* s, i32 i, i32 end)
        {
        if (afterLyrics && i < end)
            {
            lyricFrom = voice.count();
            afterLyrics = false;
            }
        while (i < end)
            {
            u8 c = s[i];
            if (c == (u8)32 || c == (u8)9 || c == (u8)13)
                {
                gap = true;
                i = i + 1;
                }
            else if (c == (u8)38) // & : a second voice in this bar, on this staff
                {
                self.startOverlay();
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
                self.barAt(kind);
                i = self.voltaAt(s, i, end); // |1 :|2: an ending starts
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
                    i = self.voltaAt(s, i + 1, end); // [1 [2: an ending starts
                    }
                else if (UXScore.isLetter(s[i + 1]) && s[i + 2] == (u8)58)
                    {
                    i32 close = UXScoreReader.skipTo(s, i, end, (u8)93);
                    u8* v = UXScore.trimmed(s, i + 3, close - 1);
                    if (s[i + 1] == (u8)86) // [V:id]: the rest of the line is that voice's
                        {
                        score.selectVoice(v);
                        free((pointer)v);
                        gap = true;
                        score.cur.reader.line(s, close, end);
                        return;
                        }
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
                    pendingSlurs = pendingSlurs + 1; // ( a slur
                    i = i + 1;
                    }
                }
            else if (c == (u8)41) // ) a slur ends
                {
                if (last != (UXScoreEvent*)0)
                    {
                    last.slurEnds = last.slurEnds + 1;
                    }
                i = i + 1;
                }
            else if (c == (u8)34)
                {
                i32 close = UXScoreReader.skipTo(s, i, end, (u8)34);
                self.words(s, i + 1, close > i + 1 && s[close - 1] == (u8)34 ? close - 1 : close);
                i = close;
                }
            else if (c == (u8)33 || c == (u8)43) // !name! +name+
                {
                i32 close = UXScoreReader.skipTo(s, i, end, c);
                u8* name = UXScore.trimmed(s, i + 1, close > i + 1 && s[close - 1] == c ? close - 1 : close);
                self.decorate(UXScoreReader.decoNamed(name));
                free((pointer)name);
                i = close;
                }
            else if (c == (u8)123)
                {
                i = self.graceAt(s, i, end);
                }
            else if (c == (u8)46) // . staccato (.( a dotted slur: the dot read past)
                {
                if (s[i + 1] != (u8)40)
                    {
                    self.decorate(UX_DECO_STACCATO);
                    }
                i = i + 1;
                }
            else if (c == (u8)126) // ~ a roll
                {
                self.decorate(UX_DECO_ROLL);
                i = i + 1;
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
                    self.decorate(UXScoreReader.decoLetter(c)); // H L M O P S T u v, or nothing
                    i = i + 1;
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
    UXVecInts* sysStart; // each system's first event (of the voice drawn)
    UXVecInts* sysEnd;   // one past its last
    Array* evs;          // the events of the voice measured or drawn
    bool curBass;        // its clef
    Array* staffList;    // UXScoreVoice, a staff each, top to bottom
    i32 nStaves;
    Array* laneList;     // UXScoreVoice: every voice drawn, staff by staff (a staff's own first)
    UXVecInts* laneStaff; // each lane's staff
    i32 nLanes;
    i32 forceDir;        // a voice sharing a staff: its stems all up (1) or down (-1); 0 as the notes say
    i32 lyricRow0;       // the row its first verse goes in, under the staff (after the verses above it)
    static UXScoreLayout* make(UXScore* s, i32 width, i32 space)
        {
        UXScoreLayout* l = new UXScoreLayout();
        l.score = s;
        l.evs = s.events;
        l.curBass = s.bass;
        l.staffList = s.staves();
        l.nStaves = (i32)l.staffList.count();
        l.laneList = new Array();
        l.laneStaff = new UXVecInts();
        for (i32 k = 0; k < l.nStaves; k = k + 1)
            {
            Array* ls = s.lanesOf(l.staffVoice(k));
            for (u32 j = (u32)0; j < ls.count(); j = j + (u32)1)
                {
                l.laneList.add(ls.get(j));
                l.laneStaff.add(k);
                }
            }
        l.nLanes = (i32)l.laneList.count();
        l.width = width;
        l.sp = (space < 4 ? 4 : space) * UXV;
        l.sysStart = new UXVecInts();
        l.sysEnd = new UXVecInts();
        return l;
        }
    UXScoreEvent* ev(i32 i)
        {
        return (UXScoreEvent*)evs.get((u32)i);
        }
    i32 evCount(void)
        {
        return (i32)evs.count();
        }
    UXScoreVoice* staffVoice(i32 k)
        {
        return (UXScoreVoice*)staffList.get((u32)k);
        }
    UXScoreVoice* laneVoice(i32 k)
        {
        return (UXScoreVoice*)laneList.get((u32)k);
        }
    // The verses under a staff: its own voice's, then those of the voices sharing it.
    i32 staffVerses(i32 k)
        {
        i32 n = 0;
        for (i32 j = 0; j < nLanes; j = j + 1)
            {
            if (laneStaff.at(j) == k)
                {
                n = n + UXScoreLayout.verses(self.laneVoice(j).events);
                }
            }
        return n;
        }
    i32 margin(void)
        {
        return sp;
        }
    // The verses of lyrics a voice has.
    static i32 verses(Array* events)
        {
        i32 n = 0;
        for (u32 i = (u32)0; i < events.count(); i = i + (u32)1)
            {
            UXScoreEvent* e = (UXScoreEvent*)events.get(i);
            if (e.lyrics != (Array*)0)
                {
                for (u32 k = (u32)0; k < e.lyrics.count(); k = k + (u32)1)
                    {
                    UXScoreLyric* l = (UXScoreLyric*)e.lyrics.get(k);
                    n = l.verse + 1 > n ? l.verse + 1 : n;
                    }
                }
            }
        return n;
        }
    // The room under a staff its lyrics take, past the four spaces every staff has.
    i32 belowExtra(i32 v)
        {
        return v > 0 ? v * sp * 2 + sp : 0;
        }
    // A staff's height in a system: its five lines and the room under it.
    i32 staffBlock(i32 k)
        {
        return sp * 8 + self.belowExtra(self.staffVerses(k));
        }
    i32 systemHeight(void)
        {
        if (nStaves <= 1)
            {
            return sp * 12 + self.belowExtra(self.staffVerses(0));
            }
        i32 h = sp * 4;
        for (i32 k = 0; k < nStaves; k = k + 1)
            {
            h = h + self.staffBlock(k);
            }
        return h;
        }
    i32 wordsSize(void)
        {
        return sp * 12 / 10 / UXV;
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
        i32 w = sp * 2 + extra + e.dots * sp * 6 / 10 + self.graceW(e);
        for (i32 k = 0; k < e.accs.n; k = k + 1)
            {
            if (e.accs.at(k) != 0)
                {
                w = w + sp * 13 / 10;
                k = e.accs.n;
                }
            }
        // room for the words over it and under it
        i32 need = 0;
        if (e.chordSym != (u8*)0)
            {
            need = UXVecCanvas.textWidth(e.chordSym, self.wordsSize()) + sp * 8 / 10;
            }
        if (e.lyrics != (Array*)0)
            {
            for (u32 l = (u32)0; l < e.lyrics.count(); l = l + (u32)1)
                {
                UXScoreLyric* y = (UXScoreLyric*)e.lyrics.get(l);
                i32 t = y.text[0] != (u8)0 ? UXVecCanvas.textWidth(y.text, self.wordsSize()) + sp * 8 / 10 + (y.hyphen ? sp : 0) : 0;
                need = t > need ? t : need;
                }
            }
        i32 w2 = need > w ? need : w;
        return e.lyricRoom > w2 ? e.lyricRoom : w2;
        }
    // Where a note's head is, from its left.
    i32 headOff(UXScoreEvent* e)
        {
        i32 x0 = e.x;
        i32 h = self.headX(e) - x0;
        return h;
        }
    // Syllables are centred under their heads: each event with one is made wide enough that it and the
    // verse's next syllable (half of each, and the room a hyphen takes) do not meet.
    void lyricRooms(Array* events)
        {
        i32 n = (i32)events.count();
        i32 size = self.wordsSize();
        for (i32 i = 0; i < n; i = i + 1)
            {
            ((UXScoreEvent*)events.get((u32)i)).lyricRoom = 0;
            }
        for (i32 i2 = 0; i2 < n; i2 = i2 + 1)
            {
            UXScoreEvent* e = (UXScoreEvent*)events.get((u32)i2);
            if (e.lyrics == (Array*)0)
                {
                continue;
                }
            for (u32 l = (u32)0; l < e.lyrics.count(); l = l + (u32)1)
                {
                UXScoreLyric* y = (UXScoreLyric*)e.lyrics.get(l);
                if (y.extend || y.text[0] == (u8)0)
                    {
                    continue;
                    }
                i32 between = 0;
                for (i32 j = i2 + 1; j < n; j = j + 1)
                    {
                    UXScoreEvent* f = (UXScoreEvent*)events.get((u32)j);
                    UXScoreLyric* z = f.lyric(y.verse);
                    if (z != (UXScoreLyric*)0 && !z.extend && z.text[0] != (u8)0)
                        {
                        i32 need = UXVecCanvas.textWidth(y.text, size) / 2 + UXVecCanvas.textWidth(z.text, size) / 2
                                   + sp * 8 / 10 + (y.hyphen ? sp : 0) + self.headOff(e) - self.headOff(f) - between;
                        e.lyricRoom = need > e.lyricRoom ? need : e.lyricRoom;
                        j = n;
                        }
                    else
                        {
                        between = between + self.naturalWidth(f);
                        }
                    }
                }
            }
        }
    // The room grace notes take before a note's head.
    i32 graceW(UXScoreEvent* e)
        {
        i32 n = e.graceCount();
        if (n == 0)
            {
            return 0;
            }
        i32 w = n * sp * 11 / 10 + sp * 4 / 10;
        for (i32 k = 0; k < n; k = k + 1)
            {
            w = w + (e.graceAccs.at(k) != 0 ? sp * 8 / 10 : 0);
            }
        return w;
        }
    // Systems: whole bars while they fit; each but the last stretched to the width.
    void measure(void)
        {
        if (nLanes > 1)
            {
            self.measureVoices();
            return;
            }
        titleH = score.title != (u8*)0 ? sp * 3 : 0;
        self.lyricRooms(evs);
        i32 n = self.evCount();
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
                UXScoreEvent* e = self.ev(j);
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
                notes = notes + (self.ev(k).kind == UX_SCORE_BAR ? 0 : 1);
                }
            i32 extra = stop < n && notes > 0 && room > natural ? (room - natural) / notes : 0;
            i32 x = self.margin() + self.prelude(systems == 0);
            for (i32 k2 = i; k2 < stop; k2 = k2 + 1)
                {
                UXScoreEvent* e2 = self.ev(k2);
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
        return step - (curBass ? 18 : 30);
        }
    i32 lineW(void)
        {
        i32 w = sp / 10;
        return w < UXV ? UXV : w;
        }
    i32 headX(UXScoreEvent* e)
        {
        i32 x = e.x + sp * 8 / 10 + self.graceW(e);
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
        if (nLanes > 1)
            {
            self.drawVoices(c, ink);
            return;
            }
        for (i32 s = 0; s < systems; s = s + 1)
            {
            i32 top = self.staffTop(s);
            i32 left = self.margin();
            i32 right = width * UXV - self.margin();
            if (s == systems - 1 && sysEnd.at(s) > sysStart.at(s))
                {
                UXScoreEvent* lastE = self.ev(sysEnd.at(s) - 1);
                right = lastE.x + lastE.w;
                }
            self.drawStaff(c, s, top, left, right, ink);
            }
        }
    // One staff of a system: its lines, clef, key and (first) time, then the voice's events on it.
    void drawStaff(UXVecCanvas* c, i32 s, i32 top, i32 left, i32 right, u32 ink)
        {
            {
            for (i32 k = 0; k < 5; k = k + 1)
                {
                c.rect(left, top + k * sp - self.lineW() / 2, right - left, self.lineW(), ink);
                }
            i32 x = left + sp / 5;
            if (curBass)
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
                i32 p = UXScoreLayout.keyPos(score.fifths > 0, a) - (curBass ? 2 : 0);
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
            self.drawSlurs(c, s, top, ink);
            self.drawVoltas(c, s, top, ink);
            self.drawLyrics(c, s, top, ink);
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
            UXScoreEvent* p = self.ev(k);
            pos = p.kind == UX_SCORE_BAR ? 0 : pos + p.ticks;
            }
        for (i32 i = sysStart.at(s); i < sysEnd.at(s); i = i + 1)
            {
            UXScoreEvent* e = self.ev(i);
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
        if (forceDir != 0)
            {
            return forceDir;
            }
        i32 sum = 0;
        for (i32 k = 0; k < e.steps.n; k = k + 1)
            {
            sum = sum + self.posOf(e.steps.at(k));
            }
        return sum * 2 >= 8 * e.steps.n ? -1 : 1; // -1 down, 1 up
        }
    void drawEvent(UXVecCanvas* c, i32 i, i32 top, u32 ink)
        {
        UXScoreEvent* e = self.ev(i);
        if (e.kind == UX_SCORE_BAR)
            {
            self.drawBar(c, e, top, ink);
            return;
            }
        i32 hx = self.headX(e);
        self.drawWords(c, e, hx, top, ink);
        if (e.kind == UX_SCORE_SPACE)
            {
            return;
            }
        if (e.kind == UX_SCORE_REST)
            {
            i32 rtop = top - forceDir * sp * 2; // sharing a staff: the upper voice's rests higher, the lower's lower
            UXScoreGlyphs.rest(c, hx, rtop, sp, e.base, ink);
            self.drawDots(c, e, hx, self.posY(rtop, 5), ink);
            self.drawDecos(c, e, hx, top, 4, 4, -1, ink);
            return;
            }
        self.drawGraces(c, e, top, ink);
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
        self.drawDecos(c, e, hx, top, lo, hi, self.inGroup(e.system, i) ? self.groupDir(i) : self.stemDir(e), ink);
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
        UXScoreEvent* e = self.ev(i);
        i32 hx = self.headX(e);
        i32 p = self.posOf(e.steps.at(0));
        i32 dir = self.stemDir(e);
        i32 y = self.posY(top, p) + (dir > 0 ? sp * 6 / 10 : -sp * 6 / 10);
        i32 x0 = hx + sp / 2;
        i32 x1 = x0 + sp * 2;
        for (i32 j = i + 1; j < self.evCount(); j = j + 1)
            {
            UXScoreEvent* n = self.ev(j);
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
        UXScoreEvent* e = self.ev(i);
        i32 j = i;
        while (j < self.evCount() && !self.ev(j).tupletLast)
            {
            j = j + 1;
            }
        UXScoreEvent* l = self.ev(j < self.evCount() ? j : i);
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
            UXScoreEvent* e = self.ev(i);
            for (i32 k = 0; k < e.steps.n; k = k + 1)
                {
                sum = sum + self.posOf(e.steps.at(k));
                cnt = cnt + 1;
                }
            }
        i32 dir = forceDir != 0 ? forceDir : sum * 2 >= 8 * cnt ? -1 : 1;
        UXScoreEvent* a = self.ev(from);
        UXScoreEvent* b = self.ev(to - 1);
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
            UXScoreEvent* e2 = self.ev(i2);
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
            UXScoreEvent* e3 = self.ev(i3);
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
                bool has = i4 < to && self.ev(i4).base <= need;
                if (has && run < 0)
                    {
                    run = i4;
                    }
                if (!has && run >= 0)
                    {
                    i32 last = i4 - 1;
                    i32 x0 = self.stemX(self.ev(run), dir);
                    i32 x1 = self.stemX(self.ev(last), dir) + sp / 8;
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
    
    // ---- voices: a staff each, the bars aligned across them ----
    // Each voice's bars: the event each starts at (a bar line ends the bar it closes).
    static UXVecInts* barStarts(UXScoreVoice* v)
        {
        UXVecInts* out = new UXVecInts();
        i32 n = v.count();
        if (n > 0)
            {
            out.add(0);
            }
        for (i32 i = 0; i < n; i = i + 1)
            {
            if (v.eventAt(i).kind == UX_SCORE_BAR && i + 1 < n)
                {
                out.add(i + 1);
                }
            }
        return out;
        }
    static i32 barEnd(UXScoreVoice* v, UXVecInts* starts, i32 b)
        {
        return b + 1 < starts.n ? starts.at(b + 1) : v.count();
        }
    // Systems of whole bars; within a bar, a column for each moment a note or rest starts in any voice,
    // as wide as the widest thing starting then, so what sounds together lines up.
    void measureVoices(void)
        {
        titleH = score.title != (u8*)0 ? sp * 3 : 0;
        Array* starts = new Array();
        i32 bars = 0;
        for (i32 k = 0; k < nLanes; k = k + 1)
            {
            UXScoreVoice* v = self.laneVoice(k);
            v.sysStart = new UXVecInts();
            v.sysEnd = new UXVecInts();
            self.lyricRooms(v.events);
            for (i32 i = 0; i < v.count(); i = i + 1)
                {
                UXScoreEvent* e = v.eventAt(i);
                e.w = self.naturalWidth(e);
                }
            UXVecInts* bs = UXScoreLayout.barStarts(v);
            starts.add((Object*)bs);
            bars = bs.n > bars ? bs.n : bars;
            }
        // each bar's columns: the moments (ticks into the bar) and their widths, and its bar line
        Array* onsets = new Array();
        Array* colWs = new Array();
        UXVecInts* lineW = new UXVecInts();
        UXVecInts* natural = new UXVecInts();
        for (i32 b = 0; b < bars; b = b + 1)
            {
            UXVecInts* on = new UXVecInts();
            UXVecInts* cw = new UXVecInts();
            i32 lw = 0;
            for (i32 k2 = 0; k2 < nLanes; k2 = k2 + 1)
                {
                UXScoreVoice* v2 = self.laneVoice(k2);
                UXVecInts* bs2 = (UXVecInts*)starts.get((u32)k2);
                if (b >= bs2.n)
                    {
                    continue;
                    }
                i32 t = 0;
                for (i32 i2 = bs2.at(b); i2 < UXScoreLayout.barEnd(v2, bs2, b); i2 = i2 + 1)
                    {
                    UXScoreEvent* e2 = v2.eventAt(i2);
                    if (e2.kind == UX_SCORE_BAR)
                        {
                        lw = e2.w > lw ? e2.w : lw;
                        continue;
                        }
                    i32 at = UXScoreLayout.insertOnset(on, cw, t);
                    cw.v[at] = e2.w > cw.at(at) ? e2.w : cw.at(at);
                    t = t + e2.ticks;
                    }
                }
            i32 sum = lw;
            for (i32 j = 0; j < cw.n; j = j + 1)
                {
                sum = sum + cw.at(j);
                }
            onsets.add((Object*)on);
            colWs.add((Object*)cw);
            lineW.add(lw);
            natural.add(sum);
            }
        // systems
        i32 avail = width * UXV - self.margin() * 2;
        systems = 0;
        i32 b0 = 0;
        while (b0 < bars)
            {
            i32 room = avail - self.prelude(systems == 0);
            i32 used = natural.at(b0);
            i32 b1 = b0 + 1;
            while (b1 < bars && used + natural.at(b1) <= room)
                {
                used = used + natural.at(b1);
                b1 = b1 + 1;
                }
            i32 cols = 0;
            for (i32 bb = b0; bb < b1; bb = bb + 1)
                {
                cols = cols + ((UXVecInts*)onsets.get((u32)bb)).n;
                }
            i32 extra = b1 < bars && cols > 0 && room > used ? (room - used) / cols : 0;
            i32 x = self.margin() + self.prelude(systems == 0);
            for (i32 b2 = b0; b2 < b1; b2 = b2 + 1)
                {
                UXVecInts* on2 = (UXVecInts*)onsets.get((u32)b2);
                UXVecInts* cw2 = (UXVecInts*)colWs.get((u32)b2);
                UXVecInts* colX = new UXVecInts();
                for (i32 j2 = 0; j2 < on2.n; j2 = j2 + 1)
                    {
                    colX.add(x);
                    x = x + cw2.at(j2) + extra;
                    }
                for (i32 k3 = 0; k3 < nLanes; k3 = k3 + 1)
                    {
                    UXScoreVoice* v3 = self.laneVoice(k3);
                    UXVecInts* bs3 = (UXVecInts*)starts.get((u32)k3);
                    if (b2 >= bs3.n)
                        {
                        continue;
                        }
                    i32 t3 = 0;
                    for (i32 i3 = bs3.at(b2); i3 < UXScoreLayout.barEnd(v3, bs3, b2); i3 = i3 + 1)
                        {
                        UXScoreEvent* e3 = v3.eventAt(i3);
                        e3.system = systems;
                        if (e3.kind == UX_SCORE_BAR)
                            {
                            e3.x = x;
                            e3.w = lineW.at(b2);
                            continue;
                            }
                        i32 at3 = UXScoreLayout.findOnset(on2, t3);
                        e3.x = colX.at(at3);
                        e3.w = cw2.at(at3) + extra;
                        t3 = t3 + e3.ticks;
                        }
                    }
                x = x + lineW.at(b2);
                }
            for (i32 k4 = 0; k4 < nLanes; k4 = k4 + 1)
                {
                UXScoreVoice* v4 = self.laneVoice(k4);
                UXVecInts* bs4 = (UXVecInts*)starts.get((u32)k4);
                i32 from = b0 < bs4.n ? bs4.at(b0) : v4.count();
                i32 to = b1 - 1 < bs4.n ? UXScoreLayout.barEnd(v4, bs4, b1 - 1) : v4.count();
                v4.sysStart.add(from);
                v4.sysEnd.add(to > from ? to : from);
                }
            systems = systems + 1;
            b0 = b1;
            }
        }
    // The column of a moment, added in order if it is new.
    static i32 insertOnset(UXVecInts* on, UXVecInts* cw, i32 t)
        {
        i32 at = 0;
        while (at < on.n && on.at(at) < t)
            {
            at = at + 1;
            }
        if (at < on.n && on.at(at) == t)
            {
            return at;
            }
        on.add(0);
        cw.add(0);
        for (i32 k = on.n - 1; k > at; k = k - 1)
            {
            on.v[k] = on.v[k - 1];
            cw.v[k] = cw.v[k - 1];
            }
        on.v[at] = t;
        cw.v[at] = 0;
        return at;
        }
    static i32 findOnset(UXVecInts* on, i32 t)
        {
        for (i32 k = 0; k < on.n; k = k + 1)
            {
            if (on.at(k) == t)
                {
                return k;
                }
            }
        return 0;
        }
    i32 staffTopOf(i32 s, i32 k)
        {
        i32 y = titleH + s * self.systemHeight() + sp * 4;
        for (i32 u = 0; u < k; u = u + 1)
            {
            y = y + self.staffBlock(u);
            }
        return y;
        }
    void drawVoices(UXVecCanvas* c, u32 ink)
        {
        for (i32 s = 0; s < systems; s = s + 1)
            {
            i32 left = self.margin();
            i32 right = width * UXV - self.margin();
            if (s == systems - 1)
                {
                right = left;
                for (i32 k = 0; k < nLanes; k = k + 1)
                    {
                    UXScoreVoice* v = self.laneVoice(k);
                    if (v.sysEnd.at(s) > v.sysStart.at(s))
                        {
                        UXScoreEvent* lastE = v.eventAt(v.sysEnd.at(s) - 1);
                        right = lastE.x + lastE.w > right ? lastE.x + lastE.w : right;
                        }
                    }
                }
            for (i32 k2 = 0; k2 < nStaves; k2 = k2 + 1)
                {
                // the staff's own voice, then any sharing it: stems up for the first, down for the rest
                i32 onStaff = 0;
                for (i32 j0 = 0; j0 < nLanes; j0 = j0 + 1)
                    {
                    onStaff = onStaff + (laneStaff.at(j0) == k2 ? 1 : 0);
                    }
                i32 row = 0;
                bool firstLane = true;
                for (i32 j = 0; j < nLanes; j = j + 1)
                    {
                    if (laneStaff.at(j) != k2)
                        {
                        continue;
                        }
                    UXScoreVoice* v2 = self.laneVoice(j);
                    evs = v2.events;
                    curBass = self.staffVoice(k2).bass;
                    sysStart = v2.sysStart;
                    sysEnd = v2.sysEnd;
                    forceDir = onStaff > 1 ? (firstLane ? 1 : -1) : 0;
                    lyricRow0 = row;
                    if (firstLane)
                        {
                        self.drawStaff(c, s, self.staffTopOf(s, k2), left, right, ink);
                        }
                    else
                        {
                        self.drawLane(c, s, self.staffTopOf(s, k2), ink);
                        }
                    row = row + UXScoreLayout.verses(v2.events);
                    firstLane = false;
                    }
                forceDir = 0;
                lyricRow0 = 0;
                }
            // the system's line down its left (more than one staff), and each braced group's brace and
            // bar lines through it
            i32 first = self.staffTopOf(s, 0);
            i32 lastTop = self.staffTopOf(s, nStaves - 1);
            if (nStaves > 1)
                {
                c.rect(left - self.lineW() / 2, first, self.lineW() * 2, lastTop + sp * 4 - first, ink);
                }
            for (i32 k3 = 0; k3 < nStaves; k3 = k3 + 1)
                {
                i32 to = score.braceEnd(staffList, k3);
                if (to < 0)
                    {
                    continue;
                    }
                i32 a = self.staffTopOf(s, k3);
                i32 b = self.staffTopOf(s, to) + sp * 4;
                UXScoreGlyphs.brace(c, left - sp * 2 / 10, a, b, sp, ink);
                UXScoreVoice* v3 = self.staffVoice(k3);
                for (i32 i = v3.sysStart.at(s); i < v3.sysEnd.at(s); i = i + 1)
                    {
                    UXScoreEvent* e = v3.eventAt(i);
                    if (e.kind == UX_SCORE_BAR)
                        {
                        i32 bx = e.x + e.w / 2;
                        c.rect(bx - sp / 16, a + sp * 4, sp / 8, b - sp * 4 - a - sp * 4, ink);
                        }
                    }
                }
            }
        evs = score.events;
        curBass = score.bass;
        }

    // A voice drawn on another's staff: its notes, beams, slurs and words, and none of the staff's own
    // lines, clef or bar lines.
    void drawLane(UXVecCanvas* c, i32 s, i32 top, u32 ink)
        {
        for (i32 i = sysStart.at(s); i < sysEnd.at(s); i = i + 1)
            {
            if (self.ev(i).kind != UX_SCORE_BAR)
                {
                self.drawEvent(c, i, top, ink);
                }
            }
        self.drawBeams(c, s, top, ink);
        self.drawSlurs(c, s, top, ink);
        self.drawLyrics(c, s, top, ink);
        }

    // ---- words, marks and grace notes on a note ----
    void drawWords(UXVecCanvas* c, UXScoreEvent* e, i32 hx, i32 top, u32 ink)
        {
        i32 size = self.wordsSize();
        i32 chordY = top - sp * 35 / 10;
        if (e.chordSym != (u8*)0)
            {
            c.text(e.chordSym, hx - sp / 2, chordY, size, 0, false, ink);
            }
        if (e.above != (u8*)0)
            {
            c.text(e.above, hx, e.chordSym != (u8*)0 ? chordY - sp * 14 / 10 : chordY, size, 1, false, ink);
            }
        if (e.below != (u8*)0)
            {
            bool dyn = false;
            for (i32 d = UX_DECO_PPP; d <= UX_DECO_SFZ; d = d + 1)
                {
                dyn = dyn || e.hasDeco(d);
                }
            c.text(e.below, hx, top + sp * 4 + sp * 6 / 10 + (dyn ? sp * 14 / 10 : 0), size, 1, false, ink);
            }
        if (e.left != (u8*)0)
            {
            c.text(e.left, e.x, self.posY(top, 4) - sp * 6 / 10, size, 2, false, ink);
            }
        if (e.right != (u8*)0)
            {
            c.text(e.right, hx + sp * 12 / 10, self.posY(top, 4) - sp * 6 / 10, size, 0, false, ink);
            }
        }
    // The direction a beamed note's group gives its stems, as drawGroup decides it.
    i32 groupDir(i32 i)
        {
        if (forceDir != 0)
            {
            return forceDir;
            }
        UXScoreEvent* e = self.ev(i);
        i32 s = e.system;
        UXVecInts* g = new UXVecInts();
        self.groupsOf(s, g);
        i32 f = g.at(i - sysStart.at(s));
        i32 sum = 0;
        i32 cnt = 0;
        for (i32 k = 0; k < g.n; k = k + 1)
            {
            if (g.at(k) == f)
                {
                UXScoreEvent* m = self.ev(sysStart.at(s) + k);
                for (i32 q = 0; q < m.steps.n; q = q + 1)
                    {
                    sum = sum + self.posOf(m.steps.at(q));
                    cnt = cnt + 1;
                    }
                }
            }
        return sum * 2 >= 8 * cnt ? -1 : 1;
        }
    // Marks: staccato and tenuto at the head away from the stem; the rest over the staff (or over a
    // stem that rises above it); dynamics under the staff; a breath mark after the note.
    void drawDecos(UXVecCanvas* c, UXScoreEvent* e, i32 hx, i32 top, i32 lo, i32 hi, i32 dir, u32 ink)
        {
        if (e.decos == (UXVecInts*)0)
            {
            return;
            }
        i32 near = dir > 0 ? self.posY(top, lo) + sp : self.posY(top, hi) - sp;
        i32 step = dir > 0 ? sp * 7 / 10 : -sp * 7 / 10;
        i32 headTop = dir > 0 && e.kind == UX_SCORE_NOTE ? self.posY(top, hi) - sp * 35 / 10 : self.posY(top, hi) - sp;
        i32 ya = (headTop < top ? headTop : top) - sp;
        i32 dynY = top + sp * 4 + sp * 6 / 10;
        if (self.posY(top, lo) + sp > dynY)
            {
            dynY = self.posY(top, lo) + sp;
            }
        for (i32 k = 0; k < e.decos.n; k = k + 1)
            {
            i32 d = e.decos.at(k);
            if (d == UX_DECO_STACCATO)
                {
                c.disc(hx, near, sp * 18 / 100, ink);
                near = near + step;
                }
            else if (d == UX_DECO_TENUTO)
                {
                c.rect(hx - sp * 6 / 10, near - sp / 16, sp * 12 / 10, sp / 8, ink);
                near = near + step;
                }
            else if (d >= UX_DECO_PPP && d <= UX_DECO_SFZ)
                {
                c.text(UXScoreReader.dynamicText(d - UX_DECO_PPP), hx, dynY, sp * 14 / 10 / UXV, 1, true, ink);
                }
            else if (d == UX_DECO_BREATH)
                {
                UXScoreGlyphs.breath(c, e.x + e.w - sp / 2, top - sp / 2, sp, ink);
                }
            else
                {
                UXScoreGlyphs.mark(c, d, hx, ya, sp, ink);
                ya = ya - sp * 16 / 10;
                }
            }
        }
    // Grace notes: small heads before the note, stems up, one flagged or several beamed, slashed if an
    // acciaccatura.
    void drawGraces(UXVecCanvas* c, UXScoreEvent* e, i32 top, u32 ink)
        {
        i32 n = e.graceCount();
        if (n == 0)
            {
            return;
            }
        i32 gs = sp * 6 / 10;
        i32 x = e.x + sp * 5 / 10;
        i32 tip = 999999;
        for (i32 k = 0; k < n; k = k + 1)
            {
            i32 y = self.posY(top, self.posOf(e.graceSteps.at(k))) - sp * 25 / 10;
            tip = y < tip ? y : tip;
            }
        i32 firstSx = 0;
        i32 lastSx = 0;
        for (i32 k2 = 0; k2 < n; k2 = k2 + 1)
            {
            i32 a = e.graceAccs.at(k2);
            if (a != 0)
                {
                UXScoreGlyphs.accidental(c, x + sp * 3 / 10, self.posY(top, self.posOf(e.graceSteps.at(k2))), gs, a, ink);
                x = x + sp * 8 / 10;
                }
            i32 p = self.posOf(e.graceSteps.at(k2));
            i32 hx = x + gs * 6 / 10;
            i32 y2 = self.posY(top, p);
            for (i32 l = -2; l >= p; l = l - 2)
                {
                c.rect(hx - gs * 8 / 10, self.posY(top, l) - self.lineW() / 2, gs * 16 / 10, self.lineW(), ink);
                }
            for (i32 l2 = 10; l2 <= p; l2 = l2 + 2)
                {
                c.rect(hx - gs * 8 / 10, self.posY(top, l2) - self.lineW() / 2, gs * 16 / 10, self.lineW(), ink);
                }
            UXScoreGlyphs.head(c, hx, y2, gs, 48, ink);
            i32 sx = hx + gs * 58 / 100 - gs / 8;
            c.rect(sx, tip, gs / 8, y2 - tip, ink);
            if (k2 == 0)
                {
                firstSx = sx;
                }
            lastSx = sx;
            x = x + sp * 11 / 10;
            }
        if (n == 1)
            {
            UXScoreGlyphs.flag(c, firstSx + gs / 8, tip, gs, 1, ink);
            }
        else
            {
            c.rect(firstSx, tip, lastSx + gs / 8 - firstSx, gs * 48 / 100, ink);
            }
        if (e.graceSlash)
            {
            c.line(firstSx - gs * 5 / 10, tip + sp * 12 / 10, firstSx + gs * 9 / 10, tip + sp * 4 / 10, gs / 7, ink);
            }
        }

    // ---- across notes: slurs, endings, lyrics ----
    // Each slur that touches this system, as a curve from its first note to its last on the side away
    // from the first note's stem; one that runs on to another system is cut at the edge.
    void drawSlurs(UXVecCanvas* c, i32 s, i32 top, u32 ink)
        {
        UXVecInts* open = new UXVecInts();
        i32 n = self.evCount();
        for (i32 i = 0; i < n; i = i + 1)
            {
            UXScoreEvent* e = self.ev(i);
            if (e.kind == UX_SCORE_BAR)
                {
                continue;
                }
            if (e.system > s && open.n == 0)
                {
                break;
                }
            for (i32 k = 0; k < e.slurEnds && open.n > 0; k = k + 1)
                {
                i32 j = open.at(open.n - 1);
                open.n = open.n - 1;
                UXScoreEvent* a = self.ev(j);
                if (a.system <= s && e.system >= s)
                    {
                    self.drawSlur(c, a, e, s, top, ink);
                    }
                }
            for (i32 k2 = 0; k2 < e.slurStarts; k2 = k2 + 1)
                {
                open.add(i);
                }
            }
        }
    i32 slurY(UXScoreEvent* e, i32 top, i32 dir)
        {
        if (e.kind != UX_SCORE_NOTE)
            {
            return self.posY(top, 4) + (dir > 0 ? sp * 2 : -sp * 2);
            }
        i32 lo = 999;
        i32 hi = -999;
        for (i32 k = 0; k < e.steps.n; k = k + 1)
            {
            i32 p = self.posOf(e.steps.at(k));
            lo = p < lo ? p : lo;
            hi = p > hi ? p : hi;
            }
        return dir > 0 ? self.posY(top, lo) + sp * 8 / 10 : self.posY(top, hi) - sp * 8 / 10;
        }
    void drawSlur(UXVecCanvas* c, UXScoreEvent* a, UXScoreEvent* b, i32 s, i32 top, u32 ink)
        {
        i32 dir = a.kind == UX_SCORE_NOTE ? self.stemDir(a) : 1; // stems up: the slur below the heads
        i32 x0 = a.system == s ? self.headX(a) : self.margin() + self.prelude(s == 0);
        i32 x1 = b.system == s ? self.headX(b) : width * UXV - self.margin();
        i32 y0 = a.system == s ? self.slurY(a, top, dir) : self.slurY(b, top, dir);
        i32 y1 = b.system == s ? self.slurY(b, top, dir) : y0;
        if (x1 <= x0)
            {
            return;
            }
        i32 span = (x1 - x0) / 16;
        i32 h = sp * 8 / 10 + (span > sp * 12 / 10 ? sp * 12 / 10 : span);
        h = dir > 0 ? h : -h;
        i32 d = (x1 - x0) / 4;
        UXVecInts* pts = new UXVecInts();
        pts.addPoint(x0, y0);
        UXVecCanvas.cubic(pts, x0, y0, x0 + d, y0 + h, x1 - d, y1 + h, x1, y1);
        UXVecCanvas.cubic(pts, x1, y1, x1 - d, y1 + h * 7 / 10, x0 + d, y0 + h * 7 / 10, x0, y0);
        c.fillPolygon(pts, ink);
        }
    // Endings: a bracket over the staff from where each starts (its bar line) to the next bar line that
    // is not a single one, or to the next ending; closed at a repeat sign, numbered at its start.
    void drawVoltas(UXVecCanvas* c, i32 s, i32 top, u32 ink)
        {
        i32 open = -1;
        i32 n = self.evCount();
        for (i32 i = 0; i < n; i = i + 1)
            {
            UXScoreEvent* e = self.ev(i);
            if (e.kind != UX_SCORE_BAR && e.volta != (u8*)0)
                {
                if (open >= 0)
                    {
                    self.drawVolta(c, open, i - 1, false, s, top, ink);
                    }
                open = i;
                }
            else if (e.kind == UX_SCORE_BAR && open >= 0 && e.bar != UX_BAR_SINGLE)
                {
                self.drawVolta(c, open, i, e.bar == UX_BAR_REPEAT_END || e.bar == UX_BAR_REPEAT_BOTH, s, top, ink);
                open = -1;
                }
            }
        if (open >= 0)
            {
            self.drawVolta(c, open, n - 1, false, s, top, ink);
            }
        }
    // From event `from` (its ending's first note) to `to` (the bar line that ends it, or its last event).
    void drawVolta(UXVecCanvas* c, i32 from, i32 to, bool closed, i32 s, i32 top, u32 ink)
        {
        if (to < from)
            {
            to = from;
            }
        UXScoreEvent* a = self.ev(from);
        UXScoreEvent* b = self.ev(to);
        if (a.system > s || b.system < s)
            {
            return;
            }
        i32 startX = a.x;
        if (from > 0)
            {
            UXScoreEvent* p = self.ev(from - 1);
            if (p.kind == UX_SCORE_BAR && p.system == a.system)
                {
                startX = p.x + p.w / 2;
                }
            }
        i32 endX = b.kind == UX_SCORE_BAR ? b.x + b.w / 2 : b.x + b.w;
        i32 x0 = a.system == s ? startX : self.margin() + self.prelude(s == 0);
        i32 x1 = b.system == s ? endX : width * UXV - self.margin();
        if (x1 <= x0)
            {
            return;
            }
        i32 y = top - sp * 2;
        i32 t = sp / 8;
        c.rect(x0, y, x1 - x0, t, ink);
        if (a.system == s)
            {
            c.rect(x0, y, t, sp * 15 / 10, ink);
            u8* num = UXStr.append(a.volta, (u8*)".");
            c.text(num, x0 + sp * 4 / 10, y + sp * 2 / 10, sp * 11 / 10 / UXV, 0, false, ink);
            free((pointer)num);
            }
        if (closed && b.system == s)
            {
            c.rect(x1 - t, y, t, sp * 15 / 10, ink);
            }
        }
    // Lyrics: each verse a line under the staff, a syllable from just before its note's head (the room
    // naturalWidth keeps for it keeps it clear of the next); a hyphen between the syllables of a word,
    // and a line under the notes a syllable is held over.
    void drawLyrics(UXVecCanvas* c, i32 s, i32 top, u32 ink)
        {
        i32 verses = UXScoreLayout.verses(evs);
        i32 size = self.wordsSize();
        i32 th = size * UXV;
        i32 n = self.evCount();
        for (i32 v = 0; v < verses; v = v + 1)
            {
            i32 y = top + sp * 4 + sp * 35 / 10 + (lyricRow0 + v) * sp * 2;
            for (i32 i = sysStart.at(s); i < sysEnd.at(s); i = i + 1)
                {
                UXScoreEvent* e = self.ev(i);
                UXScoreLyric* l = e.lyric(v);
                if (l == (UXScoreLyric*)0 || l.extend || l.text[0] == (u8)0)
                    {
                    continue;
                    }
                i32 tw = UXVecCanvas.textWidth(l.text, size);
                i32 tx = self.headX(e) - tw / 2; // centred under the head
                c.text(l.text, tx, y, size, 0, false, ink);
                i32 textR = tx + tw;
                // the next syllable of this verse, and the notes this one is held over
                i32 next = -1;
                i32 held = -1;
                for (i32 j = i + 1; j < n && next < 0; j = j + 1)
                    {
                    UXScoreLyric* m = self.ev(j).lyric(v);
                    if (m == (UXScoreLyric*)0)
                        {
                        continue;
                        }
                    if (m.extend)
                        {
                        held = j;
                        }
                    else if (m.text[0] != (u8)0)
                        {
                        next = j;
                        }
                    else
                        {
                        j = n;
                        }
                    }
                if (l.hyphen)
                    {
                    i32 dash = textR + sp * 4 / 10;
                    if (next >= 0 && self.ev(next).system == s)
                        {
                        UXScoreEvent* ne = self.ev(next);
                        UXScoreLyric* nl = ne.lyric(v);
                        i32 nx = self.headX(ne) - UXVecCanvas.textWidth(nl.text, size) / 2;
                        dash = (textR + nx) / 2 - sp * 3 / 10;
                        }
                    c.rect(dash, y + th / 2 - sp / 16, sp * 6 / 10, sp / 8, ink);
                    }
                if (held >= 0)
                    {
                    UXScoreEvent* he = self.ev(held);
                    i32 hx1 = he.system == s ? self.headX(he) + sp * 6 / 10 : width * UXV - self.margin();
                    if (hx1 > textR + sp / 5)
                        {
                        c.rect(textR + sp / 5, y + th - sp / 12, hx1 - textR - sp / 5, sp / 12, ink);
                        }
                    }
                }
            }
        }
    }

// The glyphs, as filled paths: the same shapes everywhere, with no music font.
class UXScoreGlyphs : Object
    {
    // A brace down the left of a group of staves, from y0 to y1, its points at x, its waist sp * 8/10
    // to the left: each half an outer and an inner curve, thickest at its shoulders.
    static void brace(UXVecCanvas* c, i32 x, i32 y0, i32 y1, i32 sp, u32 ink)
        {
        i32 mid = (y0 + y1) / 2;
        i32 w = sp * 8 / 10;
        i32 h = mid - y0;
        UXVecInts* p = new UXVecInts();
        p.addPoint(x, y0);
        // the outer edge down to the point and on to the foot; the inner edge back, a third of the width in
        UXVecCanvas.cubic(p, x, y0, x - w * 12 / 10, y0 + h * 12 / 100, x - w * 2 / 10, mid - h * 3 / 10, x - w, mid);
        UXVecCanvas.cubic(p, x - w, mid, x - w * 2 / 10, mid + h * 3 / 10, x - w * 12 / 10, y1 - h * 12 / 100, x, y1);
        UXVecCanvas.cubic(p, x, y1, x - w * 4 / 10, y1 - h / 20, x, mid + h * 35 / 100, x - w, mid);
        UXVecCanvas.cubic(p, x - w, mid, x, mid - h * 35 / 100, x - w * 4 / 10, y0 + h / 20, x, y0);
        c.fillPolygon(p, ink);
        }
    static void breath(UXVecCanvas* c, i32 x, i32 y, i32 sp, u32 ink)
        {
        c.disc(x, y, sp / 5, ink);
        c.line(x + sp / 8, y, x - sp / 10, y + sp / 2, sp / 8, ink);
        }
    // A circle's outline: n points round (cx, cy).
    static UXVecInts* ring(i32 cx, i32 cy, i32 r)
        {
        UXVecInts* p = new UXVecInts();
        for (i32 k = 0; k < 64; k = k + 4)
            {
            p.addPoint(cx + (i32)((i64)r * (i64)UXVecCanvas.cosAt(k) / (i64)65536), cy + (i32)((i64)r * (i64)UXVecCanvas.sinAt(k) / (i64)65536));
            }
        return p;
        }
    // A mark over a note, centred on x with its foot at y.
    static void mark(UXVecCanvas* c, i32 d, i32 x, i32 y, i32 sp, u32 ink)
        {
        i32 lw = sp / 7;
        if (d == UX_DECO_ACCENT)
            {
            UXVecInts* p = new UXVecInts();
            p.addPoint(x - sp * 6 / 10, y - sp * 7 / 10);
            p.addPoint(x + sp * 6 / 10, y - sp * 35 / 100);
            p.addPoint(x - sp * 6 / 10, y);
            c.stroke(p, lw, false, ink);
            }
        else if (d == UX_DECO_MARCATO)
            {
            UXVecInts* p2 = new UXVecInts();
            p2.addPoint(x - sp / 2, y);
            p2.addPoint(x, y - sp * 9 / 10);
            p2.addPoint(x + sp / 2, y);
            c.stroke(p2, lw, false, ink);
            }
        else if (d == UX_DECO_FERMATA || d == UX_DECO_ROLL)
            {
            i32 r = d == UX_DECO_FERMATA ? sp : sp * 6 / 10;
            UXVecInts* p3 = new UXVecInts();
            p3.addPoint(x - r, y);
            UXVecCanvas.cubic(p3, x - r, y, x - r, y - r * 13 / 10, x + r, y - r * 13 / 10, x + r, y);
            c.stroke(p3, lw, false, ink);
            if (d == UX_DECO_FERMATA)
                {
                c.disc(x, y - sp / 5, sp / 6, ink);
                }
            }
        else if (d == UX_DECO_TRILL)
            {
            c.text((u8*)"tr", x, y - sp * 13 / 10, sp * 13 / 10 / UXV, 1, true, ink);
            }
        else if (d == UX_DECO_MORDENT || d == UX_DECO_UPPERMORDENT)
            {
            UXVecInts* p4 = new UXVecInts();
            p4.addPoint(x - sp * 8 / 10, y - sp / 5);
            p4.addPoint(x - sp * 4 / 10, y - sp * 6 / 10);
            p4.addPoint(x, y - sp / 5);
            p4.addPoint(x + sp * 4 / 10, y - sp * 6 / 10);
            p4.addPoint(x + sp * 8 / 10, y - sp / 5);
            c.stroke(p4, lw, false, ink);
            if (d == UX_DECO_MORDENT)
                {
                c.rect(x - sp / 16, y - sp * 9 / 10, sp / 8, sp * 9 / 10, ink);
                }
            }
        else if (d == UX_DECO_UPBOW)
            {
            UXVecInts* p5 = new UXVecInts();
            p5.addPoint(x - sp * 4 / 10, y - sp);
            p5.addPoint(x, y);
            p5.addPoint(x + sp * 4 / 10, y - sp);
            c.stroke(p5, lw, false, ink);
            }
        else if (d == UX_DECO_DOWNBOW)
            {
            c.rect(x - sp / 2, y - sp * 9 / 10, sp, sp * 3 / 10, ink);
            c.rect(x - sp / 2, y - sp * 9 / 10, sp / 8, sp * 9 / 10, ink);
            c.rect(x + sp / 2 - sp / 8, y - sp * 9 / 10, sp / 8, sp * 9 / 10, ink);
            }
        else if (d == UX_DECO_CODA)
            {
            i32 cy = y - sp * 7 / 10;
            c.stroke(UXScoreGlyphs.ring(x, cy, sp / 2), lw, true, ink);
            c.rect(x - sp * 8 / 10, cy - sp / 16, sp * 16 / 10, sp / 8, ink);
            c.rect(x - sp / 16, cy - sp * 8 / 10, sp / 8, sp * 16 / 10, ink);
            }
        else if (d == UX_DECO_SEGNO)
            {
            i32 cy2 = y - sp * 8 / 10;
            UXVecInts* p6 = new UXVecInts();
            p6.addPoint(x + sp * 4 / 10, cy2 - sp / 2);
            UXVecCanvas.cubic(p6, x + sp * 4 / 10, cy2 - sp / 2, x, cy2 - sp * 9 / 10, x - sp * 6 / 10, cy2 - sp / 2, x, cy2);
            UXVecCanvas.cubic(p6, x, cy2, x + sp * 6 / 10, cy2 + sp / 2, x, cy2 + sp * 9 / 10, x - sp * 4 / 10, cy2 + sp / 2);
            c.stroke(p6, lw, false, ink);
            c.line(x - sp / 2, cy2 + sp * 6 / 10, x + sp / 2, cy2 - sp * 6 / 10, lw, ink);
            c.disc(x - sp / 2, cy2 - sp / 5, sp / 8, ink);
            c.disc(x + sp / 2, cy2 + sp / 5, sp / 8, ink);
            }
        }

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

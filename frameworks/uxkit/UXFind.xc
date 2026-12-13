// UXFind.xc — finding text in a view: the UXFindable protocol that UXTextView, UXDocView and
// UXHTMLView answer, the matcher they share, and the state of a find (its matches and which one is
// current).  UXFindBar drives any of them.
//
//     i32 n = tv.find((u8*)"invoice", true, false);   // n matches, all highlighted, the first after
//                                                      // the selection current, selected and scrolled to
//     tv.findNext();                                   // the next one (wrapping), its number back
//     tv.clearFind();                                  // the highlights gone
//
// Matching is on the text's UTF-8 bytes.  Without matchCase, ASCII letters match either case;
// other characters match exactly.
#import "Range.xc"
#import "Array.xc"
#import "String.xc"

protocol UXFindable
    {
    // Find text: every match highlighted, the first at or after the selection (before it, going
    // backward) made current, selected and scrolled to.  The number of matches (0: none; an empty
    // text clears the find).
    i32 find(u8* text, bool forward, bool matchCase);
    // The next or previous match made current, wrapping at either end: its number, 1-based (0: none).
    i32 findNext(void);
    i32 findPrevious(void);
    // The current match's number, 1-based (0: none), and how many there are.
    i32 currentMatch(void);
    i32 matchCount(void);
    // The highlights taken away and the find forgotten.
    void clearFind(void);
    }

class UXFindMatcher : Object
    {
    static bool wordByte(u8 c)
        {
        return (c >= (u8)'a' && c <= (u8)'z') || (c >= (u8)'A' && c <= (u8)'Z') || (c >= (u8)'0' && c <= (u8)'9') || c == (u8)'_' || c >= (u8)$80;
        }
    static u8 fold(u8 c)
        {
        return c >= (u8)'A' && c <= (u8)'Z' ? c + (u8)32 : c;
        }
    // Every match of needle in hay (n bytes), left to right, not overlapping: byte ranges.  wholeWord
    // keeps only those with no letter or digit either side.
    static Array<Range>* matches(u8* hay, i32 n, u8* needle, bool matchCase, bool wholeWord)
        {
        Array<Range>* out = new Array();
        if (hay == (u8*)0 || needle == (u8*)0)
            {
            return out;
            }
        i32 m = (i32)0;
        while (needle[m] != (u8)0)
            {
            m = m + (i32)1;
            }
        if (m == (i32)0)
            {
            return out;
            }
        i32 i = (i32)0;
        while (i + m <= n)
            {
            i32 k = (i32)0;
            while (k < m)
                {
                u8 a = hay[i + k];
                u8 b = needle[k];
                if (a != b && (matchCase || UXFindMatcher.fold(a) != UXFindMatcher.fold(b)))
                    {
                    break;
                    }
                k = k + (i32)1;
                }
            bool ok = k == m;
            if (ok && wholeWord)
                {
                if (i > (i32)0 && UXFindMatcher.wordByte(hay[i - (i32)1]))
                    {
                    ok = false;
                    }
                if (i + m < n && UXFindMatcher.wordByte(hay[i + m]))
                    {
                    ok = false;
                    }
                }
            if (ok)
                {
                out.add(Range.make(i, m));
                i = i + m;
                }
            else
                {
                i = i + (i32)1;
                }
            }
        return out;
        }
    }

// The state of one find: what was asked, the matches, and which is current (an index into them,
// -1 for none).  Each findable view keeps one.
class UXFindState : Object
    {
    String* needle;
    bool matchCase;
    bool wholeWord;
    bool wraps; // next past the last goes to the first (and back); on by default
    Array<Range>* ranges;
    i32 current;

    void init(void)
        {
        needle = (String*)0;
        matchCase = false;
        wholeWord = false;
        wraps = true;
        ranges = new Array();
        current = (i32)-1;
        }
    i32 count(void)
        {
        return (i32)ranges.count();
        }
    Range* at(i32 i)
        {
        return i >= (i32)0 && i < self.count() ? (Range*)ranges.get((u32)i) : (Range*)0;
        }
    Range* currentRange(void)
        {
        return self.at(current);
        }
    // The match to start from: the first beginning at or after pos going forward, the last ending at
    // or before it going backward; wrapping round when there is none that side.
    void startAt(i32 pos, bool forward)
        {
        i32 n = self.count();
        current = n > (i32)0 ? (forward ? (i32)0 : n - (i32)1) : (i32)-1;
        if (forward)
            {
            for (i32 i = (i32)0; i < n; i = i + (i32)1)
                {
                if (self.at(i).loc >= pos)
                    {
                    current = i;
                    return;
                    }
                }
            }
        else
            {
            for (i32 i = n - (i32)1; i >= (i32)0; i = i - (i32)1)
                {
                Range* r = self.at(i);
                if (r.loc + r.len <= pos)
                    {
                    current = i;
                    return;
                    }
                }
            }
        }
    // One step on (forward) or back; the new current's number, 1-based (0: none).
    i32 step(bool forward)
        {
        i32 n = self.count();
        if (n == (i32)0)
            {
            current = (i32)-1;
            return (i32)0;
            }
        if (current < (i32)0)
            {
            current = forward ? (i32)0 : n - (i32)1;
            }
        else if (forward)
            {
            current = current + (i32)1 < n ? current + (i32)1 : (wraps ? (i32)0 : current);
            }
        else
            {
            current = current > (i32)0 ? current - (i32)1 : (wraps ? n - (i32)1 : current);
            }
        return current + (i32)1;
        }
    void clear(void)
        {
        needle = (String*)0;
        ranges = new Array();
        current = (i32)-1;
        }
    // The ranges flattened for a driver: start, length, start, length...  (malloc'd; the caller frees).
    i32* flat(void)
        {
        i32 n = self.count();
        i32* out = (i32*)malloc(((u32)n * (u32)2 + (u32)1) * (u32)4);
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            Range* r = self.at(i);
            out[i * (i32)2] = r.loc;
            out[i * (i32)2 + (i32)1] = r.len;
            }
        return out;
        }
    }

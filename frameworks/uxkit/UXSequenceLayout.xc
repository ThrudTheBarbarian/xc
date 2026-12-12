// UXSequenceLayout.xc — where the parts of a sequence diagram go: participants across the top with
// their lifelines, messages down the page in order (a message to itself as a loop), activation bars
// and fragments (boxes such as alt or loop around a run of messages).  Like UXGraphLayout it draws
// nothing: the caller measures the text, gives the sizes, and draws what comes back.
//
//     UXSequenceLayout* s = new UXSequenceLayout();
//     i32 a = s.addParticipant((u8*)"client", 70, 28);
//     i32 b = s.addParticipant((u8*)"server", 70, 28);
//     i32 m0 = s.addMessage((u8*)"req", a, b, 50, 14);
//     i32 m1 = s.addMessage((u8*)"resp", b, a, 40, 14);
//     s.addActivation(b, m0, m1);
//     s.addFragment((u8*)"loop", m0, m1, 36, 14);
//     s.layout();
//
// The caller's identifiers ride along; coordinates are whole units, y downwards, integer arithmetic
// only, so the same input gives the same output everywhere.
#import "UXGraphLayout.xc" // UXGraphInts

class UXSeqParticipant : Object
    {
    String* ident;
    i32 w;
    i32 h;
    i32 x;          // the header box's top-left
    i32 y;
    i32 lifeX;      // the lifeline
    i32 lifeTop;
    i32 lifeBottom;
    }
class UXSeqMessage : Object
    {
    String* ident;
    i32 from;
    i32 to;
    i32 labelW;
    i32 labelH;
    i32 y;          // the arrow's line (a self-message: its loop's top)
    UXGraphInts* points; // the arrow from its start to its head: x0, y0, x1, y1, … (a self-message: four points)
    i32 labelX;
    i32 labelY;
    }
class UXSeqActivation : Object
    {
    i32 participant;
    i32 first;      // the messages it spans
    i32 last;
    i32 depth;      // nested inside others on the same lifeline
    i32 x;
    i32 y;
    i32 w;
    i32 h;
    }
class UXSeqFragment : Object
    {
    String* ident;
    i32 first;
    i32 last;
    i32 labelW;
    i32 labelH;
    i32 x;
    i32 y;
    i32 w;
    i32 h;
    i32 labelX;
    i32 labelY;
    }

class UXSequenceLayout : Object
    {
    Array* participants;
    Array* messages;
    Array* activations;
    Array* fragments;
    i32 participantSep; // between two participants' header boxes
    i32 messageGap;     // between one message row and the next
    i32 labelPad;       // around a message's label along its arrow
    i32 loopW;          // a self-message's loop
    i32 loopH;
    i32 activationW;
    i32 fragmentPad;
    i32 headerGap;      // between the headers and the first row
    // out
    i32 width;
    i32 height;

    void init(void)
        {
        participants = new Array();
        messages = new Array();
        activations = new Array();
        fragments = new Array();
        participantSep = 24;
        messageGap = 12;
        labelPad = 8;
        loopW = 32;
        loopH = 20;
        activationW = 10;
        fragmentPad = 10;
        headerGap = 16;
        }

    i32 addParticipant(u8* ident, i32 w, i32 h)
        {
        UXSeqParticipant* p = new UXSeqParticipant();
        p.ident = String.withCString(ident != (u8*)0 ? ident : (u8*)"");
        p.w = w > 0 ? w : 1;
        p.h = h > 0 ? h : 1;
        participants.add(p);
        return (i32)participants.count() - 1;
        }
    i32 addMessage(u8* ident, i32 from, i32 to, i32 labelW, i32 labelH)
        {
        UXSeqMessage* m = new UXSeqMessage();
        m.ident = String.withCString(ident != (u8*)0 ? ident : (u8*)"");
        m.from = from;
        m.to = to;
        m.labelW = labelW > 0 ? labelW : 0;
        m.labelH = labelH > 0 ? labelH : 0;
        messages.add(m);
        return (i32)messages.count() - 1;
        }
    i32 addActivation(i32 participant, i32 first, i32 last)
        {
        UXSeqActivation* a = new UXSeqActivation();
        a.participant = participant;
        a.first = first < last ? first : last;
        a.last = first < last ? last : first;
        activations.add(a);
        return (i32)activations.count() - 1;
        }
    i32 addFragment(u8* ident, i32 first, i32 last, i32 labelW, i32 labelH)
        {
        UXSeqFragment* f = new UXSeqFragment();
        f.ident = String.withCString(ident != (u8*)0 ? ident : (u8*)"");
        f.first = first < last ? first : last;
        f.last = first < last ? last : first;
        f.labelW = labelW > 0 ? labelW : 0;
        f.labelH = labelH > 0 ? labelH : 0;
        fragments.add(f);
        return (i32)fragments.count() - 1;
        }
    UXSeqParticipant* participant(i32 i)
        {
        return (UXSeqParticipant* ?)participants.get((u32)i);
        }
    UXSeqMessage* message(i32 i)
        {
        return (UXSeqMessage* ?)messages.get((u32)i);
        }
    UXSeqActivation* activation(i32 i)
        {
        return (UXSeqActivation* ?)activations.get((u32)i);
        }
    UXSeqFragment* fragment(i32 i)
        {
        return (UXSeqFragment* ?)fragments.get((u32)i);
        }
    i32 participantCount(void)
        {
        return (i32)participants.count();
        }
    i32 messageCount(void)
        {
        return (i32)messages.count();
        }
    i32 activationCount(void)
        {
        return (i32)activations.count();
        }
    i32 fragmentCount(void)
        {
        return (i32)fragments.count();
        }
    bool validMessage(UXSeqMessage* m)
        {
        i32 n = self.participantCount();
        return m.from >= 0 && m.from < n && m.to >= 0 && m.to < n;
        }
    // How many fragments sit inside f (by message range), plus one: how far its box stands out.
    i32 fragmentLevels(i32 f)
        {
        UXSeqFragment* a = self.fragment(f);
        i32 best = 0;
        for (i32 g = 0; g < self.fragmentCount(); g = g + 1)
            {
            if (g == f)
                {
                continue;
                }
            UXSeqFragment* b = self.fragment(g);
            bool inside = a.first <= b.first && b.last <= a.last && (a.first < b.first || b.last < a.last || g > f);
            if (inside)
                {
                i32 d = self.fragmentLevels(g);
                if (d > best)
                    {
                    best = d;
                    }
                }
            }
        return best + 1;
        }
    // The participants a fragment's messages touch: [lo, hi] (lo > hi: none).
    void fragmentSpan(UXSeqFragment* f, i32* lo, i32* hi)
        {
        *lo = 2147483647;
        *hi = -1;
        for (i32 i = f.first; i <= f.last && i < self.messageCount(); i = i + 1)
            {
            UXSeqMessage* m = self.message(i);
            if (!self.validMessage(m))
                {
                continue;
                }
            i32 a = m.from < m.to ? m.from : m.to;
            i32 b = m.from < m.to ? m.to : m.from;
            if (a < *lo)
                {
                *lo = a;
                }
            if (b > *hi)
                {
                *hi = b;
                }
            }
        }
    // Activation depth at participant p for message i (how many bars cover it there).
    i32 activeDepth(i32 p, i32 i)
        {
        i32 d = 0;
        for (i32 k = 0; k < self.activationCount(); k = k + 1)
            {
            UXSeqActivation* a = self.activation(k);
            if (a.participant == p && a.first <= i && i <= a.last)
                {
                d = d + 1;
                }
            }
        return d;
        }

    void layout(void)
        {
        i32 np = self.participantCount();
        i32 nm = self.messageCount();
        // ---- x: each lifeline as far left as its neighbour, the messages' labels and the loops allow
        UXGraphInts* need = UXGraphInts.sized(np * np, 0); // need[a*np+b], a < b: least distance
        for (i32 j = 1; j < np; j = j + 1)
            {
            i32 d = (self.participant(j - 1).w + self.participant(j).w + 1) / 2 + participantSep;
            need.set((j - 1) * np + j, d);
            }
        for (i32 i = 0; i < nm; i = i + 1)
            {
            UXSeqMessage* m = self.message(i);
            if (!self.validMessage(m))
                {
                continue;
                }
            if (m.from == m.to)
                {
                if (m.from + 1 < np)
                    {
                    i32 k = m.from * np + m.from + 1;
                    i32 d = loopW + 4 + m.labelW + labelPad + activationW;
                    if (d > need.get(k))
                        {
                        need.set(k, d);
                        }
                    }
                continue;
                }
            i32 a = m.from < m.to ? m.from : m.to;
            i32 b = m.from < m.to ? m.to : m.from;
            i32 d = m.labelW + 2 * labelPad + activationW;
            if (d > need.get(a * np + b))
                {
                need.set(a * np + b, d);
                }
            }
        UXGraphInts* lx = UXGraphInts.sized(np, 0);
        for (i32 j = 0; j < np; j = j + 1)
            {
            i32 x = j == 0 ? (self.participant(0).w + 1) / 2 : 0;
            for (i32 a = 0; a < j; a = a + 1)
                {
                i32 c = lx.get(a) + need.get(a * np + j);
                if (need.get(a * np + j) > 0 && c > x)
                    {
                    x = c;
                    }
                }
            lx.set(j, x);
            }
        // fragments stand out around their lifelines; shift right if one would start left of 0
        i32 shiftX = 0;
        for (i32 f = 0; f < self.fragmentCount(); f = f + 1)
            {
            i32 lo;
            i32 hi;
            self.fragmentSpan(self.fragment(f), &lo, &hi);
            if (lo <= hi)
                {
                i32 left = lx.get(lo) - fragmentPad * self.fragmentLevels(f) - activationW;
                if (-left > shiftX)
                    {
                    shiftX = -left;
                    }
                }
            }
        // ---- y: headers, then a row per message, fragment headers and feet between
        i32 headerH = 0;
        for (i32 j = 0; j < np; j = j + 1)
            {
            if (self.participant(j).h > headerH)
                {
                headerH = self.participant(j).h;
                }
            }
        width = 0;
        height = 0;
        for (i32 j = 0; j < np; j = j + 1)
            {
            UXSeqParticipant* p = self.participant(j);
            p.lifeX = lx.get(j) + shiftX;
            p.x = p.lifeX - p.w / 2;
            p.y = headerH - p.h; // headers sit on a common baseline
            p.lifeTop = headerH;
            self.grow(p.x + p.w, p.y + p.h);
            }
        UXGraphInts* fTop = UXGraphInts.sized(self.fragmentCount(), 0);
        i32 y = headerH + headerGap;
        for (i32 i = 0; i < nm; i = i + 1)
            {
            // fragments starting here, outermost first: longer range first, then the earlier added
            for (i32 pass = 0; pass < self.fragmentCount(); pass = pass + 1)
                {
                i32 pick = -1;
                for (i32 f = 0; f < self.fragmentCount(); f = f + 1)
                    {
                    UXSeqFragment* q = self.fragment(f);
                    if (q.first != i || fTop.get(f) != 0)
                        {
                        continue;
                        }
                    if (pick < 0 || q.last > self.fragment(pick).last)
                        {
                        pick = f;
                        }
                    }
                if (pick < 0)
                    {
                    break;
                    }
                UXSeqFragment* q = self.fragment(pick);
                fTop.set(pick, y + 1); // +1: 0 means "not started"
                y = y + q.labelH + fragmentPad;
                }
            UXSeqMessage* m = self.message(i);
            y = y + m.labelH + 4;
            m.y = y;
            UXGraphInts* pts = new UXGraphInts();
            if (self.validMessage(m))
                {
                i32 x0 = self.participant(m.from).lifeX;
                i32 x1 = self.participant(m.to).lifeX;
                if (m.from == m.to)
                    {
                    i32 xs = x0 + activationW / 2 * self.activeDepth(m.from, i);
                    pts.add(xs);
                    pts.add(y);
                    pts.add(x0 + loopW);
                    pts.add(y);
                    pts.add(x0 + loopW);
                    pts.add(y + loopH);
                    pts.add(xs);
                    pts.add(y + loopH);
                    m.labelX = x0 + loopW + 4;
                    m.labelY = y - m.labelH - 4;
                    self.grow(x0 + loopW, y + loopH);
                    y = y + loopH;
                    }
                else
                    {
                    // The arrow starts and ends at the edge of the bars on an active lifeline.  Bar k
                    // (0 = outermost) spans lifeline - w/2 + k*w/2 … lifeline + w/2 + k*w/2, so the
                    // right edge of d bars is lifeline + d*w/2 and their left edge lifeline - w/2.
                    i32 sa = self.activeDepth(m.from, i);
                    i32 ta = self.activeDepth(m.to, i);
                    i32 hw = activationW / 2;
                    i32 xa = x0;
                    i32 xb = x1;
                    if (x1 > x0)
                        {
                        xa = sa > 0 ? x0 + sa * hw : x0;
                        xb = ta > 0 ? x1 - hw : x1;
                        }
                    else
                        {
                        xa = sa > 0 ? x0 - hw : x0;
                        xb = ta > 0 ? x1 + ta * hw : x1;
                        }
                    pts.add(xa);
                    pts.add(y);
                    pts.add(xb);
                    pts.add(y);
                    m.labelX = (x0 + x1) / 2 - m.labelW / 2;
                    m.labelY = y - m.labelH - 4;
                    }
                self.grow(m.labelX + m.labelW, m.labelY + m.labelH);
                }
            m.points = pts;
            y = y + messageGap;
            // fragments ending here, innermost first: shorter range first
            for (i32 pass = 0; pass < self.fragmentCount(); pass = pass + 1)
                {
                i32 pick = -1;
                for (i32 f = 0; f < self.fragmentCount(); f = f + 1)
                    {
                    UXSeqFragment* q = self.fragment(f);
                    if (q.last != i || fTop.get(f) <= 0)
                        {
                        continue;
                        }
                    if (pick < 0 || q.first > self.fragment(pick).first)
                        {
                        pick = f;
                        }
                    }
                if (pick < 0)
                    {
                    break;
                    }
                UXSeqFragment* q = self.fragment(pick);
                i32 top = fTop.get(pick) - 1;
                fTop.set(pick, -1); // closed
                i32 lo;
                i32 hi;
                self.fragmentSpan(q, &lo, &hi);
                i32 lev = self.fragmentLevels(pick);
                i32 x0 = lo <= hi ? self.participant(lo).lifeX : shiftX;
                i32 x1 = lo <= hi ? self.participant(hi).lifeX : shiftX;
                // room for a self-loop on the rightmost lifeline inside
                for (i32 k = q.first; k <= q.last && k < nm; k = k + 1)
                    {
                    UXSeqMessage* s = self.message(k);
                    if (self.validMessage(s) && s.from == s.to && s.from == hi)
                        {
                        i32 r = loopW + 4 + s.labelW;
                        if (x0 + r > x1 && hi == lo)
                            {
                            x1 = x0 + r;
                            }
                        else if (self.participant(hi).lifeX + r > x1)
                            {
                            x1 = self.participant(hi).lifeX + r;
                            }
                        }
                    }
                q.x = x0 - fragmentPad * lev - activationW;
                q.y = top;
                i32 right = x1 + fragmentPad * lev + activationW;
                if (right - q.x < q.labelW + 2 * fragmentPad)
                    {
                    right = q.x + q.labelW + 2 * fragmentPad;
                    }
                q.w = right - q.x;
                y = y + fragmentPad / 2;
                q.h = y - top;
                q.labelX = q.x + fragmentPad / 2;
                q.labelY = q.y + fragmentPad / 2;
                self.grow(q.x + q.w, q.y + q.h);
                }
            }
        // a fragment whose range runs past the last message closes at the end
        for (i32 f = 0; f < self.fragmentCount(); f = f + 1)
            {
            if (fTop.get(f) > 0)
                {
                UXSeqFragment* q = self.fragment(f);
                q.x = shiftX;
                q.y = fTop.get(f) - 1;
                q.w = q.labelW + 2 * fragmentPad;
                q.h = y - q.y;
                q.labelX = q.x + fragmentPad / 2;
                q.labelY = q.y + fragmentPad / 2;
                self.grow(q.x + q.w, q.y + q.h);
                }
            }
        // activation bars
        for (i32 k = 0; k < self.activationCount(); k = k + 1)
            {
            UXSeqActivation* a = self.activation(k);
            if (a.participant < 0 || a.participant >= np || a.first < 0 || a.last >= nm)
                {
                a.w = 0;
                a.h = 0;
                continue;
                }
            i32 d = 0;
            for (i32 q = 0; q < self.activationCount(); q = q + 1)
                {
                UXSeqActivation* b = self.activation(q);
                bool outer = b.participant == a.participant && b.first <= a.first && a.last <= b.last
                             && (b.first < a.first || a.last < b.last || q < k);
                if (q != k && outer)
                    {
                    d = d + 1;
                    }
                }
            a.depth = d;
            UXSeqMessage* first = self.message(a.first);
            UXSeqMessage* last = self.message(a.last);
            i32 lxv = self.participant(a.participant).lifeX;
            a.x = lxv - activationW / 2 + d * activationW / 2;
            a.w = activationW;
            a.y = first.y;
            i32 bottom = last.y + (self.validMessage(last) && last.from == last.to ? loopH : 0);
            a.h = bottom - a.y;
            if (a.h < 8)
                {
                a.h = 8;
                }
            self.grow(a.x + a.w, a.y + a.h);
            }
        height = y > height ? y : height;
        for (i32 j = 0; j < np; j = j + 1)
            {
            self.participant(j).lifeBottom = height;
            }
        }
    void grow(i32 x, i32 y)
        {
        if (x > width)
            {
            width = x;
            }
        if (y > height)
            {
            height = y;
            }
        }
    }

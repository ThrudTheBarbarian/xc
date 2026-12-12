// test_diagram.xc — UXDiagram's arithmetic, headless and exact: text fitted to boxes, arrowhead
// geometry, hit testing on every outline and along routes, a diagram built from a UXGraphLayout and
// from a UXSequenceLayout, and the SVG it writes.  (UXDiagramView, which needs a window: test_diagram_view.)
// The words are measured with UXDiagram's fixed estimate (no driver), so every target agrees.
#import <Stdio.xc>
#import "UXDiagram.xc"

i32 gFails;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool has(String* s, u8* part)
    {
    u8* h = s.cString();
    i32 n = 0;
    while (part[n] != (u8)0)
        {
        n = n + 1;
        }
    for (i32 i = 0; h[i] != (u8)0; i = i + 1)
        {
        i32 k = 0;
        while (k < n && h[i + k] == part[k])
            {
            k = k + 1;
            }
        if (k == n)
            {
            return true;
            }
        }
    return false;
    }
bool eqs(String* s, u8* want)
    {
    return s.equals(String.withCString(want));
    }

void testText(void)
    {
    UXDiagram* d = new UXDiagram();
    // the estimate: 0.55 em a character
    ck(d.textWidth((u8*)"abcd", 10) == 22, "the fixed estimate: four characters at 10 are 22 wide");
    ck(d.textWidth((u8*)"été", 10) == 17, "...counting characters, not bytes");
    UXDiagramFit* f = d.fitText(String.withCString((u8*)"Kiln two"), 200, 40, 13, 8);
    ck(f.size == 13 && f.count() == 1 && eqs(f.line(0), (u8*)"Kiln two") && !f.truncated, "short words: one line at the largest size");
    f = d.fitText(String.withCString((u8*)"reduce the raw meal feed rate"), 60, 100, 13, 8);
    ck(f.size == 13 && f.count() >= 3 && !f.truncated, "longer words wrap at the largest size when the lines fit");
    bool allFit = true;
    for (i32 i = 0; i < f.count(); i = i + 1)
        {
        allFit = allFit && d.textWidth(f.line(i).cString(), f.size) <= 60;
        }
    ck(allFit, "...and every line fits the width");
    f = d.fitText(String.withCString((u8*)"reduce the raw meal feed rate"), 60, 34, 13, 8);
    ck(f.size < 13 && f.size >= 8 && !f.truncated && f.count() * f.lineHeight <= 34, "too tall: it shrinks until the lines fit");
    f = d.fitText(String.withCString((u8*)"one two three four five six seven eight nine ten"), 40, 10, 13, 8);
    ck(f.truncated && f.size == 8 && f.count() == 1 && has(f.line(f.count() - 1), (u8*)"…"), "still too much at the smallest: cut short with an ellipsis");
    ck(d.textWidth(f.line(0).cString(), 8) <= 40, "...and the cut line fits");
    f = d.fitText(String.withCString((u8*)"Supercalifragilistic"), 30, 40, 10, 8);
    ck(f.truncated && has(f.line(0), (u8*)"…") && d.textWidth(f.line(0).cString(), 8) <= 30, "a word wider than the box at the smallest size: cut, with an ellipsis");
    f = d.fitText(String.withCString((u8*)"first\nsecond"), 200, 60, 12, 8);
    ck(f.count() == 2 && eqs(f.line(1), (u8*)"second"), "a newline breaks the line");
    // a shape sized for its words, and the words fitting back into it
    UXDiagramShape* s = d.addShape((u8*)"s1", UX_DIAGRAM_RECT, 0, 0, 0, 0, (u8*)"Notify shift supervisor");
    d.sizeForText(s, 100);
    UXDiagramFit* back = d.fitShape(s);
    ck(back.size == s.fontSize && !back.truncated && s.w <= 100, "sizeForText: the words fit their own box at full size, within the width asked");
    UXDiagramShape* dm = d.addShape((u8*)"s2", UX_DIAGRAM_DIAMOND, 0, 0, 0, 0, (u8*)"Alarm?");
    d.sizeForText(dm, 160);
    UXDiagramFit* df = d.fitShape(dm);
    ck(df.size == dm.fontSize && !df.truncated, "...a diamond is sized so its words fit its middle");
    }

void testHeads(void)
    {
    // a filled head pointing right at (100, 50), 10 long
    UXGraphInts* h = UXDiagram.arrowHead(UX_DIAGRAM_HEAD_FILLED, 100, 50, 0, 50, 10);
    ck(h.n == 6 && h.get(2) == 100 && h.get(3) == 50 && h.get(0) == 90 && h.get(4) == 90 && h.get(1) == 55 && h.get(5) == 45,
       "a filled head: tip at the end, base 10 back, 10 across, square to the line");
    h = UXDiagram.arrowHead(UX_DIAGRAM_HEAD_FILLED, 50, 100, 50, 0, 10);
    ck(h.get(0) == 45 && h.get(1) == 90 && h.get(4) == 55 && h.get(5) == 90, "...pointing down: the base above the tip");
    h = UXDiagram.arrowHead(UX_DIAGRAM_HEAD_DIAMOND, 100, 50, 0, 50, 10);
    ck(h.n == 8 && h.get(0) == 100 && h.get(4) == 90 && h.get(5) == 50 && h.get(2) == 95 && h.get(3) == 53,
       "a diamond: tip, the sides at half its length, the back point");
    h = UXDiagram.arrowHead(UX_DIAGRAM_HEAD_CIRCLE, 100, 50, 0, 50, 10);
    ck(h.get(0) == 97 && h.get(1) == 50 && h.get(2) == 4, "a circle: its centre back from the tip by its radius");
    ck(UXDiagram.arrowHead(UX_DIAGRAM_HEAD_NONE, 100, 50, 0, 50, 10).n == 0, "no head: nothing");
    // the line stops under a filled head
    UXDiagram* d = new UXDiagram();
    UXDiagramConnector* c = d.addConnector((u8*)"c", (u8*)"", (u8*)"");
    c.points.add(0); c.points.add(0); c.points.add(100); c.points.add(0);
    UXGraphInts* t = d.trimmedRoute(c);
    ck(t.get(2) == 100 - UXDiagram.headBack(UX_DIAGRAM_HEAD_FILLED, UXDiagram.headLength(1)) && t.get(0) == 0, "the route is pulled back under a filled head, not at its open end");
    c.headEnd = UX_DIAGRAM_HEAD_OPEN;
    ck(d.trimmedRoute(c).get(2) == 100, "...an open head lets the line run to the tip");
    }

void testHits(void)
    {
    UXDiagram* d = new UXDiagram();
    d.addShape((u8*)"rect", UX_DIAGRAM_RECT, 0, 0, 100, 50, (u8*)"");
    d.addShape((u8*)"oval", UX_DIAGRAM_ELLIPSE, 200, 0, 100, 50, (u8*)"");
    d.addShape((u8*)"gem", UX_DIAGRAM_DIAMOND, 400, 0, 100, 50, (u8*)"");
    d.addShape((u8*)"para", UX_DIAGRAM_PARALLELOGRAM, 600, 0, 100, 40, (u8*)"");
    UXDiagramConnector* c = d.addConnector((u8*)"line", (u8*)"rect", (u8*)"oval");
    c.points.add(0); c.points.add(200); c.points.add(300); c.points.add(200);
    ck(eqs(d.idAt(50, 25, 3), (u8*)"rect") && eqs(d.idAt(0, 0, 3), (u8*)"rect"), "a rectangle: its inside and its corner");
    ck(eqs(d.idAt(250, 25, 3), (u8*)"oval") && d.idAt(203, 3, 3) == (String*)0, "an ellipse: its centre, but not its box's corner");
    ck(eqs(d.idAt(450, 25, 3), (u8*)"gem") && d.idAt(405, 5, 3) == (String*)0 && eqs(d.idAt(425, 25, 3), (u8*)"gem"),
       "a diamond: its middle and inside its edges, not its box's corner");
    ck(eqs(d.idAt(650, 20, 3), (u8*)"para") && d.idAt(601, 1, 3) == (String*)0 && eqs(d.idAt(611, 1, 3), (u8*)"para"),
       "a parallelogram: the slant decides (its top-left corner is 10 in)");
    ck(eqs(d.idAt(150, 202, 3), (u8*)"line") && d.idAt(150, 206, 3) == (String*)0, "a connector: hit within the tolerance, not beyond it");
    // a curve is hit along the curve, not its control polygon
    UXDiagramConnector* cv = d.addConnector((u8*)"arc", (u8*)"", (u8*)"");
    cv.route = UX_DIAGRAM_CURVED;
    cv.points.add(0); cv.points.add(400); cv.points.add(0); cv.points.add(300); cv.points.add(300); cv.points.add(300); cv.points.add(300); cv.points.add(400);
    ck(eqs(d.idAt(150, 325, 3), (u8*)"arc") && d.idAt(150, 300, 3) == (String*)0, "a curve: hit on the curve (its top is at 325), not on its control points");
    // shapes over connectors
    UXDiagramConnector* under = d.addConnector((u8*)"under", (u8*)"", (u8*)"");
    under.points.add(0); under.points.add(25); under.points.add(100); under.points.add(25);
    ck(eqs(d.idAt(50, 25, 3), (u8*)"rect"), "a shape is on top of a connector through it");
    // a frame is hit on its outline and its tab, not in its middle
    d.addShape((u8*)"frame", UX_DIAGRAM_FRAME, 0, 500, 300, 200, (u8*)"loop");
    ck(eqs(d.idAt(0, 600, 3), (u8*)"frame") && eqs(d.idAt(5, 505, 3), (u8*)"frame") && d.idAt(150, 600, 3) == (String*)0,
       "a frame: its edge and its tab, not its middle (what is inside it can be picked)");
    }

void testGraph(void)
    {
    UXDiagram* d = new UXDiagram();
    d.addShape((u8*)"silo", UX_DIAGRAM_CYLINDER, 0, 0, 0, 0, (u8*)"Silo A");
    d.addShape((u8*)"mill", UX_DIAGRAM_RECT, 0, 0, 0, 0, (u8*)"Raw mill");
    d.addShape((u8*)"kiln", UX_DIAGRAM_ROUNDED, 0, 0, 0, 0, (u8*)"Kiln 2");
    d.addShape((u8*)"hot", UX_DIAGRAM_DIAMOND, 0, 0, 0, 0, (u8*)"Too hot?");
    d.addConnector((u8*)"f1", (u8*)"silo", (u8*)"mill");
    d.addConnector((u8*)"f2", (u8*)"mill", (u8*)"kiln");
    UXDiagramConnector* q = d.addConnector((u8*)"f3", (u8*)"kiln", (u8*)"hot");
    q.label = String.withCString((u8*)"temperature");
    d.sizeShapesForText(140);
    UXGraphLayout* L = d.layoutAsGraph(UX_GRAPH_TOP_DOWN, UX_DIAGRAM_CURVED);
    UXDiagramShape* silo = d.shape((u8*)"silo");
    UXDiagramShape* mill = d.shape((u8*)"mill");
    UXDiagramShape* kiln = d.shape((u8*)"kiln");
    ck(silo.y < mill.y && mill.y < kiln.y && L.crossings == 0, "laid out as a graph: a chain goes down, no crossings");
    UXDiagramConnector* c = d.connector((u8*)"f1");
    i32 n = c.points.n / 2;
    ck(c.route == UX_DIAGRAM_CURVED && (n - 1) % 3 == 0 && n >= 4, "a curved route: a Bézier spline from the layout (3k+1 points)");
    ck(c.points.get(1) == silo.y + silo.h && c.points.get(n * 2 - 1) == mill.y, "...starting on the silo's bottom, ending on the mill's top");
    ck(d.connector((u8*)"f3").labelX >= 0, "a labelled edge keeps the layout's label place");
    d.layoutAsGraph(UX_GRAPH_LEFT_RIGHT, UX_DIAGRAM_ORTHO);
    UXDiagramConnector* o = d.connector((u8*)"f2");
    bool ortho = true;
    for (i32 k = 1; k < o.points.n / 2; k = k + 1)
        {
        ortho = ortho && (o.points.get(k * 2) == o.points.get(k * 2 - 2) || o.points.get(k * 2 + 1) == o.points.get(k * 2 - 1));
        }
    ck(d.shape((u8*)"silo").x < d.shape((u8*)"mill").x && ortho, "left to right, orthogonal: across, and every leg horizontal or vertical");
    // straight between two shapes' outlines
    UXDiagram* e = new UXDiagram();
    e.addShape((u8*)"a", UX_DIAGRAM_RECT, 0, 0, 40, 20, (u8*)"");
    e.addShape((u8*)"b", UX_DIAGRAM_ELLIPSE, 200, 0, 40, 20, (u8*)"");
    UXDiagramConnector* s = e.addConnector((u8*)"ab", (u8*)"a", (u8*)"b");
    e.connectStraight(s);
    ck(s.points.get(0) == 40 && s.points.get(1) == 10 && s.points.get(2) == 200 && s.points.get(3) == 10, "straight: from the rectangle's right side to the ellipse's left point");
    }

void testSequence(void)
    {
    UXSequenceLayout* S = new UXSequenceLayout();
    i32 op = S.addParticipant((u8*)"operator", 80, 30);
    i32 ctl = S.addParticipant((u8*)"controller", 90, 30);
    i32 m0 = S.addMessage((u8*)"start kiln", op, ctl, 70, 14);
    S.addMessage((u8*)"self test", ctl, ctl, 60, 14);
    i32 m2 = S.addMessage((u8*)"ready", ctl, op, 40, 14);
    S.addActivation(ctl, m0, m2);
    S.addFragment((u8*)"loop", m0, m2, 30, 14);
    S.layout();
    UXDiagram* d = UXDiagram.fromSequenceLayout(S);
    ck(d.shape((u8*)"operator") != (UXDiagramShape*)0 && d.connector((u8*)"operator#life") != (UXDiagramConnector*)0, "a participant: its box and its lifeline");
    UXDiagramConnector* life = d.connector((u8*)"controller#life");
    ck(life.dashOn > 0 && life.headEnd == UX_DIAGRAM_HEAD_NONE && life.points.get(0) == life.points.get(2), "...the lifeline dashed, straight down, no head");
    UXDiagramConnector* m = d.connector((u8*)"start kiln");
    ck(m != (UXDiagramConnector*)0 && m.headEnd == UX_DIAGRAM_HEAD_FILLED && eqs(m.label, (u8*)"start kiln"), "a message: an arrow labelled with its id");
    ck(d.connector((u8*)"self test").points.n == 8, "a self-message: its loop (four points)");
    ck(d.shape((u8*)"loop").kind == UX_DIAGRAM_FRAME && d.shape((u8*)"controller#act0") != (UXDiagramShape*)0, "a fragment as a frame, an activation as a bar");
    ck(d.setText((u8*)"operator", (u8*)"Shift operator") && eqs(d.shape((u8*)"operator").text, (u8*)"Shift operator"), "setText renames by id");
    }

void testSVG(void)
    {
    UXDiagram* d = new UXDiagram();
    d.addShape((u8*)"k", UX_DIAGRAM_ROUNDED, 10, 10, 120, 40, (u8*)"Kiln <2> & \"hot\"");
    d.addShape((u8*)"s", UX_DIAGRAM_CYLINDER, 200, 10, 80, 60, (u8*)"Silo A");
    UXDiagramConnector* c = d.addConnector((u8*)"feed", (u8*)"s", (u8*)"k");
    d.connectStraight(c);
    c.label = String.withCString((u8*)"feed");
    c.dashOn = 4;
    String* svg = d.toSVG();
    ck(has(svg, (u8*)"<svg xmlns=\"http://www.w3.org/2000/svg\"") && has(svg, (u8*)"</svg>"), "SVG: a document");
    ck(has(svg, (u8*)"Kiln &lt;2&gt; &amp; &quot;hot&quot;") && has(svg, (u8*)">Silo A</text>") && has(svg, (u8*)">feed</text>"),
       "...the words as text, escaped");
    ck(has(svg, (u8*)"<g id=\"k\">") && has(svg, (u8*)"<g id=\"feed\">"), "...every element under its id");
    ck(has(svg, (u8*)"rx=\"8\"") && has(svg, (u8*)"stroke-dasharray=\"4 4\"") && has(svg, (u8*)"<polygon points="), "...a rounded corner, a dash, a filled head");
    ck(has(svg, (u8*)"Helvetica Neue"), "...in fonts that print as themselves");
    }

// Every line of a diagram's SVG as a DUMP line: run_diagram.sh compares them byte for byte across
// targets (positions, routes, heads, fitted words).
void dump(UXDiagram* d)
    {
    String* svg = d.toSVG();
    u8* p = svg.cString();
    u32 n = svg.byteLength();
    u32 start = (u32)0;
    for (u32 i = (u32)0; i <= n; i = i + (u32)1)
        {
        if (i == n || p[i] == (u8)10)
            {
            if (i > start)
                {
                Stdio.printf("DUMP %s\n", String.withBytes(p + start, i - start).cString());
                }
            start = i + (u32)1;
            }
        }
    }
void dumps(void)
    {
    UXDiagram* d = new UXDiagram();
    d.addShape((u8*)"start", UX_DIAGRAM_ELLIPSE, 0, 0, 0, 0, (u8*)"Start of the shift");
    d.addShape((u8*)"check", UX_DIAGRAM_DIAMOND, 0, 0, 0, 0, (u8*)"Kiln above 1450 \u00b0C?");
    d.addShape((u8*)"cool", UX_DIAGRAM_PARALLELOGRAM, 0, 0, 0, 0, (u8*)"Reduce the feed rate");
    d.addShape((u8*)"log", UX_DIAGRAM_NOTE, 0, 0, 0, 0, (u8*)"Write it in the log");
    d.addShape((u8*)"store", UX_DIAGRAM_CYLINDER, 0, 0, 0, 0, (u8*)"Readings");
    d.addConnector((u8*)"e1", (u8*)"start", (u8*)"check");
    UXDiagramConnector* y = d.addConnector((u8*)"e2", (u8*)"check", (u8*)"cool");
    y.label = String.withCString((u8*)"yes");
    UXDiagramConnector* n = d.addConnector((u8*)"e3", (u8*)"check", (u8*)"log");
    n.label = String.withCString((u8*)"no");
    n.headEnd = UX_DIAGRAM_HEAD_OPEN;
    UXDiagramConnector* w = d.addConnector((u8*)"e4", (u8*)"cool", (u8*)"store");
    w.headStart = UX_DIAGRAM_HEAD_DIAMOND;
    w.headEnd = UX_DIAGRAM_HEAD_CIRCLE;
    d.addConnector((u8*)"e5", (u8*)"log", (u8*)"store");
    d.addConnector((u8*)"e6", (u8*)"store", (u8*)"check");
    d.sizeShapesForText(120);
    d.layoutAsGraph(UX_GRAPH_TOP_DOWN, UX_DIAGRAM_CURVED);
    dump(d);
    d.layoutAsGraph(UX_GRAPH_LEFT_RIGHT, UX_DIAGRAM_ORTHO);
    dump(d);
    UXSequenceLayout* S = new UXSequenceLayout();
    i32 a = S.addParticipant((u8*)"operator", 80, 30);
    i32 b = S.addParticipant((u8*)"controller", 90, 30);
    i32 m0 = S.addMessage((u8*)"start", a, b, 40, 14);
    S.addMessage((u8*)"check", b, b, 40, 14);
    i32 m2 = S.addMessage((u8*)"ready", b, a, 40, 14);
    S.addActivation(b, m0, m2);
    S.addFragment((u8*)"loop", m0, m2, 30, 14);
    S.layout();
    dump(UXDiagram.fromSequenceLayout(S));
    }
void main(void)
    {
    gFails = 0;
    testText();
    testHeads();
    testHits();
    testGraph();
    testSequence();
    testSVG();
    dumps();
    Stdio.printf(gFails == 0 ? "PASS: UXDiagram -- text fitting, heads, hits, layouts, SVG\n" : "FAIL: %d check(s)\n", gFails);
    }

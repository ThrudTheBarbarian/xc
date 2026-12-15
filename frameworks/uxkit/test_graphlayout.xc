// test_graphlayout.xc — UXGraphLayout (layered) and UXSequenceLayout, headless: exact results on
// small graphs with known optimal crossing counts, every route ending on its nodes' boundaries, no
// overlapping nodes, cycles and self-loops, labels, left-to-right, clusters, a 200-node graph within a
// time budget, and a sequence diagram.  Every result is also printed as DUMP lines, which
// run_graphlayout.sh compares byte for byte across targets.
#import <Stdio.xc>
#import "MonotonicClock.xc"
#import "UXGraphLayout.xc"
#import "UXSequenceLayout.xc"

i32 gFails;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }

void dumpInts(u8* tag, UXGraphInts* p)
    {
    Stdio.printf(" %s", tag);
    for (i32 i = 0; p != (UXGraphInts*)0 && i < p.n; i = i + 1)
        {
        Stdio.printf(" %d", p.get(i));
        }
    }
void dump(u8* name, UXGraphLayout* g)
    {
    Stdio.printf("DUMP %s %dx%d crossings %d ranks %d\n", name, g.width, g.height, g.crossings, g.rankCount);
    for (i32 i = 0; i < g.nodeCount(); i = i + 1)
        {
        UXGraphNode* n = g.node(i);
        Stdio.printf("DUMP %s n%d %d,%d %dx%d r%d o%d\n", name, i, n.x, n.y, n.w, n.h, n.rank, n.order);
        }
    for (i32 e = 0; e < g.edgeCount(); e = e + 1)
        {
        UXGraphEdge* r = g.edge(e);
        Stdio.printf("DUMP %s e%d rev%d label %d,%d", name, e, r.reversed ? 1 : 0, r.labelX, r.labelY);
        dumpInts((u8*)"p", r.points);
        dumpInts((u8*)"o", r.ortho);
        dumpInts((u8*)"c", r.curve);
        Stdio.printf("\n");
        }
    for (i32 c = 0; c < g.clusterCount(); c = c + 1)
        {
        UXGraphCluster* k = g.cluster(c);
        Stdio.printf("DUMP %s c%d %d,%d %dx%d\n", name, c, k.x, k.y, k.w, k.h);
        }
    }

// Is (x, y) on the boundary of the rect?
bool onBoundary(i32 x, i32 y, i32 rx, i32 ry, i32 rw, i32 rh)
    {
    bool inX = x >= rx && x <= rx + rw;
    bool inY = y >= ry && y <= ry + rh;
    return (inX && (y == ry || y == ry + rh)) || (inY && (x == rx || x == rx + rw));
    }
// Every route of every edge starts on its source's boundary and ends on its target's.
bool endsOnBoundaries(UXGraphLayout* g)
    {
    for (i32 e = 0; e < g.edgeCount(); e = e + 1)
        {
        UXGraphEdge* r = g.edge(e);
        UXGraphNode* a = g.node(r.from);
        UXGraphNode* b = g.node(r.to);
        for (i32 q = 0; q < 3; q = q + 1)
            {
            UXGraphInts* p = q == 0 ? r.points : (q == 1 ? r.ortho : r.curve);
            if (p.n < 4)
                {
                Stdio.printf("    edge %d route %d has %d coordinates\n", e, q, p.n);
                return false;
                }
            if (!onBoundary(p.get(0), p.get(1), a.x, a.y, a.w, a.h) || !onBoundary(p.get(p.n - 2), p.get(p.n - 1), b.x, b.y, b.w, b.h))
                {
                Stdio.printf("    edge %d route %d: %d,%d … %d,%d\n", e, q, p.get(0), p.get(1), p.get(p.n - 2), p.get(p.n - 1));
                return false;
                }
            }
        }
    return true;
    }
// Ortho routes only go across or down/up.
bool orthogonal(UXGraphLayout* g)
    {
    for (i32 e = 0; e < g.edgeCount(); e = e + 1)
        {
        UXGraphInts* p = g.edge(e).ortho;
        for (i32 i = 2; i + 1 < p.n; i = i + 2)
            {
            if (p.get(i) != p.get(i - 2) && p.get(i + 1) != p.get(i - 1))
                {
                return false;
                }
            }
        }
    return true;
    }
bool noOverlaps(UXGraphLayout* g)
    {
    for (i32 i = 0; i < g.nodeCount(); i = i + 1)
        {
        UXGraphNode* a = g.node(i);
        for (i32 j = i + 1; j < g.nodeCount(); j = j + 1)
            {
            UXGraphNode* b = g.node(j);
            if (a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h)
                {
                Stdio.printf("    nodes %d and %d overlap\n", i, j);
                return false;
                }
            }
        }
    return true;
    }
bool inBounds(UXGraphLayout* g)
    {
    for (i32 i = 0; i < g.nodeCount(); i = i + 1)
        {
        UXGraphNode* a = g.node(i);
        if (a.x < 0 || a.y < 0 || a.x + a.w > g.width || a.y + a.h > g.height)
            {
            return false;
            }
        }
    return true;
    }
// Whether a route's waypoints (its points between the two ends) lie on one straight line, to a
// unit: a long edge whose dummies wander off their line is drawn as an S.
bool waypointsInLine(UXGraphInts* p)
    {
    i32 k = p.n / 2;
    if (k < 5)
        {
        return true; // two waypoints or fewer are always in line
        }
    i32 x0 = p.get(2);
    i32 y0 = p.get(3);
    i32 x1 = p.get(2 * (k - 2));
    i32 y1 = p.get(2 * (k - 2) + 1);
    for (i32 i = 2; i < k - 2; i = i + 1)
        {
        i64 cross = (i64)(x1 - x0) * (i64)(p.get(2 * i + 1) - y0) - (i64)(y1 - y0) * (i64)(p.get(2 * i) - x0);
        i64 span = (i64)(y1 - y0) > (i64)0 ? (i64)(y1 - y0) : (i64)1;
        i64 off = cross < (i64)0 ? -cross : cross;
        if (off > span)
            {
            return false;
            }
        }
    return true;
    }
// Steps along a route: places where consecutive waypoints change x (fewer is straighter).
i32 jogs(UXGraphLayout* g)
    {
    i32 n = 0;
    for (i32 e = 0; e < g.edgeCount(); e = e + 1)
        {
        UXGraphInts* p = g.edge(e).points;
        if (p == (UXGraphInts*)0)
            {
            continue;
            }
        for (i32 i = 2; i + 3 < p.n; i = i + 2)
            {
            if (p.get(i) != p.get(i + 2))
                {
                n = n + 1;
                }
            }
        }
    return n;
    }
// Long edges (three waypoints or more) whose waypoints wander off one line: drawn as an S.
i32 sCurves(UXGraphLayout* g)
    {
    i32 n = 0;
    for (i32 e = 0; e < g.edgeCount(); e = e + 1)
        {
        UXGraphInts* p = g.edge(e).points;
        if (p != (UXGraphInts*)0 && !waypointsInLine(p))
            {
            n = n + 1;
            }
        }
    return n;
    }
UXGraphLayout* grid(i32 n, i32 w, i32 h)
    {
    UXGraphLayout* g = new UXGraphLayout();
    for (i32 i = 0; i < n; i = i + 1)
        {
        g.addNode((u8*)"n", w, h);
        }
    return g;
    }

void testChain(void)
    {
    UXGraphLayout* g = grid(3, 60, 30);
    g.addEdge((u8*)"ab", 0, 1);
    g.addEdge((u8*)"bc", 1, 2);
    g.layout();
    ck(g.node(0).rank == 0 && g.node(1).rank == 1 && g.node(2).rank == 2, "a chain: one rank each");
    ck(g.node(0).x == g.node(1).x && g.node(1).x == g.node(2).x, "...one above the other");
    ck(g.node(1).y == g.node(0).y + 30 + g.rankSep, "...rankSep apart");
    ck(g.crossings == 0 && endsOnBoundaries(g) && orthogonal(g), "...no crossings; routes end on the boundaries, ortho routes are orthogonal");
    ck(g.width == 60 && g.height == 30 * 3 + 2 * g.rankSep, "...and the bounds are the column");
    dump((u8*)"chain", g);
    }
void testKnownCrossings(void)
    {
    // K2,2 in two ranks: one crossing whatever the order
    UXGraphLayout* k22 = grid(4, 40, 20);
    k22.addEdge((u8*)"", 0, 2);
    k22.addEdge((u8*)"", 0, 3);
    k22.addEdge((u8*)"", 1, 2);
    k22.addEdge((u8*)"", 1, 3);
    k22.layout();
    ck(k22.crossings == 1, "K2,2: one crossing, its least");
    // K3,3: nine
    UXGraphLayout* k33 = grid(6, 40, 20);
    for (i32 a = 0; a < 3; a = a + 1)
        {
        for (i32 b = 3; b < 6; b = b + 1)
            {
            k33.addEdge((u8*)"", a, b);
            }
        }
    k33.layout();
    ck(k33.crossings == 9, "K3,3: nine crossings, its least");
    // a binary tree of depth 4, edges added breadth-last so the start is shuffled: none
    UXGraphLayout* t = grid(15, 30, 20);
    for (i32 i = 14; i >= 1; i = i - 1)
        {
        t.addEdge((u8*)"", (i - 1) / 2, i);
        }
    t.layout();
    ck(t.crossings == 0 && noOverlaps(t) && endsOnBoundaries(t), "a binary tree: no crossings, no overlaps");
    ck(t.node(0).rank == 0 && t.node(1).rank == 1 && t.node(14).rank == 3, "...ranks by depth");
    // a planar layered grid: each node to the one below and the one below-right, given crosswise
    UXGraphLayout* p = grid(12, 30, 20);
    for (i32 r = 0; r < 3; r = r + 1)
        {
        for (i32 c = 3; c >= 0; c = c - 1)
            {
            i32 v = r * 4 + c;
            p.addEdge((u8*)"", v, v + 4);
            if (c < 3)
                {
                p.addEdge((u8*)"", v, v + 5);
                }
            }
        }
    // the same nodes, given in a scrambled order of edges: still drawable without crossings
    p.layout();
    ck(p.crossings == 0, "a planar layered grid: no crossings");
    // the ordering phase undoes a bad start: three sources whose targets come in reverse
    UXGraphLayout* x = grid(6, 30, 20);
    x.addEdge((u8*)"", 0, 5);
    x.addEdge((u8*)"", 1, 4);
    x.addEdge((u8*)"", 2, 3);
    x.addEdge((u8*)"", 3, 4);
    x.layout();
    ck(x.crossings == 0, "a start with every edge crossing: untangled");
    dump((u8*)"k22", k22);
    dump((u8*)"tree", t);
    dump((u8*)"planar", p);
    }
void testCycleAndLongEdges(void)
    {
    UXGraphLayout* g = grid(4, 50, 24);
    g.addEdge((u8*)"ab", 0, 1);
    g.addEdge((u8*)"bc", 1, 2);
    g.addEdge((u8*)"ca", 2, 0);
    g.addEdge((u8*)"ad", 0, 3);
    g.addEdge((u8*)"cd", 2, 3);
    g.layout();
    i32 rev = 0;
    for (i32 e = 0; e < g.edgeCount(); e = e + 1)
        {
        if (g.edge(e).reversed)
            {
            rev = rev + 1;
            }
        }
    ck(rev == 1 && g.edge(2).reversed, "a cycle: its closing edge reversed, the rest not");
    ck(endsOnBoundaries(g), "...every route still runs from its source to its target");
    UXGraphEdge* ad = g.edge(3);
    ck(ad.points.n >= 8, "a long edge runs through a dummy on each rank between");
    ck(noOverlaps(g) && orthogonal(g) && inBounds(g), "...no overlaps, orthogonal, inside the bounds");
    dump((u8*)"cycle", g);
    }
void testStraightLongEdges(void)
    {
    // a chain a-b-c-d with a long edge a-d beside it, skipping two ranks
    UXGraphLayout* g = grid(4, 60, 24);
    g.addEdge((u8*)"ab", 0, 1);
    g.addEdge((u8*)"bc", 1, 2);
    g.addEdge((u8*)"cd", 2, 3);
    i32 ad = g.addEdge((u8*)"ad", 0, 3);
    g.layout();
    UXGraphInts* p = g.edge(ad).points;
    ck(p.n == 8 && p.get(2) == p.get(4), "a long edge round a chain, skipping two ranks: its waypoints in one column, no S");
    ck(g.crossings == 0 && noOverlaps(g) && endsOnBoundaries(g), "...no crossings, no overlaps");
    // two long edges from one node, each skipping three ranks, either side of a chain
    UXGraphLayout* h = grid(7, 50, 20);
    h.addEdge((u8*)"", 0, 1);
    h.addEdge((u8*)"", 1, 2);
    h.addEdge((u8*)"", 2, 3);
    h.addEdge((u8*)"", 3, 4);
    h.addEdge((u8*)"", 0, 5);
    h.addEdge((u8*)"", 5, 6);
    h.addEdge((u8*)"", 0, 4);
    h.addEdge((u8*)"", 6, 4);
    h.layout();
    ck(sCurves(h) == 0 && noOverlaps(h) && endsOnBoundaries(h), "long edges skipping three ranks beside chains: each one's waypoints in line, no overlaps");
    dump((u8*)"straight", g);
    dump((u8*)"straight2", h);
    }
void testLabelsLoopsDirection(void)
    {
    UXGraphLayout* g = grid(3, 60, 30);
    i32 e0 = g.addEdge((u8*)"yes", 0, 1);
    i32 e1 = g.addEdge((u8*)"no", 0, 2);
    i32 e2 = g.addEdge((u8*)"again", 1, 1);
    g.setEdgeLabel(e0, 30, 14);
    g.setEdgeLabel(e1, 22, 14);
    g.setEdgeLabel(e2, 40, 14);
    g.layout();
    ck(g.node(1).rank == 2 && g.node(2).rank == 2, "labels: ranks doubled, the labels between");
    bool clear = true;
    for (i32 e = 0; e < 2; e = e + 1)
        {
        UXGraphEdge* r = g.edge(e);
        for (i32 i = 0; i < g.nodeCount(); i = i + 1)
            {
            UXGraphNode* n = g.node(i);
            if (r.labelX < n.x + n.w && n.x < r.labelX + r.labelW && r.labelY < n.y + n.h && n.y < r.labelY + r.labelH)
                {
                clear = false;
                }
            }
        }
    ck(clear, "...no label over a node");
    UXGraphEdge* loop = g.edge(e2);
    UXGraphNode* b = g.node(1);
    ck(loop.points.n == 8 && loop.points.get(0) == b.x + b.w && loop.points.get(6) == b.x + b.w, "a self-loop: out of and back into the node's right side");
    ck(loop.labelX > b.x + b.w && g.width >= loop.labelX + 40, "...its label beyond it, inside the bounds");
    ck(endsOnBoundaries(g) && noOverlaps(g), "...every route on its boundaries, no overlaps");
    dump((u8*)"labels", g);
    UXGraphLayout* l = grid(3, 60, 30);
    l.direction = UX_GRAPH_LEFT_RIGHT;
    l.addEdge((u8*)"", 0, 1);
    l.addEdge((u8*)"", 1, 2);
    l.layout();
    ck(l.node(0).y == l.node(1).y && l.node(1).y == l.node(2).y && l.node(1).x == l.node(0).x + 60 + l.rankSep,
       "left to right: a chain in a row, rankSep apart");
    ck(l.width == 3 * 60 + 2 * l.rankSep && l.height == 30 && endsOnBoundaries(l) && orthogonal(l), "...turned bounds, routes on the boundaries");
    dump((u8*)"leftright", l);
    }
void testClusters(void)
    {
    UXGraphLayout* g = grid(6, 40, 20);
    i32 c = g.addCluster((u8*)"group");
    g.addEdge((u8*)"", 0, 2);
    g.addEdge((u8*)"", 0, 3);
    g.addEdge((u8*)"", 1, 4);
    g.addEdge((u8*)"", 1, 5);
    g.setCluster(2, c);
    g.setCluster(5, c);
    g.layout();
    UXGraphNode* a = g.node(2);
    UXGraphNode* b = g.node(5);
    ck(a.rank == b.rank && (a.order - b.order == 1 || b.order - a.order == 1), "a cluster's members side by side in their rank");
    UXGraphCluster* k = g.cluster(c);
    ck(k.x <= a.x && k.x <= b.x && k.x + k.w >= a.x + a.w && k.x + k.w >= b.x + b.w && k.y <= a.y && k.y + k.h >= a.y + a.h,
       "...its box around them");
    ck(noOverlaps(g) && endsOnBoundaries(g) && k.x >= 0 && k.y >= 0, "...no overlaps, the box inside the drawing");
    dump((u8*)"cluster", g);
    }
// Whether cluster c is a or inside a.
bool inside(UXGraphLayout* g, i32 c, i32 a)
    {
    i32 at = c;
    i32 steps = 0;
    while (at >= 0 && steps <= g.clusterCount())
        {
        if (at == a)
            {
            return true;
            }
        at = g.cluster(at).parent;
        steps = steps + 1;
        }
    return false;
    }
bool overlap(i32 ax, i32 ay, i32 aw, i32 ah, i32 bx, i32 by, i32 bw, i32 bh)
    {
    return ax < bx + bw && bx < ax + aw && ay < by + bh && by < ay + ah;
    }
bool contains(i32 ax, i32 ay, i32 aw, i32 ah, i32 bx, i32 by, i32 bw, i32 bh)
    {
    return bx >= ax && by >= ay && bx + bw <= ax + aw && by + bh <= ay + ah;
    }
// Every box holds its own nodes and the boxes inside it, and overlaps no other node and no box that is
// not inside it or around it.
bool boxesClean(UXGraphLayout* g)
    {
    for (i32 c = 0; c < g.clusterCount(); c = c + 1)
        {
        UXGraphCluster* k = g.cluster(c);
        if (k.w <= 0)
            {
            continue;
            }
        for (i32 i = 0; i < g.nodeCount(); i = i + 1)
            {
            UXGraphNode* n = g.node(i);
            bool member = n.cluster >= 0 && inside(g, n.cluster, c);
            if (member && !contains(k.x, k.y, k.w, k.h, n.x, n.y, n.w, n.h))
                {
                Stdio.printf("  (cluster %d does not hold its node %d)\n", c, i);
                return false;
                }
            if (!member && overlap(k.x, k.y, k.w, k.h, n.x, n.y, n.w, n.h))
                {
                Stdio.printf("  (cluster %d overlaps node %d)\n", c, i);
                return false;
                }
            }
        for (i32 d = 0; d < g.clusterCount(); d = d + 1)
            {
            UXGraphCluster* o = g.cluster(d);
            if (d == c || o.w <= 0)
                {
                continue;
                }
            if (inside(g, d, c))
                {
                if (!contains(k.x, k.y, k.w, k.h, o.x, o.y, o.w, o.h))
                    {
                    Stdio.printf("  (cluster %d does not hold cluster %d)\n", c, d);
                    return false;
                    }
                }
            else if (!inside(g, c, d) && overlap(k.x, k.y, k.w, k.h, o.x, o.y, o.w, o.h))
                {
                Stdio.printf("  (clusters %d and %d overlap)\n", c, d);
                return false;
                }
            }
        }
    return true;
    }
// The route's end (or start) is on the box's boundary.
bool endsOnBox(UXGraphInts* p, UXGraphCluster* k, bool atEnd)
    {
    i32 i = atEnd ? p.n - 2 : 0;
    return onBoundary(p.get(i), p.get(i + 1), k.x, k.y, k.w, k.h);
    }
// Nested clusters, a cluster spanning ranks with an outsider in the rank between, labels, and edges
// that start and end on a cluster's box: top-down and left-to-right.
UXGraphLayout* compoundGraph(i32 dir)
    {
    UXGraphLayout* g = new UXGraphLayout();
    g.direction = dir;
    for (i32 i = 0; i < 12; i = i + 1)
        {
        g.addNode((u8*)"n", 40 + (i % 3) * 10, 20 + (i % 2) * 6);
        }
    i32 outer = g.addCluster((u8*)"outer");
    i32 inner = g.addCluster((u8*)"inner");
    i32 other = g.addCluster((u8*)"other");
    g.setClusterParent(inner, outer);
    g.setClusterLabel(outer, 120, 14);
    g.setClusterLabel(inner, 40, 12);
    g.setClusterLabel(other, 30, 12);
    // 0 -> 1 -> 2 -> 3 ; 0 -> 4 -> 5 ; 6 -> 7 -> 8 ; 9 -> 10 -> 11; across: 1 -> 7, 4 -> 10, 2 -> 11
    i32 chainE[24];
    chainE[0] = 0; chainE[1] = 1; chainE[2] = 1; chainE[3] = 2; chainE[4] = 2; chainE[5] = 3;
    chainE[6] = 0; chainE[7] = 4; chainE[8] = 4; chainE[9] = 5; chainE[10] = 6; chainE[11] = 7;
    chainE[12] = 7; chainE[13] = 8; chainE[14] = 9; chainE[15] = 10; chainE[16] = 10; chainE[17] = 11;
    chainE[18] = 1; chainE[19] = 7; chainE[20] = 4; chainE[21] = 10; chainE[22] = 2; chainE[23] = 11;
    for (i32 e = 0; e < 12; e = e + 1)
        {
        g.addEdge((u8*)"e", chainE[2 * e], chainE[2 * e + 1]);
        }
    // outer: 1, 2, 3 and inner; inner: 4, 5; other: 7 and 9 (ranks 1 and 0, with 6 and 10 about)
    g.setCluster(1, outer);
    g.setCluster(2, outer);
    g.setCluster(3, outer);
    g.setCluster(4, inner);
    g.setCluster(5, inner);
    g.setCluster(7, other);
    g.setCluster(11, other);
    // an edge from 8 to the outer cluster (laid out to its node 3), and one from the inner cluster to 6
    i32 toBox = g.addEdge((u8*)"to", 8, 3);
    g.setEdgeClusterEnds(toBox, -1, outer);
    i32 fromBox = g.addEdge((u8*)"from", 5, 6);
    g.setEdgeClusterEnds(fromBox, inner, -1);
    g.layout();
    return g;
    }
void testCompound(void)
    {
    for (i32 d = 0; d < 2; d = d + 1)
        {
        UXGraphLayout* g = compoundGraph(d == 0 ? UX_GRAPH_TOP_DOWN : UX_GRAPH_LEFT_RIGHT);
        u8* way = d == 0 ? (u8*)"top-down" : (u8*)"left-right";
        Stdio.printf("-- compound clusters, %s\n", way);
        ck(noOverlaps(g), "nodes do not overlap");
        ck(boxesClean(g), "each box holds its nodes and the boxes inside it, and overlaps no other node or box");
        UXGraphCluster* outer = g.cluster(0);
        UXGraphCluster* inner = g.cluster(1);
        ck(outer.w > 0 && inner.w > 0 && contains(outer.x, outer.y, outer.w, outer.h, inner.x, inner.y, inner.w, inner.h),
           "the inner cluster is inside the outer one");
        ck(outer.w >= 120 + 2 * g.clusterPad && inner.w >= 40 + 2 * g.clusterPad && g.cluster(2).w >= 30 + 2 * g.clusterPad,
           "each box is wide enough for its label (left to right too, along the ranks)");
        ck(outer.labelX == outer.x + g.clusterPad && outer.labelY == outer.y + g.clusterPad, "its label at its top-left, inside the padding");
        UXGraphEdge* to = g.edge(12);
        UXGraphEdge* from = g.edge(13);
        ck(endsOnBox(to.points, outer, true) && endsOnBox(to.ortho, outer, true), "an edge to a cluster ends on its box");
        ck(endsOnBox(from.points, inner, false) && endsOnBox(from.ortho, inner, false), "an edge from a cluster starts on its box");
        ck(to.curve.n >= 4 && to.curve.get(to.curve.n - 2) == to.points.get(to.points.n - 2) && to.curve.get(to.curve.n - 1) == to.points.get(to.points.n - 1),
           "...and its curve ends there too");
        dump(d == 0 ? (u8*)"compound" : (u8*)"compoundlr", g);
        }
    // left to right, a one-rank cluster with a label far wider than its node: the box takes the label's
    // width along the ranks, and the rank after it moves over to make room
    UXGraphLayout* w = new UXGraphLayout();
    w.direction = UX_GRAPH_LEFT_RIGHT;
    w.addNode((u8*)"a", 30, 20);
    w.addNode((u8*)"b", 30, 20);
    w.addNode((u8*)"c", 30, 20);
    w.addEdge((u8*)"", 0, 1);
    w.addEdge((u8*)"", 1, 2);
    i32 wc = w.addCluster((u8*)"wide");
    w.setCluster(1, wc);
    w.setClusterLabel(wc, 150, 14);
    w.layout();
    UXGraphCluster* wk = w.cluster(wc);
    ck(wk.w >= 150 + 2 * w.clusterPad && wk.h >= 14 + 20 + 2 * w.clusterPad, "left to right, a box is as wide as its label, and tall enough for it above its node");
    ck(noOverlaps(w) && boxesClean(w), "...and the next rank moves over: nothing overlaps it");
    dump((u8*)"widelr", w);
    // a parent chain that loops is cut, not followed for ever
    UXGraphLayout* l = grid(3, 30, 20);
    l.addEdge((u8*)"", 0, 1);
    l.addEdge((u8*)"", 1, 2);
    i32 a = l.addCluster((u8*)"a");
    i32 b = l.addCluster((u8*)"b");
    l.setClusterParent(a, b);
    l.setClusterParent(b, a);
    l.setCluster(0, a);
    l.setCluster(2, b);
    l.layout();
    ck(noOverlaps(l) && l.width > 0, "a cluster parent loop is cut, and the layout still runs");
    }
void testLarge(void)
    {
    UXGraphLayout* g = new UXGraphLayout();
    u32 seed = (u32)12345;
    for (i32 i = 0; i < 200; i = i + 1)
        {
        seed = seed * (u32)1103515245 + (u32)12345;
        g.addNode((u8*)"n", 30 + (i32)((seed >> (u32)16) % (u32)60), 20 + (i32)((seed >> (u32)8) % (u32)20));
        }
    for (i32 i = 1; i < 200; i = i + 1)
        {
        seed = seed * (u32)1103515245 + (u32)12345;
        i32 from = (i32)((seed >> (u32)16) % (u32)i);
        g.addEdge((u8*)"", from, i);
        if (i % 3 == 0)
            {
            seed = seed * (u32)1103515245 + (u32)12345;
            g.addEdge((u8*)"", (i32)((seed >> (u32)16) % (u32)i), i);
            }
        }
    g.addEdge((u8*)"back", 150, 3); // and a cycle
    i64 t0 = MonotonicClock.monotonicNanos();
    g.layout();
    i64 ms = (MonotonicClock.monotonicNanos() - t0) / (i64)1000000;
    ck(noOverlaps(g) && endsOnBoundaries(g) && orthogonal(g) && inBounds(g), "200 nodes: no overlaps, every route on its boundaries, inside the bounds");
    ck(ms < (i64)5000, "...within five seconds");
    // the time varies; the result must not
    Stdio.printf("  (200 nodes, %d edges: %d crossings, %d ranks, %d off one line, %d steps between waypoints)\n", g.edgeCount(), g.crossings, g.rankCount, sCurves(g), jogs(g));
    dump((u8*)"large", g);
    }

void testSequence(void)
    {
    UXSequenceLayout* s = new UXSequenceLayout();
    i32 a = s.addParticipant((u8*)"client", 70, 28);
    i32 b = s.addParticipant((u8*)"server", 70, 28);
    i32 c = s.addParticipant((u8*)"db", 50, 24);
    i32 m0 = s.addMessage((u8*)"req", a, b, 50, 14);
    i32 m1 = s.addMessage((u8*)"query", b, c, 160, 14);
    i32 m2 = s.addMessage((u8*)"think", c, c, 40, 14);
    i32 m3 = s.addMessage((u8*)"rows", c, b, 30, 14);
    i32 m4 = s.addMessage((u8*)"resp", b, a, 40, 14);
    i32 act = s.addActivation(b, m0, m4);
    s.addActivation(c, m1, m3);
    i32 inner = s.addFragment((u8*)"loop", m1, m3, 36, 14);
    i32 outer = s.addFragment((u8*)"alt", m0, m4, 30, 14);
    s.layout();
    UXSeqParticipant* pa = s.participant(a);
    UXSeqParticipant* pb = s.participant(b);
    UXSeqParticipant* pc = s.participant(c);
    ck(pa.lifeX < pb.lifeX && pb.lifeX < pc.lifeX && pa.y + pa.h == pc.y + pc.h, "participants left to right, on one baseline");
    ck(pc.lifeX - pb.lifeX >= 160 + 2 * s.labelPad, "...far enough apart for the widest label between them");
    bool down = true;
    for (i32 i = 1; i < s.messageCount(); i = i + 1)
        {
        if (s.message(i).y <= s.message(i - 1).y)
            {
            down = false;
            }
        }
    ck(down, "messages down the page in order");
    UXSeqMessage* r0 = s.message(m0);
    UXSeqActivation* ab = s.activation(act);
    ck(r0.points.get(0) == pa.lifeX && r0.points.get(2) == ab.x, "an arrow from a lifeline to the edge of the bar it starts");
    UXSeqMessage* r2 = s.message(m2);
    ck(r2.points.n == 8 && r2.points.get(5) - r2.points.get(1) == s.loopH, "a self-message: a loop");
    UXSeqFragment* fi = s.fragment(inner);
    UXSeqFragment* fo = s.fragment(outer);
    ck(fo.x < fi.x && fo.y < fi.y && fo.x + fo.w > fi.x + fi.w && fo.y + fo.h > fi.y + fi.h, "a fragment inside another, inside its box");
    ck(fi.y < s.message(m1).y && fi.y + fi.h > s.message(m3).y && fi.x + fi.w >= r2.points.get(2), "...around its messages and the loop");
    ck(ab.y == r0.y && ab.y + ab.h == s.message(m4).y, "an activation from its first message to its last");
    ck(fo.x >= 0 && s.width >= fo.x + fo.w && s.height >= fo.y + fo.h && pc.lifeBottom == s.height, "everything inside the bounds; the lifelines to the bottom");
    Stdio.printf("DUMP seq %dx%d\n", s.width, s.height);
    for (i32 i = 0; i < s.participantCount(); i = i + 1)
        {
        UXSeqParticipant* p = s.participant(i);
        Stdio.printf("DUMP seq p%d %d,%d life %d %d..%d\n", i, p.x, p.y, p.lifeX, p.lifeTop, p.lifeBottom);
        }
    for (i32 i = 0; i < s.messageCount(); i = i + 1)
        {
        UXSeqMessage* m = s.message(i);
        Stdio.printf("DUMP seq m%d y%d label %d,%d", i, m.y, m.labelX, m.labelY);
        dumpInts((u8*)"p", m.points);
        Stdio.printf("\n");
        }
    for (i32 i = 0; i < s.activationCount(); i = i + 1)
        {
        UXSeqActivation* v = s.activation(i);
        Stdio.printf("DUMP seq a%d %d,%d %dx%d d%d\n", i, v.x, v.y, v.w, v.h, v.depth);
        }
    for (i32 i = 0; i < s.fragmentCount(); i = i + 1)
        {
        UXSeqFragment* f = s.fragment(i);
        Stdio.printf("DUMP seq f%d %d,%d %dx%d label %d,%d\n", i, f.x, f.y, f.w, f.h, f.labelX, f.labelY);
        }
    }

void main(void)
    {
    gFails = 0;
    testChain();
    testKnownCrossings();
    testCycleAndLongEdges();
    testStraightLongEdges();
    testLabelsLoopsDirection();
    testClusters();
    testCompound();
    testLarge();
    testSequence();
    Stdio.printf(gFails == 0 ? "PASS: graph layout (layered and sequence)\n" : "FAIL: %d check(s)\n", gFails);
    }

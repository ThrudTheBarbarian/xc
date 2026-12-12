// UXGraphLayout.xc — where the boxes and arrows of a diagram go: a layered (Sugiyama-style) layout
// for flowcharts, state and class diagrams.  It computes positions and routes and draws nothing; the
// caller measures each node's text, gives the sizes, and draws what comes back.
//
//     UXGraphLayout* g = new UXGraphLayout();
//     i32 a = g.addNode((u8*)"start", 80, 30);
//     i32 b = g.addNode((u8*)"check", 120, 40);
//     i32 e = g.addEdge((u8*)"go", a, b);
//     g.setEdgeLabel(e, 24, 14);
//     g.layout();
//     UXGraphNode* n = g.node(b);       // n.x, n.y (top-left), n.w, n.h
//     UXGraphEdge* r = g.edge(e);       // r.points, r.ortho, r.curve; r.labelX, r.labelY
//
// Nodes, edges and clusters carry the caller's identifiers; the layout knows only sizes, edges and
// groups.  Coordinates are whole units (the caller's: points or pixels), y downwards, and the layout
// uses integer arithmetic only, so the same input gives the same output on every target.
//
// The phases:
//   1. Cycles: a depth-first search reverses each back edge (marked `reversed`; its routes still run
//      from its source to its target).  Self-loops are drawn as loops beside their node.
//   2. Ranks: the longest path from the sources, then each node with more edges below it than above
//      moves down as far as its successors allow, so edges stay short.  With edge labels, ranks are
//      doubled and each labelled edge's label sits on the rank between.
//   3. Long edges: a dummy node on each rank an edge crosses.
//   4. Order within ranks: a depth-first start, then barycentre sweeps down and up with
//      transposition of neighbours, keeping the order with the fewest crossings.  A cluster's
//      members stay side by side in every rank.
//   5. x: each rank in turn is fitted to its neighbours' positions (a weighted isotonic fit:
//      the closest positions to the targets that keep every pair apart), sweeping down, up and
//      both ways; dummies weigh more, so long edges run straight.
//   6. Routes: ports spread along the node's side facing the next rank; each edge as a polyline
//      through its dummies, as an orthogonal path, and as a smooth cubic Bézier spline.
// Left-to-right layouts are laid out top-down with each node's sides swapped, then turned.
#import "Foundation.xc"

#define UX_GRAPH_TOP_DOWN 0
#define UX_GRAPH_LEFT_RIGHT 1

// A growable list of i32: the layout's working arrays.
class UXGraphInts : Object
    {
    i32* d;
    i32 n;
    i32 cap;
    void init(void)
        {
        n = 0;
        cap = 8;
        d = new i32[(u32)8];
        }
    static UXGraphInts* sized(i32 count, i32 fill)
        {
        UXGraphInts* r = new UXGraphInts();
        for (i32 i = 0; i < count; i = i + 1)
            {
            r.add(fill);
            }
        return r;
        }
    void add(i32 v)
        {
        if (n == cap)
            {
            i32 nc = cap * 2;
            i32* nd = new i32[(u32)nc];
            for (i32 i = 0; i < n; i = i + 1)
                {
                nd[i] = d[i];
                }
            d = nd;
            cap = nc;
            }
        d[n] = v;
        n = n + 1;
        }
    i32 get(i32 i)
        {
        return d[i];
        }
    void set(i32 i, i32 v)
        {
        d[i] = v;
        }
    void clear(void)
        {
        n = 0;
        }
    }

// One node: its size in, its place out (x, y is the top-left corner).
class UXGraphNode : Object
    {
    String* ident;
    i32 w;
    i32 h;
    i32 cluster; // -1: none
    i32 x;
    i32 y;
    i32 rank;    // the layer it was given (after doubling, when edges have labels)
    i32 order;   // its place in that layer, from the left (top-down) or the top (left-right)
    }

// One edge: from and to nodes in, its routes out.  Every route starts on the source's boundary and
// ends on the target's, where the arrowhead goes.
class UXGraphEdge : Object
    {
    String* ident;
    i32 from;
    i32 to;
    i32 labelW;
    i32 labelH;
    bool reversed;   // laid out against its direction to break a cycle
    UXGraphInts* points; // a polyline through its dummy positions: x0, y0, x1, y1, …
    UXGraphInts* ortho;  // horizontal and vertical segments only
    UXGraphInts* curve;  // a cubic Bézier spline: p0, c1, c2, p1, c1, c2, p2, … (3k+1 points)
    i32 labelX;      // the label's top-left, when it has one
    i32 labelY;
    }

// A group of nodes kept side by side; its box is out.
class UXGraphCluster : Object
    {
    String* ident;
    i32 x;
    i32 y;
    i32 w;
    i32 h;
    }

class UXGraphLayout : Object
    {
    Array* nodes;
    Array* edges;
    Array* clusters;
    i32 direction;   // UX_GRAPH_TOP_DOWN or UX_GRAPH_LEFT_RIGHT
    i32 nodeSep;     // between neighbours in a rank
    i32 edgeSep;     // between two edges passing through a rank
    i32 rankSep;     // between ranks
    i32 loopSize;    // how far a self-loop stands out from its node
    i32 clusterPad;  // a cluster's box around its members
    // out
    i32 width;
    i32 height;
    i32 crossings;   // edge crossings in the result
    i32 rankCount;

    // working state (top-down, centres; dummies after the real nodes)
    i32 total;
    UXGraphInts* ww;
    UXGraphInts* hh;
    UXGraphInts* rk;
    UXGraphInts* pos;
    UXGraphInts* cx;
    UXGraphInts* cy;
    UXGraphInts* dummyOf;   // the edge a dummy belongs to, -1 for a real node
    UXGraphInts* clusterOf;
    UXGraphInts* segU;      // segments between adjacent ranks, u above v
    UXGraphInts* segV;
    UXGraphInts* segE;
    Array* layers;          // UXGraphInts per rank: node ids in order
    Array* upN;             // UXGraphInts per node: neighbours in the rank above
    Array* downN;           // … below
    Array* chains;          // UXGraphInts per edge: the chain of node ids, in layered direction (nil: self-loop)
    UXGraphInts* labelDummy; // per edge: its label's dummy, or -1
    UXGraphInts* rankTop;
    UXGraphInts* rankH;
    UXGraphInts* loopOut;   // per real node: room its self-loops take on its right

    void init(void)
        {
        nodes = new Array();
        edges = new Array();
        clusters = new Array();
        direction = UX_GRAPH_TOP_DOWN;
        nodeSep = 24;
        edgeSep = 12;
        rankSep = 48;
        loopSize = 24;
        clusterPad = 12;
        }

    // ---- building ------------------------------------------------------------------------------
    i32 addNode(u8* ident, i32 w, i32 h)
        {
        UXGraphNode* n = new UXGraphNode();
        n.ident = String.withCString(ident != (u8*)0 ? ident : (u8*)"");
        n.w = w > 0 ? w : 1;
        n.h = h > 0 ? h : 1;
        n.cluster = -1;
        nodes.add(n);
        return (i32)nodes.count() - 1;
        }
    i32 addEdge(u8* ident, i32 from, i32 to)
        {
        UXGraphEdge* e = new UXGraphEdge();
        e.ident = String.withCString(ident != (u8*)0 ? ident : (u8*)"");
        e.from = from;
        e.to = to;
        edges.add(e);
        return (i32)edges.count() - 1;
        }
    void setEdgeLabel(i32 e, i32 w, i32 h)
        {
        UXGraphEdge* r = self.edge(e);
        r.labelW = w > 0 ? w : 0;
        r.labelH = h > 0 ? h : 0;
        }
    i32 addCluster(u8* ident)
        {
        UXGraphCluster* c = new UXGraphCluster();
        c.ident = String.withCString(ident != (u8*)0 ? ident : (u8*)"");
        clusters.add(c);
        return (i32)clusters.count() - 1;
        }
    void setCluster(i32 node, i32 cluster)
        {
        self.node(node).cluster = cluster;
        }
    i32 nodeCount(void)
        {
        return (i32)nodes.count();
        }
    i32 edgeCount(void)
        {
        return (i32)edges.count();
        }
    i32 clusterCount(void)
        {
        return (i32)clusters.count();
        }
    UXGraphNode* node(i32 i)
        {
        return (UXGraphNode* ?)nodes.get((u32)i);
        }
    UXGraphEdge* edge(i32 i)
        {
        return (UXGraphEdge* ?)edges.get((u32)i);
        }
    UXGraphCluster* cluster(i32 i)
        {
        return (UXGraphCluster* ?)clusters.get((u32)i);
        }

    // ---- helpers -------------------------------------------------------------------------------
    static i32 floorDiv(i32 a, i32 b)
        {
        i32 q = a / b;
        if (a % b != 0 && ((a < 0) != (b < 0)))
            {
            q = q - 1;
            }
        return q;
        }
    static i64 floorDiv64(i64 a, i64 b)
        {
        i64 q = a / b;
        if (a % b != (i64)0 && ((a < (i64)0) != (b < (i64)0)))
            {
            q = q - (i64)1;
            }
        return q;
        }
    UXGraphInts* layer(i32 r)
        {
        return (UXGraphInts* ?)layers.get((u32)r);
        }
    UXGraphInts* ups(i32 v)
        {
        return (UXGraphInts* ?)upN.get((u32)v);
        }
    UXGraphInts* downs(i32 v)
        {
        return (UXGraphInts* ?)downN.get((u32)v);
        }
    UXGraphInts* chain(i32 e)
        {
        return (UXGraphInts* ?)chains.get((u32)e);
        }
    bool isDummy(i32 v)
        {
        return dummyOf.get(v) >= 0;
        }
    i32 newNode(i32 w, i32 h, i32 rank, i32 dummyEdge)
        {
        ww.add(w);
        hh.add(h);
        rk.add(rank);
        pos.add(0);
        cx.add(0);
        cy.add(0);
        dummyOf.add(dummyEdge);
        clusterOf.add(-1);
        upN.add(new UXGraphInts());
        downN.add(new UXGraphInts());
        total = total + 1;
        return total - 1;
        }

    // ---- the layout ----------------------------------------------------------------------------
    void layout(void)
        {
        i32 n = self.nodeCount();
        i32 m = self.edgeCount();
        total = 0;
        ww = new UXGraphInts();
        hh = new UXGraphInts();
        rk = new UXGraphInts();
        pos = new UXGraphInts();
        cx = new UXGraphInts();
        cy = new UXGraphInts();
        dummyOf = new UXGraphInts();
        clusterOf = new UXGraphInts();
        upN = new Array();
        downN = new Array();
        segU = new UXGraphInts();
        segV = new UXGraphInts();
        segE = new UXGraphInts();
        chains = new Array();
        labelDummy = UXGraphInts.sized(m, -1);
        loopOut = UXGraphInts.sized(n, 0);
        bool lr = direction == UX_GRAPH_LEFT_RIGHT;
        for (i32 i = 0; i < n; i = i + 1)
            {
            UXGraphNode* nd = self.node(i);
            self.newNode(lr ? nd.h : nd.w, lr ? nd.w : nd.h, 0, -1);
            clusterOf.set(i, nd.cluster);
            }
        for (i32 e = 0; e < m; e = e + 1)
            {
            UXGraphEdge* r = self.edge(e);
            r.reversed = false;
            if (r.from == r.to && r.from >= 0 && r.from < n)
                {
                i32 lw = lr ? r.labelH : r.labelW;
                loopOut.set(r.from, loopOut.get(r.from) + loopSize + (lw > 0 ? lw + 4 : 0));
                }
            }
        self.breakCycles(n, m);
        bool labelled = self.assignRanks(n, m);
        self.makeChains(n, m, labelled);
        self.buildLayers();
        self.initialOrder();
        self.reduceCrossings();
        self.assignX();
        self.assignY(labelled);
        self.route(n, m);
        self.place(n, m);
        }

    // 1. A back edge in a depth-first search from each unvisited node, in index order, is reversed.
    void breakCycles(i32 n, i32 m)
        {
        Array* outs = new Array();
        for (i32 i = 0; i < n; i = i + 1)
            {
            outs.add(new UXGraphInts());
            }
        for (i32 e = 0; e < m; e = e + 1)
            {
            UXGraphEdge* r = self.edge(e);
            if (r.from != r.to && r.from >= 0 && r.from < n && r.to >= 0 && r.to < n)
                {
                ((UXGraphInts* ?)outs.get((u32)r.from)).add(e);
                }
            }
        UXGraphInts* state = UXGraphInts.sized(n, 0); // 0 new, 1 on the stack, 2 done
        UXGraphInts* stackV = new UXGraphInts();
        UXGraphInts* stackK = new UXGraphInts();
        for (i32 s = 0; s < n; s = s + 1)
            {
            if (state.get(s) != 0)
                {
                continue;
                }
            stackV.clear();
            stackK.clear();
            stackV.add(s);
            stackK.add(0);
            state.set(s, 1);
            while (stackV.n > 0)
                {
                i32 top = stackV.n - 1;
                i32 v = stackV.get(top);
                i32 k = stackK.get(top);
                UXGraphInts* o = (UXGraphInts* ?)outs.get((u32)v);
                if (k >= o.n)
                    {
                    state.set(v, 2);
                    stackV.n = stackV.n - 1;
                    stackK.n = stackK.n - 1;
                    continue;
                    }
                stackK.set(top, k + 1);
                i32 e = o.get(k);
                i32 t = self.edge(e).to;
                if (state.get(t) == 1)
                    {
                    self.edge(e).reversed = true;
                    }
                else if (state.get(t) == 0)
                    {
                    state.set(t, 1);
                    stackV.add(t);
                    stackK.add(0);
                    }
                }
            }
        }
    // The edge as laid out: (upper, lower).
    i32 layU(UXGraphEdge* r)
        {
        return r.reversed ? r.to : r.from;
        }
    i32 layV(UXGraphEdge* r)
        {
        return r.reversed ? r.from : r.to;
        }
    bool layered(UXGraphEdge* r, i32 n)
        {
        return r.from != r.to && r.from >= 0 && r.from < n && r.to >= 0 && r.to < n;
        }

    // 2. Ranks.  Returns whether any layered edge has a label (the ranks are then doubled).
    bool assignRanks(i32 n, i32 m)
        {
        UXGraphInts* indeg = UXGraphInts.sized(n, 0);
        UXGraphInts* outdeg = UXGraphInts.sized(n, 0);
        Array* outs = new Array();
        Array* ins = new Array();
        for (i32 i = 0; i < n; i = i + 1)
            {
            outs.add(new UXGraphInts());
            ins.add(new UXGraphInts());
            }
        bool labelled = false;
        for (i32 e = 0; e < m; e = e + 1)
            {
            UXGraphEdge* r = self.edge(e);
            if (!self.layered(r, n))
                {
                continue;
                }
            i32 u = self.layU(r);
            i32 v = self.layV(r);
            ((UXGraphInts* ?)outs.get((u32)u)).add(v);
            ((UXGraphInts* ?)ins.get((u32)v)).add(u);
            indeg.set(v, indeg.get(v) + 1);
            outdeg.set(u, outdeg.get(u) + 1);
            if (r.labelW > 0 || r.labelH > 0)
                {
                labelled = true;
                }
            }
        // Kahn's order, sources in index order
        UXGraphInts* left = UXGraphInts.sized(n, 0);
        UXGraphInts* topo = new UXGraphInts();
        for (i32 i = 0; i < n; i = i + 1)
            {
            left.set(i, indeg.get(i));
            if (left.get(i) == 0)
                {
                topo.add(i);
                }
            }
        for (i32 h = 0; h < topo.n; h = h + 1)
            {
            i32 u = topo.get(h);
            UXGraphInts* o = (UXGraphInts* ?)outs.get((u32)u);
            for (i32 k = 0; k < o.n; k = k + 1)
                {
                i32 v = o.get(k);
                left.set(v, left.get(v) - 1);
                if (left.get(v) == 0)
                    {
                    topo.add(v);
                    }
                }
            }
        for (i32 h = 0; h < topo.n; h = h + 1)
            {
            i32 u = topo.get(h);
            UXGraphInts* o = (UXGraphInts* ?)outs.get((u32)u);
            for (i32 k = 0; k < o.n; k = k + 1)
                {
                i32 v = o.get(k);
                if (rk.get(u) + 1 > rk.get(v))
                    {
                    rk.set(v, rk.get(u) + 1);
                    }
                }
            }
        // pull down: a source, or a node with more edges below than above, goes as low as its
        // successors allow
        for (i32 h = topo.n - 1; h >= 0; h = h - 1)
            {
            i32 u = topo.get(h);
            UXGraphInts* o = (UXGraphInts* ?)outs.get((u32)u);
            if (o.n == 0)
                {
                continue;
                }
            i32 hi = 2147483647;
            for (i32 k = 0; k < o.n; k = k + 1)
                {
                i32 s = rk.get(o.get(k)) - 1;
                if (s < hi)
                    {
                    hi = s;
                    }
                }
            if ((indeg.get(u) == 0 || outdeg.get(u) > indeg.get(u)) && hi > rk.get(u))
                {
                rk.set(u, hi);
                }
            }
        i32 lo = 2147483647;
        for (i32 i = 0; i < n; i = i + 1)
            {
            if (rk.get(i) < lo)
                {
                lo = rk.get(i);
                }
            }
        for (i32 i = 0; i < n; i = i + 1)
            {
            i32 r = rk.get(i) - (n > 0 ? lo : 0);
            rk.set(i, labelled ? r * 2 : r);
            }
        return labelled;
        }

    // 3. Each layered edge becomes a chain of nodes one rank apart, with dummies between.
    void makeChains(i32 n, i32 m, bool labelled)
        {
        bool lr = direction == UX_GRAPH_LEFT_RIGHT;
        for (i32 e = 0; e < m; e = e + 1)
            {
            UXGraphEdge* r = self.edge(e);
            if (!self.layered(r, n))
                {
                chains.add(new UXGraphInts()); // empty: no chain (a self-loop, or an edge to no node)
                continue;
                }
            i32 u = self.layU(r);
            i32 v = self.layV(r);
            UXGraphInts* c = new UXGraphInts();
            c.add(u);
            i32 ru = rk.get(u);
            i32 rv = rk.get(v);
            i32 lw = lr ? r.labelH : r.labelW;
            i32 lh = lr ? r.labelW : r.labelH;
            bool hasLabel = r.labelW > 0 || r.labelH > 0;
            i32 mid = ru + (rv - ru) / 2;
            for (i32 q = ru + 1; q < rv; q = q + 1)
                {
                i32 d;
                if (hasLabel && q == mid)
                    {
                    d = self.newNode(2 * (lw + 4), lh, q, e);
                    labelDummy.set(e, d);
                    }
                else
                    {
                    d = self.newNode(0, 0, q, e);
                    }
                c.add(d);
                }
            c.add(v);
            chains.add(c);
            for (i32 k = 0; k + 1 < c.n; k = k + 1)
                {
                i32 a = c.get(k);
                i32 b = c.get(k + 1);
                segU.add(a);
                segV.add(b);
                segE.add(e);
                self.downs(a).add(b);
                self.ups(b).add(a);
                }
            }
        }

    void buildLayers(void)
        {
        rankCount = 0;
        for (i32 v = 0; v < total; v = v + 1)
            {
            if (rk.get(v) + 1 > rankCount)
                {
                rankCount = rk.get(v) + 1;
                }
            }
        layers = new Array();
        for (i32 r = 0; r < rankCount; r = r + 1)
            {
            layers.add(new UXGraphInts());
            }
        }

    // 4a. A depth-first walk from the sources (in index order) places each node in its rank as it
    // is first reached, so the nodes of one subtree start out side by side.
    void initialOrder(void)
        {
        UXGraphInts* seen = UXGraphInts.sized(total, 0);
        UXGraphInts* stack = new UXGraphInts();
        for (i32 pass = 0; pass < 2; pass = pass + 1)
            {
            for (i32 s = 0; s < total; s = s + 1)
                {
                if (seen.get(s) != 0 || (pass == 0 && self.ups(s).n > 0))
                    {
                    continue;
                    }
                stack.clear();
                stack.add(s);
                while (stack.n > 0)
                    {
                    i32 v = stack.get(stack.n - 1);
                    stack.n = stack.n - 1;
                    if (seen.get(v) != 0)
                        {
                        continue;
                        }
                    seen.set(v, 1);
                    UXGraphInts* l = self.layer(rk.get(v));
                    pos.set(v, l.n);
                    l.add(v);
                    UXGraphInts* d = self.downs(v);
                    for (i32 k = d.n - 1; k >= 0; k = k - 1) // reversed, so the first child is first
                        {
                        if (seen.get(d.get(k)) == 0)
                            {
                            stack.add(d.get(k));
                            }
                        }
                    }
                }
            }
        for (i32 r = 0; r < rankCount; r = r + 1)
            {
            self.groupClusters(r);
            }
        }

    // ---- 4b. crossings ----------------------------------------------------------------------------
    // Crossings between rank r and r+1: each lower end is counted against the ones already seen
    // further right (a Fenwick tree over the lower rank), walking the upper rank left to right.
    i32 crossingsBelow(i32 r)
        {
        UXGraphInts* up = self.layer(r);
        UXGraphInts* lowL = self.layer(r + 1);
        i32 size = lowL.n;
        i32* tree = new i32[(u32)(size + 1)];
        for (i32 i = 0; i <= size; i = i + 1)
            {
            tree[i] = 0;
            }
        i32 count = 0;
        i32 seen = 0;
        UXGraphInts* ends = new UXGraphInts();
        for (i32 i = 0; i < up.n; i = i + 1)
            {
            UXGraphInts* d = self.downs(up.get(i));
            ends.clear();
            for (i32 k = 0; k < d.n; k = k + 1)
                {
                ends.add(pos.get(d.get(k)));
                }
            // sort this node's lower ends (insertion: a node has few)
            for (i32 a = 1; a < ends.n; a = a + 1)
                {
                i32 x = ends.get(a);
                i32 b = a - 1;
                while (b >= 0 && ends.get(b) > x)
                    {
                    ends.set(b + 1, ends.get(b));
                    b = b - 1;
                    }
                ends.set(b + 1, x);
                }
            for (i32 k = 0; k < ends.n; k = k + 1)
                {
                i32 p = ends.get(k);
                // how many seen so far end at a position > p: seen - prefix(p)
                i32 le = 0;
                i32 j = p + 1;
                while (j > 0)
                    {
                    le = le + tree[j];
                    j = j - (j & (0 - j));
                    }
                count = count + (seen - le);
                }
            for (i32 k = 0; k < ends.n; k = k + 1)
                {
                i32 j = ends.get(k) + 1;
                while (j <= size)
                    {
                    tree[j] = tree[j] + 1;
                    j = j + (j & (0 - j));
                    }
                seen = seen + 1;
                }
            }
        return count;
        }
    i32 totalCrossings(void)
        {
        i32 c = 0;
        for (i32 r = 0; r + 1 < rankCount; r = r + 1)
            {
            c = c + self.crossingsBelow(r);
            }
        return c;
        }
    // Crossings among the edges of u and v toward one neighbouring rank, with u left of v.
    i32 pairCrossings(UXGraphInts* nu, UXGraphInts* nv)
        {
        i32 c = 0;
        for (i32 a = 0; a < nu.n; a = a + 1)
            {
            i32 pa = pos.get(nu.get(a));
            for (i32 b = 0; b < nv.n; b = b + 1)
                {
                if (pa > pos.get(nv.get(b)))
                    {
                    c = c + 1;
                    }
                }
            }
        return c;
        }

    // A key as a fraction s/c (c > 0): the barycentre of a node's neighbours' positions.
    static bool keyLess(i64 s1, i64 c1, i64 s2, i64 c2)
        {
        return s1 * c2 < s2 * c1;
        }
    // Reorders rank r by the barycentre of each node's neighbours above (useUp) or below; a node
    // with none keeps its place.  Stable.
    void sortByBarycentre(i32 r, bool useUp)
        {
        UXGraphInts* l = self.layer(r);
        i32 k = l.n;
        i64* ks = new i64[(u32)(k + 1)];
        i64* kc = new i64[(u32)(k + 1)];
        for (i32 i = 0; i < k; i = i + 1)
            {
            i32 v = l.get(i);
            UXGraphInts* nb = useUp ? self.ups(v) : self.downs(v);
            if (nb.n == 0)
                {
                // stays where it is, relative to the barycentre scale (positions doubled, +1)
                ks[i] = (i64)(2 * i + 1);
                kc[i] = (i64)2;
                }
            else
                {
                i64 s = (i64)0;
                for (i32 j = 0; j < nb.n; j = j + 1)
                    {
                    s = s + (i64)pos.get(nb.get(j));
                    }
                // compare on the same scale as the neighbour positions (0 … size-1) scaled to this rank
                ks[i] = s * (i64)k;
                kc[i] = (i64)nb.n * (i64)(useUp ? self.rankSize(r - 1) : self.rankSize(r + 1));
                if (kc[i] == (i64)0)
                    {
                    ks[i] = (i64)(2 * i + 1);
                    kc[i] = (i64)2;
                    }
                }
            }
        // insertion sort, stable
        for (i32 a = 1; a < k; a = a + 1)
            {
            i32 v = l.get(a);
            i64 s = ks[a];
            i64 c = kc[a];
            i32 b = a - 1;
            while (b >= 0 && UXGraphLayout.keyLess(s, c, ks[b], kc[b]))
                {
                l.set(b + 1, l.get(b));
                ks[b + 1] = ks[b];
                kc[b + 1] = kc[b];
                b = b - 1;
                }
            l.set(b + 1, v);
            ks[b + 1] = s;
            kc[b + 1] = c;
            }
        for (i32 i = 0; i < k; i = i + 1)
            {
            pos.set(l.get(i), i);
            }
        self.groupClusters(r);
        }
    i32 rankSize(i32 r)
        {
        return r >= 0 && r < rankCount ? self.layer(r).n : 0;
        }
    // A cluster's members in rank r move together, to where their first member is, keeping their order.
    void groupClusters(i32 r)
        {
        if (clusters.count() == (u32)0)
            {
            return;
            }
        UXGraphInts* l = self.layer(r);
        UXGraphInts* out = new UXGraphInts();
        UXGraphInts* done = UXGraphInts.sized(l.n, 0);
        for (i32 i = 0; i < l.n; i = i + 1)
            {
            if (done.get(i) != 0)
                {
                continue;
                }
            i32 v = l.get(i);
            i32 c = clusterOf.get(v);
            out.add(v);
            done.set(i, 1);
            if (c < 0)
                {
                continue;
                }
            for (i32 j = i + 1; j < l.n; j = j + 1)
                {
                if (done.get(j) == 0 && clusterOf.get(l.get(j)) == c)
                    {
                    out.add(l.get(j));
                    done.set(j, 1);
                    }
                }
            }
        for (i32 i = 0; i < l.n; i = i + 1)
            {
            l.set(i, out.get(i));
            pos.set(out.get(i), i);
            }
        }
    // Swaps neighbours in rank r while that lowers the crossings with both neighbouring ranks.
    bool transpose(i32 r)
        {
        UXGraphInts* l = self.layer(r);
        bool any = false;
        for (i32 i = 0; i + 1 < l.n; i = i + 1)
            {
            i32 u = l.get(i);
            i32 v = l.get(i + 1);
            if (clusterOf.get(u) != clusterOf.get(v))
                {
                continue;
                }
            i32 now = self.pairCrossings(self.ups(u), self.ups(v)) + self.pairCrossings(self.downs(u), self.downs(v));
            i32 swapped = self.pairCrossings(self.ups(v), self.ups(u)) + self.pairCrossings(self.downs(v), self.downs(u));
            if (swapped < now)
                {
                l.set(i, v);
                l.set(i + 1, u);
                pos.set(v, i);
                pos.set(u, i + 1);
                any = true;
                }
            }
        return any;
        }
    void saveOrder(UXGraphInts* into)
        {
        into.clear();
        for (i32 r = 0; r < rankCount; r = r + 1)
            {
            UXGraphInts* l = self.layer(r);
            for (i32 i = 0; i < l.n; i = i + 1)
                {
                into.add(l.get(i));
                }
            }
        }
    void loadOrder(UXGraphInts* from)
        {
        i32 at = 0;
        for (i32 r = 0; r < rankCount; r = r + 1)
            {
            UXGraphInts* l = self.layer(r);
            for (i32 i = 0; i < l.n; i = i + 1)
                {
                l.set(i, from.get(at));
                pos.set(from.get(at), i);
                at = at + 1;
                }
            }
        }
    void reduceCrossings(void)
        {
        UXGraphInts* best = new UXGraphInts();
        self.saveOrder(best);
        i32 bestC = self.totalCrossings();
        for (i32 it = 0; it < 24 && bestC > 0; it = it + 1)
            {
            if (it % 2 == 0)
                {
                for (i32 r = 1; r < rankCount; r = r + 1)
                    {
                    self.sortByBarycentre(r, true);
                    }
                }
            else
                {
                for (i32 r = rankCount - 2; r >= 0; r = r - 1)
                    {
                    self.sortByBarycentre(r, false);
                    }
                }
            for (i32 t = 0; t < 8; t = t + 1)
                {
                bool moved = false;
                for (i32 r = 0; r < rankCount; r = r + 1)
                    {
                    if (self.transpose(r))
                        {
                        moved = true;
                        }
                    }
                if (!moved)
                    {
                    break;
                    }
                }
            i32 c = self.totalCrossings();
            if (c < bestC)
                {
                bestC = c;
                self.saveOrder(best);
                }
            }
        self.loadOrder(best);
        crossings = bestC;
        }

    // ---- 5. x ------------------------------------------------------------------------------------
    // The least distance between the centres of u (left) and v.
    i32 gap(i32 u, i32 v)
        {
        i32 half = (ww.get(u) + ww.get(v) + 1) / 2;
        i32 extra = u < loopOut.n ? loopOut.get(u) : 0;
        if (self.isDummy(u) && self.isDummy(v))
            {
            return half + edgeSep + extra;
            }
        return half + nodeSep + extra;
        }
    // Fits rank r's centres to targets t (with weights w): the closest positions, in the weighted
    // least-squares sense, that keep every neighbour pair at least its gap apart.  Pool-adjacent-
    // violators on the positions less their running gaps, with floored integer means.
    void fitRank(i32 r, UXGraphInts* t, UXGraphInts* w)
        {
        UXGraphInts* l = self.layer(r);
        i32 k = l.n;
        if (k == 0)
            {
            return;
            }
        i32* off = new i32[(u32)k];
        off[0] = 0;
        for (i32 i = 1; i < k; i = i + 1)
            {
            off[i] = off[i - 1] + self.gap(l.get(i - 1), l.get(i));
            }
        // blocks: sum of w*(t-off), sum of w, first index
        i64* bs = new i64[(u32)k];
        i64* bw = new i64[(u32)k];
        i32* bf = new i32[(u32)k];
        i32 nb = 0;
        for (i32 i = 0; i < k; i = i + 1)
            {
            bs[nb] = (i64)w.get(i) * (i64)(t.get(i) - off[i]);
            bw[nb] = (i64)w.get(i);
            bf[nb] = i;
            nb = nb + 1;
            while (nb > 1 && UXGraphLayout.floorDiv64(bs[nb - 2], bw[nb - 2]) > UXGraphLayout.floorDiv64(bs[nb - 1], bw[nb - 1]))
                {
                bs[nb - 2] = bs[nb - 2] + bs[nb - 1];
                bw[nb - 2] = bw[nb - 2] + bw[nb - 1];
                nb = nb - 1;
                }
            }
        for (i32 b = 0; b < nb; b = b + 1)
            {
            i32 y = (i32)UXGraphLayout.floorDiv64(bs[b], bw[b]);
            i32 end = b + 1 < nb ? bf[b + 1] : k;
            for (i32 i = bf[b]; i < end; i = i + 1)
                {
                cx.set(l.get(i), y + off[i]);
                }
            }
        }
    // One sweep: each rank fitted to the mean of its neighbours above, below, or both.
    void sweepX(i32 mode)
        {
        UXGraphInts* t = new UXGraphInts();
        UXGraphInts* w = new UXGraphInts();
        i32 from = mode == 1 ? rankCount - 1 : 0;
        i32 step = mode == 1 ? -1 : 1;
        for (i32 q = 0; q < rankCount; q = q + 1)
            {
            i32 r = from + q * step;
            UXGraphInts* l = self.layer(r);
            t.clear();
            w.clear();
            for (i32 i = 0; i < l.n; i = i + 1)
                {
                i32 v = l.get(i);
                i64 s = (i64)0;
                i32 c = 0;
                if (mode != 1)
                    {
                    UXGraphInts* u = self.ups(v);
                    for (i32 j = 0; j < u.n; j = j + 1)
                        {
                        s = s + (i64)cx.get(u.get(j));
                        c = c + 1;
                        }
                    }
                if (mode != 0)
                    {
                    UXGraphInts* d = self.downs(v);
                    for (i32 j = 0; j < d.n; j = j + 1)
                        {
                        s = s + (i64)cx.get(d.get(j));
                        c = c + 1;
                        }
                    }
                if (c == 0)
                    {
                    t.add(cx.get(v));
                    w.add(1);
                    }
                else
                    {
                    t.add((i32)UXGraphLayout.floorDiv64(s, (i64)c));
                    w.add(self.isDummy(v) ? 8 : 2 + c);
                    }
                }
            self.fitRank(r, t, w);
            }
        }
    void assignX(void)
        {
        // packed from the left
        for (i32 r = 0; r < rankCount; r = r + 1)
            {
            UXGraphInts* l = self.layer(r);
            i32 x = 0;
            for (i32 i = 0; i < l.n; i = i + 1)
                {
                i32 v = l.get(i);
                if (i == 0)
                    {
                    x = (ww.get(v) + 1) / 2;
                    }
                else
                    {
                    x = x + self.gap(l.get(i - 1), v);
                    }
                cx.set(v, x);
                }
            }
        for (i32 it = 0; it < 12; it = it + 1)
            {
            self.sweepX(it < 8 ? it % 2 : 2);
            }
        // from x = 0
        i32 lo = 2147483647;
        for (i32 v = 0; v < total; v = v + 1)
            {
            i32 left = cx.get(v) - ww.get(v) / 2;
            if (left < lo)
                {
                lo = left;
                }
            }
        if (total > 0)
            {
            for (i32 v = 0; v < total; v = v + 1)
                {
                cx.set(v, cx.get(v) - lo);
                }
            }
        }

    // ---- y ---------------------------------------------------------------------------------------
    void assignY(bool labelled)
        {
        rankTop = UXGraphInts.sized(rankCount, 0);
        rankH = UXGraphInts.sized(rankCount, 0);
        for (i32 v = 0; v < total; v = v + 1)
            {
            i32 r = rk.get(v);
            if (hh.get(v) > rankH.get(r))
                {
                rankH.set(r, hh.get(v));
                }
            }
        i32 sep = labelled ? (rankSep + 1) / 2 : rankSep;
        i32 y = 0;
        for (i32 r = 0; r < rankCount; r = r + 1)
            {
            rankTop.set(r, y);
            y = y + rankH.get(r) + sep;
            }
        for (i32 v = 0; v < total; v = v + 1)
            {
            i32 r = rk.get(v);
            cy.set(v, rankTop.get(r) + rankH.get(r) / 2);
            }
        }

    // ---- 6. routes (top-down working coordinates) ----------------------------------------------------
    // Where edge segment (a→b) leaves a's bottom side: ports spread along it, ordered by the far end.
    i32 portX(i32 v, i32 other, bool below)
        {
        if (self.isDummy(v))
            {
            return cx.get(v);
            }
        UXGraphInts* nb = below ? self.downs(v) : self.ups(v);
        i32 k = nb.n;
        if (k <= 1)
            {
            return cx.get(v);
            }
        // rank of `other` among v's neighbours, by x then id
        i32 at = 0;
        i32 ox = cx.get(other);
        for (i32 j = 0; j < k; j = j + 1)
            {
            i32 q = nb.get(j);
            if (cx.get(q) < ox || (cx.get(q) == ox && q < other))
                {
                at = at + 1;
                }
            }
        i32 w = ww.get(v);
        i32 left = cx.get(v) - w / 2;
        return left + (at + 1) * w / (k + 1);
        }
    static void push(UXGraphInts* p, i32 x, i32 y)
        {
        if (p.n >= 2 && p.get(p.n - 2) == x && p.get(p.n - 1) == y)
            {
            return;
            }
        p.add(x);
        p.add(y);
        }
    // Removes the middle of three points in a line (horizontal or vertical).
    static UXGraphInts* straighten(UXGraphInts* p)
        {
        UXGraphInts* o = new UXGraphInts();
        i32 k = p.n / 2;
        for (i32 i = 0; i < k; i = i + 1)
            {
            i32 x = p.get(2 * i);
            i32 y = p.get(2 * i + 1);
            if (o.n >= 4)
                {
                i32 ax = o.get(o.n - 4);
                i32 ay = o.get(o.n - 3);
                i32 bx = o.get(o.n - 2);
                i32 by = o.get(o.n - 1);
                if ((ax == bx && bx == x) || (ay == by && by == y))
                    {
                    o.set(o.n - 2, x);
                    o.set(o.n - 1, y);
                    continue;
                    }
                }
            UXGraphLayout.push(o, x, y);
            }
        return o;
        }
    // A smooth cubic spline through the points (Catmull-Rom tangents; at each end the tangent
    // follows the first or last leg, so the curve leaves and meets the node straight on).
    static UXGraphInts* spline(UXGraphInts* p)
        {
        UXGraphInts* o = new UXGraphInts();
        i32 k = p.n / 2;
        if (k < 2)
            {
            for (i32 i = 0; i < p.n; i = i + 1)
                {
                o.add(p.get(i));
                }
            return o;
            }
        UXGraphInts* tx = new UXGraphInts();
        UXGraphInts* ty = new UXGraphInts();
        for (i32 i = 0; i < k; i = i + 1)
            {
            i32 a = i > 0 ? i - 1 : 0;
            i32 b = i + 1 < k ? i + 1 : k - 1;
            i32 dx = p.get(2 * b) - p.get(2 * a);
            i32 dy = p.get(2 * b + 1) - p.get(2 * a + 1);
            if (i > 0 && i + 1 < k)
                {
                dx = dx / 2;
                dy = dy / 2;
                }
            tx.add(dx);
            ty.add(dy);
            }
        o.add(p.get(0));
        o.add(p.get(1));
        for (i32 i = 0; i + 1 < k; i = i + 1)
            {
            o.add(p.get(2 * i) + tx.get(i) / 3);
            o.add(p.get(2 * i + 1) + ty.get(i) / 3);
            o.add(p.get(2 * i + 2) - tx.get(i + 1) / 3);
            o.add(p.get(2 * i + 3) - ty.get(i + 1) / 3);
            o.add(p.get(2 * i + 2));
            o.add(p.get(2 * i + 3));
            }
        return o;
        }
    static UXGraphInts* reversedPoints(UXGraphInts* p)
        {
        UXGraphInts* o = new UXGraphInts();
        for (i32 i = p.n / 2 - 1; i >= 0; i = i - 1)
            {
            o.add(p.get(2 * i));
            o.add(p.get(2 * i + 1));
            }
        return o;
        }
    void route(i32 n, i32 m)
        {
        for (i32 e = 0; e < m; e = e + 1)
            {
            UXGraphEdge* r = self.edge(e);
            UXGraphInts* c = self.chain(e);
            UXGraphInts* pts = new UXGraphInts();
            UXGraphInts* orth = new UXGraphInts();
            if (c.n == 0)
                {
                if (r.from == r.to && r.from >= 0 && r.from < n)
                    {
                    self.routeLoop(e, r);
                    }
                else
                    {
                    r.points = pts;
                    r.ortho = orth;
                    r.curve = new UXGraphInts();
                    }
                continue;
                }
            i32 a = c.get(0);
            i32 b = c.get(c.n - 1);
            i32 sx = self.portX(a, c.get(1), true);
            i32 sy = cy.get(a) + hh.get(a) / 2 + hh.get(a) % 2;
            i32 tx = self.portX(b, c.get(c.n - 2), false);
            i32 ty = cy.get(b) - hh.get(b) / 2;
            UXGraphLayout.push(pts, sx, sy);
            for (i32 k = 1; k + 1 < c.n; k = k + 1)
                {
                UXGraphLayout.push(pts, cx.get(c.get(k)), cy.get(c.get(k)));
                }
            UXGraphLayout.push(pts, tx, ty);
            // orthogonal: down to the gap between ranks, across, down
            i32 x = sx;
            UXGraphLayout.push(orth, sx, sy);
            for (i32 k = 1; k < c.n; k = k + 1)
                {
                i32 ra = rk.get(c.get(k - 1));
                i32 mid = (rankTop.get(ra) + rankH.get(ra) + rankTop.get(ra + 1)) / 2;
                i32 nx = k + 1 < c.n ? cx.get(c.get(k)) : tx;
                UXGraphLayout.push(orth, x, mid);
                UXGraphLayout.push(orth, nx, mid);
                if (k + 1 < c.n)
                    {
                    i32 rd = rk.get(c.get(k));
                    UXGraphLayout.push(orth, nx, rankTop.get(rd));
                    UXGraphLayout.push(orth, nx, rankTop.get(rd) + rankH.get(rd));
                    }
                x = nx;
                }
            UXGraphLayout.push(orth, tx, ty);
            orth = UXGraphLayout.straighten(orth);
            UXGraphInts* curv = UXGraphLayout.spline(pts);
            if (r.reversed)
                {
                pts = UXGraphLayout.reversedPoints(pts);
                orth = UXGraphLayout.reversedPoints(orth);
                curv = UXGraphLayout.reversedPoints(curv);
                }
            r.points = pts;
            r.ortho = orth;
            r.curve = curv;
            i32 ld = labelDummy.get(e);
            if (ld >= 0)
                {
                // the label's box (working sides) beside the edge, on the right of its dummy's centre
                i32 lh = direction == UX_GRAPH_LEFT_RIGHT ? r.labelW : r.labelH;
                r.labelX = cx.get(ld) + 4;
                r.labelY = cy.get(ld) - lh / 2;
                }
            }
        }
    // A self-loop stands out from the node's right side (top-down), between a quarter and three
    // quarters of its height; its label to the right of the loop.
    void routeLoop(i32 e, UXGraphEdge* r)
        {
        i32 v = r.from;
        bool lr = direction == UX_GRAPH_LEFT_RIGHT;
        i32 right = cx.get(v) + ww.get(v) - ww.get(v) / 2;
        i32 h = hh.get(v);
        i32 top = cy.get(v) - h / 2;
        // several loops on one node nest outward
        i32 nth = 0;
        for (i32 q = 0; q < e; q = q + 1)
            {
            UXGraphEdge* o = self.edge(q);
            if (o.from == v && o.to == v)
                {
                nth = nth + 1;
                }
            }
        i32 out = loopSize * (nth + 1);
        i32 y0 = top + h / 4;
        i32 y1 = top + h - h / 4;
        UXGraphInts* pts = new UXGraphInts();
        UXGraphLayout.push(pts, right, y0);
        UXGraphLayout.push(pts, right + out, y0);
        UXGraphLayout.push(pts, right + out, y1);
        UXGraphLayout.push(pts, right, y1);
        r.points = pts;
        UXGraphInts* orth = new UXGraphInts();
        for (i32 i = 0; i < pts.n; i = i + 1)
            {
            orth.add(pts.get(i));
            }
        r.ortho = orth;
        UXGraphInts* curv = new UXGraphInts();
        curv.add(right);
        curv.add(y0);
        curv.add(right + out * 4 / 3);
        curv.add(y0);
        curv.add(right + out * 4 / 3);
        curv.add(y1);
        curv.add(right);
        curv.add(y1);
        r.curve = curv;
        i32 lh = lr ? r.labelW : r.labelH;
        r.labelX = right + out + 4;
        r.labelY = (y0 + y1) / 2 - lh / 2;
        }

    // ---- results ---------------------------------------------------------------------------------
    // Turns a working (top-down) point list for a left-to-right layout: x and y swap.
    static void turn(UXGraphInts* p)
        {
        if (p == (UXGraphInts*)0)
            {
            return;
            }
        for (i32 i = 0; i + 1 < p.n; i = i + 2)
            {
            i32 t = p.get(i);
            p.set(i, p.get(i + 1));
            p.set(i + 1, t);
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
    void growPoints(UXGraphInts* p)
        {
        for (i32 i = 0; p != (UXGraphInts*)0 && i + 1 < p.n; i = i + 2)
            {
            self.grow(p.get(i), p.get(i + 1));
            }
        }
    void place(i32 n, i32 m)
        {
        bool lr = direction == UX_GRAPH_LEFT_RIGHT;
        width = 0;
        height = 0;
        for (i32 i = 0; i < n; i = i + 1)
            {
            UXGraphNode* nd = self.node(i);
            i32 left = cx.get(i) - ww.get(i) / 2;
            i32 top = cy.get(i) - hh.get(i) / 2;
            nd.rank = rk.get(i);
            nd.order = pos.get(i);
            nd.x = lr ? top : left;
            nd.y = lr ? left : top;
            self.grow(nd.x + nd.w, nd.y + nd.h);
            }
        for (i32 e = 0; e < m; e = e + 1)
            {
            UXGraphEdge* r = self.edge(e);
            if (lr)
                {
                UXGraphLayout.turn(r.points);
                UXGraphLayout.turn(r.ortho);
                UXGraphLayout.turn(r.curve);
                if (r.labelW > 0 || r.labelH > 0)
                    {
                    // the box was placed in working space as (x, y, lw', lh'); turned, its top-left is (y, x)
                    i32 t = r.labelX;
                    r.labelX = r.labelY;
                    r.labelY = t;
                    }
                }
            self.growPoints(r.points);
            self.growPoints(r.ortho);
            self.growPoints(r.curve);
            if (r.labelW > 0 || r.labelH > 0)
                {
                self.grow(r.labelX + r.labelW, r.labelY + r.labelH);
                }
            }
        for (i32 c = 0; c < self.clusterCount(); c = c + 1)
            {
            UXGraphCluster* k = self.cluster(c);
            i32 x0 = 2147483647;
            i32 y0 = 2147483647;
            i32 x1 = -2147483647;
            i32 y1 = -2147483647;
            for (i32 i = 0; i < n; i = i + 1)
                {
                UXGraphNode* nd = self.node(i);
                if (nd.cluster != c)
                    {
                    continue;
                    }
                if (nd.x < x0)
                    {
                    x0 = nd.x;
                    }
                if (nd.y < y0)
                    {
                    y0 = nd.y;
                    }
                if (nd.x + nd.w > x1)
                    {
                    x1 = nd.x + nd.w;
                    }
                if (nd.y + nd.h > y1)
                    {
                    y1 = nd.y + nd.h;
                    }
                }
            if (x0 > x1)
                {
                k.x = 0;
                k.y = 0;
                k.w = 0;
                k.h = 0;
                continue;
                }
            k.x = x0 - clusterPad;
            k.y = y0 - clusterPad;
            k.w = x1 - x0 + 2 * clusterPad;
            k.h = y1 - y0 + 2 * clusterPad;
            }
        // clusters may reach above or left of zero: shift everything so the drawing starts at 0, 0
        i32 dx = 0;
        i32 dy = 0;
        for (i32 c = 0; c < self.clusterCount(); c = c + 1)
            {
            UXGraphCluster* k = self.cluster(c);
            if (k.w > 0 && -k.x > dx)
                {
                dx = -k.x;
                }
            if (k.h > 0 && -k.y > dy)
                {
                dy = -k.y;
                }
            }
        if (dx != 0 || dy != 0)
            {
            self.shift(dx, dy, n, m);
            }
        for (i32 c = 0; c < self.clusterCount(); c = c + 1)
            {
            UXGraphCluster* k = self.cluster(c);
            if (k.w > 0)
                {
                self.grow(k.x + k.w, k.y + k.h);
                }
            }
        }
    static void shiftPoints(UXGraphInts* p, i32 dx, i32 dy)
        {
        for (i32 i = 0; p != (UXGraphInts*)0 && i + 1 < p.n; i = i + 2)
            {
            p.set(i, p.get(i) + dx);
            p.set(i + 1, p.get(i + 1) + dy);
            }
        }
    void shift(i32 dx, i32 dy, i32 n, i32 m)
        {
        width = width + dx;
        height = height + dy;
        for (i32 i = 0; i < n; i = i + 1)
            {
            UXGraphNode* nd = self.node(i);
            nd.x = nd.x + dx;
            nd.y = nd.y + dy;
            }
        for (i32 e = 0; e < m; e = e + 1)
            {
            UXGraphEdge* r = self.edge(e);
            UXGraphLayout.shiftPoints(r.points, dx, dy);
            UXGraphLayout.shiftPoints(r.ortho, dx, dy);
            UXGraphLayout.shiftPoints(r.curve, dx, dy);
            r.labelX = r.labelX + dx;
            r.labelY = r.labelY + dy;
            }
        for (i32 c = 0; c < self.clusterCount(); c = c + 1)
            {
            UXGraphCluster* k = self.cluster(c);
            if (k.w > 0)
                {
                k.x = k.x + dx;
                k.y = k.y + dy;
                }
            }
        }
    }

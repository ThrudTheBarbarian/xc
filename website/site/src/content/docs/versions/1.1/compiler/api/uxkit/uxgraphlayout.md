---
title: UXGraphLayout
description: "A layered layout for diagrams of boxes and arrows: flowcharts, state and class diagrams. Positions and routes in, nothing drawn."
slug: versions/1.1/compiler/api/uxkit/uxgraphlayout
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXGraphLayout` works out where the boxes and arrows of a diagram go. You give
it each node's size (from the text you measured) and the edges between them; it
gives back each node's position and three routes for each edge. It draws
nothing, so the same layout serves any canvas, a PDF or a picture.

```c
UXGraphLayout* g = new UXGraphLayout();
i32 start = g.addNode((u8*)"start", 80, 30);
i32 check = g.addNode((u8*)"check", 120, 40);
i32 done = g.addNode((u8*)"done", 80, 30);
g.addEdge((u8*)"go", start, check);
i32 yes = g.addEdge((u8*)"yes", check, done);
g.setEdgeLabel(yes, 24, 14);
g.layout();

UXGraphNode* n = g.node(check);   // n.x, n.y (top-left), n.w, n.h
UXGraphEdge* e = g.edge(yes);     // e.ortho, e.curve, e.points; e.labelX, e.labelY
```

## Overview

Nodes, edges and clusters carry your identifiers, and the layout knows nothing
else about them: only sizes, edges and groups. Coordinates are whole units in
your own scale (points or pixels), with y downwards and the drawing starting at
0, 0. The layout uses integer arithmetic only, so the same input gives the same
output on every target, wasm included.

The layout runs in phases:

| Phase | What it does |
|---|---|
| Cycles | A depth-first search reverses each back edge. The edge is marked `reversed`, and its routes still run from its source to its target. |
| Ranks | Each node goes on the rank after its longest path from a source; then a node with more edges below it than above moves down as far as its successors allow, so edges stay short. With edge labels, ranks are doubled and each label sits on the rank between. |
| Long edges | An edge that crosses ranks gets an invisible dummy node on each rank between, which keeps room for it. |
| Order | A depth-first start, then sweeps that sort each rank by the mean position of each node's neighbours, with neighbouring nodes swapped where that removes crossings. The order with the fewest crossings is kept. A cluster's members stay together in every rank, inside their parent cluster's, and sibling clusters keep one order in every rank. |
| Positions | Each rank is fitted to its neighbours' positions: the closest positions that keep every pair apart. Sweeps run down, up and both ways, with dummies weighing more. Then each long edge's dummies are put on one line where their ranks have room: a vertical when its ends line up, else the straight line between its ends, else one bend. Where nodes stand in the way, the edge runs beside them in as few straight runs as the ranks allow, so it never wanders from rank to rank. A dummy only moves within the room between its neighbours, so the order and the crossings stay the same. |
| Routes | Ports spread along the side of a node that faces the next rank. Each edge gets a polyline through its dummies, an orthogonal path, and a smooth curve. |

Every route starts on the source node's boundary and ends on the target's, where
the arrowhead goes. A self-loop stands out from its node's right side (bottom,
left to right), and several loops on one node nest outward.

For a left-to-right layout, set `direction` to `UX_GRAPH_LEFT_RIGHT`: the layout
runs top-down with each node's sides swapped, then turns the result.

## Topics

[addNode](#addnode) · [addEdge](#addedge) · [setEdgeLabel](#setedgelabel) · [addCluster](#addcluster) · [setCluster](#setcluster) · [setClusterParent](#setclusterparent) · [setClusterLabel](#setclusterlabel) · [setEdgeClusterEnds](#setedgeclusterends) · [layout](#layout) · [node](#node) · [edge](#edge) · [cluster](#cluster) · [nodeCount / edgeCount / clusterCount](#nodecount--edgecount--clustercount) · [Options](#options) · [Results](#results) · [UXGraphNode](#uxgraphnode) · [UXGraphEdge](#uxgraphedge) · [UXGraphCluster](#uxgraphcluster) · [UXGraphInts](#uxgraphints)

### addNode

```c
i32 addNode(u8* ident, i32 w, i32 h)
```

Adds a node of that size, with your identifier, and returns its index.

### addEdge

```c
i32 addEdge(u8* ident, i32 from, i32 to)
```

Adds an edge between two nodes, by index, and returns its index. An edge from a
node to itself is a self-loop. Several edges between the same two nodes are
allowed.

### setEdgeLabel

```c
void setEdgeLabel(i32 e, i32 w, i32 h)
```

Gives edge `e` a label of that size. The layout keeps room for it beside the
edge and returns its top-left as `labelX`, `labelY`.

### addCluster

```c
i32 addCluster(u8* ident)
```

Adds a group and returns its index.

### setCluster

```c
void setCluster(i32 node, i32 cluster)
```

Puts a node in a group. A group is a compound node:

- It spans the ranks from its first member's to its last member's, and in each of
  those ranks its members stand together, with nothing else between them.
- Its box holds its members and every group inside it, plus `clusterPad` all round
  and the room its label asks for. It overlaps no other node and no other group's
  box, except the groups it is inside or that are inside it.
- Ranks are spaced further apart where a box starts or ends, to make room for the
  padding and labels.

### setClusterParent

```c
void setClusterParent(i32 c, i32 parent)
```

Puts group `c` inside group `parent` (-1: at the top). Groups nest to any depth;
a parent chain that loops is cut where it loops.

### setClusterLabel

```c
void setClusterLabel(i32 c, i32 w, i32 h)
```

Makes room for a label of `w` × `h` at the box's top-left, inside its padding;
the box's `labelX` and `labelY` say where. The box is at least wide enough for
the label and tall enough for it above its contents, in either direction. Left
to right, a box narrower than its label is widened along the ranks, and the
rank after it moves over to make room.

### setEdgeClusterEnds

```c
void setEdgeClusterEnds(i32 e, i32 fromCluster, i32 toCluster)
```

Makes an edge start or end on a group's box rather than on its node: lay the
edge out between nodes as usual (each end's node inside the group named for that
end), and its `points` and `ortho` routes stop where they first cross the box,
with `curve` rebuilt through what remains. -1 leaves that end on its node.

### layout

```c
void layout(void)
```

Lays everything out. It can be called again after changes.

### node

```c
UXGraphNode* node(i32 i)
```

### edge

```c
UXGraphEdge* edge(i32 i)
```

### cluster

```c
UXGraphCluster* cluster(i32 i)
```

### nodeCount / edgeCount / clusterCount

```c
i32 nodeCount(void)
i32 edgeCount(void)
i32 clusterCount(void)
```

### Options

Fields to set before `layout`:

| Field | Default | Meaning |
|---|---|---|
| `direction` | `UX_GRAPH_TOP_DOWN` | Or `UX_GRAPH_LEFT_RIGHT` |
| `nodeSep` | 24 | Between neighbouring nodes in a rank |
| `edgeSep` | 12 | Between two edges passing through a rank |
| `rankSep` | 48 | Between ranks (half that between a node rank and a label rank) |
| `loopSize` | 24 | How far a self-loop stands out from its node |
| `clusterPad` | 12 | A cluster's box around its members |

### Results

| Field | Meaning |
|---|---|
| `width`, `height` | The bounds of everything: nodes, routes, labels and cluster boxes |
| `crossings` | Edge crossings in the result |
| `rankCount` | The number of ranks, including label ranks |

### UXGraphNode

| Field | Meaning |
|---|---|
| `ident` | Your identifier (a `String`) |
| `w`, `h` | The size you gave |
| `x`, `y` | Its top-left, after `layout` |
| `rank` | Its rank: across the page from the top (or the left, left to right) |
| `order` | Its place in that rank, from the left (or the top) |
| `cluster` | Its group, or -1 |

### UXGraphEdge

| Field | Meaning |
|---|---|
| `ident`, `from`, `to` | Your identifier and its ends |
| `reversed` | Laid out against its direction, to break a cycle |
| `points` | A polyline: x0, y0, x1, y1, … through its dummies |
| `ortho` | Horizontal and vertical segments only |
| `curve` | A cubic Bézier spline: p0, c1, c2, p1, c1, c2, p2, … (3k+1 points) |
| `labelX`, `labelY` | The label's top-left, when it has one |
| `fromCluster`, `toCluster` | The groups whose boxes it starts and ends on, or -1 |

Each route is a [`UXGraphInts`](#uxgraphints) of x, y pairs, from the source to
the target.

### UXGraphCluster

| Field | Meaning |
|---|---|
| `ident` | Your identifier |
| `parent` | The group it is inside, or -1 |
| `labelW`, `labelH` | The room its label asks for |
| `x`, `y`, `w`, `h` | Its box around its members and the groups inside it |
| `labelX`, `labelY` | Its label's top-left, inside the box |

### UXGraphInts

A growable list of `i32`: `n` is the count, `get(i)` reads one, `add(v)` appends.
Routes use it for their coordinates.

## Drawing the result

```c
UXGraphEdge* e = g.edge(yes);
UXGraphInts* p = e.ortho;
for (i32 i = 2; i < p.n; i = i + 2)
    {
    // a line from (p.get(i - 2), p.get(i - 1)) to (p.get(i), p.get(i + 1))
    }
// the arrowhead at the last point, pointing along the last segment
```

[`UXSequenceLayout`](/versions/1.1/compiler/api/uxkit/uxsequencelayout/) lays out sequence
diagrams the same way.

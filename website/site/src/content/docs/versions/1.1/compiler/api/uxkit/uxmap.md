---
title: UXMap
description: "An offline tile map's model: the camera, the Web Mercator projection, the tiles the app supplies, markers and shapes, hit testing, and drawing."
slug: versions/1.1/compiler/api/uxkit/uxmap
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXMap` is the part of an offline map that has no view: the camera (a centre and
a zoom), the Web Mercator projection, the tiles the app supplies, the markers and
shapes drawn over them, hit testing, and drawing into any `UXGraphics`.
[`UXMapView`](/versions/1.1/compiler/api/uxkit/uxmapview/) puts one on the screen, and its
`map` is a `UXMap`.

```c
#import "UXMap.xc"
```

## Tiles

Tiles are the standard 256-pixel squares of the Web Mercator ("slippy map")
scheme, numbered z/x/y: level z has 2^z by 2^z tiles, x counting east and y
counting south. The app supplies them from wherever it keeps them, such as a
tile file or a folder it manages. The map never opens a network connection.

A source gives a tile at once, as an image or as PNG or JPEG bytes:

```c
class Tiles : Object<UXMapTileSource>
    {
    Data* mapTileData(UXMap* m, i32 z, i32 x, i32 y)
        {
        return readTile(z, x, y); // PNG or JPEG bytes, or nil
        }
    }
...
mv.map.source = (UXMapTileSource*)new Tiles();
```

A source that returns nil from both methods gives the tile later: the tile is
pending, and the app calls [`deliverTileImage`](#delivertileimage) or
[`deliverTileData`](#delivertiledata) when it has it, or
[`tileMissing`](#tilemissing) when there is none. While a tile is pending, a
cached tile from up to four levels lower that covers it is drawn in its place,
the right part of it scaled up. A tile is asked for once; it is not asked for
again until [`reloadTiles`](#reloadtiles).

Decoded tiles are kept in a cache, [`setCacheLimit`](#setcachelimit) tiles at
most (256 by default), and the tile drawn least recently goes first.

Calls to the source come on the main thread, and deliveries must be made there
too.

## The camera

The camera is a centre and a zoom. At zoom z the whole world is 256 × 2^z points
across. The zoom can be fractional: the tiles of the nearest whole level, within
the limits, are drawn scaled. [`setZoomLimits`](#setzoomlimits) bounds the zoom
(0 to 19 by default), and [`setBounds`](#setbounds) keeps the centre inside a
box.

Positions are held in world units, 0 to 1 across and down the whole world, so
each coordinate is projected once and drawing is arithmetic. Latitudes are
clamped to Web Mercator's square, about 85.0511 degrees north and south.

## Markers and shapes

A marker is a point with an id the app chooses, the default pin or the app's own
picture, and an optional label. A polyline is a stroked line through points; a
polygon is a filled and outlined area. Ids come back from
[`idAt`](#idat) and from the view's taps.

```c
mv.map.addMarker((u8*)"depot", 52.2053, 0.1218, (u8*)"Depot");
UXMapShape* route = mv.map.addPolyline((u8*)"route");
route.addPoint(52.2053, 0.1218);
route.addPoint(52.4068, -1.5197);
route.setStroke((i32)0, (i32)90, (i32)255, (i32)255, 4.0);
```

Polygons are filled by the platform: an area whose outline crosses itself may be
filled differently on different backends.

## Topics

[worldX](#worldx) · [worldY](#worldy) · [lonOf](#lonof) · [latOf](#latof) · [tileAt](#tileat) · [setSize](#setsize) · [setCenter](#setcenter) · [centerLatitude](#centerlatitude) · [centerLongitude](#centerlongitude) · [zoomLevel](#zoomlevel) · [scale](#scale) · [tileLevel](#tilelevel) · [setZoomLimits](#setzoomlimits) · [setBounds](#setbounds) · [clearBounds](#clearbounds) · [pointFor](#pointfor) · [coordinateAt](#coordinateat) · [panBy](#panby) · [zoomBy](#zoomby) · [deliverTileImage](#delivertileimage) · [deliverTileData](#delivertiledata) · [tileMissing](#tilemissing) · [reloadTiles](#reloadtiles) · [setCacheLimit](#setcachelimit) · [cachedTileCount](#cachedtilecount) · [addMarker](#addmarker) · [addPolyline](#addpolyline) · [addPolygon](#addpolygon) · [marker](#marker) · [removeAnnotation](#removeannotation) · [removeAllAnnotations](#removeallannotations) · [setAttribution](#setattribution) · [idAt](#idat) · [draw](#draw) · [describe](#describe) · [UXMapTileSource](#uxmaptilesource) · [UXMapMarker](#uxmapmarker) · [UXMapShape](#uxmapshape)

### worldX

```c
static double worldX(double lon)
```

A longitude in world units, 0 at 180° W to 1 at 180° E.

### worldY

```c
static double worldY(double lat)
```

A latitude in world units, 0 at the top of Web Mercator's square to 1 at its
bottom.

### lonOf

```c
static double lonOf(double wx)
```

The longitude of a world x.

### latOf

```c
static double latOf(double wy)
```

The latitude of a world y.

### tileAt

```c
static void tileAt(double lat, double lon, i32 z, i32* x, i32* y)
```

The tile at level `z` that holds a point: 51.5074 N, 0.1278 W is tile
10/511/340.

### setSize

```c
void setSize(i32 w, i32 h)
```

The size the map is drawn at, in points. `UXMapView` sets it from its frame.

### setCenter

```c
void setCenter(double lat, double lon, double z)
```

Centre the map on a coordinate at a zoom.

### centerLatitude

```c
double centerLatitude(void)
```

### centerLongitude

```c
double centerLongitude(void)
```

### zoomLevel

```c
double zoomLevel(void)
```

### scale

```c
double scale(void)
```

How many points the whole world spans at the current zoom.

### tileLevel

```c
i32 tileLevel(void)
```

The whole zoom level whose tiles are drawn: the nearest to the zoom, within the
limits.

### setZoomLimits

```c
void setZoomLimits(double lo, double hi)
```

The lowest and highest zoom the map can be set to (0 and 19 by default; at most
22).

### setBounds

```c
void setBounds(double south, double west, double north, double east)
```

Keep the centre inside a box, in degrees.

### clearBounds

```c
void clearBounds(void)
```

### pointFor

```c
void pointFor(double lat, double lon, double* x, double* y)
```

The point in the view, from its top left, where a coordinate is drawn.

### coordinateAt

```c
void coordinateAt(double x, double y, double* lat, double* lon)
```

The coordinate under a point in the view.

### panBy

```c
void panBy(double dx, double dy)
```

Move the map as a drag does: right and down move the map right and down.

### zoomBy

```c
void zoomBy(double dz, double ax, double ay)
```

Zoom by `dz` levels, keeping the place under the point `(ax, ay)` where it is.

### deliverTileImage

```c
void deliverTileImage(i32 z, i32 x, i32 y, UXImage* img)
```

A tile the source could not give at once. The map draws again.

### deliverTileData

```c
void deliverTileData(i32 z, i32 x, i32 y, Data* d)
```

The same, as PNG or JPEG bytes.

### tileMissing

```c
void tileMissing(i32 z, i32 x, i32 y)
```

There is no such tile. A lower level's tile is drawn in its place when one is
cached.

### reloadTiles

```c
void reloadTiles(void)
```

Forget every tile, because the source has changed: each is asked for again as it
is drawn.

### setCacheLimit

```c
void setCacheLimit(u32 n)
```

How many decoded tiles to keep (256 by default).

### cachedTileCount

```c
u32 cachedTileCount(void)
```

### addMarker

```c
UXMapMarker* addMarker(u8* ident, double lat, double lon, u8* label)
```

A marker with the default pin. Give it a picture with
[`UXMapMarker.setImage`](#uxmapmarker): the picture's bottom centre is on the
point.

### addPolyline

```c
UXMapShape* addPolyline(u8* ident)
```

A line, stroked blue at 3 points until [`setStroke`](#uxmapshape) changes it.
Add its points with `addPoint`.

### addPolygon

```c
UXMapShape* addPolygon(u8* ident)
```

An area, filled a translucent blue and outlined at 2 points until `setFill` and
`setStroke` change it.

### marker

```c
UXMapMarker* marker(u8* ident)
```

The marker with this id, or nil.

### removeAnnotation

```c
void removeAnnotation(u8* ident)
```

Take away the marker or shape with this id.

### removeAllAnnotations

```c
void removeAllAnnotations(void)
```

### setAttribution

```c
void setAttribution(u8* s)
```

A line of text drawn in the bottom right corner, such as the tiles' credit.
Copied.

### idAt

```c
u8* idAt(double x, double y)
```

The id of the marker or shape under a point in the view, or nil. Markers come
first, the last added on top; then lines, within a few points of their stroke;
then areas.

### draw

```c
void draw(UXGraphics* g, i32 w, i32 h)
```

Everything, into `g`, for a view `w` by `h` points: the background, the tiles,
the shapes, the markers and the attribution. `UXMapView` calls it from its
`drawRect`.

### describe

```c
u8* describe(void)
```

The centre and zoom in words, such as "51.5074 N, 0.1278 W, zoom 10", for a
screen reader. The caller frees it.

### UXMapTileSource

```c
protocol UXMapTileSource
    {
    optional UXImage* mapTileImage(UXMap* m, i32 z, i32 x, i32 y);
    optional Data* mapTileData(UXMap* m, i32 z, i32 x, i32 y);
    }
```

Where the tiles come from. Return nil from both to give a tile later.

### UXMapMarker

A marker's `ident`, `label`, `lat` and `lon`, and its `image` (nil for the
default pin). `setLabel(s)` changes the label (copied); `setImage(img)` gives it
a picture.

### UXMapShape

A line or area: `addPoint(lat, lon)`, `pointCount()`,
`setStroke(r, g, b, a, width)` (an alpha of 0 for no stroke) and
`setFill(r, g, b, a)` (an alpha of 0 for no fill). `closed` is true for a
polygon.

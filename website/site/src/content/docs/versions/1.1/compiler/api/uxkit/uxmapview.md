---
title: UXMapView
description: "An offline tile map on the screen, with tiles the app supplies: pan, zoom, markers and shapes, taps, and a screen reader's description."
slug: versions/1.1/compiler/api/uxkit/uxmapview
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXMapView` is an offline tile map on the screen. UXKit draws it on every
backend, so it looks the same everywhere. The tiles come from the app, and the
map never opens a network connection. Its [`UXMap`](/versions/1.1/compiler/api/uxkit/uxmap/),
`map`, holds the camera, the tiles, and the markers and shapes.

```c
#import "UXMapView.xc"
```

```c
UXMapView* mv = new UXMapView();
content.addSubview(mv, UXGeom.make((i16)0, (i16)0, (i16)600, (i16)400));
mv.map.source = (UXMapTileSource*)myTiles;
mv.map.setCenter(51.5074, -0.1278, 10.0);
mv.map.addMarker((u8*)"office", 51.5074, -0.1278, (u8*)"Office");
mv.map.setAttribution((u8*)"Tiles: our own survey");
mv.delegate = (UXMapViewDelegate*)self;
...
void mapTapped(UXMapView* v, u8* ident, double lat, double lon)
    {
    if (ident != (u8*)0)
        {
        showDetails(ident); // "office"
        }
    }
```

## Moving around

| Action | Pan | Zoom |
|---|---|---|
| Pointer | Drag | Double-click to zoom in a level about the pointer |
| Wheel or trackpad | Scroll (two fingers on a trackpad) | Scroll with Command held (Control elsewhere), about the pointer |
| Touch | Drag | Pinch, about the fingers; double-tap |
| Keys | The arrow keys, 64 points a press | + and − about the centre |

A tap or click that doesn't move goes to the delegate's `mapTapped` with the id
of the marker or shape under it, or nil, and the coordinate. A press held still
for half a second goes to `mapLongPressed` the same way.

## For a screen reader

The view is labelled "Map", and its value is the centre and zoom in words
("51.5074 N, 0.1278 W, zoom 10"), kept up to date as the map moves. Each marker
on the screen is an element of its own, read by its label (or its id when it has
none).

## Topics

[map](#map) · [delegate](#delegate) · [UXMapViewDelegate](#uxmapviewdelegate)

### map

```c
UXMap* map
```

The camera, tiles and annotations. See [`UXMap`](/versions/1.1/compiler/api/uxkit/uxmap/).

### delegate

```c
weak : UXMapViewDelegate* delegate
```

### UXMapViewDelegate

```c
protocol UXMapViewDelegate
    {
    optional void mapTapped(UXMapView* v, u8* ident, double lat, double lon);
    optional void mapLongPressed(UXMapView* v, u8* ident, double lat, double lon);
    optional void mapMoved(UXMapView* v);
    }
```

`mapMoved` comes after every pan and zoom, whether by the user or by code.

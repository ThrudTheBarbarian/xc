---
title: UXQRView
description: "A view showing a QR code, and UXQRCode, which makes one: what a pairing or safety-code screen shows for another phone to scan."
slug: versions/1.1/compiler/api/uxkit/uxqrview
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXQRView` shows a QR code: dark modules on white, with the four-module quiet
zone that a reader needs. Each module is a whole number of pixels, so the edges
stay sharp, and the code is centred in the view. A device-pairing screen or a
safety-code sheet shows one for the other phone to scan.

```c
#import "UXQRView.xc"
```

```c
UXQRView* qr = new UXQRView();
content.addSubview(qr, UXGeom.make((i16)20, (i16)20, (i16)240, (i16)240));
qr.setText((u8*)"e3pair:v1:6Q2Z9A7B-KX4M-PL8R");
```

### setText / setData

```c
void setText(u8* s)
void setData(u8* data, i32 n)
```

The code for a C string, or for `n` bytes. The view redraws.

### setLevel

```c
void setLevel(i32 l)
```

The error-correction level: `UX_QR_L`, `UX_QR_M` (the default), `UX_QR_Q` or
`UX_QR_H`. A higher level lets more of the code be lost, to a smudge or a logo,
and still be read, at the cost of a bigger code. Set it before the text.

### moduleSize / qrCode

```c
i32       moduleSize(void)
UXQRCode* qrCode(void)
```

The pixels per module at the view's size: `0` when there is no code, or when the
code and its quiet zone don't fit. Make the view at least `(size + 8) * 2`
pixels square. `qrCode` is the code itself.

## UXQRCode

```c
#import "UXQRCode.xc"

static UXQRCode* encode(u8* data, i32 n, i32 ecl)
static UXQRCode* encodeText(u8* s, i32 ecl)
bool dark(i32 x, i32 y)
```

`UXQRCode` makes the code ([ISO/IEC 18004](https://www.iso.org/standard/62021.html))
in byte mode. It takes the smallest version, 1 to 40, that holds the data at
level `ecl`, raises the level as far as that version still allows, and chooses
the mask with the lowest penalty. `encode` returns `0` when the data doesn't fit
version 40 (2953 bytes at `UX_QR_L`).

The result has `version`, `size` (modules a side, `17 + 4 * version`), `ecl`
(the level it was made at) and `mask`. `dark(x, y)` is true for a dark module at
column `x`, row `y`, without the quiet zone. Draw it yourself, or use `UXQRView`.

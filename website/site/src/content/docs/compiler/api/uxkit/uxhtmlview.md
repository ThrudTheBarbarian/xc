---
title: UXHTMLView
description: "A sandboxed HTML view: shows a page the application supplies, with no script, no network and no navigation."
---

`UXHTMLView` shows an HTML page that the application supplies, and nothing
else. It is made for content the application does not trust, such as an HTML
e-mail. The page's script does not run, and nothing is fetched from the
network. The page never navigates anywhere.

```c
#import "UXHTMLView.xc"
```

Every resource the page names must come from the application. A `cid:` image
or style sheet, carried in the message itself, is asked of the
[delegate](#delegate), which hands back the bytes and their media type, or
nothing. A link the user clicks is not followed. It goes to the delegate,
which decides what to do with it. A link to a place in the page itself
(`#name`) scrolls the page.

The view puts a Content-Security-Policy at the top of every page
(`default-src 'none'`, with images, styles, fonts and media allowed only from
`cid:` and `data:`), so the backend's own lock-down is not the only defence.
The policy does not cover `<link rel=preconnect>` and its kind, so the view
renames every `<link>` element in the page (`<data-link>`). A style sheet named
by a `<link>` is not applied.

| Backend | View |
|---|---|
| macOS | `WKWebView`, with page JavaScript off, a non-persistent data store, a content rule list that blocks every load except `cid:` and `data:`, and a navigation delegate that cancels everything but the page itself. WebKit connects to a link's server while the delegate is still being asked, so a script of the view's own, in a separate content world, hands a clicked link to the application before any navigation begins, and from macOS 14 the data store's connections go to a proxy that cannot be reached. Without the content rule list no page is shown: the page's text is shown instead (see [setTextNote](#settextnote)), and the list is asked for again with the next page. WebKit is loaded when the first view is made, so an application does not link it. |
| iOS | `WKWebView`, locked down as on macOS (the proxy from iOS 17). |
| Android | A `WebView` with JavaScript off, network loads blocked, no file or content access, no storage, no windows and no Safe Browsing lookups. The page's `cid:` parts go in as `data:` addresses, and every other request gets an empty response. |
| GTK | WebKitGTK 6 (the GTK 4 build), opened when the first view is made, so an application does not link it. Page script is off, the network session is ephemeral, a content filter blocks every load but `cid:` and `data:`, a policy handler cancels every navigation but the page's own, and downloads are cancelled. As on macOS, the view's own script hands a clicked link to the application before any navigation begins, the session's connections go to a proxy that cannot be reached (WebKitGTK 2.40 and later), and without the content filter the page's text is shown instead. Where WebKitGTK is not installed, the view shows the page as on GEM, but a click on a link is not reported. |
| Windows | WebView2, from the Evergreen runtime that Windows 10 and 11 install, started without Microsoft's loader DLL. Page script, the default context menus, dev tools, host objects, web messages and script dialogs are off. Every request but `data:` gets an empty response, every navigation but the page's own is cancelled, and new windows are refused. The page's `cid:` parts go in as `data:` addresses, and a meta refresh is taken out first. Where the runtime is not installed, the view shows the page as on GEM, but a click on a link is not reported. |
| Web | An `<iframe>` sandboxed without `allow-scripts`, `allow-forms`, `allow-popups` or `allow-top-navigation`. The page's `cid:` parts go in as `data:` addresses. A meta refresh and the page's own `<base>` are taken out before it is shown, and every link (HTML, SVG and MathML) becomes a place in the page, so a click never leaves it. |
| GEM | A read-only [UXTextView](/compiler/api/uxkit/uxtextview/) of the page as [UXHTMLText](/compiler/api/uxkit/uxhtmltext/) reads it: its paragraphs, styles, lists and links, broken to the view's width, scrolled and selectable. Nothing is fetched or run. A click on a link goes to the delegate. |

## Overview

```c
class Message : Object<UXHTMLViewDelegate>
    {
    UXHTMLResource* htmlViewResource(UXHTMLView* v, u8* url)
        {
        // url is e.g. "cid:part1@example.com": the bytes of that part, or null
        Data* d = self.partFor(url);
        return d ? UXHTMLResource.withData(d, self.typeFor(url)) : (UXHTMLResource*)0;
        }
    void htmlViewLinkActivated(UXHTMLView* v, u8* url)
        {
        // show the real target, then open it in the system browser if the user agrees
        }
    }

UXHTMLView* hv = new UXHTMLView();
hv.setDelegate(message);
content.addSubview(hv, UXGeom.make(0, 0, 600, 400));
hv.setHTML(body);
```

**Finding text.** `UXHTMLView` answers [`UXFindable`](/compiler/api/uxkit/uxfindable/).
In a web view, the app's script marks every match in the page (the page's own
script stays off), the current one stronger and scrolled into view; clearing
the find leaves the page's text as it was. Without a web view to script, the
page's plain text is searched: the count and the current match, nothing
highlighted.

## Topics

[setHTML](#sethtml) · [text](#text) · [setTextNote](#settextnote) · [delegate](#delegate) · [UXHTMLResource](#uxhtmlresource)

### setHTML

```c
void setHTML(u8* html)
```

Shows `html` (UTF-8), replacing the page shown before. The view keeps its own
copy.

### text

```c
u8* text(void)
```

The page's text without its markup, as the drawn view shows it. Script and
style bodies are dropped, the ends of paragraphs, divisions, list items, table
rows and headings and each `<br>` are line breaks, and the common entities
(`&amp;`, `&lt;`, `&gt;`, `&quot;`, `&#39;`, `&apos;` and `&nbsp;`) are decoded.

### setTextNote

```c
static void setTextNote(u8* text)
```

A line shown above the page's text where a web view may not show the page
itself (WebKit without its content rule list): for example, that the message
is shown as plain text. Without a note, only the text is shown.

### delegate

```c
void setDelegate(UXHTMLViewDelegate* d)

protocol UXHTMLViewDelegate
    {
    optional UXHTMLResource* htmlViewResource(UXHTMLView* v, u8* url);
    optional void htmlViewLinkActivated(UXHTMLView* v, u8* url);
    }
```

`htmlViewResource` is asked for each `cid:` resource the page names. It
returns the bytes and their media type, or null, and then the load fails.
`htmlViewLinkActivated` is told of each link the user clicks, with its
address as written in the page. The view does not follow the link. The
delegate is held weakly.

### UXHTMLResource

```c
static UXHTMLResource* withData(Data* d, u8* mime)
```

A resource for the page: its bytes and their media type, such as
`"image/png"`. A null type is `application/octet-stream`.

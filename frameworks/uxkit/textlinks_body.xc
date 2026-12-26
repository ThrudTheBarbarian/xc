// textlinks_body.xc — the checks every backend's test of links in a read-only native UXTextView runs
// (test_*_textlinks.xc): a click on a link reaches the delegate with its address, a click on plain text
// does not, a drag across the link does not, and an editable view does not report clicks.  The
// backend's test gives the press: gTLClick(handle, node, byte, drag), through the platform's own view.
#import <Stdio.xc>
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXTextView.xc"
#import "UXGeometry.xc"

typedef i32 tlClick_t(i32 handle, i32 node, i32 byte, i32 drag);
typedef void tlPump_t();

i32 gTLFails = 0;
void tlck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gTLFails = gTLFails + 1;
        }
    }

class TLLinks : Object<UXTextViewDelegate>
    {
    i32 count;
    bool right;
    void textViewLinkActivated(UXTextView* tv, String* url)
        {
        count = count + (i32)1;
        right = UXStr.same(url.cString(), (u8*)"https://example.com/a");
        }
    }

// "See the site for more words here." with "the site" (bytes 4..12) a link
UXTextView* tlMake(UXView* content)
    {
    UXTextView* tv = new UXTextView();
    tv.setHTMLText((u8*)"<p>See <a href=\"https://example.com/a\">the site</a> for more words here.</p>");
    tv.setEditable(false);
    content.addSubview(tv, UXGeom.make((i16)10, (i16)10, (i16)380, (i16)120));
    return tv;
    }

// Runs the checks on tv (already shown in win, native).  Answers the failures.
i32 tlRun(UXWindow* win, UXTextView* tv, tlClick_t* click, tlPump_t* pump)
    {
    TLLinks* links = new TLLinks();
    tv.delegate = links;
    if (pump != (tlPump_t*)0)
        {
        pump(); // the platform lays the text out before the first press
        }
    tlck(tv.isNative(), "the text view is the platform's own");
    tlck(UXStr.same(tv.linkAt((i32)6).cString(), (u8*)"https://example.com/a"), "the model has the link at byte 6");
    i32 h = win.handle;
    i32 n = (i32)tv.index;
    tlck(click(h, n, (i32)6, (i32)0) != (i32)0, "a press on the link was sent to the platform's view");
    if (pump != (tlPump_t*)0)
        {
        pump();
        }
    tlck(links.count == (i32)1 && links.right, "a click on the link reaches the delegate with its address");
    click(h, n, (i32)20, (i32)0);
    if (pump != (tlPump_t*)0)
        {
        pump();
        }
    tlck(links.count == (i32)1, "a click on plain text does not");
    click(h, n, (i32)5, (i32)1);
    if (pump != (tlPump_t*)0)
        {
        pump();
        }
    tlck(links.count == (i32)1, "a drag from the link does not");
    tv.setEditable(true);
    click(h, n, (i32)6, (i32)0);
    if (pump != (tlPump_t*)0)
        {
        pump();
        }
    tlck(links.count == (i32)1, "in an editable view a click on a link only places the caret");
    return gTLFails;
    }

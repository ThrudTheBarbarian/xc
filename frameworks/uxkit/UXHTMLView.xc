// UXHTMLView.xc — a sandboxed HTML view: shows a page the app supplies, and nothing else.
//
// What a mail client needs to show an HTML message without the message being able to act: no script
// runs, nothing is fetched from the network, nothing navigates.  The content and every resource it
// names come from the app: a cid: reference (an image or style sheet carried in the message itself)
// is asked of the delegate, which hands back the bytes and their type, or nothing.  A link the user
// activates is not followed but handed to the delegate, which decides what to do with it.
//
// Where the backend has a native web view (WKWebView, WebView2, an Android WebView, WebKitGTK, a
// sandboxed iframe) the view is that, locked down by the backend: script off, every load other than
// cid: and data: blocked, navigation cancelled.  On top of that the view itself puts a
// Content-Security-Policy at the top of every page (default-src 'none'), so one backend's mistake is
// not enough to reach the network.  A backend with no web view (GEM) draws the page's text alone.
#import "UXView.xc"
#import "UXGraphics.xc"
#import "UXGeometry.xc"
#import "UXViewDriver.xc"
#import "UXString.xc"
#import "Data.xc"
#import "Array.xc"
#import "String.xc"
#import "UXFind.xc"
#import "UXHTMLText.xc"
#import "UXTextView.xc" // the page where there is no web view: a read-only text view of it

String* gUXHTMLTextNote; // the line over a page's text when the page itself may not be shown (setTextNote)

// Set once the backend has been asked to warm its web view machinery (htmlViewWarm, #1571).
bool gUXHTMLViewWarmed;

#define UX_HTML_PAD 6   // the drawn view's inset
#define UX_HTML_SIZE 13 // the drawn view's text size
#define UX_HTML_LINE 17 // the drawn view's line spacing

// A resource the delegate supplies for a cid: (or other) reference: its bytes and their media type.
class UXHTMLResource : Object
    {
    u8* ownMimeType; // the copy of mimeType this object keeps (freed with it)
    void dealloc(void)
        {
        UXStr.drop(ownMimeType);
        }
    Data* bytes;
    u8* mimeType; // e.g. "image/png"; null is application/octet-stream
    String* url;  // set by nativeParts: the reference it answers
    void init(void)
        {
        bytes = (Data*)0;
        mimeType = (u8*)0;
        url = (String*)0;
        }
    u8* mimeOrDefault(void)
        {
        return mimeType != (u8*)0 ? mimeType : (u8*)"application/octet-stream";
        }
    static UXHTMLResource* withData(Data* d, u8* mime)
        {
        UXHTMLResource* r = new UXHTMLResource();
        r.bytes = d;
        r.ownMimeType = UXStr.keep(mime);
        r.mimeType = r.ownMimeType;
        return r;
        }
    }

protocol UXHTMLViewDelegate
    {
    // The bytes for a resource the page names (url is e.g. "cid:part1@example.com"), or null.
    optional UXHTMLResource* htmlViewResource(UXHTMLView * v, u8 * url);
    // The user activated a link (a click or a tap).  The view does not follow it.
    optional void htmlViewLinkActivated(UXHTMLView * v, u8 * url);
    }

class UXHTMLView : UXView<UXFindable, UXTextViewDelegate>
    {
    UXFindState* htmlFind; // a find (UXFindable): its count and current match; the marks live in the page
    weak : UXHTMLViewDelegate* delegate;
    Data* document; // the page as loaded: the policy, then the app's HTML (NUL-terminated)
    Data* plain;    // the page's text, for a backend with no web view (NUL-terminated)
    Data* shown;    // the page as the app gave it, without its <link>s (NUL-terminated)
    UXTextView* drawn; // no web view: the page's text and styles, wrapped, scrolled, its links clickable
    i32 nativeWin;
    i32 nativeNode;

    void init(void)
        {
        super.init();
        delegate = (UXHTMLViewDelegate*)0;
        document = (Data*)0;
        plain = (Data*)0;
        shown = (Data*)0;
        drawn = (UXTextView*)0;
        nativeWin = (i32)-1;
        nativeNode = (i32)-1;
        self.warmOnce();
        }

    // Give the backend one chance to prepare its web view machinery, before a window lays the view out:
    // once per process, and only where the backend has a warm hook (#1571).
    void warmOnce(void)
        {
        if (gUXHTMLViewWarmed || gDriver == (UXViewDriver*)0)
            {
            return;
            }
        callback f void(void) = &gDriver.htmlViewWarm;
        if (!f)
            {
            gUXHTMLViewWarmed = true;
            return;
            }
        gUXHTMLViewWarmed = true;
        f();
        }

    UXKind kind(void)
        {
        callback f void(i32 handle, i32 node, u8 * html, i32 nbytes) = &gDriver.htmlViewLoad;
        if (!f)
            {
            return UXKindView;
            }
        callback a i32(void) = &gDriver.htmlViewAvailable;
        if (!a) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            return UXKindHTMLView; // no availability check: it is there
            }
        if (a() == (i32)0)
            {
            return UXKindView;
            }
        return UXKindHTMLView;
        }

    // The backend finds the view from its node (to attach the native view and ask for resources).
    void attachTo(UXViewTree* t, UXRect frame)
        {
        self.warmOnce();
        super.attachTo(t, frame);
        t.setPeerOf(index, (pointer)self);
        self.showDrawn();
        }

    // Where the backend has no web view, the page goes into a read-only UXTextView filling the view:
    // UXHTMLText's reading of it (paragraphs, styles, lists, links; nothing fetched or run), broken to
    // the width, scrolled, selectable, and a click on a link goes to the delegate as a web view's does.
    // Made once the view is in a tree (a child needs one).
    void showDrawn(void)
        {
        if (self.kind() != UXKindView || owner == (UXViewTree*)0)
            {
            return;
            }
        if (drawn == (UXTextView*)0)
            {
            drawn = new UXTextView();
            drawn.setEditable(false);
            drawn.delegate = self;
            self.addSubview(drawn, self.bounds());
            drawn.setAutoresizeMask((i32)UX_FLEX_WIDTH | (i32)UX_FLEX_HEIGHT);
            }
        drawn.setHTMLText(shown != (Data*)0 ? shown.bytes() : (u8*)"");
        }
    void textViewLinkActivated(UXTextView* tv, String* url)
        {
        self.nativeLinkActivated(url.cString());
        }

    void setDelegate(UXHTMLViewDelegate* d)
        {
        delegate = d;
        }

    bool isNative(void)
        {
        return nativeWin >= (i32)0;
        }

    // The policy every page starts with: nothing may load from anywhere but the message itself.
    static u8* policy(void)
        {
        return (u8*)"<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; img-src cid: data:; style-src 'unsafe-inline' cid: data:; font-src cid: data:; media-src cid: data:; form-action 'none'; base-uri 'none'\"><meta name=\"referrer\" content=\"no-referrer\">";
        }

    // The page with every "<link" made a "<data-link", wherever it stands: <link rel=preconnect> connects
    // to a server and no policy in the page stops it.  A tag's name can't be written another way.  A style
    // sheet named by a <link> is lost with it, one the message carries too.  NUL-terminated.
    static Data* withoutLinks(u8* h)
        {
        i32 n = UXHTMLView.lenOf(h);
        Data* out = Data.withCapacity((u32)(n + (i32)1));
        i32 from = (i32)0;
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            if (h[i] == (u8)'<' && UXHTMLView.startsNoCase(&h[i], (u8*)"<link"))
                {
                out.appendBytes(&h[from], (u32)(i - from));
                out.appendBytes((u8*)"<data-", (u32)6);
                from = i + (i32)1;
                }
            }
        out.appendBytes(&h[from], (u32)(n - from));
        out.appendByte((u8)0);
        return out;
        }

    // For a backend whose web view can't be trusted with the page now (WebKit without its content rule
    // list): the app's line, then the page's text.
    static void setTextNote(u8* text)
        {
        gUXHTMLTextNote = String.withCString(text);
        }
    static String* textInstead(u8* html)
        {
        String* out = new String();
        if (gUXHTMLTextNote != (String*)0)
            {
            out.append(gUXHTMLTextNote);
            out.appendCString((u8*)"\n\n");
            }
        out.append(UXHTMLText.plainText(UXHTMLText.toAttributed(html)));
        return out;
        }

    // Show html (UTF-8).  The view keeps its own copy.
    void setHTML(u8* html)
        {
        self.warmOnce();
        Data* clean = UXHTMLView.withoutLinks(html != (u8*)0 ? html : (u8*)"");
        u8* src = clean.bytes();
        u8* pol = UXHTMLView.policy();
        Data* d = Data.withCapacity((u32)(UXHTMLView.lenOf(pol) + UXHTMLView.lenOf(src) + (i32)1));
        d.appendBytes(pol, (u32)UXHTMLView.lenOf(pol));
        d.appendBytes(src, (u32)UXHTMLView.lenOf(src));
        d.appendByte((u8)0);
        document = d;
        plain = UXHTMLView.textOf(src);
        shown = clean;
        self.push();
        self.showDrawn();
        self.setNeedsDisplay();
        }

    // The page as the backend loads it (the policy first), and its length without the NUL.
    u8* documentBytes(void)
        {
        return document != (Data*)0 ? document.bytes() : (u8*)"";
        }
    i32 documentLength(void)
        {
        return document != (Data*)0 ? (i32)document.length() - (i32)1 : (i32)0;
        }
    // The page's text, as the drawn view shows it.
    u8* text(void)
        {
        return plain != (Data*)0 ? plain.bytes() : (u8*)"";
        }

    void push(void)
        {
        if (!self.isNative())
            {
            return;
            }
        callback f void(i32 handle, i32 node, u8 * html, i32 nbytes) = &gDriver.htmlViewLoad;
        if (f)
            {
            f(nativeWin, nativeNode, self.documentBytes(), self.documentLength());
            }
        }

    // The page's answer to a JavaScript expression, as text (document.body.innerText, say), evaluated
    // by the app through the platform's web view once the page has loaded; the page's own script stays
    // off.  nil where the backend has no web view to ask (or it failed).  A program built against the
    // library (#use <UXKit>) asks here rather than calling a backend's function.
    String* evaluate(u8* expr)
        {
        if (!self.isNative())
            {
            return (String*)0;
            }
        callback f i32(i32 handle, i32 node, u8 * e, u8 * o, i32 c) = &gDriver.htmlViewEvaluate;
        if (!f)
            {
            return (String*)0;
            }
        u8* out = new u8[(i32)65536];
        String* r = (String*)0;
        if (f(nativeWin, nativeNode, expr, out, (i32)65536) != (i32)0)
            {
            r = String.withCString(out);
            }
        delete out;
        return r;
        }

    // ---- finding (UXFindable) ----------------------------------------------------------------
    // In a web view the page's text is searched and every match marked in place (a <mark>, the current
    // one stronger and scrolled to) by the app's script through the web view (evaluate), the page's own
    // script still off.  Without a web view the page's plain text is searched: the count and the
    // current match, nothing highlighted.  Without matchCase, letters match in either case.
    UXFindState* htmlFinder(void)
        {
        if (htmlFind == (UXFindState*)0)
            {
            htmlFind = new UXFindState();
            }
        return htmlFind;
        }
    // text as a JavaScript string literal
    static String* jsQuote(u8* text)
        {
        String* out = String.withCString((u8*)"\"");
        for (i32 i = (i32)0; text[i] != (u8)0; i = i + (i32)1)
            {
            u8 c = text[i];
            if (c == (u8)'"' || c == (u8)'\\')
                {
                out.append(String.withCString(c == (u8)'"' ? (u8*)"\\\"" : (u8*)"\\\\"));
                }
            else if (c < (u8)32)
                {
                out.append(String.withFormat("\\u%04x", (i32)c));
                }
            else
                {
                out.append(String.withBytes(&text[i], (u32)1));
                }
            }
        out.append(String.withCString((u8*)"\""));
        return out;
        }
    i32 find(u8* text, bool forward, bool matchCase)
        {
        UXFindState* st = self.htmlFinder();
        st.clear();
        if (text == (u8*)0 || text[0] == (u8)0)
            {
            self.clearFind();
            return (i32)0;
            }
        st.needle = String.withCString(text);
        st.matchCase = matchCase;
        String* got = self.evaluate(String.withFormat("%s(%s,%s)", (u8*)"(function(q,cs){var d=document,W=window;var ms=d.querySelectorAll('mark[data-uxf]');for(var i=0;i<ms.length;i++){var m=ms[i],p=m.parentNode;p.replaceChild(d.createTextNode(m.textContent),m);p.normalize();}W.__uxfM=[];if(!q||!d.body)return '0';var w=d.createTreeWalker(d.body,4,null),nodes=[],n;while((n=w.nextNode())){var t=n.parentNode?n.parentNode.nodeName:'';if(t!=='SCRIPT'&&t!=='STYLE')nodes.push(n);}var qq=cs?q:q.toLowerCase();nodes.forEach(function(tn){var s=tn.nodeValue,ss=cs?s:s.toLowerCase(),i=0,k,parts=[];while((k=ss.indexOf(qq,i))>=0){parts.push(k);i=k+q.length;}if(!parts.length)return;var f=d.createDocumentFragment(),last=0;parts.forEach(function(a){f.appendChild(d.createTextNode(s.slice(last,a)));var m=d.createElement('mark');m.setAttribute('data-uxf','');m.textContent=s.slice(a,a+q.length);f.appendChild(m);W.__uxfM.push(m);last=a+q.length;});f.appendChild(d.createTextNode(s.slice(last)));tn.parentNode.replaceChild(f,tn);});return String(W.__uxfM.length);})", UXHTMLView.jsQuote(text).cString(),
                                                      matchCase ? (u8*)"true" : (u8*)"false").cString());
        i32 n = (i32)0;
        if (got != (String*)0)
            {
            u8* gs = got.cString();
            for (i32 g = (i32)0; gs[g] >= (u8)'0' && gs[g] <= (u8)'9'; g = g + (i32)1)
                {
                n = n * (i32)10 + (i32)(gs[g] - (u8)'0');
                }
            for (i32 k = (i32)0; k < n; k = k + (i32)1)
                {
                st.ranges.add(Range.make(k, (i32)1));
                }
            }
        else if (plain != (Data*)0)
            {
            st.ranges = UXFindMatcher.matches(plain.bytes(), (i32)plain.length(), text, matchCase, st.wholeWord);
            n = st.count();
            }
        st.current = n > (i32)0 ? (forward ? (i32)0 : n - (i32)1) : (i32)-1;
        self.showHTMLFindMatch();
        return n;
        }
    i32 findNext(void)
        {
        i32 k = self.htmlFinder().step(true);
        self.showHTMLFindMatch();
        return k;
        }
    i32 findPrevious(void)
        {
        i32 k = self.htmlFinder().step(false);
        self.showHTMLFindMatch();
        return k;
        }
    i32 currentMatch(void)
        {
        return self.htmlFinder().current + (i32)1;
        }
    i32 matchCount(void)
        {
        return self.htmlFinder().count();
        }
    void clearFind(void)
        {
        self.htmlFinder().clear();
        self.evaluate(String.withFormat("%s(%s,false)", (u8*)"(function(q,cs){var d=document,W=window;var ms=d.querySelectorAll('mark[data-uxf]');for(var i=0;i<ms.length;i++){var m=ms[i],p=m.parentNode;p.replaceChild(d.createTextNode(m.textContent),m);p.normalize();}W.__uxfM=[];if(!q||!d.body)return '0';var w=d.createTreeWalker(d.body,4,null),nodes=[],n;while((n=w.nextNode())){var t=n.parentNode?n.parentNode.nodeName:'';if(t!=='SCRIPT'&&t!=='STYLE')nodes.push(n);}var qq=cs?q:q.toLowerCase();nodes.forEach(function(tn){var s=tn.nodeValue,ss=cs?s:s.toLowerCase(),i=0,k,parts=[];while((k=ss.indexOf(qq,i))>=0){parts.push(k);i=k+q.length;}if(!parts.length)return;var f=d.createDocumentFragment(),last=0;parts.forEach(function(a){f.appendChild(d.createTextNode(s.slice(last,a)));var m=d.createElement('mark');m.setAttribute('data-uxf','');m.textContent=s.slice(a,a+q.length);f.appendChild(m);W.__uxfM.push(m);last=a+q.length;});f.appendChild(d.createTextNode(s.slice(last)));tn.parentNode.replaceChild(f,tn);});return String(W.__uxfM.length);})", (u8*)"\"\"").cString());
        }
    void showHTMLFindMatch(void)
        {
        if (self.htmlFinder().current >= (i32)0)
            {
            self.evaluate(String.withFormat("%s(%d)", (u8*)"(function(c){var M=window.__uxfM||[];for(var k=0;k<M.length;k++){M[k].style.backgroundColor=k===c?'#ff9600':'';}if(M[c])M[c].scrollIntoView({block:'center'});return String(M.length);})", self.htmlFinder().current).cString());
            }
        }

    // ---- from the backend ------------------------------------------------------------------
    // Its native frame was taken down (UXViewDriver.structNodeGone): put back, it gets a new one.
    void nativeGone(void)
        {
        nativeWin = (i32)-1;
        nativeNode = (i32)-1;
        }
    void nativeAttach(i32 handle, i32 node)
        {
        nativeWin = handle;
        nativeNode = node;
        self.push();
        }
    // The page names a resource: the delegate's bytes for it, or null (the load fails).
    UXHTMLResource* nativeResource(u8* url)
        {
        if (delegate == (UXHTMLViewDelegate*)0 || url == (u8*)0)
            {
            return (UXHTMLResource*)0;
            }
        // htmlViewResource is optional: a delegate without it leaves a null
        // slot, which a direct call jumped through (#1758).
        callback f UXHTMLResource*(UXHTMLView* v, u8* u) = &delegate.htmlViewResource;
        if (!f)
            {
            return (UXHTMLResource*)0;
            }
        return f(self, url);
        }
    // For a backend that cannot ask as the page loads (the web's frame, Android's WebView, whose
    // requests come on another thread): every cid: part the page names that the delegate has, each
    // asked for once, with its url set.
    Array* nativeParts(u8* html)
        {
        Array* got = new Array();
        Array* seen = new Array();
        u8 ref[512];
        i32 at = UXHTMLView.nextCid(html, (i32)0, &ref[0], (i32)512);
        while (at >= (i32)0 && seen.count() < (u32)256)
            {
            bool dup = false;
            for (u32 k = (u32)0; k < seen.count(); k = k + (u32)1)
                {
                String* s = (String* ?)seen.get(k);
                if (s != (String*)0 && UXHTMLView.same(s.cString(), &ref[0]))
                    {
                    dup = true;
                    }
                }
            if (!dup)
                {
                String* u = String.withCString(&ref[0]);
                seen.add(u);
                UXHTMLResource* r = self.nativeResource(&ref[0]);
                if (r != (UXHTMLResource*)0 && r.bytes != (Data*)0)
                    {
                    r.url = u;
                    got.add(r);
                    }
                }
            at = UXHTMLView.nextCid(html, at, &ref[0], (i32)512);
            }
        return got;
        }
    // The page with each cid: part the delegate has put in as a data: address, for a browser that has
    // no cid: of its own (WebView2).  NUL-terminated.
    Data* withDataParts(u8* html)
        {
        Array* parts = self.nativeParts(html);
        Data* out = Data.withCapacity((u32)(UXHTMLView.lenOf(html) + (i32)1));
        i32 i = (i32)0;
        while (html[i] != (u8)0)
            {
            bool done = false;
            for (u32 k = (u32)0; k < parts.count() && !done; k = k + (u32)1)
                {
                UXHTMLResource* r = (UXHTMLResource* ?)parts.get(k);
                if (r != (UXHTMLResource*)0 && UXHTMLView.starts(&html[i], r.url.cString()))
                    {
                    u8* pre = (u8*)"data:";
                    out.appendBytes(pre, (u32)5);
                    u8* m = r.mimeOrDefault();
                    out.appendBytes(m, (u32)UXHTMLView.lenOf(m));
                    out.appendBytes((u8*)";base64,", (u32)8);
                    UXHTMLView.base64Into(out, r.bytes.bytes(), (i32)r.bytes.length());
                    i = i + UXHTMLView.lenOf(r.url.cString());
                    done = true;
                    }
                }
            if (!done)
                {
                out.appendByte(html[i]);
                i = i + (i32)1;
                }
            }
        out.appendByte((u8)0);
        return out;
        }
    // The page without its <meta http-equiv="refresh"> tags (a backend that cannot tell a refresh from
    // a click: WebView2 reports one as user-initiated).  NUL-terminated.
    static Data* withoutRefresh(u8* h)
        {
        Data* out = Data.withCapacity((u32)(UXHTMLView.lenOf(h) + (i32)1));
        i32 i = (i32)0;
        while (h[i] != (u8)0)
            {
            if (h[i] == (u8)'<' && (h[i + 1] == (u8)'m' || h[i + 1] == (u8)'M') && UXHTMLView.startsNoCase(&h[i], (u8*)"<meta"))
                {
                i32 j = i;
                while (h[j] != (u8)0 && h[j] != (u8)'>')
                    {
                    j = j + (i32)1;
                    }
                if (UXHTMLView.hasNoCase(&h[i], j - i, (u8*)"http-equiv") && UXHTMLView.hasNoCase(&h[i], j - i, (u8*)"refresh"))
                    {
                    i = h[j] != (u8)0 ? j + (i32)1 : j;
                    continue;
                    }
                }
            out.appendByte(h[i]);
            i = i + (i32)1;
            }
        out.appendByte((u8)0);
        return out;
        }
    static bool startsNoCase(u8* s, u8* p)
        {
        i32 i = (i32)0;
        while (p[i] != (u8)0)
            {
            u8 a = s[i];
            if (a >= (u8)'A' && a <= (u8)'Z')
                {
                a = a + (u8)32;
                }
            if (a != p[i])
                {
                return false;
                }
            i = i + (i32)1;
            }
        return true;
        }
    static bool hasNoCase(u8* s, i32 n, u8* p)
        {
        i32 m = UXHTMLView.lenOf(p);
        for (i32 i = (i32)0; i + m <= n; i = i + (i32)1)
            {
            if (UXHTMLView.startsNoCase(&s[i], p))
                {
                return true;
                }
            }
        return false;
        }
    static void base64Into(Data* out, u8* b, i32 n)
        {
        u8* abc = (u8*)"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
        i32 i = (i32)0;
        while (i + (i32)2 < n)
            {
            u32 v = ((u32)b[i] << (u32)16) | ((u32)b[i + (i32)1] << (u32)8) | (u32)b[i + (i32)2];
            out.appendByte(abc[(v >> (u32)18) & (u32)63]);
            out.appendByte(abc[(v >> (u32)12) & (u32)63]);
            out.appendByte(abc[(v >> (u32)6) & (u32)63]);
            out.appendByte(abc[v & (u32)63]);
            i = i + (i32)3;
            }
        if (n - i == (i32)1)
            {
            u32 v = (u32)b[i] << (u32)16;
            out.appendByte(abc[(v >> (u32)18) & (u32)63]);
            out.appendByte(abc[(v >> (u32)12) & (u32)63]);
            out.appendByte((u8)'=');
            out.appendByte((u8)'=');
            }
        else if (n - i == (i32)2)
            {
            u32 v = ((u32)b[i] << (u32)16) | ((u32)b[i + (i32)1] << (u32)8);
            out.appendByte(abc[(v >> (u32)18) & (u32)63]);
            out.appendByte(abc[(v >> (u32)12) & (u32)63]);
            out.appendByte(abc[(v >> (u32)6) & (u32)63]);
            out.appendByte((u8)'=');
            }
        }
    // The user activated a link: to the delegate, never followed.
    void nativeLinkActivated(u8* url)
        {
        if (delegate != (UXHTMLViewDelegate*)0 && url != (u8*)0)
            {
            // htmlViewLinkActivated is optional (#1758).
            callback f void(UXHTMLView* v, u8* u) = &delegate.htmlViewLinkActivated;
            if (f)
                {
                f(self, url);
                }
            }
        }

    // ---- the drawn view: the text view of the page (showDrawn), or before one is made the page's text
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        g.fillRectRGB(b, (i32)255, (i32)255, (i32)255);
        if (drawn != (UXTextView*)0)
            {
            return;
            }
        u8* t = self.text();
        i32 y = (i32)UX_HTML_PAD + (i32)UX_HTML_SIZE;
        u8 line[512];
        i32 n = (i32)0;
        i32 i = (i32)0;
        while (y < (i32)b.h)
            {
            u8 c = t[i];
            if (c == (u8)0 || c == (u8)'\n' || n == (i32)511)
                {
                line[n] = (u8)0;
                g.drawText(&line[0], (i32)UX_HTML_PAD, (i32)y, (i32)1, (i32)UX_HTML_SIZE);
                y = y + (i32)UX_HTML_LINE;
                n = (i32)0;
                if (c == (u8)0)
                    {
                    return;
                    }
                }
            else
                {
                line[n] = c;
                n = n + (i32)1;
                }
            i = i + (i32)1;
            }
        }

    // The text of an HTML page: tags dropped, script and style bodies dropped, line breaks for the
    // block ends, the common entities decoded.  NUL-terminated.
    static Data* textOf(u8* h)
        {
        Data* out = Data.withCapacity((u32)(UXHTMLView.lenOf(h) + (i32)1));
        i32 i = (i32)0;
        bool skip = false; // inside <script> or <style>
        while (h[i] != (u8)0)
            {
            u8 c = h[i];
            if (c == (u8)'<')
                {
                // the tag's name, lower-cased, without a leading '/'
                i32 j = i + (i32)1;
                bool closing = false;
                if (h[j] == (u8)'/')
                    {
                    closing = true;
                    j = j + (i32)1;
                    }
                u8 name[16];
                i32 k = (i32)0;
                while (h[j] != (u8)0 && k < (i32)15 && ((h[j] >= (u8)'a' && h[j] <= (u8)'z') || (h[j] >= (u8)'A' && h[j] <= (u8)'Z') || (h[j] >= (u8)'0' && h[j] <= (u8)'9')))
                    {
                    u8 ch = h[j];
                    if (ch >= (u8)'A' && ch <= (u8)'Z')
                        {
                        ch = ch + (u8)32;
                        }
                    name[k] = ch;
                    k = k + (i32)1;
                    j = j + (i32)1;
                    }
                name[k] = (u8)0;
                while (h[j] != (u8)0 && h[j] != (u8)'>')
                    {
                    j = j + (i32)1;
                    }
                if (UXHTMLView.same(&name[0], (u8*)"script") || UXHTMLView.same(&name[0], (u8*)"style"))
                    {
                    skip = !closing;
                    }
                else if (!skip && (UXHTMLView.same(&name[0], (u8*)"br") || (closing && (UXHTMLView.same(&name[0], (u8*)"p") || UXHTMLView.same(&name[0], (u8*)"div") || UXHTMLView.same(&name[0], (u8*)"tr") || UXHTMLView.same(&name[0], (u8*)"li") || (name[0] == (u8)'h' && name[1] >= (u8)'1' && name[1] <= (u8)'6' && name[2] == (u8)0)))))
                    {
                    out.appendByte((u8)'\n');
                    }
                i = h[j] != (u8)0 ? j + (i32)1 : j;
                continue;
                }
            if (skip)
                {
                i = i + (i32)1;
                continue;
                }
            if (c == (u8)'&')
                {
                i32 used = (i32)0;
                u8 ch = UXHTMLView.entity(&h[i], &used);
                if (used > (i32)0)
                    {
                    out.appendByte(ch);
                    i = i + used;
                    continue;
                    }
                }
            if (c == (u8)'\r')
                {
                i = i + (i32)1;
                continue;
                }
            out.appendByte(c);
            i = i + (i32)1;
            }
        out.appendByte((u8)0);
        return out;
        }
    // The next cid: reference in h at or after from: copied into out (capacity cap, NUL-terminated) and
    // the index just past it returned, or -1 when there is none.  A reference ends at a quote, a
    // bracket, white space or a '>' -- the places it can stand in markup and in CSS url().
    static i32 nextCid(u8* h, i32 from, u8* out, i32 cap)
        {
        i32 i = from;
        while (h[i] != (u8)0)
            {
            if ((h[i] == (u8)'c' || h[i] == (u8)'C') && (h[i + 1] == (u8)'i' || h[i + 1] == (u8)'I') &&
                (h[i + 2] == (u8)'d' || h[i + 2] == (u8)'D') && h[i + 3] == (u8)':')
                {
                i32 n = (i32)0;
                i32 j = i;
                while (h[j] != (u8)0 && h[j] != (u8)'"' && h[j] != (u8)'\'' && h[j] != (u8)')' && h[j] != (u8)'(' &&
                       h[j] != (u8)'>' && h[j] != (u8)'<' && h[j] != (u8)' ' && h[j] != (u8)'\t' && h[j] != (u8)'\n' &&
                       h[j] != (u8)'\r')
                    {
                    if (n < cap - (i32)1)
                        {
                        out[n] = h[j];
                        n = n + (i32)1;
                        }
                    j = j + (i32)1;
                    }
                out[n] = (u8)0;
                // "cid:" in running text (followed by nothing) is not a reference
                if (n > (i32)4)
                    {
                    return j;
                    }
                i = j;
                continue;
                }
            i = i + (i32)1;
            }
        return (i32)-1;
        }
    static i32 lenOf(u8* s)
        {
        i32 n = (i32)0;
        while (s[n] != (u8)0)
            {
            n = n + (i32)1;
            }
        return n;
        }
    static bool same(u8* a, u8* b)
        {
        i32 i = (i32)0;
        while (a[i] != (u8)0 && a[i] == b[i])
            {
            i = i + (i32)1;
            }
        return a[i] == b[i];
        }
    // The character an entity at s stands for, and how many bytes it takes (0: not one we decode).
    static u8 entity(u8* s, i32* used)
        {
        used[0] = (i32)0;
        if (UXHTMLView.starts(s, (u8*)"&amp;")) { used[0] = (i32)5; return (u8)'&'; }
        if (UXHTMLView.starts(s, (u8*)"&lt;")) { used[0] = (i32)4; return (u8)'<'; }
        if (UXHTMLView.starts(s, (u8*)"&gt;")) { used[0] = (i32)4; return (u8)'>'; }
        if (UXHTMLView.starts(s, (u8*)"&quot;")) { used[0] = (i32)6; return (u8)'"'; }
        if (UXHTMLView.starts(s, (u8*)"&#39;")) { used[0] = (i32)5; return (u8)'\''; }
        if (UXHTMLView.starts(s, (u8*)"&apos;")) { used[0] = (i32)6; return (u8)'\''; }
        if (UXHTMLView.starts(s, (u8*)"&nbsp;")) { used[0] = (i32)6; return (u8)' '; }
        return (u8)0;
        }
    static bool starts(u8* s, u8* p)
        {
        i32 i = (i32)0;
        while (p[i] != (u8)0)
            {
            if (s[i] != p[i])
                {
                return false;
                }
            i = i + (i32)1;
            }
        return true;
        }
    }

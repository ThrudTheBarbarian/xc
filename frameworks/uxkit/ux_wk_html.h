// ux_wk_html.h -- UXHTMLView's sandboxed WKWebView, shared by the AppKit and iOS shims.  The including
// shim defines UX_WK_FN(name) (its function prefix), UX_WK_MAXW / UX_WK_MAXN, UX_WK_PARENT(h) (the view
// the web view goes in), UX_WK_CTL(h, n) (its strong control table) and UX_WK_MAC (1 on AppKit).
//
// WebKit is loaded on the first HTML view, by name, so nothing that links the shim needs
// -framework WebKit.  Locked down three ways besides the page's own Content-Security-Policy: page
// JavaScript off, a content rule list that blocks every load but cid: and data:, and a navigation
// delegate that lets only the page the toolkit loads through (a link the user activates goes to the
// app instead).  cid: resources are asked of the app through a URL scheme handler; the data store is
// non-persistent, so nothing the page does is kept.
#import <WebKit/WebKit.h>
#include <dlfcn.h>
typedef void (*ux_html_res_fn)(int handle, int node, const char* url, void* reply);
typedef void (*ux_html_link_fn)(int handle, int node, const char* url);
static ux_html_res_fn g_html_resource = 0;
static ux_html_link_fn g_html_link = 0;
static WKContentRuleList* g_html_rules = nil;
static int g_html_rules_done = 0;
static int g_html_rules_started = 0; // the compile was asked for (ak_html_rules_start)
static int g_html_rules_compiled = 0; // …and its completion has run
static void ak_html_rules_start(void);
static WKWebsiteDataStore* g_html_store = nil; // the one non-persistent store, made on first need
void UX_WK_FN(htmlview_set_hooks)(void* resource, void* link)
    {
    g_html_resource = (ux_html_res_fn)resource;
    g_html_link = (ux_html_link_fn)link;
    }
// A resource the app supplies, collected while the hook runs.
typedef struct
    {
    __unsafe_unretained NSData* data; // set through htmlview_reply (retained by the holder below)
    int found;
    char mime[128];
    } ux_html_reply;
static NSMutableArray* g_html_keep = nil;
void UX_WK_FN(htmlview_reply)(void* reply, const unsigned char* bytes, int n, const char* mime)
    {
    ux_html_reply* r = (ux_html_reply*)reply;
    if (!r)
        return;
    NSData* d = [NSData dataWithBytes:bytes length:(NSUInteger)(n > 0 ? n : 0)];
    if (!g_html_keep)
        g_html_keep = [NSMutableArray new];
    [g_html_keep addObject:d];
    r->data = d;
    r->found = 1;
    snprintf(r->mime, sizeof r->mime, "%s", mime && mime[0] ? mime : "application/octet-stream");
    }
@interface UXHtmlGuard : NSObject <WKNavigationDelegate, WKURLSchemeHandler>
@property int handle;
@property int node;
@property int loading; // the toolkit's own load is under way
@end
@implementation UXHtmlGuard
- (void)webView:(WKWebView*)wv decidePolicyForNavigationAction:(WKNavigationAction*)a
    decisionHandler:(void (^)(WKNavigationActionPolicy))decide
    {
    NSURL* u = [[a request] URL];
    // A link to a place in the page itself (#fragment, as a mail's table of contents has) scrolls.  The
    // page is about:blank, an opaque URL, so WebKit hands the link over as about:blank%23name.
    NSString* us = u ? [u absoluteString] : @"";
    if ([a navigationType] == WKNavigationTypeLinkActivated && ([us hasPrefix:@"about:blank#"] || [us hasPrefix:@"about:blank%23"]))
        {
        decide(WKNavigationActionPolicyAllow);
        return;
        }
    if ([a navigationType] == WKNavigationTypeLinkActivated)
        {
        decide(WKNavigationActionPolicyCancel);
        if (g_html_link && u)
            g_html_link(self.handle, self.node, [[u absoluteString] UTF8String]);
        return;
        }
    // Only the page the toolkit loaded (about:blank with its HTML), in the main frame or a frame of it
    // that the page itself made from srcdoc/about:blank.  Everything else, including a meta refresh,
    // a form and a frame with a real address, is cancelled.
    NSString* s = u ? [u scheme] : nil;
    if (s && [s isEqualToString:@"about"])
        {
        decide(WKNavigationActionPolicyAllow);
        return;
        }
    decide(WKNavigationActionPolicyCancel);
    }
- (void)webView:(WKWebView*)wv startURLSchemeTask:(id<WKURLSchemeTask>)task
    {
    NSURL* u = [[task request] URL];
    ux_html_reply r;
    memset(&r, 0, sizeof r);
    if (g_html_resource && u)
        g_html_resource(self.handle, self.node, [[u absoluteString] UTF8String], &r);
    if (!r.found || !r.data)
        {
        [task didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorResourceUnavailable userInfo:nil]];
        [g_html_keep removeAllObjects];
        return;
        }
    NSURLResponse* resp = [[NSURLResponse alloc] initWithURL:u MIMEType:[NSString stringWithUTF8String:r.mime]
                                       expectedContentLength:(NSInteger)[r.data length] textEncodingName:nil];
    [task didReceiveResponse:resp];
    [task didReceiveData:r.data];
    [task didFinish];
    [g_html_keep removeAllObjects];
    }
- (void)webView:(WKWebView*)wv stopURLSchemeTask:(id<WKURLSchemeTask>)task
    {
    }
@end
static NSMutableDictionary* g_html_guards = nil; // "handle/node" -> UXHtmlGuard (the web view holds its delegate weakly)
static int ak_webkit(void)
    {
    static int state = 0; // 0 untried, 1 loaded, -1 absent
    if (state == 0)
        {
        // by dlopen, which a simulator's dyld resolves inside its own runtime root
        state = (dlopen("/System/Library/Frameworks/WebKit.framework/WebKit", RTLD_NOW) && NSClassFromString(@"WKWebView")) ? 1 : -1;
        // The sandbox's rule list compiles asynchronously: start it now, when WebKit is first
        // asked for, so the first web view finds it done rather than waiting on it (#1571).
        if (state > 0)
            ak_html_rules_start();
        }
    return state > 0;
    }
// The rule list: block everything, then let cid: and data: (and the page itself) through.  Compiled
// once, asynchronously: started when WebKit is first loaded (ak_html_rules_start), and the first
// view waits on the run loop only for whatever of it is left.
static void ak_html_rules_start(void)
    {
    if (g_html_rules_started)
        return;
    g_html_rules_started = 1;
    Class store = NSClassFromString(@"WKContentRuleListStore");
    if (!store)
        {
        g_html_rules_compiled = 1;
        return;
        }
    // one rule per scheme: WebKit's rule language has no disjunction (a "(cid|data)" fails to compile)
    NSString* json = @"[{\"trigger\":{\"url-filter\":\".*\"},\"action\":{\"type\":\"block\"}},"
                      "{\"trigger\":{\"url-filter\":\"^cid:\"},\"action\":{\"type\":\"ignore-previous-rules\"}},"
                      "{\"trigger\":{\"url-filter\":\"^data:\"},\"action\":{\"type\":\"ignore-previous-rules\"}},"
                      "{\"trigger\":{\"url-filter\":\"^about:\"},\"action\":{\"type\":\"ignore-previous-rules\"}}]";
    [[store defaultStore] compileContentRuleListForIdentifier:@"ux-html-sandbox" encodedContentRuleList:json
                                            completionHandler:^(WKContentRuleList* list, NSError* err) {
                                                g_html_rules = list;
                                                g_html_rules_compiled = 1;
                                            }];
    }
static WKContentRuleList* ak_html_rules(void)
    {
    if (g_html_rules_done)
        return g_html_rules;
    ak_html_rules_start();
    NSDate* limit = [NSDate dateWithTimeIntervalSinceNow:5.0];
    while (!g_html_rules_compiled && [limit timeIntervalSinceNow] > 0)
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    g_html_rules_done = 1;
    return g_html_rules;
    }
// WebKit's non-persistent data store, made once.  Its first creation asks LaunchServices which apps
// open an https URL, on the main thread, and that can stall in the sandbox check (#1571).  The
// backend's htmlViewWarm calls this before any window is laid out; every view then reuses it.
static WKWebsiteDataStore* ak_html_store(void)
    {
    if (!g_html_store)
        g_html_store = [NSClassFromString(@"WKWebsiteDataStore") nonPersistentDataStore];
    return g_html_store;
    }
void UX_WK_FN(htmlview_warm)(void)
    {
    if (!ak_webkit())
        return;
    (void)ak_html_store();
    }
// For the tests: whether the content rule list compiled and is installed in the web views.
int UX_WK_FN(htmlview_has_rules)(void)
    {
    return g_html_rules != nil;
    }
int UX_WK_FN(has_webkit)(void)
    {
    return ak_webkit();
    }
/* The sandboxed web view itself (the HTML view's, and a print job's offscreen one): page script off, the
 * content rules, the navigation guard, cid: through the scheme handler, a non-persistent store.  handle
 * and node are what the resource and link hooks are asked with (a print job: handle 0, node = the job). */
static WKWebView* ux_wk_sandboxed(int handle, int node, CGRect frame)
    {
    if (!ak_webkit())
        return nil;
    WKContentRuleList* rules = ak_html_rules();
    UXHtmlGuard* guard = [UXHtmlGuard new];
    guard.handle = handle;
    guard.node = node;
    WKWebViewConfiguration* cfg = [NSClassFromString(@"WKWebViewConfiguration") new];
    [cfg setWebsiteDataStore:ak_html_store()];
    [cfg setURLSchemeHandler:guard forURLScheme:@"cid"];
    [[cfg preferences] setJavaScriptCanOpenWindowsAutomatically:NO];
    if ([[cfg defaultWebpagePreferences] respondsToSelector:@selector(setAllowsContentJavaScript:)])
        [[cfg defaultWebpagePreferences] setAllowsContentJavaScript:NO];
    else
        [[cfg preferences] setValue:@NO forKey:@"javaScriptEnabled"];
    if (rules)
        [[cfg userContentController] addContentRuleList:rules];
    WKWebView* wv = [[NSClassFromString(@"WKWebView") alloc] initWithFrame:frame configuration:cfg];
    [wv setNavigationDelegate:guard];
    [wv setAllowsBackForwardNavigationGestures:NO];
    if (!g_html_guards)
        g_html_guards = [NSMutableDictionary new];
    g_html_guards[[NSString stringWithFormat:@"%d/%d", handle, node]] = guard;
    return wv;
    }
void UX_WK_FN(make_htmlview)(int handle, int node, int x, int y, int w, int h)
    {
    id content = UX_WK_PARENT(handle);
    if (!content || node < 0 || node >= UX_WK_MAXN || !ak_webkit())
        return;
    WKWebView* wv = ux_wk_sandboxed(handle, node, CGRectMake(x, y, w, h));
    if (!wv)
        return;
#if UX_WK_MAC
    [wv setAllowsMagnification:YES];
#endif
    [content addSubview:wv];
    UX_WK_CTL(handle, node) = wv;
    }
void UX_WK_FN(htmlview_load)(int handle, int node, const char* html, int nbytes)
    {
    if (handle < 0 || handle >= UX_WK_MAXW || node < 0 || node >= UX_WK_MAXN)
        return;
    id v = UX_WK_CTL(handle, node);
    if (!v || !NSClassFromString(@"WKWebView") || ![v isKindOfClass:NSClassFromString(@"WKWebView")])
        return;
    NSString* s = [[NSString alloc] initWithBytes:html length:(NSUInteger)(nbytes > 0 ? nbytes : 0) encoding:NSUTF8StringEncoding];
    [(WKWebView*)v loadHTMLString:(s ? s : @"") baseURL:nil];
    }
// For the tests: wait for the page to finish loading, then evaluate expr through the embedder (page
// script is off; this is evaluateJavaScript, which the page cannot reach) and copy the result as text
// into out.  Returns 1, or 0 on a timeout or an error.
int UX_WK_FN(htmlview_eval)(int handle, int node, const char* expr, char* out, int cap)
    {
    if (cap > 0)
        out[0] = 0;
    if (handle < 0 || handle >= UX_WK_MAXW || node < 0 || node >= UX_WK_MAXN)
        return 0;
    id node_v = UX_WK_CTL(handle, node);
    /* only a web view: a node of another kind (a stale index, a reused window) answers 0, not a crash */
    if (!node_v || !NSClassFromString(@"WKWebView") || ![node_v isKindOfClass:NSClassFromString(@"WKWebView")])
        return 0;
    WKWebView* v = (WKWebView*)node_v;
    NSDate* limit = [NSDate dateWithTimeIntervalSinceNow:10.0];
    while ([v isLoading] && [limit timeIntervalSinceNow] > 0)
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    __block int done = 0;
    __block NSString* res = nil;
    [v evaluateJavaScript:[NSString stringWithUTF8String:expr] completionHandler:^(id val, NSError* err) {
        res = err ? nil : [NSString stringWithFormat:@"%@", val];
        done = err ? -1 : 1;
    }];
    while (!done && [limit timeIntervalSinceNow] > 0)
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    if (done != 1 || !res)
        return 0;
    snprintf(out, (size_t)cap, "%s", [res UTF8String]);
    return 1;
    }
// For the tests: activate the first link in the page (or the one matching selector) the way a click
// does.  The click is dispatched through the embedder, which WebKit treats as a link activation
// (WKNavigationTypeLinkActivated) like a user's; a synthetic event does not reach the web content
// process from an offscreen window.
int UX_WK_FN(htmlview_click_link)(int handle, int node, const char* selector)
    {
    char js[512], out[16];
    snprintf(js, sizeof js, "(function(){var a=document.querySelector('%s');if(!a)return '0';a.click();return '1';})()",
             selector && selector[0] ? selector : "a");
    if (!UX_WK_FN(htmlview_eval)(handle, node, js, out, sizeof out) || out[0] != '1')
        return 0;
    NSDate* limit = [NSDate dateWithTimeIntervalSinceNow:1.0];
    while ([limit timeIntervalSinceNow] > 0)
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    return 1;
    }

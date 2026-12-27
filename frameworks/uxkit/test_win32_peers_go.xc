// test_win32_peers_go.xc — native views taken out of a window are freed, on Win32 (peers_go_body.xc):
// each control's child window is destroyed, and the one put back is made again and pressed.  Run by
// run_peers_go.sh under Wine.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXTextView.xc"
#import "UXTableView.xc"
#import "UXScrollView.xc"

#define BM_CLICK 245
pointer peersCtrl(i32 handle, i32 node)
    {
    if (handle <= (i32)0 || handle >= (i32)64 || gW32TreeOf[handle] == (pointer)0)
        {
        return (pointer)0;
        }
    W32Tree* t = (W32Tree*)gW32TreeOf[handle];
    return node >= (i32)0 && node < t.count ? t.nodes[node].ctrl : (pointer)0;
    }
i32 peersClick(i32 handle, i32 node)
    {
    pointer c = peersCtrl(handle, node);
    if (c == (pointer)0)
        {
        return (i32)0;
        }
    SendMessageA(c, (u32)BM_CLICK, (pointer)0, (pointer)0);
    return (i32)1;
    }
i32 peersNative(i32 handle, i32 node)
    {
    return peersCtrl(handle, node) != (pointer)0 ? (i32)1 : (i32)0;
    }
void peersRun(void)
    {
    MSG msg;
    while (PeekMessageA((pointer)&msg, (pointer)0, (u32)0, (u32)0, (u32)PM_REMOVE) != (i32)0)
        {
        TranslateMessage((pointer)&msg);
        DispatchMessageA((pointer)&msg);
        }
    }
#define PEERS_BACKEND "Win32"
#import "peers_go_body.xc"

void main(void)
    {
    gDriver = new UXWin32Driver();
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    peersGoBody();
    }

// test_copied_strings.xc — every class that keeps a string it is given keeps its own copy.
//
// Each check hands a class a string from a buffer, then overwrites the buffer, as a temporary does
// when it goes (a String's cString, a stack buffer, an array of strings that changes), and reads the
// string back from the class.  Before the copies, a menu or a pop-up showed whatever the buffer held
// by then: a blank menu.  Pure model, no driver.
#import <Stdio.xc>
#import "UXBreadcrumb.xc"
#import "UXCollectionView.xc"
#import "UXColorList.xc"
#import "UXComboBox.xc"
#import "UXDate.xc"
#import "UXFileChooser.xc"
#import "UXFilePanel.xc"
#import "UXFont.xc"
#import "UXGroupBox.xc"
#import "UXHTMLView.xc"
#import "UXKeyValueStore.xc"
#import "UXMenu.xc"
#import "UXNavigationController.xc"
#import "UXPasteboard.xc"
#import "UXPopUpButton.xc"
#import "UXSegmentedControl.xc"
#import "UXTabView.xc"
#import "UXTableView.xc"
#import "UXToolbar.xc"

i32 gFails;
u8 gBuf[64];
u8 gBuf2[64];

bool same(u8* a, u8* b)
    {
    if (a == (u8*)0 || b == (u8*)0)
        {
        return a == b;
        }
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
    }
void ck(u8* what, u8* got, u8* want)
    {
    if (same(got, want))
        {
        Stdio.printf("  ok   %s\n", what);
        }
    else
        {
        Stdio.printf("  FAIL %s: got \"%s\", want \"%s\"\n", what, got != (u8*)0 ? got : (u8*)"(nil)", want != (u8*)0 ? want : (u8*)"(nil)");
        gFails = gFails + (i32)1;
        }
    }
// The buffer, holding s
u8* put(u8* s)
    {
    i32 i = (i32)0;
    while (s[i] != (u8)0 && i < (i32)63)
        {
        gBuf[i] = s[i];
        i = i + (i32)1;
        }
    gBuf[i] = (u8)0;
    return &gBuf[0];
    }
u8* put2(u8* s)
    {
    i32 i = (i32)0;
    while (s[i] != (u8)0 && i < (i32)63)
        {
        gBuf2[i] = s[i];
        i = i + (i32)1;
        }
    gBuf2[i] = (u8)0;
    return &gBuf2[0];
    }
// What a temporary does when it goes: the bytes are something else now
void scrub(void)
    {
    for (i32 i = (i32)0; i < (i32)63; i = i + (i32)1)
        {
        gBuf[i] = (u8)'#';
        gBuf2[i] = (u8)'#';
        }
    gBuf[(i32)63] = (u8)0;
    gBuf2[(i32)63] = (u8)0;
    }

void main(void)
    {
    gFails = (i32)0;

    UXPopUpButton* pop = new UXPopUpButton();
    pop.addItem(put((u8*)"Inbox"), (i32)1);
    pop.addItem(put((u8*)"Sent"), (i32)2);
    scrub();
    ck("UXPopUpButton.addItem: the titles", pop.titleAt((i32)1), (u8*)"Sent");
    ck("...and what the button shows", pop.selectedTitle(), (u8*)"Inbox");

    UXMenuBar* bar = new UXMenuBar();
    UXMenu* m = bar.addMenu(put((u8*)"File"));
    UXMenuItem* it = m.addItem(put((u8*)"Open"), (callback void(UXMenuItem* sender))0);
    it.setName(put((u8*)"openDoc"));
    it.setRole(put2((u8*)"quit"));
    m.setRole(put2((u8*)"help"));
    scrub();
    ck("UXMenuBar.addMenu: the menu's title", m.title, (u8*)"File");
    ck("UXMenu.addItem: the item's title", it.title, (u8*)"Open");
    ck("...and what the menu shows (the item as the driver gets it)", it.encoded(), (u8*)"Open");
    ck("UXMenuItem.setName", it.actionName(), (u8*)"openDoc");
    ck("UXMenuItem.setRole", it.role, (u8*)"quit");
    ck("UXMenu.setRole", m.role, (u8*)"help");

    UXBreadcrumb* bc = new UXBreadcrumb();
    bc.addSegment(put((u8*)"Home"), (i32)0);
    bc.setSeparator(put2((u8*)"/"));
    scrub();
    ck("UXBreadcrumb.addSegment", bc.titleAt((i32)0), (u8*)"Home");
    ck("UXBreadcrumb.setSeparator", bc.separator, (u8*)"/");

    UXCollectionView* cv = new UXCollectionView();
    cv.addItem((Object*)0, put((u8*)"Photo"));
    scrub();
    ck("UXCollectionView.addItem", ((UXCollectionItem* ?)cv.items.get((u16)0)).label, (u8*)"Photo");

    UXColorList* cl = new UXColorList();
    cl.set(put((u8*)"Accent"), UXColor.rgb((u8)1, (u8)2, (u8)3));
    scrub();
    ck("UXColorList.set: the name", ((UXColorEntry* ?)cl.entries.get((u16)0)).name, (u8*)"Accent");

    UXComboBox* cb = new UXComboBox();
    cb.addItem(put((u8*)"London"));
    cb.setText(put2((u8*)"Lon"));
    scrub();
    ck("UXComboBox.addItem", cb.itemAt((i32)0), (u8*)"London");
    ck("UXComboBox.setText", cb.text(), (u8*)"Lon");
    cb.setText(put2((u8*)"Paris"));
    scrub();
    ck("...and again (the previous copy freed)", cb.text(), (u8*)"Paris");

    UXTimeZone* tz = UXTimeZone.make(put((u8*)"CET"), (i32)60);
    UXDateFormatter* df = UXDateFormatter.withPattern(put2((u8*)"yyyy"));
    scrub();
    ck("UXTimeZone.make: the name", tz.name, (u8*)"CET");
    ck("UXDateFormatter.withPattern", df.format(UXDate.make((i32)2026, (i32)12, (i32)12)), (u8*)"2026");
    df.setPattern(put((u8*)"MM"));
    scrub();
    ck("UXDateFormatter.setPattern", df.format(UXDate.make((i32)2026, (i32)12, (i32)12)), (u8*)"12");

    UXFileChooser* fc = new UXFileChooser();
    fc.allowExtension(put((u8*)"eml"));
    fc.setPrompt(put2((u8*)"Attach"));
    scrub();
    ck("UXFileChooser.allowExtension", ((UXFileEntry* ?)fc.extensions.get((u16)0)).name, (u8*)"eml");
    ck("UXFileChooser.setPrompt", fc.promptString(), (u8*)"Attach");
    fc.setSaveName(put((u8*)"draft.eml"));
    scrub();
    ck("UXFileChooser.setSaveName", fc.saveName, (u8*)"draft.eml");
    UXFileEntry* fe = UXFileEntry.make(put((u8*)"notes.md"), false);
    UXFileRow* fr = UXFileRow.make(put2((u8*)"report.txt"), false, (u32)10);
    scrub();
    ck("UXFileEntry.make", fe.name, (u8*)"notes.md");
    ck("UXFileRow.make", fr.name, (u8*)"report.txt");

    UXFont* f = UXFont.make(put((u8*)"Helvetica"), (i16)12);
    UXFont* f2 = f.withFamily(put2((u8*)"Menlo"));
    scrub();
    ck("UXFont.make", f.family, (u8*)"Helvetica");
    ck("UXFont.withFamily", f2.family, (u8*)"Menlo");
    ck("...the font it came from unchanged", f.family, (u8*)"Helvetica");

    UXGroupBox* gb = new UXGroupBox();
    gb.setTitle(put((u8*)"Server"));
    scrub();
    ck("UXGroupBox.setTitle", gb.title, (u8*)"Server");

    UXHTMLResource* hr = UXHTMLResource.withData((Data*)0, put((u8*)"image/png"));
    scrub();
    ck("UXHTMLResource.withData: the type", hr.mimeOrDefault(), (u8*)"image/png");

    UXKeyValueStore* kv = UXKeyValueStore.forDomain(put((u8*)"copytest"));
    kv.registerString(put2((u8*)"signature"), (u8*)"-- ");
    scrub();
    ck("UXKeyValueStore.forDomain", kv.domainName(), (u8*)"copytest");
    kv.registerString((u8*)"greeting", put((u8*)"Hello"));
    scrub();
    ck("UXKeyValueStore.registerString: key and value", kv.stringFor((u8*)"signature"), (u8*)"-- ");
    ck("...the value", kv.stringFor((u8*)"greeting"), (u8*)"Hello");

    UXNavigationController* nav = new UXNavigationController();
    nav.push(put((u8*)"Folders"), (UXView*)0);
    scrub();
    ck("UXNavigationController.push", nav.topTitle(), (u8*)"Folders");

    UXPasteboard* pb = new UXPasteboard();
    pb.setString(put((u8*)"copied text"), put2((u8*)"text/plain"));
    scrub();
    ck("UXPasteboard.setString: type and text", pb.stringForType((u8*)"text/plain"), (u8*)"copied text");
    pb.setString(put((u8*)"again"), (u8*)"text/plain");
    scrub();
    ck("...and a second write replaces it", pb.stringForType((u8*)"text/plain"), (u8*)"again");

    UXSegmentedControl* sc = new UXSegmentedControl();
    sc.addSegment(put((u8*)"Day"), (i32)0);
    scrub();
    ck("UXSegmentedControl.addSegment", sc.labelAt((i32)0), (u8*)"Day");

    UXTabView* tv = new UXTabView();
    tv.addTab(put((u8*)"General"), new UXView());
    scrub();
    ck("UXTabView.addTab", tv.labelAt((i32)0), (u8*)"General");

    UXTableView* tb = new UXTableView();
    tb.addColumn(put((u8*)"Subject"), (i16)200);
    UXSwipeAction* sw = UXSwipeAction.destructiveAction(put2((u8*)"Delete"), (i32)1);
    scrub();
    ck("UXTableView.addColumn", ((UXTableColumn* ?)tb.columns.get((u16)0)).title, (u8*)"Subject");
    ck("UXSwipeAction.destructiveAction", sw.title, (u8*)"Delete");

    UXToolbar* tbar = new UXToolbar();
    tbar.addItem(put((u8*)"reply"), put2((u8*)"Reply"), (i32)1, (i16)60);
    scrub();
    ck("UXToolbar.addItem: the identifier", tbar.itemAt((i32)0).ident, (u8*)"reply");
    ck("...the label", tbar.itemAt((i32)0).label, (u8*)"Reply");
    tbar.setItemIcon((i32)1, put((u8*)"reply"));
    scrub();
    ck("UXToolbar.setItemIcon", tbar.itemAt((i32)0).icon, (u8*)"reply");

    Stdio.printf(gFails == (i32)0 ? "PASS: classes keep their own copies of the strings they are given\n" : "FAIL: %d check(s)\n", gFails);
    }

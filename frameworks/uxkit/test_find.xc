// test_find.xc — finding text (UXFind.xc): the matcher, a find's state, and a UXTextView's find
// (the drawn view, no backend), headless.  UXDocView's find runs in every backend's docview test
// (docview_compose_body.xc), UXFindBar in test_find_bar.xc.
#import <Stdio.xc>
#import "UXFind.xc"
#import "UXTextView.xc"
#import "UXFindBar.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? "ok  " : "FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }

void main(void)
    {
    Stdio.printf("-- the matcher\n");
    u8* hay = (u8*)"Invoice 12: the invoice, INVOICES and invoiced.";
    i32 n = (i32)0;
    while (hay[n] != (u8)0)
        {
        n = n + (i32)1;
        }
    Array<Range>* any = UXFindMatcher.matches(hay, n, (u8*)"invoice", false, false);
    ck(any.count() == (u32)4, "any case: 4 matches (Invoice, invoice, INVOICE-s, invoice-d)");
    ck(any.count() == (u32)4 && ((Range*)any.get((u32)0)).loc == (i32)0 && ((Range*)any.get((u32)1)).loc == (i32)16, "...at bytes 0 and 16 first");
    Array<Range>* exact = UXFindMatcher.matches(hay, n, (u8*)"invoice", true, false);
    ck(exact.count() == (u32)2, "match case: 2 (invoice, invoice-d)");
    Array<Range>* word = UXFindMatcher.matches(hay, n, (u8*)"invoice", false, true);
    ck(word.count() == (u32)2, "whole words: 2 (Invoice, invoice)");
    ck(UXFindMatcher.matches(hay, n, (u8*)"", false, false).count() == (u32)0, "an empty text: no matches");
    ck(UXFindMatcher.matches((u8*)"aaaa", (i32)4, (u8*)"aa", true, false).count() == (u32)2, "matches do not overlap");
    ck(UXFindMatcher.matches((u8*)"café CAFÉ", (i32)11, (u8*)"café", false, false).count() == (u32)1,
       "beyond ASCII a character matches exactly");

    Stdio.printf("-- a find's state\n");
    UXFindState* st = new UXFindState();
    st.ranges = any;
    st.startAt((i32)5, true);
    ck(st.current == (i32)1, "forward from byte 5: the second match current");
    st.startAt((i32)20, false);
    ck(st.current == (i32)0, "backward from byte 20: the first (it ends before 20; the second does not)");
    st.startAt((i32)1000, true);
    ck(st.current == (i32)0, "forward past the last: wraps to the first");
    ck(st.step(false) == (i32)4, "previous from the first wraps to the last (4)");
    ck(st.step(true) == (i32)1, "next from the last wraps to the first (1)");
    st.wraps = false;
    st.step(false);
    ck(st.current == (i32)0, "without wrapping, previous from the first stays");
    st.clear();
    ck(st.count() == (i32)0 && st.current == (i32)-1 && st.step(true) == (i32)0, "cleared: no matches, none current");

    Stdio.printf("-- a text view (UXFindable)\n");
    UXTextView* tv = new UXTextView();
    tv.setText(String.withCString((u8*)"one two one three ONE"));
    UXFindable* f = (UXFindable*)tv;
    ck(f.find((u8*)"one", true, false) == (i32)3, "3 matches, any case");
    ck(f.currentMatch() == (i32)1 && tv.selectedRange().loc == (i32)0 && tv.selectedRange().len == (i32)3, "the first current and selected");
    ck(f.findNext() == (i32)2 && tv.selectedRange().loc == (i32)8, "next: the second (byte 8), selected");
    ck(f.findNext() == (i32)3 && tv.selectedRange().loc == (i32)18, "next: the third (byte 18)");
    ck(f.findNext() == (i32)1 && tv.selectedRange().loc == (i32)0, "next again wraps to the first");
    ck(f.findPrevious() == (i32)3, "previous from the first wraps to the third");
    ck(f.find((u8*)"one", true, true) == (i32)2 && f.matchCount() == (i32)2, "match case: 2");
    tv.setSelectedRange(Range.make((i32)12, (i32)0));
    ck(f.find((u8*)"one", false, false) == (i32)3 && f.currentMatch() == (i32)2, "backward from byte 12: the second current (it ends at 11)");
    ck(f.find((u8*)"zebra", true, false) == (i32)0 && f.currentMatch() == (i32)0, "no match: 0, none current");
    f.find((u8*)"two", true, false);
    f.clearFind();
    ck(f.matchCount() == (i32)0 && f.currentMatch() == (i32)0, "clearFind: none");
    f.find((u8*)"three", true, false);
    tv.setText(String.withCString((u8*)"different"));
    ck(f.matchCount() == (i32)0, "new text clears the find");

    Stdio.printf("-- the find bar (UXFindBar)\n");
    UXTextView* tv2 = new UXTextView();
    tv2.setText(String.withCString((u8*)"alpha beta alpha gamma Alpha"));
    UXFindBar* bar = new UXFindBar();
    bar.attachTo((UXFindable*)tv2);
    ck(bar.countText().equals(String.withCString((u8*)"")), "before typing: no count");
    bar.field.setText((u8*)"alpha");
    bar.typed(bar.field);
    ck(bar.countText().equals(String.withCString((u8*)"1 of 3")), "typing finds as it goes: 1 of 3");
    ck(bar.fieldKeyed(bar.field, (i32)UX_FIELD_KEY_RETURN) && bar.countText().equals(String.withCString((u8*)"2 of 3")), "Return: the next, 2 of 3");
    gUXModifiers = (u16)UX_MOD_SHIFT;
    ck(bar.fieldKeyed(bar.field, (i32)UX_FIELD_KEY_RETURN) && bar.countText().equals(String.withCString((u8*)"1 of 3")), "Shift-Return: the previous, 1 of 3");
    gUXModifiers = (u16)0;
    bar.perform((i32)UX_FIND_PREV);
    ck(bar.countText().equals(String.withCString((u8*)"3 of 3")) && tv2.selectedRange().loc == (i32)23, "the previous button wraps to the last (byte 23)");
    bar.perform((i32)UX_FIND_NEXT);
    ck(bar.countText().equals(String.withCString((u8*)"1 of 3")), "the next button: 1 of 3");
    bar.perform((i32)UX_FIND_CASE);
    ck(bar.matchCase && bar.countText().equals(String.withCString((u8*)"1 of 2")), "match case: 1 of 2");
    bar.field.setText((u8*)"zebra");
    bar.typed(bar.field);
    ck(bar.countText().equals(String.withCString((u8*)"No matches")), "no match: \"No matches\"");
    bar.field.setText((u8*)"beta");
    bar.typed(bar.field);
    ck(bar.fieldKeyed(bar.field, (i32)UX_FIELD_KEY_ESCAPE) && bar.isHidden() && tv2.matchCount() == (i32)0, "Escape: hidden, the find cleared");
    ck(!bar.fieldKeyed(bar.field, (i32)UX_FIELD_KEY_TAB), "Tab is left to the field");
    bar.show();
    ck(!bar.isHidden(), "show: shown again");
    bar.perform((i32)UX_FIND_DONE);
    ck(bar.isHidden(), "Done: hidden");
    UXMenu* edit = new UXMenu();
    UXFindBar.addFindItems(edit, bar);
    ck(edit.items.count() == (u32)3, "the Edit menu gets Find, Find Next and Find Previous");
    if (edit.items.count() == (u32)3)
        {
        UXMenuItem* fi = edit.items.get((u32)0);
        UXMenuItem* nx = edit.items.get((u32)1);
        UXMenuItem* pr = edit.items.get((u32)2);
        ck(fi.shortcutKeyFor(true) == UXMenuKey.fromKeyCode((u16)'F') && fi.shortcutModsFor(true) == (i32)UX_MOD_CMD, "Find: Command-F");
        ck(nx.shortcutKeyFor(true) == UXMenuKey.fromKeyCode((u16)'G') && pr.shortcutModsFor(true) == (i32)(UX_MOD_CMD | UX_MOD_SHIFT),
           "Find Next: Command-G; Find Previous: Shift-Command-G");
        UXShortcuts.setFamily((u8*)"windows"); // elsewhere as Windows has it (Linux's are Ctrl+G, Ctrl+Shift+G)
        ck(nx.shortcutKeyFor(false) == UXMenuKey.fromKeyCode((u16)UX_KEY_F3) && nx.shortcutModsFor(false) == (i32)0 &&
           pr.shortcutKeyFor(false) == UXMenuKey.fromKeyCode((u16)UX_KEY_F3) && (pr.shortcutModsFor(false) & (i32)UX_MOD_SHIFT) != (i32)0,
           "elsewhere (Windows): F3 and Shift-F3");
        UXShortcuts.setFamily((u8*)"linux");
        ck(nx.shortcutKeyFor(false) == (u8)'G' && nx.shortcutModsFor(false) == (i32)UX_MOD_CTRL && pr.shortcutKeyFor(false) == (u8)'G',
           "elsewhere (Linux): Ctrl+G and Ctrl+Shift+G");
        UXShortcuts.setFamily((u8*)0);
        }

    Stdio.printf(gFails == (i32)0 ? "PASS: finding text\n" : "FAIL: finding text (%d)\n", gFails);
    }

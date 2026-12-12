// test_web_controls.xc — controls whose page side only a real browser runs (the web-controls gate,
// run_web_controls.sh: headless Chrome, the worker run loop).  tools/web_controls.html plays the
// user against the page's own <input>, context menus, editor and canvas, one step for each STEP line
// printed here; this side checks what reached the controls.
//   1. UXSearchField: typing in the page's <input> offers suggestions; Down and Up reach the field
//      and are kept from the <input> (the page checks); Return takes the lit one as a token;
//      Backspace at the start selects the token; Escape closes a list of suggestions.
//   2. UXTextField: setSelection selects in the <input> (the page checks); the user's caret move is
//      read back; replaceSelection with "é😀" puts the text and the caret right, in code points; a
//      selection the user makes over them is read back in code points too.
//   3. UXTokenField: a right-click on a chip shows its menu on the page, and a pick fires its item
//      for that chip; Shift-F10 shows the selected chip's menu.
//   4. UXFormatBar over a UXTextView: Command (or Control) B, I and U on the page's editor style the
//      selection, and the bar's buttons follow the selection.
//   5. UXTableView: a right-click on a row shows its menu, the page draws its separator and its
//      disabled item as such, and a pick fires the item for that row.
//   6. A view the toolkit draws, with the keyboard: Command (or Control) C and V reach it as the
//      Edit roles "copy" and "paste" (the web has no native fallback for it).
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXSearchField.xc"
#import "UXTokenField.xc"
#import "UXTextView.xc"
#import "UXTextStyle.xc"
#import "UXFormatBar.xc"
#import "UXTableView.xc"
#import "UXMenu.xc"
#import "UXGeometry.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool streq(u8* a, u8* b)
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

// a view the toolkit draws that takes the Edit roles
class EditView : UXView
    {
    i32 copies;
    i32 pastes;
    bool acceptsFirstResponder(void)
        {
        return true;
        }
    bool validateEditRole(u8* role)
        {
        return streq(role, (u8*)"copy") || streq(role, (u8*)"paste");
        }
    bool performEditRole(u8* role)
        {
        if (streq(role, (u8*)"copy"))
            {
            copies = copies + (i32)1;
            return true;
            }
        if (streq(role, (u8*)"paste"))
            {
            pastes = pastes + (i32)1;
            return true;
            }
        return false;
        }
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        g.fillRectRGB(self.bounds(), (i32)220, (i32)230, (i32)240);
        }
    }

class Starter : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* a)
        {
        return (i32)0;
        }
    }

class Steps : Object<UXTokenFieldDelegate, UXTableDataSource>
    {
    UXWindow* win;
    UXSearchField* sf;
    UXTextField* tf;
    UXTokenField* tok;
    UXTextView* tv;
    UXFormatBar* fb;
    UXTableView* table;
    EditView* ev;
    i32 step;
    i32 waited;   // ticks in the current step
    i32 mark;     // a value noted when the step began
    i32 picked;   // the last menu pick: 1 Security, 2 Remove, 3 Open, 4 Delete
    i32 pickedFor;

    // ---- the token field's and the table's menus ----
    UXMenu* menuForToken(UXTokenField* f, i32 i)
        {
        UXMenu* m = new UXMenu();
        m.addItem((u8*)"Security…", &self.pickSecurity);
        m.addItem((u8*)"Remove", &self.pickRemove);
        return m;
        }
    void pickSecurity(UXMenuItem* it)
        {
        picked = (i32)1;
        pickedFor = tok.lastMenuToken;
        }
    void pickRemove(UXMenuItem* it)
        {
        picked = (i32)2;
        pickedFor = tok.lastMenuToken;
        }
    i32 numberOfRows(UXTableView* t)
        {
        return (i32)3;
        }
    u8* valueForCell(UXTableView* t, i32 row, i32 col)
        {
        return row == (i32)0 ? (u8*)"Inbox" : row == (i32)1 ? (u8*)"Archive" : (u8*)"Sent";
        }
    UXMenu* menuForRow(UXTableView* t, i32 row)
        {
        UXMenu* m = new UXMenu();
        m.addItem((u8*)"Open", &self.pickOpen);
        m.addSeparator();
        UXMenuItem* off = m.addItem((u8*)"Disabled", &self.pickOpen);
        off.enabled = false;
        m.addItem((u8*)"Delete", &self.pickDelete);
        return m;
        }
    void pickOpen(UXMenuItem* it)
        {
        picked = (i32)3;
        pickedFor = table.lastMenuRow;
        }
    void pickDelete(UXMenuItem* it)
        {
        picked = (i32)4;
        pickedFor = table.lastMenuRow;
        }

    // ---- stepping: each step waits for its condition, then checks and goes on ----
    void go(i32 s, u8* line)
        {
        step = s;
        waited = (i32)0;
        Stdio.printf("STEP %s\n", line);
        }
    // a point inside view v at (dx, dy), in the canvas's coordinates, after the step's name
    void goAt(i32 s, u8* name, UXView* v, i32 dx, i32 dy)
        {
        step = s;
        waited = (i32)0;
        UXRect a = v.absoluteFrame();
        Stdio.printf("STEP %s %d %d\n", name, (i32)a.x + dx, (i32)a.y + dy);
        }
    void tick(void)
        {
        waited = waited + (i32)1;
        if (waited > (i32)100) // five seconds
            {
            Stdio.printf("FAIL: step %d timed out\n", step);
            step = (i32)100;
            gApp.stop();
            return;
            }
        if (self.advance())
            {
            waited = (i32)0;
            }
        if (step >= (i32)99)
            {
            Stdio.printf(gFails == (i32)0 ? "PASS: controls in a browser\n" : "FAIL: %d check(s)\n", gFails);
            step = (i32)100;
            gApp.stop();
            return;
            }
        }
    // true when the step moved on
    bool advance(void)
        {
        // 1. the search field
        if (step == (i32)1) // the page types "bob"
            {
            if (!sf.suggestionsShown())
                {
                return false;
                }
            ck(sf.suggestionCount() >= (i32)2, "search: typing in the page's input offers suggestions");
            mark = sf.highlightedSuggestion();
            self.go((i32)2, (u8*)"search-down");
            return true;
            }
        if (step == (i32)2) // Down
            {
            if (sf.highlightedSuggestion() == mark)
                {
                return false;
                }
            ck(true, "search: Down from the page's input reaches the field");
            mark = sf.highlightedSuggestion();
            self.go((i32)3, (u8*)"search-up");
            return true;
            }
        if (step == (i32)3) // Up
            {
            if (sf.highlightedSuggestion() == mark)
                {
                return false;
                }
            ck(true, "search: Up from the page's input reaches the field");
            if (sf.highlightedSuggestion() < (i32)0)
                {
                self.go((i32)4, (u8*)"search-down");
                return true;
                }
            self.go((i32)5, (u8*)"search-return");
            return true;
            }
        if (step == (i32)4) // Down again, so one is lit
            {
            if (sf.highlightedSuggestion() < (i32)0)
                {
                return false;
                }
            self.go((i32)5, (u8*)"search-return");
            return true;
            }
        if (step == (i32)5) // Return
            {
            if (sf.tokenCount() != (i32)1)
                {
                return false;
                }
            ck(!sf.suggestionsShown() && streq(sf.tokenValue((i32)0), (u8*)"bob"), "search: Return takes the lit suggestion as a token, \"bob\"");
            self.go((i32)6, (u8*)"search-backspace");
            return true;
            }
        if (step == (i32)6) // Backspace at the start
            {
            if (sf.selectedToken() != (i32)0)
                {
                return false;
                }
            ck(sf.tokenCount() == (i32)1, "search: Backspace at the start of the page's input selects the token");
            self.go((i32)7, (u8*)"search-type");
            return true;
            }
        if (step == (i32)7) // the page types again
            {
            if (!sf.suggestionsShown())
                {
                return false;
                }
            self.go((i32)8, (u8*)"search-escape");
            return true;
            }
        if (step == (i32)8) // Escape
            {
            if (sf.suggestionsShown())
                {
                return false;
                }
            ck(true, "search: Escape from the page's input closes the suggestions");
            // 2. the text field
            win.makeFirstResponder((UXResponder*)tf);
            win.displayAll();
            tf.setSelection((i32)5, (i32)5);
            ck(tf.selectionStart() == (i32)5 && tf.selectionLength() == (i32)5, "field: setSelection reads back");
            self.go((i32)10, (u8*)"field-sel");
            return true;
            }
        if (step == (i32)10) // the page checked "range" is selected, and put the caret after "="
            {
            if (tf.selectionStart() != (i32)1 || tf.selectionLength() != (i32)0)
                {
                return false;
                }
            ck(true, "field: the user's caret move in the page's input is read back");
            tf.replaceSelection((u8*)"é😀");
            ck(streq(tf.text(), (u8*)"=é😀SUM(range)"), "field: replaceSelection puts \"é😀\" at the caret");
            ck(tf.selectionStart() == (i32)3 && tf.selectionLength() == (i32)0, "field: the caret is after the insertion, in code points");
            self.go((i32)11, (u8*)"field-replaced");
            return true;
            }
        if (step == (i32)11) // the page selected "SUM", after the é and the emoji
            {
            if (tf.selectionStart() != (i32)3 || tf.selectionLength() != (i32)3)
                {
                return false;
                }
            ck(true, "field: a selection after \"é😀\" is read back in code points (3, 3)");
            // 3. the token field: a right-click on the first chip
            i32 cy = (i32)tok.frame().h / (i32)2;
            i32 cx = (i32)-1;
            for (i32 x = (i32)0; x < (i32)tok.frame().w && cx < (i32)0; x = x + (i32)1)
                {
                bool onX = false;
                if (tok.tokenAtPoint(x, cy, &onX) == (i32)0 && !onX)
                    {
                    cx = x + (i32)6;
                    }
                }
            ck(cx >= (i32)0, "token: found the first chip");
            picked = (i32)0;
            self.goAt((i32)20, (u8*)"token-menu", (UXView*)tok, cx, cy);
            return true;
            }
        if (step == (i32)20) // the page right-clicked the chip and picked Remove
            {
            if (picked == (i32)0)
                {
                return false;
                }
            ck(picked == (i32)2 && pickedFor == (i32)0, "token: a right-click shows the chip's menu on the page; Remove fires for chip 0");
            picked = (i32)0;
            win.makeFirstResponder((UXResponder*)tok);
            tok.selectToken((i32)1);
            win.displayAll();
            self.go((i32)21, (u8*)"token-shiftf10");
            return true;
            }
        if (step == (i32)21) // Shift-F10, then Security…
            {
            if (picked == (i32)0)
                {
                return false;
                }
            ck(picked == (i32)1 && pickedFor == (i32)1, "token: Shift-F10 shows the selected chip's menu; Security… fires for chip 1");
            // 4. the format bar over the text view
            win.makeFirstResponder((UXResponder*)tv);
            win.displayAll();
            self.go((i32)30, (u8*)"fmt-keys");
            return true;
            }
        if (step == (i32)30) // the page selected "hello" and pressed B, I and U
            {
            UXTextStyle* s = UXTextStyle.at(tv.attributedText(), (i32)1);
            if (s == (UXTextStyle*)0 || !s.bold || !s.italic || !s.underline)
                {
                return false;
                }
            ck(true, "format: Command/Control B, I and U on the page's editor style the selection");
            fb.refresh();
            ck(fb.isOn((i32)UX_FMT_CMD_BOLD) && fb.isOn((i32)UX_FMT_CMD_ITALIC) && fb.isOn((i32)UX_FMT_CMD_UNDERLINE),
               "format: the bar shows bold, italic and underline on");
            self.go((i32)31, (u8*)"fmt-move");
            return true;
            }
        if (step == (i32)31) // the page put the caret in "world"
            {
            fb.refresh();
            if (fb.isOn((i32)UX_FMT_CMD_BOLD))
                {
                return false;
                }
            ck(!fb.isOn((i32)UX_FMT_CMD_ITALIC) && !fb.isOn((i32)UX_FMT_CMD_UNDERLINE), "format: the bar follows the caret into plain text");
            // 5. the table: a right-click on row 1
            i32 rowY = (i32)table.headerH + table.rowTop((i32)1) + table.rowHeightAt((i32)1) / (i32)2;
            picked = (i32)0;
            self.goAt((i32)40, (u8*)"table-menu", (UXView*)table, (i32)40, rowY);
            return true;
            }
        if (step == (i32)40) // the page checked the menu's drawing and picked Delete
            {
            if (picked == (i32)0)
                {
                return false;
                }
            ck(picked == (i32)4 && pickedFor == (i32)1, "table: a right-click shows the row's menu; Delete fires for row 1");
            // 6. the Edit roles to a drawn view with the keyboard
            win.makeFirstResponder((UXResponder*)ev);
            win.displayAll();
            self.go((i32)50, (u8*)"edit-keys");
            return true;
            }
        if (step == (i32)50) // the page pressed Command/Control C, then V
            {
            if (ev.copies < (i32)1 || ev.pastes < (i32)1)
                {
                return false;
                }
            ck(ev.copies == (i32)1 && ev.pastes == (i32)1, "edit: Command/Control C and V reach the drawn view as copy and paste, once each");
            step = (i32)99;
            return true;
            }
        return false;
        }
    }

Steps* gSteps;
// the application's own frame clock drives the steps (its run loop, not RunLoop.main(), turns here)
void stepTurn(void)
    {
    if (gSteps != (Steps*)0 && gSteps.step < (i32)100)
        {
        gSteps.tick();
        }
    }

void main(void)
    {
    UXWebDriver* wd = new UXWebDriver();
    gDriver = wd;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    gApp = app;
    // an Edit menu, as an app has: its shortcuts are what take Command (Control) C and V to the Edit roles
    UXMenuBar* mb = new UXMenuBar();
    UXMenu* edit = mb.addMenu((u8*)"Edit");
    edit.addItem((u8*)"Copy", (callback void(UXMenuItem * sender))0).setRole((u8*)"copy").setShortcut((u8)'C', false);
    edit.addItem((u8*)"Paste", (callback void(UXMenuItem * sender))0).setRole((u8*)"paste").setShortcut((u8)'V', false);
    app.setMenuBar(mb);
    UXWindow* win = new UXWindow();
    win.open((u8*)"Controls", UXGeom.make((i16)0, (i16)0, (i16)640, (i16)480), new UXView());
    app.addWindow(win);
    Steps* st = new Steps();
    st.win = win;
    UXView* c = win.contentView;
    st.sf = new UXSearchField();
    c.addSubview(st.sf, UXGeom.make((i16)10, (i16)10, (i16)300, (i16)26));
    st.sf.addScope((u8*)"from", (u8*)"From");
    st.sf.addScope((u8*)"subject", (u8*)"Subject");
    st.tf = new UXTextField();
    c.addSubview(st.tf, UXGeom.make((i16)10, (i16)44, (i16)300, (i16)24));
    st.tf.setText((u8*)"=SUM(range)");
    st.tok = new UXTokenField();
    c.addSubview(st.tok, UXGeom.make((i16)10, (i16)76, (i16)400, (i16)28));
    st.tok.delegate = (UXTokenFieldDelegate*)st;
    st.tok.addToken((u8*)"Alice");
    st.tok.addToken((u8*)"Bob");
    st.tv = new UXTextView();
    c.addSubview(st.tv, UXGeom.make((i16)10, (i16)112, (i16)400, (i16)60));
    st.tv.setText((u8*)"hello world");
    st.fb = new UXFormatBar();
    c.addSubview(st.fb, UXGeom.make((i16)10, (i16)176, (i16)300, (i16)UX_FMT_HEIGHT));
    st.fb.setTarget(st.tv);
    st.table = new UXTableView();
    c.addSubview(st.table, UXGeom.make((i16)10, (i16)212, (i16)300, (i16)120));
    st.table.addColumn((u8*)"Folder", (i16)280);
    st.table.setDataSource((UXTableDataSource*)st);
    st.ev = new EditView();
    c.addSubview(st.ev, UXGeom.make((i16)330, (i16)212, (i16)200, (i16)120));
    win.tree.finalise();
    win.displayAll();
    // 1. the search field: its own field has the keyboard, so the page shows its <input>
    win.makeFirstResponder((UXResponder*)st.sf.textField());
    win.displayAll();
    st.go((i32)1, (u8*)"search-type");
    gSteps = st;
    app.everyTurn(&stepTurn, (i32)50);
    app.setDelegate(new Starter()); // run() needs one
    app.run();
    }

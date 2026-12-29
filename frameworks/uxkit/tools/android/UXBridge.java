// UXBridge.java — the Android backend's Java bridge (the bootstrap artifact;
// see spikes/android-bridge).  A handful of tiny classes: the listener bridge
// (grown to the full listener set the widget overlays need), the UI-thread
// runnable, and the custom-draw view — every one a funnel into a
// RegisterNatives-bound native.  Compiled once by a maintainer (javac + d8),
// committed as classes.dex, shipped in the APK.  UXFileProvider.java, in the
// package the manifest names it by, is compiled into the same dex.
//
// Regenerate:
//   javac --release 8 -cp $ANDROID_HOME/platforms/android-35/android.jar \
//       UXBridge.java UXFileProvider.java
//   d8 *.class --lib .../android.jar --min-api 26 --output .
import android.content.Context;
import android.content.DialogInterface;
import android.graphics.Canvas;
import android.text.Editable;
import android.text.TextWatcher;
import android.view.KeyEvent;
import android.view.View;
import android.view.inputmethod.EditorInfo;
import android.widget.AdapterView;
import android.widget.CompoundButton;
import android.widget.EditText;
import android.widget.TextView;
import android.widget.SeekBar;

public class UXBridge implements View.OnClickListener, SeekBar.OnSeekBarChangeListener,
        AdapterView.OnItemSelectedListener, TextWatcher, TextView.OnEditorActionListener,
        View.OnFocusChangeListener, DialogInterface.OnClickListener, DialogInterface.OnCancelListener,
        View.OnKeyListener {
    // ---- the appearance: light or dark, as the configuration's night mode says ----
    // A window's ground and the bridge's own views take their colours from here, and set them again
    // when the mode changes while the app runs (the activity handles uiMode itself).
    public static boolean night(Context c) {
        return (c.getResources().getConfiguration().uiMode & 0x30) == 0x20; // UI_MODE_NIGHT_MASK, _YES
    }
    public static int pick(Context c, int light, int dark) { return night(c) ? dark : light; }
    public static int ground(Context c) { return pick(c, 0xFFFFFFFF, 0xFF121212); }
    // For tests: the colour a window's ground shows now (0 when it has none of these kinds).
    public static int testGround(View win) {
        android.graphics.drawable.Drawable b = win.getBackground();
        if (b instanceof android.graphics.drawable.ColorDrawable) return ((android.graphics.drawable.ColorDrawable)b).getColor();
        if (b instanceof android.graphics.drawable.GradientDrawable && android.os.Build.VERSION.SDK_INT >= 24) {
            android.content.res.ColorStateList c = ((android.graphics.drawable.GradientDrawable)b).getColor();
            return c != null ? c.getDefaultColor() : 0;
        }
        return 0;
    }
    // A window's ground again, after a change of mode: a sheet keeps its rounded corners.
    public static void reground(View win) {
        int g = ground(win.getContext());
        android.graphics.drawable.Drawable b = win.getBackground();
        if (b instanceof android.graphics.drawable.GradientDrawable) ((android.graphics.drawable.GradientDrawable)b).setColor(g);
        else win.setBackgroundColor(g);
    }

    private final int id;
    public UXBridge(int id) { this.id = id; }
    private static native void nativeFire(int id);
    private static native void nativeValue(int id, int value);
    private static native void nativeText(int id, String s);
    private static native void nativeSubmit(int id);
    private static native void nativeEnded(int id);
    private static native void nativeBegan(int id);
    private static native boolean nativeKey(int id, int key);
    private static native void nativeSearchText(int id, int tag, String s);
    private static native void nativeSearchSubmit(int id, int tag);
    private static native void nativeSheetDismiss(int handle);
    private static native void nativeIme(int px);

    // buttons and toggles (a toggle's click reports its new state)
    @Override public void onClick(View v) {
        if (v instanceof CompoundButton) {
            nativeValue(id, ((CompoundButton)v).isChecked() ? 1 : 0);
        } else {
            nativeFire(id);
        }
    }
    // SeekBar (slider)
    @Override public void onProgressChanged(SeekBar s, int p, boolean fromUser) {
        if (fromUser) nativeValue(id, p);
    }
    @Override public void onStartTrackingTouch(SeekBar s) { }
    @Override public void onStopTrackingTouch(SeekBar s) { }
    // Spinner (popup)
    @Override public void onItemSelected(AdapterView<?> parent, View v, int pos, long rowId) {
        nativeValue(id, pos);
    }
    @Override public void onNothingSelected(AdapterView<?> parent) { }
    // EditText (field)
    @Override public void beforeTextChanged(CharSequence s, int a, int b, int c) { }
    @Override public void onTextChanged(CharSequence s, int a, int b, int c) { }
    @Override public void afterTextChanged(Editable e) { nativeText(id, e.toString()); }
    // Return / the soft keyboard's done key: "the line is done", not a character.  The key can
    // arrive as a real ENTER key event (a hardware keyboard) or as the IME's action id (the soft
    // keyboard), and the two never come together, so both are tested.
    @Override public boolean onEditorAction(TextView v, int actionId, KeyEvent ev) {
        boolean done = (ev != null && ev.getKeyCode() == KeyEvent.KEYCODE_ENTER
                        && ev.getAction() == KeyEvent.ACTION_DOWN)
                    || actionId == EditorInfo.IME_ACTION_DONE
                    || actionId == EditorInfo.IME_ACTION_GO
                    || actionId == EditorInfo.IME_ACTION_SEND
                    || actionId == EditorInfo.IME_ACTION_SEARCH;
        if (done) { nativeSubmit(id); return true; }
        return false;
    }
    // Up, Down, Escape, Backspace at the start, Tab and Shift-Tab reach the field's owner first (UXTextField.setOnKey): a
    // hardware keyboard's keys, and the soft keyboard's Backspace in an empty field, which IMEs send
    // as a key event because there is nothing for them to delete
    @Override public boolean onKey(View v, int code, KeyEvent ev) {
        if (ev.getAction() != KeyEvent.ACTION_DOWN) return false;
        int k = code == KeyEvent.KEYCODE_DPAD_UP ? 1 : code == KeyEvent.KEYCODE_DPAD_DOWN ? 2
              : code == KeyEvent.KEYCODE_ESCAPE ? 3 : 0;
        if (code == KeyEvent.KEYCODE_TAB) k = ev.isShiftPressed() ? 6 : 5; // before the focus moves
        if (code == KeyEvent.KEYCODE_DEL && v instanceof TextView) {
            TextView t = (TextView)v;
            if (t.getSelectionStart() == 0 && t.getSelectionEnd() == 0) k = 4;
        }
        return k != 0 && nativeKey(id, k);
    }
    // the field took the focus (a tap into it): the window's first responder follows; it gave it up,
    // however (another field tapped, the keyboard dismissed): editing is over
    @Override public void onFocusChange(View v, boolean hasFocus) {
        if (hasFocus) nativeBegan(id);
        else nativeEnded(id);
    }
    // AlertDialog buttons (which: -1 positive, -2 negative, -3 neutral) and its
    // cancel (back / outside tap) — the modal alert's whole listener surface
    @Override public void onClick(DialogInterface d, int which) { nativeValue(id, which); }
    @Override public void onCancel(DialogInterface d) { nativeFire(id); }

    // UXScrollView: a real android.widget.ScrollView, which owns the offset, the fling and the edge
    // effect.  Its child is a FrameLayout DOCUMENT, the content's height, holding the draw view that
    // paints the scroll view's document subtree (a UXDrawView whose id names the scroll node) and
    // any native control inside the scroll view, placed by translation as the window's are.
    public static View scroller(android.app.Activity a, View draw, int w, int h, int docH) {
        UXScroller sv = new UXScroller(a);
        sv.setFillViewport(false);
        android.widget.FrameLayout doc = new android.widget.FrameLayout(a);
        doc.addView(draw, w, Math.max(docH, h));
        sv.addView(doc, new android.widget.FrameLayout.LayoutParams(w, Math.max(docH, h)));
        return sv;
    }
    // ---- the on-screen keyboard: how much it covers, and room for it -----------------------------------
    // The window neither pans nor resizes for it (adjustNothing): the insets say how much of the window's
    // foot the keyboard covers (API 30+), the toolkit is told (nativeIme, px), and the scroll view that holds
    // the focused field (the outermost: a page) gets that much padding at its foot, the keyboard bar's height
    // (imeBar, px) added, so what is under the keyboard can be scrolled to; the field is brought into view.
    static int imeBar;
    static int imeNow;
    static android.widget.ScrollView imePage;
    public static void watchIme(final android.app.Activity a) {
        if (android.os.Build.VERSION.SDK_INT < 30) return;
        a.getWindow().setSoftInputMode(android.view.WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING);
        View decor = a.getWindow().getDecorView();
        decor.setOnApplyWindowInsetsListener(new View.OnApplyWindowInsetsListener() {
            @Override public android.view.WindowInsets onApplyWindowInsets(View v, android.view.WindowInsets ins) {
                int ime = ins.getInsets(android.view.WindowInsets.Type.ime()).bottom;
                int nav = ins.getInsets(android.view.WindowInsets.Type.navigationBars()).bottom;
                imeNow = ime > nav ? ime - nav : 0; // over the window's foot, which already stops at the navigation bar
                nativeIme(imeNow);
                imeRoom(a);
                return v.onApplyWindowInsets(ins);
            }
        });
    }
    public static void imeSetBar(android.app.Activity a, int px) { imeBar = px; imeRoom(a); }
    static void imeRoom(android.app.Activity a) {
        View f = a.getCurrentFocus();
        android.widget.ScrollView page = null;
        for (android.view.ViewParent p = f != null ? f.getParent() : null; p != null; p = p.getParent())
            if (p instanceof UXScroller) page = (android.widget.ScrollView) p;
        if (imePage != null && imePage != page) { imePage.setPadding(0, 0, 0, 0); }
        imePage = page;
        if (page == null) return;
        int[] at = new int[2];
        page.getLocationInWindow(at);
        View root = a.getWindow().getDecorView();
        int under = imeNow > 0 ? at[1] + page.getHeight() - (root.getHeight() - root.getPaddingBottom() - imeNow) : 0;
        int nav = 0;
        if (android.os.Build.VERSION.SDK_INT >= 30 && root.getRootWindowInsets() != null)
            nav = root.getRootWindowInsets().getInsets(android.view.WindowInsets.Type.navigationBars()).bottom;
        under = imeNow > 0 ? under + nav : 0;
        page.setClipToPadding(false);
        page.setPadding(0, 0, 0, under > 0 ? under + imeBar : 0);
        if (under > 0 && f != null) {
            // in the window: a control in the page is placed by translation, which the layout's own
            // rectangles leave out
            int[] fa = new int[2];
            f.getLocationInWindow(fa);
            int seen = at[1] + page.getHeight() - under - imeBar;
            int past = fa[1] + f.getHeight() + 12 - seen;
            if (past > 0) page.scrollBy(0, past);
        }
    }
    // For tests: the focused view's top and end and the keyboard's top, in the window (px), the page's
    // padding at its foot, and the display's density (x100), as "top end kbTop room density"; "" with no
    // focused view.
    public static String imeTest(android.app.Activity a) {
        View f = a.getCurrentFocus();
        if (f == null) return "";
        int[] at = new int[2];
        f.getLocationInWindow(at);
        View root = a.getWindow().getDecorView();
        int nav = 0;
        if (android.os.Build.VERSION.SDK_INT >= 30 && root.getRootWindowInsets() != null)
            nav = root.getRootWindowInsets().getInsets(android.view.WindowInsets.Type.navigationBars()).bottom;
        int kbTop = root.getHeight() - nav - imeNow;
        int dens = (int) (a.getResources().getDisplayMetrics().density * 100);
        return at[1] + " " + (at[1] + f.getHeight()) + " " + kbTop + " " + (imePage != null ? imePage.getPaddingBottom() : 0) + " " + dens;
    }

    // ---- accessibility: a native control's label, hint and role; announcements; read-backs for gates ----
    static String accLastSaid = "";
    static int accSaidCount = 0;
    public static void accControl(View v, String label, String hint, int role) {
        if (label != null) v.setContentDescription(label);
        if (android.os.Build.VERSION.SDK_INT >= 28 && role == 4) v.setAccessibilityHeading(true);
        if (role == 5 && android.os.Build.VERSION.SDK_INT >= 19) v.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_ASSERTIVE);
        final String h = hint;
        if (h != null) v.setAccessibilityDelegate(new View.AccessibilityDelegate() {
            @Override public void onInitializeAccessibilityNodeInfo(View host, android.view.accessibility.AccessibilityNodeInfo info) {
                super.onInitializeAccessibilityNodeInfo(host, info);
                if (android.os.Build.VERSION.SDK_INT >= 26) info.setHintText(h);
            }
        });
    }
    public static void accAnnounce(View v, String text) {
        accLastSaid = text;
        accSaidCount++;
        if (v != null) v.announceForAccessibility(text);
    }
    public static String accLast() { return accLastSaid; }
    public static int accSaid() { return accSaidCount; }
    // "class|description|hint|heading" as the platform builds the node a screen reader is given
    public static String accDescribe(View v) {
        android.view.accessibility.AccessibilityNodeInfo i = v.createAccessibilityNodeInfo();
        return accLine(i);
    }
    static String accLine(android.view.accessibility.AccessibilityNodeInfo i) {
        String hint = android.os.Build.VERSION.SDK_INT >= 26 && i.getHintText() != null ? i.getHintText().toString() : "";
        boolean heading = android.os.Build.VERSION.SDK_INT >= 28 && i.isHeading();
        CharSequence d = i.getContentDescription();
        return i.getClassName() + "|" + (d != null ? d : "") + "|" + hint + "|" + (heading ? "heading" : "");
    }
    // ...a drawn item's node, with its bounds in the view (px): "class|description|hint|heading|x,y,w,h"
    public static String accItem(View dv, int k) {
        android.view.accessibility.AccessibilityNodeInfo i = dv.getAccessibilityNodeProvider().createAccessibilityNodeInfo(k);
        if (i == null) return null;
        android.graphics.Rect r = new android.graphics.Rect();
        i.getBoundsInParent(r);
        return accLine(i) + "|" + r.left + "," + r.top + "," + r.width() + "," + r.height();
    }
    public static int accCount(View dv) { return ((UXDrawView) dv).accCount(); }
    public static void scrollerReload(View sv, int w, int h, int docH) {
        android.view.ViewGroup doc = (android.view.ViewGroup) ((android.view.ViewGroup) sv).getChildAt(0);
        View draw = doc.getChildAt(0);
        android.view.ViewGroup.LayoutParams lp = doc.getLayoutParams();
        lp.width = w;
        lp.height = Math.max(docH, h);
        doc.setLayoutParams(lp);
        android.view.ViewGroup.LayoutParams dp = draw.getLayoutParams();
        dp.width = w;
        dp.height = Math.max(docH, h);
        draw.setLayoutParams(dp);
        draw.invalidate();
    }
    public static void scrollerInvalidate(View sv) {
        ((android.view.ViewGroup) ((android.view.ViewGroup) sv).getChildAt(0)).getChildAt(0).invalidate();
    }
    public static void scrollerSet(View sv, int px) { ((android.widget.ScrollView) sv).scrollTo(0, px); }
    public static int scrollerGet(View sv) { return sv.getScrollY(); }
    // A rounded panel: the scroller clips its content to the rounded rect and strokes the edge over it
    // (UXScroller.dispatchDraw), which holds on a software canvas as on the screen's.
    public static void scrollerStyle(View sv, float radius, int rgb, float border) {
        UXScroller s = (UXScroller) sv;
        s.radius = radius;
        s.edgeRGB = rgb;
        s.edgeW = Math.max(1f, border);
        s.invalidate();
    }
    // a native control into the document, at (x, y) in it
    public static void scrollerAdopt(View sv, View child, int x, int y, int w, int h) {
        android.view.ViewGroup doc = (android.view.ViewGroup) ((android.view.ViewGroup) sv).getChildAt(0);
        if (child.getParent() != doc) {
            if (child.getParent() instanceof android.view.ViewGroup) ((android.view.ViewGroup) child.getParent()).removeView(child);
            doc.addView(child, w, h);
        }
        child.setTranslationX(x);
        child.setTranslationY(y);
    }
    public static boolean scrollerHolds(View sv, View child) {
        return child.getParent() == ((android.view.ViewGroup) sv).getChildAt(0);
    }

    // UXToolbar: a real android.widget.Toolbar.  Its buttons are action items of its menu, shown as
    // room allows, with the rest under the platform's own overflow (UXToolbar's overflow, natively);
    // a tap reports the item's tag through nativeValue.  A Toolbar lays its actions out at the end, so
    // UXToolbar's spaces have no counterpart here and are not added.
    public static View toolbar(android.app.Activity a, final int id) {
        android.widget.Toolbar t = new android.widget.Toolbar(a);
        t.setOnMenuItemClickListener(new android.widget.Toolbar.OnMenuItemClickListener() {
            @Override public boolean onMenuItemClick(android.view.MenuItem item) { nativeValue(id, item.getItemId()); return true; }
        });
        return t;
    }
    public static void toolbarAdd(View t, String label, int tag) {
        android.view.Menu m = ((android.widget.Toolbar) t).getMenu();
        android.view.MenuItem it = m.add(0, tag, m.size(), label);
        it.setShowAsAction(android.view.MenuItem.SHOW_AS_ACTION_IF_ROOM | android.view.MenuItem.SHOW_AS_ACTION_WITH_TEXT);
    }
    // grey out or enable the toolbar item with this tag (UXToolbar.setItemEnabled)
    public static void toolbarSetEnabled(View t, int tag, boolean on) {
        android.view.MenuItem it = ((android.widget.Toolbar) t).getMenu().findItem(tag);
        if (it != null) it.setEnabled(on);
    }
    // for tests: 1 enabled, 0 greyed out, -1 no item with this tag
    public static int toolbarIsEnabled(View t, int tag) {
        android.view.MenuItem it = ((android.widget.Toolbar) t).getMenu().findItem(tag);
        return it == null ? -1 : (it.isEnabled() ? 1 : 0);
    }
    // a toolbar search field (UXToolbar.addSearchField): a SearchView as a menu item's action view,
    // always shown; each edit and Return go to the toolbar by its tag.  Text the app sets is quiet.
    static final java.util.HashMap<String, android.widget.SearchView> searches = new java.util.HashMap<>();
    static int searchQuiet;
    public static void toolbarAddSearch(View t, final int id, String hint, final int tag, int widthPx) {
        android.widget.Toolbar tb = (android.widget.Toolbar) t;
        android.view.Menu m = tb.getMenu();
        android.view.MenuItem it = m.add(0, tag, m.size(), hint);
        android.widget.SearchView sv = new android.widget.SearchView(tb.getContext());
        sv.setQueryHint(hint);
        sv.setIconifiedByDefault(false);
        if (widthPx > 0) sv.setMaxWidth(widthPx);
        sv.setOnQueryTextListener(new android.widget.SearchView.OnQueryTextListener() {
            @Override public boolean onQueryTextChange(String q) { if (searchQuiet == 0) nativeSearchText(id, tag, q); return true; }
            @Override public boolean onQueryTextSubmit(String q) { nativeSearchSubmit(id, tag); return true; }
        });
        it.setActionView(sv);
        it.setShowAsAction(android.view.MenuItem.SHOW_AS_ACTION_ALWAYS);
        searches.put(id + "/" + tag, sv);
    }
    public static void toolbarSearchSet(int id, int tag, String text) {
        android.widget.SearchView sv = searches.get(id + "/" + tag);
        if (sv == null) return;
        searchQuiet++;
        sv.setQuery(text, false);
        searchQuiet--;
    }
    // The keyboard in the search field: opened if iconified, focused, its query selected so typing replaces it.
    // A clipboard of the app's own (UXPasteboard.setGeneral with a private board): while privClipOn, a
    // field's and a text view's Cut, Copy and Paste (their text menu, a hardware keyboard's Control keys,
    // which TextView turns into the same items) go through privClip, and the system clipboard is left
    // alone.  A password is never copied, and a read-only view (no key listener) is not changed.
    static boolean privClipOn;
    static String privClip;
    static int privClipCount;
    static void clipPrivate(boolean on) { privClipOn = on; privClip = null; privClipCount++; }
    static void clipPrivateSet(String s) { privClip = s; privClipCount++; }
    static boolean clipItem(EditText e, int item) {
        if (!privClipOn) return false;
        boolean copy = item == android.R.id.copy, cut = item == android.R.id.cut;
        boolean paste = item == android.R.id.paste || item == android.R.id.pasteAsPlainText;
        if (!copy && !cut && !paste) return false;
        Editable t = e.getText();
        int s0 = e.getSelectionStart(), s1 = e.getSelectionEnd();
        int a = Math.max(0, Math.min(s0, s1)), b = Math.max(s0, s1);
        boolean editable = e.isEnabled() && e.getKeyListener() != null;
        if (paste) {
            if (privClip != null && editable) t.replace(a, b, privClip);
            return true;
        }
        if (e.getTransformationMethod() instanceof android.text.method.PasswordTransformationMethod) return true;
        if (b <= a) return true;
        privClip = t.subSequence(a, b).toString();
        privClipCount++;
        if (cut && editable) t.delete(a, b);
        return true;
    }
    static android.widget.EditText searchText(android.widget.SearchView sv) {
        int id = sv.getContext().getResources().getIdentifier("android:id/search_src_text", null, null);
        View v = id != 0 ? sv.findViewById(id) : null;
        return v instanceof android.widget.EditText ? (android.widget.EditText) v : null;
    }
    public static boolean toolbarSearchFocus(int id, int tag) {
        android.widget.SearchView sv = searches.get(id + "/" + tag);
        if (sv == null) return false;
        sv.setIconified(false);
        android.widget.EditText et = searchText(sv);
        if (et != null) {
            et.requestFocus();
            et.selectAll();
        } else {
            sv.requestFocus();
        }
        return true;
    }
    // tests: typed text replacing the search field's selection, as a key does
    public static void toolbarSearchInsert(int id, int tag, String text) {
        android.widget.SearchView sv = searches.get(id + "/" + tag);
        android.widget.EditText et = sv != null ? searchText(sv) : null;
        if (et == null) return;
        int a = Math.max(0, Math.min(et.getSelectionStart(), et.getSelectionEnd()));
        int b = Math.max(et.getSelectionStart(), et.getSelectionEnd());
        et.getText().replace(a, Math.max(a, b), text);
    }
    public static boolean toolbarSearchHasFocus(int id, int tag) {
        android.widget.SearchView sv = searches.get(id + "/" + tag);
        if (sv == null) return false;
        android.widget.EditText et = searchText(sv);
        return et != null ? et.hasFocus() : sv.hasFocus();
    }
    // tests: a search field as "SearchView|hint|query", and the user typing (or pressing Return)
    public static String toolbarSearchInfo(int id, int tag) {
        android.widget.SearchView sv = searches.get(id + "/" + tag);
        return sv == null ? "" : "SearchView|" + sv.getQueryHint() + "|" + sv.getQuery();
    }
    public static void toolbarSearchType(int id, int tag, String text, boolean submit) {
        android.widget.SearchView sv = searches.get(id + "/" + tag);
        if (sv != null) sv.setQuery(submit ? sv.getQuery() : text, submit);
    }
    // tests: the menu's items, and an item's title
    public static int toolbarCount(View t) {
        return t instanceof android.widget.Toolbar ? ((android.widget.Toolbar) t).getMenu().size() : -1;
    }
    public static String toolbarTitle(View t, int i) {
        android.view.Menu m = ((android.widget.Toolbar) t).getMenu();
        return i >= 0 && i < m.size() ? String.valueOf(m.getItem(i).getTitle()) : "";
    }

    // UXSegmentedControl: Android has no platform segmented control, so it is composed of native
    // ToggleButtons in a row (Material's segmented button is the same shape).  A tap reports the
    // segment's index through nativeValue, as a slider reports its value; in a single-selection control
    // it also checks that one and unchecks the rest, in a multiple-selection one it toggles only itself.
    public static View segmented(android.app.Activity a, final int id, int n, int w, int h, final boolean multi) {
        final android.widget.LinearLayout box = new android.widget.LinearLayout(a);
        box.setOrientation(android.widget.LinearLayout.HORIZONTAL);
        int each = n > 0 ? w / n : w;
        for (int i = 0; i < n; i++) {
            final android.widget.ToggleButton b = new android.widget.ToggleButton(a);
            final int seg = i;
            b.setTextOn("");
            b.setTextOff("");
            b.setText("");
            b.setMinHeight(0); b.setMinimumHeight(0); b.setMinWidth(0); b.setMinimumWidth(0);
            b.setPadding(0, 0, 0, 0);
            b.setOnClickListener(new View.OnClickListener() {
                @Override public void onClick(View v) { if (!multi) segSelect(box, seg); nativeValue(id, seg); }
            });
            box.addView(b, i == n - 1 ? w - each * (n - 1) : each, h);
        }
        return box;
    }
    public static void segLabel(View box, int i, String label) {
        android.view.ViewGroup g = (android.view.ViewGroup) box;
        if (i < 0 || i >= g.getChildCount()) return;
        android.widget.ToggleButton b = (android.widget.ToggleButton) g.getChildAt(i);
        b.setTextOn(label);
        b.setTextOff(label);
        b.setText(label);
    }
    public static void segSet(View box, int i, boolean on) {
        android.view.ViewGroup g = (android.view.ViewGroup) box;
        if (i >= 0 && i < g.getChildCount()) ((android.widget.ToggleButton) g.getChildAt(i)).setChecked(on);
    }
    public static void segSelect(View box, int sel) {
        android.view.ViewGroup g = (android.view.ViewGroup) box;
        for (int i = 0; i < g.getChildCount(); i++)
            ((android.widget.ToggleButton) g.getChildAt(i)).setChecked(i == sel);
    }
    // tests: which segment is checked (-1 none), and a segment's centre on the screen
    public static int segSelected(View box) {
        android.view.ViewGroup g = (android.view.ViewGroup) box;
        for (int i = 0; i < g.getChildCount(); i++)
            if (((android.widget.ToggleButton) g.getChildAt(i)).isChecked()) return i;
        return -1;
    }
    public static int segCount(View box) {
        return box instanceof android.view.ViewGroup ? ((android.view.ViewGroup) box).getChildCount() : 0;
    }
    public static String segText(View box, int i) {
        android.view.ViewGroup g = (android.view.ViewGroup) box;
        return i >= 0 && i < g.getChildCount() ? String.valueOf(((android.widget.ToggleButton) g.getChildAt(i)).getText()) : "";
    }
    public static int[] segCentre(View box, int i) {
        android.view.ViewGroup g = (android.view.ViewGroup) box;
        int[] at = new int[2];
        View b = g.getChildAt(i);
        b.getLocationOnScreen(at);
        return new int[] { at[0] + b.getWidth() / 2, at[1] + b.getHeight() / 2 };
    }

    // UXWindow.snapshot: the window's FrameLayout and every view on it (the draw view, with the GL frame
    // painted into it, and the native widgets) drawn into a bitmap at the toolkit's scale, one pixel a
    // dp, over the window's white: w * h 0xAARRGGBB ints, top row first, for the region (x, y, w, h).
    // ---- the camera (UXCamera) ------------------------------------------------------------------
    // Camera2 into an ImageReader (640x480 YUV), each frame turned upright into RGBA on the camera's
    // thread; the toolkit hears of it on the main thread (1) and takes it (cameraTake: width and
    // height, little-endian, then the pixels), the next only after it took that one.  The permission is
    // asked through a headless fragment, as the notifications' is; 2 refused, 3 no camera.
    private static native void nativeCameraEvent(int what);
    static android.hardware.camera2.CameraDevice camDev;
    static android.hardware.camera2.CameraCaptureSession camSession;
    static android.media.ImageReader camReader;
    static android.os.HandlerThread camThread;
    static android.os.Handler camHandler;
    static final android.os.Handler camMain = new android.os.Handler(android.os.Looper.getMainLooper());
    static byte[] camFrame;   // the newest frame, header first
    static volatile boolean camPending;
    static int camFacing, camRot, camGen;
    static void camFail(String why, Throwable e, int gen) {
        android.util.Log.w("uxkit", "camera: " + why, e);
        camEvent(3, gen);
    }
    static void camEvent(final int what, final int gen) {
        camMain.post(new Runnable() { public void run() { if (gen == camGen) nativeCameraEvent(what); } });
    }
    public static class UXCameraFragment extends android.app.Fragment {
        @Override public void onRequestPermissionsResult(int code, String[] perms, int[] res) {
            if (res.length > 0 && res[0] == android.content.pm.PackageManager.PERMISSION_GRANTED) camStart(getActivity());
            else nativeCameraEvent(2);
        }
    }
    public static int cameraOpen(android.app.Activity a, int facing) {
        cameraClose();
        camFacing = facing;
        if (a.checkSelfPermission("android.permission.CAMERA") != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            android.app.FragmentManager fm = a.getFragmentManager();
            UXCameraFragment f = (UXCameraFragment)fm.findFragmentByTag("ux-camera");
            if (f == null) {
                f = new UXCameraFragment();
                fm.beginTransaction().add(f, "ux-camera").commitNow();
            }
            f.requestPermissions(new String[] { "android.permission.CAMERA" }, 0x7a12);
            return 1;
        }
        camStart(a);
        return 1;
    }
    static void camStart(android.app.Activity a) {
        final int gen = ++camGen;
        try {
            android.hardware.camera2.CameraManager cm = (android.hardware.camera2.CameraManager)a.getSystemService(Context.CAMERA_SERVICE);
            String id = null;
            int want = camFacing == 1 ? android.hardware.camera2.CameraCharacteristics.LENS_FACING_FRONT
                                      : android.hardware.camera2.CameraCharacteristics.LENS_FACING_BACK;
            String[] ids = cm.getCameraIdList();
            for (String c : ids) {
                Integer f = cm.getCameraCharacteristics(c).get(android.hardware.camera2.CameraCharacteristics.LENS_FACING);
                if (f != null && f == want) { id = c; break; }
            }
            if (id == null && ids.length > 0) id = ids[0];
            if (id == null) { camFail("no camera", null, gen); return; }
            Integer so = cm.getCameraCharacteristics(id).get(android.hardware.camera2.CameraCharacteristics.SENSOR_ORIENTATION);
            camRot = so != null ? so : 0;
            camThread = new android.os.HandlerThread("uxkit-camera");
            camThread.start();
            camHandler = new android.os.Handler(camThread.getLooper());
            camReader = android.media.ImageReader.newInstance(640, 480, android.graphics.ImageFormat.YUV_420_888, 2);
            camReader.setOnImageAvailableListener(new android.media.ImageReader.OnImageAvailableListener() {
                public void onImageAvailable(android.media.ImageReader r) {
                    android.media.Image im = r.acquireLatestImage();
                    if (im == null) return;
                    if (!camPending && gen == camGen) {
                        camFrame = camRgba(im, camRot, camFrame);
                        camPending = true;
                        camEvent(1, gen);
                    }
                    im.close();
                }
            }, camHandler);
            cm.openCamera(id, new android.hardware.camera2.CameraDevice.StateCallback() {
                @Override public void onOpened(final android.hardware.camera2.CameraDevice d) {
                    if (gen != camGen) { d.close(); return; }
                    camDev = d;
                    try {
                        d.createCaptureSession(java.util.Arrays.asList(camReader.getSurface()), new android.hardware.camera2.CameraCaptureSession.StateCallback() {
                            @Override public void onConfigured(android.hardware.camera2.CameraCaptureSession s) {
                                if (gen != camGen) { s.close(); return; }
                                camSession = s;
                                try {
                                    android.hardware.camera2.CaptureRequest.Builder b = d.createCaptureRequest(android.hardware.camera2.CameraDevice.TEMPLATE_PREVIEW);
                                    b.addTarget(camReader.getSurface());
                                    b.set(android.hardware.camera2.CaptureRequest.CONTROL_AF_MODE, android.hardware.camera2.CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE);
                                    s.setRepeatingRequest(b.build(), null, camHandler);
                                } catch (Exception e) { camFail("repeating request", e, gen); }
                            }
                            @Override public void onConfigureFailed(android.hardware.camera2.CameraCaptureSession s) { camFail("session not configured", null, gen); }
                        }, camHandler);
                    } catch (Exception e) { camFail("capture session", e, gen); }
                }
                @Override public void onDisconnected(android.hardware.camera2.CameraDevice d) { d.close(); }
                @Override public void onError(android.hardware.camera2.CameraDevice d, int e) { d.close(); camFail("device error " + e, null, gen); }
            }, camHandler);
        } catch (SecurityException e) {
            android.util.Log.w("uxkit", "camera: refused", e);
            camEvent(2, gen);
        } catch (Exception e) {
            camFail("open", e, gen);
        }
    }
    // YUV_420_888 to RGBA, turned by rot (the sensor's orientation: 90 on most phones) so the picture is
    // upright on a portrait screen.  Into out when it is the right size.
    static byte[] camRgba(android.media.Image im, int rot, byte[] out) {
        int w = im.getWidth(), h = im.getHeight();
        android.media.Image.Plane[] p = im.getPlanes();
        java.nio.ByteBuffer yb = p[0].getBuffer(), ub = p[1].getBuffer(), vb = p[2].getBuffer();
        int yrs = p[0].getRowStride(), yps = p[0].getPixelStride();
        int urs = p[1].getRowStride(), ups = p[1].getPixelStride();
        int vrs = p[2].getRowStride(), vps = p[2].getPixelStride();
        boolean turn = rot == 90 || rot == 270;
        int ow = turn ? h : w, oh = turn ? w : h;
        int n = 8 + ow * oh * 4;
        if (out == null || out.length != n) out = new byte[n];
        out[0] = (byte)ow; out[1] = (byte)(ow >> 8); out[2] = 0; out[3] = 0;
        out[4] = (byte)oh; out[5] = (byte)(oh >> 8); out[6] = 0; out[7] = 0;
        for (int oy = 0; oy < oh; oy++) {
            for (int ox = 0; ox < ow; ox++) {
                int sx, sy;
                if (rot == 90) { sx = oy; sy = h - 1 - ox; }
                else if (rot == 180) { sx = w - 1 - ox; sy = h - 1 - oy; }
                else if (rot == 270) { sx = w - 1 - oy; sy = ox; }
                else { sx = ox; sy = oy; }
                int Y = yb.get(sy * yrs + sx * yps) & 255;
                int U = (ub.get((sy >> 1) * urs + (sx >> 1) * ups) & 255) - 128;
                int V = (vb.get((sy >> 1) * vrs + (sx >> 1) * vps) & 255) - 128;
                int r = Y + ((V * 359) >> 8), g = Y - ((U * 88 + V * 183) >> 8), b = Y + ((U * 454) >> 8);
                int o = 8 + (oy * ow + ox) * 4;
                out[o] = (byte)(r < 0 ? 0 : r > 255 ? 255 : r);
                out[o + 1] = (byte)(g < 0 ? 0 : g > 255 ? 255 : g);
                out[o + 2] = (byte)(b < 0 ? 0 : b > 255 ? 255 : b);
                out[o + 3] = (byte)255;
            }
        }
        return out;
    }
    // The newest frame (header, then RGBA), or null when none new; the next can then come.
    public static byte[] cameraTake() {
        if (!camPending) return null;
        byte[] f = camFrame;
        camFrame = null; // the camera thread makes a new one: this one is the caller's while it copies
        camPending = false;
        return f;
    }
    public static void cameraClose() {
        camGen++;
        camPending = false;
        try { if (camSession != null) camSession.close(); } catch (Exception e) {}
        try { if (camDev != null) camDev.close(); } catch (Exception e) {}
        try { if (camReader != null) camReader.close(); } catch (Exception e) {}
        if (camThread != null) camThread.quitSafely();
        camSession = null; camDev = null; camReader = null; camThread = null; camHandler = null;
    }
    // A test: whether the camera is open (a session running).
    public static int cameraIsOpen() {
        return camSession != null ? 1 : 0;
    }

    // ---- notifications (UXNotifier) ----------------------------------------------------------
    // The permission's answer comes to a headless fragment (the activity is the platform's own); a
    // notification the user opened is one gone while the app was away that the app did not remove and
    // the user did not swipe off (its delete intent says that), seen when the app comes back.
    private static native void nativeNotifyAnswer(int state);
    private static native void nativeNotifyOpened(String ident);
    private static native void nativeNotifyAction(String ident, String action, String text);
    // Buttons (UXNotifier.registerCategory): each category's actions as UXNotifyCategory.spec writes
    // them (actions split by 0x1E, fields by 0x1F: id, title, options, button, placeholder; options 1
    // destructive, 2 foreground, 4 a text reply).
    static final java.util.Map<String, String> notifyCats = new java.util.HashMap<String, String>();
    static final String NOTIFY_ACTION = "org.compile_xc.uxkit.NOTIFY_ACTION";
    static final String NOTIFY_REPLY = "ux_reply";
    static final String NOTIFY_CHANNEL = "uxkit";
    static final java.util.Set<String> notifyPosted = new java.util.HashSet<String>();
    static final java.util.Set<String> notifyGone = new java.util.HashSet<String>(); // removed or swiped off
    static boolean notifyAsked;
    public static class UXNotifyFragment extends android.app.Fragment {
        @Override public void onRequestPermissionsResult(int code, String[] perms, int[] res) {
            notifyAsked = true;
            nativeNotifyAnswer(res.length > 0 && res[0] == android.content.pm.PackageManager.PERMISSION_GRANTED ? 1 : 2);
        }
        @Override public void onResume() {
            super.onResume();
            notifyCheckOpened(getActivity());
        }
    }
    static UXNotifyFragment notifyFragment(android.app.Activity a) {
        android.app.FragmentManager fm = a.getFragmentManager();
        UXNotifyFragment f = (UXNotifyFragment)fm.findFragmentByTag("ux-notify");
        if (f == null) {
            f = new UXNotifyFragment();
            fm.beginTransaction().add(f, "ux-notify").commitNow();
        }
        return f;
    }
    static android.app.NotificationManager notifyManager(android.app.Activity a) {
        android.app.NotificationManager nm = (android.app.NotificationManager)a.getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm.getNotificationChannel(NOTIFY_CHANNEL) == null) {
            CharSequence name = a.getApplicationInfo().loadLabel(a.getPackageManager());
            nm.createNotificationChannel(new android.app.NotificationChannel(NOTIFY_CHANNEL, name, android.app.NotificationManager.IMPORTANCE_DEFAULT));
        }
        return nm;
    }
    // 1 granted, 2 denied, 0 not asked yet
    public static int notifyPermission(android.app.Activity a) {
        if (android.os.Build.VERSION.SDK_INT >= 33) {
            if (a.checkSelfPermission("android.permission.POST_NOTIFICATIONS") == android.content.pm.PackageManager.PERMISSION_GRANTED) return 1;
            return notifyAsked ? 2 : 0;
        }
        return notifyManager(a).areNotificationsEnabled() ? 1 : 2;
    }
    public static int notifyRequest(android.app.Activity a) {
        int p = notifyPermission(a);
        if (p != 0 || android.os.Build.VERSION.SDK_INT < 33) { nativeNotifyAnswer(p == 0 ? 1 : p); return 1; }
        notifyFragment(a).requestPermissions(new String[] { "android.permission.POST_NOTIFICATIONS" }, 0x7a11);
        return 1;
    }
    public static int notifySupportsActions(android.app.Activity a) { return 1; }
    public static int notifyCategory(android.app.Activity a, String ident, String spec) {
        notifyCats.put(ident, spec == null ? "" : spec);
        return 1;
    }
    public static int notifyPost(android.app.Activity a, String ident, String title, String body) {
        return notifyPostCategory(a, ident, title, body, "");
    }
    public static int notifyPostCategory(android.app.Activity a, String ident, String title, String body, String category) {
        if (notifyPermission(a) != 1) return 0;
        notifyFragment(a); // so a return to the app is seen
        android.app.NotificationManager nm = notifyManager(a);
        android.content.Intent open = new android.content.Intent(a, a.getClass());
        open.setFlags(android.content.Intent.FLAG_ACTIVITY_REORDER_TO_FRONT | android.content.Intent.FLAG_ACTIVITY_SINGLE_TOP);
        int req = ident.hashCode();
        android.app.PendingIntent pi = android.app.PendingIntent.getActivity(a, req, open, android.app.PendingIntent.FLAG_IMMUTABLE | android.app.PendingIntent.FLAG_UPDATE_CURRENT);
        android.content.Intent del = new android.content.Intent("org.compile_xc.uxkit.NOTIFY_GONE").setPackage(a.getPackageName()).putExtra("ident", ident);
        android.app.PendingIntent pd = android.app.PendingIntent.getBroadcast(a, req, del, android.app.PendingIntent.FLAG_IMMUTABLE | android.app.PendingIntent.FLAG_UPDATE_CURRENT);
        notifyReceiver(a);
        int icon = a.getApplicationInfo().icon != 0 ? a.getApplicationInfo().icon : android.R.drawable.sym_def_app_icon;
        android.app.Notification.Builder nb = new android.app.Notification.Builder(a, NOTIFY_CHANNEL)
            .setContentTitle(title).setContentText(body).setSmallIcon(icon)
            .setAutoCancel(true).setContentIntent(pi).setDeleteIntent(pd);
        String spec = category == null || category.isEmpty() ? null : notifyCats.get(category);
        if (spec != null && !spec.isEmpty()) {
            int k = 0;
            for (String one : spec.split("\u001e", -1)) {
                String[] f = one.split("\u001f", -1);
                if (f.length < 5 || f[0].isEmpty()) continue;
                int opt = 0;
                try { opt = Integer.parseInt(f[2]); } catch (NumberFormatException e) { }
                android.content.Intent act = new android.content.Intent(NOTIFY_ACTION).setPackage(a.getPackageName())
                    .putExtra("ident", ident).putExtra("action", f[0]).putExtra("foreground", (opt & 2) != 0);
                // a text reply's intent is filled in by the system, so it is mutable (FLAG_MUTABLE, API 31)
                int flags = android.app.PendingIntent.FLAG_UPDATE_CURRENT | ((opt & 4) != 0 ? 0x02000000 : android.app.PendingIntent.FLAG_IMMUTABLE);
                android.app.PendingIntent ap = android.app.PendingIntent.getBroadcast(a, req * 31 + 7 + k, act, flags);
                android.app.Notification.Action.Builder ab = new android.app.Notification.Action.Builder(
                    android.graphics.drawable.Icon.createWithResource(a, icon), f[1], ap);
                if ((opt & 4) != 0)
                    ab.addRemoteInput(new android.app.RemoteInput.Builder(NOTIFY_REPLY).setLabel(f[4].isEmpty() ? f[1] : f[4]).build());
                nb.addAction(ab.build());
                k++;
            }
        }
        nm.notify(ident, 1, nb.build());
        notifyPosted.add(ident);
        notifyGone.remove(ident);
        return 1;
    }
    public static void notifyRemove(android.app.Activity a, String ident) {
        notifyGone.add(ident);
        notifyPosted.remove(ident);
        notifyManager(a).cancel(ident, 1);
    }
    static android.content.BroadcastReceiver notifyRx;
    static android.app.Activity notifyActivity;
    static void notifyReceiver(android.app.Activity a) {
        if (notifyRx != null) return;
        notifyRx = new android.content.BroadcastReceiver() {
            public void onReceive(Context c, android.content.Intent i) {
                String id = i.getStringExtra("ident");
                if (id == null) return;
                notifyGone.add(id);
                notifyPosted.remove(id);
                if (!NOTIFY_ACTION.equals(i.getAction())) return;
                // a button: the notification goes (as a tap would take it), and the app hears which
                ((android.app.NotificationManager)c.getSystemService(Context.NOTIFICATION_SERVICE)).cancel(id, 1);
                android.os.Bundle r = android.app.RemoteInput.getResultsFromIntent(i);
                CharSequence text = r != null ? r.getCharSequence(NOTIFY_REPLY) : null;
                String act = i.getStringExtra("action");
                nativeNotifyAction(id, act == null ? "" : act, text == null ? "" : text.toString());
                if (i.getBooleanExtra("foreground", false) && notifyActivity != null) {
                    android.content.Intent front = new android.content.Intent(notifyActivity, notifyActivity.getClass());
                    front.setFlags(android.content.Intent.FLAG_ACTIVITY_REORDER_TO_FRONT | android.content.Intent.FLAG_ACTIVITY_SINGLE_TOP | android.content.Intent.FLAG_ACTIVITY_NEW_TASK);
                    notifyActivity.startActivity(front);
                }
            }
        };
        notifyActivity = a;
        android.content.IntentFilter f = new android.content.IntentFilter("org.compile_xc.uxkit.NOTIFY_GONE");
        f.addAction(NOTIFY_ACTION);
        if (android.os.Build.VERSION.SDK_INT >= 33) a.registerReceiver(notifyRx, f, 4 /* RECEIVER_NOT_EXPORTED */);
        else a.registerReceiver(notifyRx, f);
    }
    static void notifyCheckOpened(android.app.Activity a) {
        if (a == null || notifyPosted.isEmpty()) return;
        java.util.Set<String> live = new java.util.HashSet<String>();
        for (android.service.notification.StatusBarNotification sb : notifyManager(a).getActiveNotifications()) live.add(sb.getTag());
        for (String id : new java.util.ArrayList<String>(notifyPosted)) {
            if (!live.contains(id) && !notifyGone.contains(id)) { notifyPosted.remove(id); nativeNotifyOpened(id); }
        }
    }
    // tests: whether a notification is showing, as "title|body" ("" for none); the user's tap on one
    // (it takes it away), then the app coming back to the front
    public static String notifyShowing(android.app.Activity a, String ident) {
        for (android.service.notification.StatusBarNotification sb : notifyManager(a).getActiveNotifications()) {
            if (ident.equals(sb.getTag())) {
                android.os.Bundle x = sb.getNotification().extras;
                return x.getCharSequence(android.app.Notification.EXTRA_TITLE) + "|" + x.getCharSequence(android.app.Notification.EXTRA_TEXT);
            }
        }
        return "";
    }
    public static void notifyTestOpen(android.app.Activity a, String ident) {
        notifyManager(a).cancel(ident, 1); // as auto-cancel does on the tap (it goes a moment later)
    }
    public static void notifyTestResume(android.app.Activity a) { notifyCheckOpened(a); } // the app back in front
    // tests: a showing notification's buttons, "title" or "title>label" (a text reply) split by ';'
    // ("" for none); the user pressing button k (with text for a reply), through its own intent
    public static String notifyButtons(android.app.Activity a, String ident) {
        for (android.service.notification.StatusBarNotification sb : notifyManager(a).getActiveNotifications()) {
            if (!ident.equals(sb.getTag())) continue;
            android.app.Notification.Action[] acts = sb.getNotification().actions;
            if (acts == null) return "";
            StringBuilder out = new StringBuilder();
            for (android.app.Notification.Action x : acts) {
                if (out.length() > 0) out.append(';');
                out.append(x.title);
                android.app.RemoteInput[] ri = x.getRemoteInputs();
                if (ri != null && ri.length > 0) out.append('>').append(ri[0].getLabel());
            }
            return out.toString();
        }
        return "";
    }
    public static int notifyTestPress(android.app.Activity a, String ident, int k, String text) {
        for (android.service.notification.StatusBarNotification sb : notifyManager(a).getActiveNotifications()) {
            if (!ident.equals(sb.getTag())) continue;
            android.app.Notification.Action[] acts = sb.getNotification().actions;
            if (acts == null || k < 0 || k >= acts.length) return 0;
            try {
                if (text != null && acts[k].getRemoteInputs() != null) {
                    android.content.Intent fill = new android.content.Intent();
                    android.os.Bundle b = new android.os.Bundle();
                    b.putCharSequence(NOTIFY_REPLY, text);
                    android.app.RemoteInput.addResultsToIntent(acts[k].getRemoteInputs(), fill, b);
                    acts[k].actionIntent.send(a, 0, fill);
                } else {
                    acts[k].actionIntent.send();
                }
            } catch (android.app.PendingIntent.CanceledException e) { return 0; }
            return 1;
        }
        return 0;
    }

    // A sheet (UXWindow.openSheet): the window across the bottom of the screen, its top corners rounded
    // and raised, over a dimmed scrim of everything under it; a tap on the scrim dismisses it, as a
    // bottom sheet's does.  Returns the scrim, for the window's close to take away.
    public static View sheet(android.view.ViewGroup root, View win, final int handle, int wpx, int hpx, int ypx, float density) {
        View scrim = new View(win.getContext());
        scrim.setBackgroundColor(0x66000000);
        scrim.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { nativeSheetDismiss(handle); }
        });
        root.addView(scrim, root.indexOfChild(win),
                     new android.view.ViewGroup.LayoutParams(android.view.ViewGroup.LayoutParams.MATCH_PARENT,
                                                             android.view.ViewGroup.LayoutParams.MATCH_PARENT));
        android.view.ViewGroup.LayoutParams lp = win.getLayoutParams();
        lp.width = wpx; lp.height = hpx;
        win.setLayoutParams(lp);
        if (win instanceof android.view.ViewGroup && ((android.view.ViewGroup)win).getChildCount() > 0) {
            View area = ((android.view.ViewGroup)win).getChildAt(0);
            android.view.ViewGroup.LayoutParams alp = area.getLayoutParams();
            alp.width = wpx; alp.height = hpx;
            area.setLayoutParams(alp);
        }
        win.setTranslationX(0);
        win.setTranslationY(ypx);
        float r = 12 * density;
        android.graphics.drawable.GradientDrawable bg = new android.graphics.drawable.GradientDrawable();
        bg.setColor(UXBridge.ground(win.getContext()));
        bg.setCornerRadii(new float[] { r, r, r, r, 0, 0, 0, 0 });
        win.setBackground(bg);
        win.setClipToOutline(true);
        win.setElevation(16 * density);
        return scrim;
    }
    // tests: a tap on a sheet's scrim, as the user makes it
    public static void tapScrim(View scrim) { scrim.performClick(); }
    public static int[] snapshot(View v, int x, int y, int w, int h, float density, int ww, int wh) {
        // A window built and snapshotted in one go on the UI thread (an app's start that never returns
        // to the loop) has had no layout pass: its views are 0 x 0 and draw nothing.  Lay it out here at
        // the window's size (ww x wh px); the system's own pass later does the same again.
        if (v.isLayoutRequested() || v.getWidth() == 0) {
            int sw = v.getWidth() > 0 ? v.getWidth() : ww, sh = v.getHeight() > 0 ? v.getHeight() : wh;
            v.measure(View.MeasureSpec.makeMeasureSpec(sw, View.MeasureSpec.EXACTLY),
                      View.MeasureSpec.makeMeasureSpec(sh, View.MeasureSpec.EXACTLY));
            v.layout(v.getLeft(), v.getTop(), v.getLeft() + sw, v.getTop() + sh);
        }
        android.graphics.Bitmap b = android.graphics.Bitmap.createBitmap(w, h, android.graphics.Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(b);
        c.drawColor(UXBridge.ground(v.getContext()));
        c.translate(-x, -y);
        c.scale(1f / density, 1f / density);
        v.draw(c);
        int[] px = new int[w * h];
        b.getPixels(px, 0, w, 0, 0, w, h);
        b.recycle();
        return px;
    }

    // The system's document picker (ACTION_OPEN_DOCUMENT) for UXOpenPanel.  A NativeActivity cannot be
    // handed an activity result, so a headless Fragment starts the picker and receives it.  The picked
    // document (a content: URI, possibly from a cloud provider) is copied into the app's cache under its
    // display name, so that UXFileIO's plain fopen reads it; the path, or null if the user backed out,
    // goes back through nativePicked, which unwinds the shim's nested loop.  It is a PUBLIC static
    // nested class (UXBridge$Picker) because Android insists a Fragment be public, to recreate it, and a
    // source file may hold only one public top-level class.
    public static class Picker extends android.app.Fragment {
        private static native void nativePicked(String path);
        static void open(android.app.Activity a) {
            Picker f = new Picker();
            a.getFragmentManager().beginTransaction().add(f, "uxpick").commitNow();
            android.content.Intent i = new android.content.Intent(android.content.Intent.ACTION_OPEN_DOCUMENT);
            i.addCategory(android.content.Intent.CATEGORY_OPENABLE);
            i.setType("*/*");
            f.startActivityForResult(i, 7);
        }
        // UXSavePanel: ACTION_CREATE_DOCUMENT asks where the document goes, and under what name, before
        // anything is written.  The path given back is a staging file in the cache under the name the
        // provider settled on; export() copies each write of it on to the document.
        private static final java.util.HashMap<String, android.net.Uri> exports = new java.util.HashMap<>();
        static void create(android.app.Activity a, String name) {
            Picker f = new Picker();
            a.getFragmentManager().beginTransaction().add(f, "uxpick").commitNow();
            android.content.Intent i = new android.content.Intent(android.content.Intent.ACTION_CREATE_DOCUMENT);
            i.addCategory(android.content.Intent.CATEGORY_OPENABLE);
            i.setType("application/octet-stream");
            i.putExtra(android.content.Intent.EXTRA_TITLE, name);
            f.startActivityForResult(i, 8);
        }
        // after a write of a staging file lands: copy it on to its document a piece at a time, then read
        // the document back and compare (true if it is there whole, or there is no document)
        static boolean spoil; // tests: the next copy loses its end, as a provider that went away
        static boolean export(android.app.Activity a, String path) {
            android.net.Uri uri = exports.get(path);
            if (uri == null) return true;
            boolean cut = spoil;
            spoil = false;
            try (java.io.InputStream in = new java.io.FileInputStream(path);
                 java.io.OutputStream os = a.getContentResolver().openOutputStream(uri, "wt")) {
                if (os == null) return false;
                byte[] buf = new byte[1 << 20];
                for (int n; (n = readFull(in, buf)) > 0; ) {
                    os.write(buf, 0, cut && n > 1 ? n / 2 : n);
                    if (cut) break;
                }
            } catch (Exception e) { return false; }
            return matches(a, path);
        }
        // whether the document still holds exactly the staging file's bytes (for a path that is no save
        // panel's: whether the file is there)
        static boolean matches(android.app.Activity a, String path) {
            android.net.Uri uri = exports.get(path);
            if (uri == null) return new java.io.File(path).exists();
            try (java.io.InputStream x = new java.io.FileInputStream(path);
                 java.io.InputStream y = a.getContentResolver().openInputStream(uri)) {
                if (y == null) return false;
                byte[] p = new byte[1 << 20], q = new byte[1 << 20];
                for (;;) {
                    int n = readFull(x, p), m = readFull(y, q);
                    if (n != m) return false;
                    for (int i = 0; i < n; i++) if (p[i] != q[i]) return false;
                    if (n < p.length) return true;
                }
            } catch (Exception e) { return false; }
        }
        private static int readFull(java.io.InputStream in, byte[] buf) throws java.io.IOException {
            int got = 0;
            for (int r; got < buf.length && (r = in.read(buf, got, buf.length - got)) > 0; ) got += r;
            return got;
        }
        private static String displayName(android.app.Activity a, android.net.Uri uri, String dflt) {
            try (android.database.Cursor c = a.getContentResolver().query(uri,
                    new String[] { android.provider.OpenableColumns.DISPLAY_NAME }, null, null, null)) {
                if (c != null && c.moveToFirst() && c.getString(0) != null) return c.getString(0);
            } catch (Exception e) { }
            return dflt;
        }
        @Override public void onActivityResult(int req, int res, android.content.Intent data) {
            String path = null;
            android.app.Activity a = getActivity();
            if (req == 8) {
                if (res == android.app.Activity.RESULT_OK && data != null && data.getData() != null && a != null) {
                    android.net.Uri uri = data.getData();
                    java.io.File dir = new java.io.File(a.getCacheDir(), "saved");
                    dir.mkdirs();
                    java.io.File f = new java.io.File(dir, displayName(a, uri, "untitled").replace('/', '_'));
                    try { f.createNewFile(); path = f.getAbsolutePath(); exports.put(path, uri); }
                    catch (Exception e) { path = null; }
                }
                if (a != null) a.getFragmentManager().beginTransaction().remove(this).commitAllowingStateLoss();
                nativePicked(path);
                return;
            }
            if (res == android.app.Activity.RESULT_OK && data != null && data.getData() != null && a != null) {
                android.net.Uri uri = data.getData();
                String name = displayName(a, uri, "picked");
                java.io.File dir = new java.io.File(a.getCacheDir(), "picked");
                dir.mkdirs();
                java.io.File out = new java.io.File(dir, name.replace('/', '_'));
                try (java.io.InputStream in = a.getContentResolver().openInputStream(uri);
                     java.io.OutputStream os = new java.io.FileOutputStream(out)) {
                    byte[] buf = new byte[65536];
                    for (int n; (n = in.read(buf)) > 0; ) os.write(buf, 0, n);
                    path = out.getAbsolutePath();
                } catch (Exception e) { path = null; }
            }
            if (a != null) a.getFragmentManager().beginTransaction().remove(this).commitAllowingStateLoss();
            nativePicked(path);
        }
    }

    // ── the network (NetworkMonitor, through the driver): the default network as ConnectivityManager has it ──
    // Each path goes to nativeNetPath(satisfied, expensive, constrained, interfaces, first), from the
    // callback's own thread (NetworkMonitor posts it to the main loop).  Interfaces are NET_* bits: 1
    // Wi-Fi, 2 cellular, 4 wired (Ethernet), 8 anything else.  Satisfied is the internet capability;
    // expensive is a metered network; constrained is Data Saver on a metered one.  Needs
    // ACCESS_NETWORK_STATE (--uses-permission ACCESS_NETWORK_STATE): without it, 0 and nothing is watched.
    private static native void nativeNetPath(int satisfied, int expensive, int constrained, int interfaces, int first);
    static android.net.ConnectivityManager.NetworkCallback netCb;
    static boolean netFirst;
    static synchronized int netFirstNow() { int f = netFirst ? 1 : 0; netFirst = false; return f; }
    static void netReport(android.net.ConnectivityManager cm, android.net.NetworkCapabilities nc) {
        if (nc == null || !nc.hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_INTERNET)) {
            nativeNetPath(0, 0, 0, 0, netFirstNow());
            return;
        }
        int ifs = 0;
        if (nc.hasTransport(android.net.NetworkCapabilities.TRANSPORT_WIFI)) ifs |= 1;
        if (nc.hasTransport(android.net.NetworkCapabilities.TRANSPORT_CELLULAR)) ifs |= 2;
        if (nc.hasTransport(android.net.NetworkCapabilities.TRANSPORT_ETHERNET)) ifs |= 4;
        if (ifs == 0) ifs = 8;
        boolean metered = !nc.hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_NOT_METERED);
        boolean saver = metered && cm.getRestrictBackgroundStatus()
                                   == android.net.ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED;
        nativeNetPath(1, metered ? 1 : 0, saver ? 1 : 0, ifs, netFirstNow());
    }
    // UXWorkspace.openFile: a view intent for the app the user chose for the type, the file shared
    // read-only through org.compile_xc.uxkit.UXFileProvider.  1 when an app was started; 0 when none
    // takes the type, or when the APK declares no provider (its manifest carries manifest-fragment.xml,
    // authority "<package>.uxfiles", grantUriPermissions) -- then the app falls back to Save.
    public static int openFile(android.app.Activity a, String path, String mime) {
        if (a == null || path == null) return 0;
        String auth = a.getPackageName() + ".uxfiles";
        if (a.getPackageManager().resolveContentProvider(auth, 0) == null) return 0;
        android.net.Uri u = new android.net.Uri.Builder().scheme("content").authority(auth)
                .encodedPath(android.net.Uri.encode(path, "/")).build();
        android.content.Intent i = new android.content.Intent(android.content.Intent.ACTION_VIEW);
        i.setDataAndType(u, mime != null ? mime : "application/octet-stream");
        i.addFlags(android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION | android.content.Intent.FLAG_ACTIVITY_NEW_TASK);
        try {
            a.startActivity(i);
            return 1;
        } catch (android.content.ActivityNotFoundException e) {
            return 0;
        }
    }

    static int netWatch(android.app.Activity a, int on) {
        final android.net.ConnectivityManager cm =
            (android.net.ConnectivityManager)a.getSystemService(Context.CONNECTIVITY_SERVICE);
        if (cm == null) return 0;
        if (on == 0) {
            if (netCb != null) {
                try { cm.unregisterNetworkCallback(netCb); } catch (RuntimeException e) { }
                netCb = null;
            }
            return 1;
        }
        if (netCb != null) return 1;
        netFirst = true;
        android.net.ConnectivityManager.NetworkCallback cb = new android.net.ConnectivityManager.NetworkCallback() {
            @Override public void onCapabilitiesChanged(android.net.Network n, android.net.NetworkCapabilities nc) { netReport(cm, nc); }
            @Override public void onLost(android.net.Network n) { nativeNetPath(0, 0, 0, 0, netFirstNow()); }
        };
        try { cm.registerDefaultNetworkCallback(cb); } catch (RuntimeException e) { return 0; }
        netCb = cb;
        // No default network: no callback comes until there is one, so the first path is "none" now.
        if (cm.getActiveNetwork() == null) nativeNetPath(0, 0, 0, 0, netFirstNow());
        return 1;
    }

    // ── printing (UXPrint): a page or a picture, to the system print dialog or straight to a PDF ──
    private static native void nativePrintDone(int job, int result);
    static final int PDF_W = 595, PDF_H = 842, PDF_M = 36; // A4 and half-inch margins, in points
    static final java.util.HashSet<Object> printing = new java.util.HashSet<>(); // alive until their job ends
    // A print job's end as the print framework has it: handed to the printer (queued, started or done) 1,
    // cancelled 0, failed -1.  PrintJob has no listener, so it is looked at on the main thread.
    static void watch(final int job, final android.print.PrintJob pj, final Object keep) {
        final android.os.Handler h = new android.os.Handler(android.os.Looper.getMainLooper());
        h.postDelayed(new Runnable() { public void run() {
            int r = pj == null || pj.isFailed() ? -1 : pj.isCancelled() ? 0
                  : (pj.isQueued() || pj.isStarted() || pj.isCompleted()) ? 1 : 2;
            if (r == 2) { h.postDelayed(this, 250); return; }
            printing.remove(keep);
            if (keep instanceof UXHtmlView) ((UXHtmlView)keep).destroy();
            nativePrintDone(job, r);
        }}, 250);
    }
    static android.graphics.Bitmap bitmapOf(byte[] rgba, int w, int h) {
        int[] px = new int[w * h];
        for (int i = 0; i < w * h; i++)
            px[i] = ((rgba[i * 4 + 3] & 255) << 24) | ((rgba[i * 4] & 255) << 16) | ((rgba[i * 4 + 1] & 255) << 8) | (rgba[i * 4 + 2] & 255);
        return android.graphics.Bitmap.createBitmap(px, w, h, android.graphics.Bitmap.Config.ARGB_8888);
    }
    // the picture inside (left, top, aw, ah), keeping its aspect, at the area's top left
    static void fitDraw(Canvas c, android.graphics.Bitmap b, float left, float top, float aw, float ah) {
        float k = Math.min(aw / b.getWidth(), ah / b.getHeight());
        c.drawBitmap(b, null, new android.graphics.RectF(left, top, left + b.getWidth() * k, top + b.getHeight() * k),
                     new android.graphics.Paint(android.graphics.Paint.FILTER_BITMAP_FLAG));
    }
    static boolean writePdf(android.graphics.pdf.PdfDocument d, String path) {
        boolean ok;
        try (java.io.FileOutputStream o = new java.io.FileOutputStream(path)) { d.writeTo(o); ok = true; }
        catch (Exception e) { ok = false; }
        d.close();
        return ok;
    }
    static String jobName(String title) { return title == null || title.isEmpty() ? "UXKit" : title; }
    public static int printImage(android.app.Activity a, int job, byte[] rgba, int w, int h, String title, String pdfPath) {
        android.graphics.Bitmap b = bitmapOf(rgba, w, h);
        if (pdfPath != null) {
            android.graphics.pdf.PdfDocument d = new android.graphics.pdf.PdfDocument();
            android.graphics.pdf.PdfDocument.Page p = d.startPage(new android.graphics.pdf.PdfDocument.PageInfo.Builder(PDF_W, PDF_H, 1).create());
            fitDraw(p.getCanvas(), b, PDF_M, PDF_M, PDF_W - 2 * PDF_M, PDF_H - 2 * PDF_M);
            d.finishPage(p);
            boolean ok = writePdf(d, pdfPath);
            nativePrintDone(job, ok ? 1 : -1);
            return ok ? 1 : 0;
        }
        android.print.PrintManager pm = (android.print.PrintManager)a.getSystemService(Context.PRINT_SERVICE);
        if (pm == null) return 0;
        UXPrintPicture ad = new UXPrintPicture(a, b, jobName(title));
        printing.add(ad);
        watch(job, pm.print(jobName(title), ad, null), ad);
        return 1;
    }
    // A page: a locked-down UXHtmlView of its own, never shown, the width of a page's text area (697 CSS
    // px is A4 less its margins at 96 per inch), so a phone prints the page's own layout, not its narrow
    // one.  Loaded, it goes to the print dialog through the WebView's own adapter, or is drawn into a PDF
    // a page's height at a time.
    public static int printHtml(final android.app.Activity a, final int job, byte[] html, final String title, final String pdfPath) {
        final UXHtmlView v = new UXHtmlView(a, -1);
        printing.add(v);
        final float dens = a.getResources().getDisplayMetrics().density;
        final int wpx = Math.round(697 * dens);
        sizeTo(v, wpx, Math.round(900 * dens));
        v.onLoaded = new Runnable() { public void run() {
            if (pdfPath == null) {
                android.print.PrintManager pm = (android.print.PrintManager)a.getSystemService(Context.PRINT_SERVICE);
                watch(job, pm != null ? pm.print(jobName(title), v.createPrintDocumentAdapter(jobName(title)), null) : null, v);
                return;
            }
            // (a Handler, not v.postDelayed: a view never attached holds its posts until it is)
            new android.os.Handler(android.os.Looper.getMainLooper()).postDelayed(new Runnable() {
                public void run() { pageToPdf(job, v, wpx, dens, pdfPath); } }, 300);
        }};
        v.load(html);
        return 1;
    }
    // For the tests: a PDF's first page rendered small (PdfRenderer), and how many of its pixels are dark
    // (luma under 128): ink on the page, not a blank one.  -1 when it does not open.
    public static int testPdfInk(String path) {
        try (android.os.ParcelFileDescriptor fd = android.os.ParcelFileDescriptor.open(new java.io.File(path),
                     android.os.ParcelFileDescriptor.MODE_READ_ONLY);
             android.graphics.pdf.PdfRenderer r = new android.graphics.pdf.PdfRenderer(fd)) {
            android.graphics.pdf.PdfRenderer.Page p = r.openPage(0);
            android.graphics.Bitmap b = android.graphics.Bitmap.createBitmap(300, 424, android.graphics.Bitmap.Config.ARGB_8888);
            b.eraseColor(0xFFFFFFFF);
            p.render(b, null, null, android.graphics.pdf.PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY);
            p.close();
            int n = 0;
            for (int y = 0; y < 424; y++)
                for (int x = 0; x < 300; x++) {
                    int c = b.getPixel(x, y);
                    if ((((c >> 16) & 255) * 3 + ((c >> 8) & 255) * 6 + (c & 255)) / 10 < 128) n++;
                }
            b.recycle();
            return n;
        } catch (Exception e) { return -1; }
    }
    static void sizeTo(android.view.View v, int w, int h) {
        v.measure(View.MeasureSpec.makeMeasureSpec(w, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(h, View.MeasureSpec.EXACTLY));
        v.layout(0, 0, w, h);
    }
    static void pageToPdf(int job, UXHtmlView v, int wpx, float dens, String path) {
        int hpx = Math.max(1, Math.round(v.getContentHeight() * dens));
        sizeTo(v, wpx, hpx); // the whole page in view, so drawing it draws all of it
        float k = (PDF_W - 2 * PDF_M) / (float)wpx; // device pixels to points
        float pageH = (PDF_H - 2 * PDF_M) / k;
        int pages = Math.max(1, (int)Math.ceil(hpx / pageH));
        android.graphics.pdf.PdfDocument d = new android.graphics.pdf.PdfDocument();
        for (int i = 0; i < pages; i++) {
            android.graphics.pdf.PdfDocument.Page p = d.startPage(new android.graphics.pdf.PdfDocument.PageInfo.Builder(PDF_W, PDF_H, i + 1).create());
            Canvas c = p.getCanvas();
            c.translate(PDF_M, PDF_M);
            c.clipRect(0, 0, PDF_W - 2 * PDF_M, PDF_H - 2 * PDF_M);
            c.scale(k, k);
            c.translate(0, -i * pageH);
            v.draw(c);
            d.finishPage(p);
        }
        boolean ok = writePdf(d, path);
        printing.remove(v);
        v.destroy();
        nativePrintDone(job, ok ? 1 : -1);
    }
}

// A picture as one page to the print framework: fitted to the page's printable area at its top left.
class UXPrintPicture extends android.print.PrintDocumentAdapter {
    final Context ctx;
    final android.graphics.Bitmap b;
    final String name;
    android.print.PrintAttributes attrs;
    UXPrintPicture(Context c, android.graphics.Bitmap b, String name) { ctx = c; this.b = b; this.name = name; }
    @Override public void onLayout(android.print.PrintAttributes old, android.print.PrintAttributes now,
            android.os.CancellationSignal cancel, LayoutResultCallback cb, android.os.Bundle extras) {
        attrs = now;
        if (cancel.isCanceled()) { cb.onLayoutCancelled(); return; }
        cb.onLayoutFinished(new android.print.PrintDocumentInfo.Builder(name).setContentType(
                android.print.PrintDocumentInfo.CONTENT_TYPE_PHOTO).setPageCount(1).build(), true);
    }
    @Override public void onWrite(android.print.PageRange[] pages, android.os.ParcelFileDescriptor dest,
            android.os.CancellationSignal cancel, WriteResultCallback cb) {
        android.print.pdf.PrintedPdfDocument d = new android.print.pdf.PrintedPdfDocument(ctx, attrs);
        android.graphics.pdf.PdfDocument.Page p = d.startPage(0);
        android.graphics.Rect r = p.getInfo().getContentRect();
        UXBridge.fitDraw(p.getCanvas(), b, r.left, r.top, r.width(), r.height());
        d.finishPage(p);
        try (java.io.FileOutputStream o = new java.io.FileOutputStream(dest.getFileDescriptor())) {
            d.writeTo(o);
            cb.onWriteFinished(new android.print.PageRange[] { android.print.PageRange.ALL_PAGES });
        } catch (java.io.IOException e) {
            cb.onWriteFailed(e.toString());
        } finally {
            d.close();
        }
    }
}

// Back (gesture or button) while a navigation stack has something to pop -- registered with the
// window's OnBackInvokedDispatcher only then, so Back at the root still leaves the app.  Its own
// class because the interface is API 33+: UXBridge has to load on every supported version, and a
// class implementing a missing interface does not.  Only loaded when SDK_INT >= 33.
class UXBack implements android.window.OnBackInvokedCallback {
    private final int id;
    public UXBack(int id) { this.id = id; }
    private static native void nativeBack(int id);
    @Override public void onBackInvoked() { nativeBack(id); }
}

class UXRun implements Runnable {
    private final int id;
    public UXRun(int id) { this.id = id; }
    private static native void nativeRun(int id);
    @Override public void run() { nativeRun(id); }
}

class UXDrawView extends View {
    private final int id;
    public UXDrawView(Context c, int id) { super(c); this.id = id; }
    // Hardware keys while a view the toolkit draws holds the keyboard (UXViewDriver's viewTookFocus): to
    // the toolkit, as its key code; true if it meant something there.
    private static native int nativeKey(int id, int code, int meta, int unicode);
    @Override public boolean onKeyDown(int code, KeyEvent ev) {
        if (nativeKey(id, code, ev.getMetaState(), ev.getUnicodeChar()) != 0) return true;
        return super.onKeyDown(code, ev);
    }
    // The keyboard to the drawn content: it takes the focus from the text view that had it, and the soft
    // keyboard goes (the drawn content takes no typing of its own).
    public void takeFocus() {
        setFocusable(true);
        setFocusableInTouchMode(true);
        requestFocus();
        android.view.inputmethod.InputMethodManager imm =
            (android.view.inputmethod.InputMethodManager)getContext().getSystemService(Context.INPUT_METHOD_SERVICE);
        if (imm != null) imm.hideSoftInputFromWindow(getWindowToken(), 0);
    }
    // For tests: whether it holds the focus, and a hardware key as Android routes it, to the view that
    // has the focus in its window (this one, or a text view), down then up.
    public int testFocused() { return isFocused() ? 1 : 0; }
    // ...and with modifiers (KeyEvent META_* bits), a Control key offered as a shortcut first, as Android
    // offers it, then pressed.
    public void testPressMeta(int code, int meta) {
        View f = getRootView().findFocus();
        if (f == null) return;
        long t = android.os.SystemClock.uptimeMillis();
        KeyEvent down = new KeyEvent(t, t, KeyEvent.ACTION_DOWN, code, 0, meta);
        if (down.isCtrlPressed() && f.dispatchKeyShortcutEvent(down)) return;
        f.dispatchKeyEvent(down);
        f.dispatchKeyEvent(new KeyEvent(t, t, KeyEvent.ACTION_UP, code, 0, meta));
    }
    public void testPress(int code) {
        View f = getRootView().findFocus();
        if (f == null) return;
        long t = android.os.SystemClock.uptimeMillis();
        f.dispatchKeyEvent(new KeyEvent(t, t, KeyEvent.ACTION_DOWN, code, 0));
        f.dispatchKeyEvent(new KeyEvent(t, t, KeyEvent.ACTION_UP, code, 0));
    }
    // ACCESSIBILITY: the drawn items (UXWindow.syncAccessibility) as virtual views a screen reader can
    // land on.  Per item, rects holds x, y, w, h (px) and the UX_ROLE_, texts the label, hint, value
    // and role description.
    int[] accRects = new int[0];
    String[] accTexts = new String[0];
    public void accSet(int[] rects, String[] texts) {
        accRects = rects;
        accTexts = texts;
        if (isAttachedToWindow()) sendAccessibilityEvent(android.view.accessibility.AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED);
    }
    public int accCount() { return accRects.length / 5; }
    private final android.view.accessibility.AccessibilityNodeProvider accProvider = new android.view.accessibility.AccessibilityNodeProvider() {
        @Override public android.view.accessibility.AccessibilityNodeInfo createAccessibilityNodeInfo(int vid) {
            UXDrawView host = UXDrawView.this;
            if (vid == View.NO_ID) {
                android.view.accessibility.AccessibilityNodeInfo info = android.view.accessibility.AccessibilityNodeInfo.obtain(host);
                host.onInitializeAccessibilityNodeInfo(info);
                for (int i = 0; i < accCount(); i++) info.addChild(host, i);
                return info;
            }
            if (vid < 0 || vid >= accCount()) return null;
            android.view.accessibility.AccessibilityNodeInfo info = android.view.accessibility.AccessibilityNodeInfo.obtain(host, vid);
            info.setParent(host);
            info.setPackageName(host.getContext().getPackageName());
            int role = accRects[vid * 5 + 4];
            info.setClassName(role == 1 ? "android.widget.Button" : role == 3 ? "android.widget.ImageView"
                              : role == 2 || role == 4 || role == 5 || role == 0 ? "android.widget.TextView" : "android.view.View");
            String label = accTexts[vid * 4], hint = accTexts[vid * 4 + 1], value = accTexts[vid * 4 + 2], desc = accTexts[vid * 4 + 3];
            info.setContentDescription(value != null ? (label != null ? label + ", " + value : value) : label);
            if (android.os.Build.VERSION.SDK_INT >= 26 && hint != null) info.setHintText(hint);
            if (android.os.Build.VERSION.SDK_INT >= 28 && role == 4) info.setHeading(true);
            if (desc != null) info.getExtras().putCharSequence("AccessibilityNodeInfo.roleDescription", desc);
            if (role == 5 && android.os.Build.VERSION.SDK_INT >= 19) info.setLiveRegion(View.ACCESSIBILITY_LIVE_REGION_ASSERTIVE);
            android.graphics.Rect r = new android.graphics.Rect(accRects[vid * 5], accRects[vid * 5 + 1],
                                                                accRects[vid * 5] + accRects[vid * 5 + 2], accRects[vid * 5 + 1] + accRects[vid * 5 + 3]);
            info.setBoundsInParent(r);
            int[] at = new int[2];
            host.getLocationOnScreen(at);
            r.offset(at[0], at[1]);
            info.setBoundsInScreen(r);
            info.setVisibleToUser(true);
            info.setEnabled(true);
            info.setFocusable(true);
            return info;
        }
    };
    @Override public android.view.accessibility.AccessibilityNodeProvider getAccessibilityNodeProvider() { return accProvider; }
    private static native void nativeDraw(int id, Canvas canvas, int w, int h);
    private static native void nativeTouch(int id, int action, float x, float y);
    @Override protected void onDraw(Canvas canvas) {
        nativeDraw(id, canvas, getWidth(), getHeight());
    }
    // the drawn content's touches -> UXKit's mouse events (UXTouch.xc); native widgets on top
    // take their own
    @Override public boolean onTouchEvent(android.view.MotionEvent e) {
        nativeTouch(id, e.getActionMasked(), e.getX(), e.getY());
        return true;
    }
}

// The native table: a UXTableView as a real ListView (with a header row of the column titles above
// it).  Like the other platforms' native tables it holds no data: the row count, each cell's text
// and the columns come from the peer UXTableView through natives, by the table's id.  A row the
// user taps goes back as the list's whole checked set; one the app selects is pushed in, muted.
class UXTable extends android.widget.LinearLayout implements AdapterView.OnItemClickListener {
    private final int id;
    private final float dp;
    private final android.widget.ListView list;
    private final android.widget.LinearLayout header;
    private final android.widget.BaseAdapter adapter;
    private boolean muted;
    private static native int nativeRows(int id);
    private static native String nativeCell(int id, int row, int col);
    private static native int nativeCols(int id);
    private static native String nativeTitle(int id, int col);
    private static native int nativeColWidth(int id, int col);
    private static native void nativeSelect(int id, int[] rows);
    // a row's context menu: a long press on it (or Shift-F10 / the menu key on the list) asks the
    // toolkit for the row's menu at the row, in the window's terms (dp); the toolkit shows it (contextMenu)
    private static native int nativeRowMenu(int id, int row, int x, int y);
    private static native int nativeMenuKey(int id);
    // A hardware key at the list (it has the focus): the toolkit's first (the app's tableKey, then the
    // table's keyDown), before the list's own handling (the arrows); 1 when the toolkit took it.
    private static native int nativeTableKey(int id, int code, int meta, int unicode);
    private static native void nativeContextPick(int pick);
    // an OUTLINE is the same list: its flattened rows, indented by depth, with a disclosure arrow
    // in front of an item that can open; tapping the arrow opens or shuts it in the model
    private static native int nativeLevel(int id, int row);
    private static native int nativeDisclosure(int id, int row);
    private static native void nativeToggle(int id, int row);
    // the source-list look (UXOutlineView.setSourceList): taller rows on a tint, the icon on the
    // title, the badge as a grey count at the right, a heading small and grey and never selected
    private static native int nativeSourceList(int id);
    private static native String nativeBadge(int id, int row);
    private static native int nativeGroup(int id, int row);
    private static native String nativeIcon(int id, int row);
    // cells that draw themselves (viewForCell / attributedValueForCell) and rows of their own heights
    static native int nativeCellDrawn(int id, int row, int col);
    static native void nativeCellDraw(int id, int row, int col, Canvas c, int w, int h);
    private static native int nativeRowHeight(int id, int row);
    // pull to refresh (UXTableView.setOnRefresh): a drag down from the top of the list past 60 dp,
    // a spinner above the rows while the app refreshes
    private static native void nativeRefresh(int id);
    // swipe actions (UXTableDataSource.swipeActionsForRow): a row dragged sideways past 40 dp shows its
    // actions from that edge as coloured buttons in a popup over the row's end; a tap chooses one
    private static native int nativeSwipeCount(int id, int row, int leading);
    private static native String nativeSwipeTitle(int id, int row, int leading, int k);
    private static native int nativeSwipeColor(int id, int row, int leading, int k);
    private static native void nativeSwipeChose(int id, int row, int leading, int k);
    private android.widget.PopupWindow swipePop;
    private android.widget.LinearLayout swipeBar;
    private float swX = -1, swY;
    private int swRow = -1;
    private boolean swiping;
    private android.widget.ProgressBar spinner;
    private boolean refreshOn, refreshing, pulled;
    private float pullY = -1;
    // A column's view: its text, or, for a cell that draws itself, the toolkit drawing the cell.
    static class UXCellText extends TextView {
        int tid, row, col;
        boolean drawn;
        UXCellText(Context c) { super(c); }
        @Override protected void onDraw(Canvas canvas) {
            if (drawn) nativeCellDraw(tid, row, col, canvas, getWidth(), getHeight());
            else super.onDraw(canvas);
        }
    }
    private final boolean outline;
    static final int SL_ROW_H = 44;
    static final int INDENT = 16, ARROW = 24;
    static final int ROW_H = 32, HEAD_H = 28;
    private int palette; // the mode the rows were made for: a change of mode makes them again
    // A change of night mode while the app runs: the table's ground, its header and its rows take the
    // other palette.
    @Override protected void onConfigurationChanged(android.content.res.Configuration cfg) {
        super.onConfigurationChanged(cfg);
        palette++;
        setBackgroundColor(UXBridge.ground(getContext()));
        header.setBackgroundColor(UXBridge.pick(getContext(), 0xFFF0F0F2, 0xFF1C1C1E));
        titles();
        adapter.notifyDataSetChanged();
    }
    public UXTable(Context c, int id, boolean multi, boolean outline) {
        super(c);
        this.id = id;
        this.outline = outline;
        this.dp = c.getResources().getDisplayMetrics().density;
        setOrientation(VERTICAL);
        setBackgroundColor(UXBridge.ground(c));
        header = new android.widget.LinearLayout(c);
        header.setBackgroundColor(UXBridge.pick(c, 0xFFF0F0F2, 0xFF1C1C1E));
        addView(header, new LayoutParams(LayoutParams.MATCH_PARENT, (int)(HEAD_H * dp)));
        list = new android.widget.ListView(c);
        list.setChoiceMode(multi ? android.widget.ListView.CHOICE_MODE_MULTIPLE
                                 : android.widget.ListView.CHOICE_MODE_SINGLE);
        list.setOnItemClickListener(this);
        list.setOnItemLongClickListener(new AdapterView.OnItemLongClickListener() {
            public boolean onItemLongClick(AdapterView<?> parent, View v, int pos, long rid) {
                return rowMenu(v, pos);
            }
        });
        list.setOnKeyListener(new View.OnKeyListener() {
            public boolean onKey(View v, int code, android.view.KeyEvent e) {
                if (e.getAction() != android.view.KeyEvent.ACTION_DOWN) return false;
                // Control, Alt and Meta stay the list's and the system's
                if ((e.getMetaState() & (android.view.KeyEvent.META_CTRL_ON | android.view.KeyEvent.META_ALT_ON |
                                         android.view.KeyEvent.META_META_ON)) != 0) return false;
                return nativeTableKey(UXTable.this.id, code, e.getMetaState(), e.getUnicodeChar()) != 0;
            }
        });
        adapter = new android.widget.BaseAdapter() {
            public int getCount() { return nativeRows(UXTable.this.id); }
            public Object getItem(int r) { return null; }
            public long getItemId(int r) { return r; }
            public View getView(int r, View old, android.view.ViewGroup parent) { return row(r, old); }
            // a source list's heading is never selected (its arrow still opens and shuts it)
            public boolean areAllItemsEnabled() { return !sourceList(); }
            public boolean isEnabled(int r) { return !(sourceList() && nativeGroup(UXTable.this.id, r) != 0); }
        };
        list.setAdapter(adapter);
        spinner = new android.widget.ProgressBar(c);
        spinner.setIndeterminate(true);
        spinner.setVisibility(View.GONE);
        addView(spinner, new LayoutParams(LayoutParams.MATCH_PARENT, (int)(36 * dp)));
        addView(list, new LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f));
        list.setOnTouchListener(new View.OnTouchListener() {
            public boolean onTouch(View v, android.view.MotionEvent e) {
                int a = e.getActionMasked();
                if (swipeTouch(e)) return true;
                if (!refreshOn || refreshing) return false;
                if (a == android.view.MotionEvent.ACTION_DOWN) {
                    boolean atTop = list.getFirstVisiblePosition() == 0 &&
                                    (list.getChildCount() == 0 || list.getChildAt(0).getTop() >= 0);
                    pullY = atTop ? e.getY() : -1;
                    pulled = false;
                } else if (a == android.view.MotionEvent.ACTION_MOVE && pullY >= 0) {
                    if (e.getY() - pullY > 60 * dp) pulled = true;
                } else if (a == android.view.MotionEvent.ACTION_UP || a == android.view.MotionEvent.ACTION_CANCEL) {
                    if (pulled && a == android.view.MotionEvent.ACTION_UP) pull();
                    pullY = -1;
                    pulled = false;
                }
                return false;
            }
        });
        titles();
    }
    private int colW(int c) { return (int)(nativeColWidth(id, c) * dp); }
    private boolean sourceList() { return outline && nativeSourceList(id) != 0; }
    private void titles() {
        header.removeAllViews();
        int n = nativeCols(id);
        boolean any = false;
        for (int c = 0; c < n; c++) {
            String t = nativeTitle(id, c);
            if (t != null && !t.isEmpty()) any = true;
            TextView l = new TextView(getContext());
            l.setText(t == null ? "" : t);
            l.setTextColor(UXBridge.pick(getContext(), 0xFF6E6E73, 0xFF98989D));
            l.setTextSize(13);
            l.setTypeface(android.graphics.Typeface.DEFAULT_BOLD);
            l.setGravity(android.view.Gravity.CENTER_VERTICAL);
            l.setPadding(c == 0 ? (int)(16 * dp) : 0, 0, 0, 0);
            header.addView(l, new LayoutParams(colW(c) + (c == 0 ? (int)(16 * dp) : 0), LayoutParams.MATCH_PARENT));
        }
        header.setVisibility(any ? View.VISIBLE : View.GONE);
    }
    private View row(int r, View old) {
        int n = Math.max(1, nativeCols(id));
        int first = outline ? 1 : 0; // an outline row's child 0 is its arrow
        boolean sl = sourceList();
        int rowH = sl ? SL_ROW_H : ROW_H;
        int own = nativeRowHeight(id, r);
        if (own > 0) rowH = own;
        int kids = n + first + (sl ? 1 : 0); // a source-list row's last child is its badge
        android.widget.LinearLayout v = old instanceof android.widget.LinearLayout
                && ((android.widget.LinearLayout)old).getChildCount() == kids
                && Integer.valueOf(palette).equals(old.getTag()) ? (android.widget.LinearLayout)old : null; // a row of the other mode is made again
        if (v == null) {
            v = new android.widget.LinearLayout(getContext());
            v.setTag(palette);
            v.setMinimumHeight((int)(rowH * dp));
            // the checked row shows as activated (ListView activates a choice-mode row's view)
            android.graphics.drawable.StateListDrawable bg = new android.graphics.drawable.StateListDrawable();
            bg.addState(new int[] { android.R.attr.state_activated },
                        new android.graphics.drawable.ColorDrawable(UXBridge.pick(getContext(), 0xFFD3E3FD, 0xFF2B4A7A)));
            v.setBackground(bg);
            if (outline) {
                TextView a = new TextView(getContext());
                a.setTextColor(UXBridge.pick(getContext(), 0xFF49454F, 0xFFCAC4D0));
                a.setTextSize(18);
                a.setGravity(android.view.Gravity.CENTER);
                // the arrow takes its own tap (the row's click is selection); the row it belongs to
                // is set at each bind, in the tag
                a.setOnClickListener(new View.OnClickListener() {
                    public void onClick(View av) { nativeToggle(UXTable.this.id, (Integer)av.getTag()); }
                });
                v.addView(a, new LayoutParams((int)(ARROW * dp), (int)(rowH * dp)));
            }
            for (int c = 0; c < n; c++) {
                TextView l = new UXCellText(getContext());
                l.setTextColor(UXBridge.pick(getContext(), 0xFF1C1B1F, 0xFFE6E1E5));
                l.setTextSize(15);
                l.setSingleLine(true);
                l.setGravity(android.view.Gravity.CENTER_VERTICAL);
                l.setPadding(c == 0 && !outline ? (int)(16 * dp) : 0, 0, 0, 0);
                int w = c == n - 1 ? 0 : colW(c) + (c == 0 && !outline ? (int)(16 * dp) : 0);
                v.addView(l, new LayoutParams(w, (int)(rowH * dp), c == n - 1 ? 1f : 0f));
            }
            if (sl) {
                TextView b = new TextView(getContext());
                b.setTextColor(UXBridge.pick(getContext(), 0xFF6E6E73, 0xFF98989D));
                b.setTextSize(15);
                b.setGravity(android.view.Gravity.CENTER_VERTICAL | android.view.Gravity.END);
                b.setPadding(0, 0, (int)(16 * dp), 0);
                v.addView(b, new LayoutParams(android.view.ViewGroup.LayoutParams.WRAP_CONTENT, (int)(rowH * dp)));
            }
        }
        if (sl) {
            boolean group = nativeGroup(id, r) != 0;
            TextView title = (TextView)v.getChildAt(first);
            title.setTextSize(group ? 13 : 17);
            title.setTypeface(group ? android.graphics.Typeface.DEFAULT_BOLD : android.graphics.Typeface.DEFAULT);
            title.setTextColor(group ? UXBridge.pick(getContext(), 0xFF6E6E73, 0xFF98989D) : UXBridge.pick(getContext(), 0xFF1C1B1F, 0xFFE6E1E5));
            String icon = group ? null : nativeIcon(id, r);
            int res = icon == null || icon.isEmpty() ? 0 : getResources().getIdentifier(icon, "drawable", "android");
            if (res != 0) {
                android.graphics.drawable.Drawable d = getContext().getDrawable(res);
                int sz = (int)(22 * dp);
                d.setBounds(0, 0, sz, sz);
                title.setCompoundDrawablesRelative(d, null, null, null);
                title.setCompoundDrawablePadding((int)(10 * dp));
            } else {
                title.setCompoundDrawablesRelative(null, null, null, null);
            }
            String badge = group ? null : nativeBadge(id, r);
            ((TextView)v.getChildAt(kids - 1)).setText(badge == null ? "" : badge);
            setBackgroundColor(UXBridge.pick(getContext(), 0xFFF2F2F7, 0xFF1C1C1E));
        }
        if (outline) {
            int disc = nativeDisclosure(id, r);
            TextView a = (TextView)v.getChildAt(0);
            a.setTag(r);
            a.setText((disc & 1) == 0 ? "" : ((disc & 2) != 0 ? "\u25BE" : "\u25B8"));
            a.setClickable((disc & 1) != 0);
            v.setPadding((int)((8 + nativeLevel(id, r) * INDENT) * dp), 0, 0, 0);
        }
        v.setMinimumHeight((int)(rowH * dp));
        for (int c = 0; c < n; c++) {
            String t = nativeCell(id, r, c);
            TextView tv = (TextView)v.getChildAt(c + first);
            tv.setText(t == null ? "" : t);
            android.view.ViewGroup.LayoutParams lp = tv.getLayoutParams();
            if (lp != null && lp.height != (int)(rowH * dp)) { lp.height = (int)(rowH * dp); tv.setLayoutParams(lp); }
            if (tv instanceof UXCellText) {
                UXCellText ct = (UXCellText)tv;
                ct.tid = id; ct.row = r; ct.col = c;
                ct.drawn = nativeCellDrawn(id, r, c) != 0;
                ct.invalidate();
            }
        }
        return v;
    }
    public void onItemClick(AdapterView<?> p, View v, int pos, long rid) {
        if (muted) return;
        android.util.SparseBooleanArray ch = list.getCheckedItemPositions();
        int k = 0;
        int[] rows = new int[ch == null ? 0 : ch.size()];
        for (int i = 0; ch != null && i < ch.size(); i++)
            if (ch.valueAt(i)) rows[k++] = ch.keyAt(i);
        nativeSelect(id, java.util.Arrays.copyOf(rows, k));
    }
    public void reload() {
        muted = true;
        titles();
        adapter.notifyDataSetChanged();
        muted = false;
    }
    public void select(int[] rows) {
        muted = true;
        list.clearChoices();
        for (int r : rows) if (r < adapter.getCount()) list.setItemChecked(r, true);
        adapter.notifyDataSetChanged();
        muted = false;
    }
    // tests: the list's rows, a row's checked state, a cell's text as its view shows it, and a
    // USER's tap (performItemClick: the list's own choice handling, then the click listener)
    public int rowCount() { return adapter.getCount(); }
    public boolean isSelected(int r) { return list.isItemChecked(r); }
    // A sideways drag on a row: past 40 dp, and more sideways than down, it is a swipe (the list does
    // not see the rest of it); let go, that edge's actions show.
    private boolean swipeTouch(android.view.MotionEvent e) {
        int a = e.getActionMasked();
        if (a == android.view.MotionEvent.ACTION_DOWN) {
            hideSwipe();
            swX = e.getX(); swY = e.getY();
            swRow = list.pointToPosition((int)e.getX(), (int)e.getY());
            swiping = false;
            return false;
        }
        if (swX < 0 || swRow < 0) return false;
        float dx = e.getX() - swX, dy = e.getY() - swY;
        if (a == android.view.MotionEvent.ACTION_MOVE) {
            if (!swiping && Math.abs(dx) > 40 * dp && Math.abs(dy) < 20 * dp) {
                swiping = true;
                android.view.MotionEvent c = android.view.MotionEvent.obtain(e);
                c.setAction(android.view.MotionEvent.ACTION_CANCEL);
                list.onTouchEvent(c);
                c.recycle();
            }
            return swiping;
        }
        if (a == android.view.MotionEvent.ACTION_UP || a == android.view.MotionEvent.ACTION_CANCEL) {
            boolean was = swiping;
            if (was && a == android.view.MotionEvent.ACTION_UP) showSwipe(swRow, dx > 0);
            swX = -1; swiping = false;
            return was;
        }
        return false;
    }
    private void showSwipe(final int row, boolean leading) {
        final int lead = leading ? 1 : 0;
        int n = nativeSwipeCount(id, row, lead);
        View rv = list.getChildAt(row - list.getFirstVisiblePosition());
        if (n <= 0 || rv == null) return;
        swipeBar = new android.widget.LinearLayout(getContext());
        int bw = (int)(74 * dp);
        for (int k = 0; k < n; k++) {
            TextView b = new TextView(getContext());
            String t = nativeSwipeTitle(id, row, lead, k);
            b.setText(t == null ? "" : t);
            b.setTextColor(0xFFFFFFFF);
            b.setGravity(android.view.Gravity.CENTER);
            b.setBackgroundColor(0xFF000000 | nativeSwipeColor(id, row, lead, k));
            final int kk = k;
            b.setOnClickListener(new View.OnClickListener() {
                public void onClick(View v) { hideSwipe(); nativeSwipeChose(id, row, lead, kk); }
            });
            swipeBar.addView(b, new android.widget.LinearLayout.LayoutParams(bw, rv.getHeight()));
        }
        swipePop = new android.widget.PopupWindow(swipeBar, bw * n, rv.getHeight(), true);
        swipePop.setOutsideTouchable(true);
        swipePop.showAsDropDown(rv, leading ? 0 : rv.getWidth() - bw * n, -rv.getHeight());
    }
    private void hideSwipe() {
        if (swipePop != null) { swipePop.dismiss(); swipePop = null; swipeBar = null; }
    }
    // tests: a sideways drag on row r (dir < 0 left, > 0 right), as the user makes it; the titles of the
    // actions showing, joined by "|" ("" for none); and a tap on the kth
    public void testSwipe(int r, int dir) {
        View rv = list.getChildAt(r - list.getFirstVisiblePosition());
        if (rv == null) return;
        long t = android.os.SystemClock.uptimeMillis();
        float y = rv.getTop() + rv.getHeight() / 2f, x0 = rv.getWidth() / 2f, x1 = x0 + dir * 120 * dp;
        int[] acts = { android.view.MotionEvent.ACTION_DOWN, android.view.MotionEvent.ACTION_MOVE,
                       android.view.MotionEvent.ACTION_MOVE, android.view.MotionEvent.ACTION_UP };
        float[] xs = { x0, (x0 + x1) / 2, x1, x1 };
        for (int i = 0; i < acts.length; i++) {
            android.view.MotionEvent e = android.view.MotionEvent.obtain(t, t + i * 16, acts[i], xs[i], y, 0);
            list.dispatchTouchEvent(e);
            e.recycle();
        }
    }
    public String swipeShowing() {
        if (swipePop == null || !swipePop.isShowing()) return "";
        StringBuilder sb = new StringBuilder();
        for (int k = 0; k < swipeBar.getChildCount(); k++) {
            if (k > 0) sb.append('|');
            sb.append(((TextView)swipeBar.getChildAt(k)).getText());
        }
        return sb.toString();
    }
    public void testSwipeTap(int k) {
        if (swipeBar != null && k >= 0 && k < swipeBar.getChildCount()) swipeBar.getChildAt(k).performClick();
    }
    public void setRefreshEnabled(boolean on) { refreshOn = on; }
    public void setRefreshing(boolean on) {
        refreshing = on;
        spinner.setVisibility(on ? View.VISIBLE : View.GONE);
    }
    private void pull() {
        if (refreshing) return;
        setRefreshing(true);
        nativeRefresh(id);
    }
    // tests: -1 with no refresh, 1 when idle, 2 while it spins; and a pull as the gesture makes it,
    // its touches sent through the list's listener
    public int refreshState() { return !refreshOn ? -1 : spinner.getVisibility() == View.VISIBLE ? 2 : 1; }
    public void testPull() {
        long t = android.os.SystemClock.uptimeMillis();
        float x = 40 * dp, y = 10 * dp;
        int[] acts = { android.view.MotionEvent.ACTION_DOWN, android.view.MotionEvent.ACTION_MOVE,
                       android.view.MotionEvent.ACTION_MOVE, android.view.MotionEvent.ACTION_UP };
        float[] ys = { y, y + 40 * dp, y + 90 * dp, y + 90 * dp };
        for (int i = 0; i < acts.length; i++) {
            android.view.MotionEvent e = android.view.MotionEvent.obtain(t, t + i * 16, acts[i], x, ys[i], 0);
            list.dispatchTouchEvent(e);
            e.recycle();
        }
    }
    // tests: a cell as "draw" (it draws itself) or its text, a row's height in dp, and the colour of a
    // self-drawn cell at (x, y) in dp, drawn into a bitmap of its own
    public String cellShows(int r, int c) {
        android.widget.LinearLayout v = (android.widget.LinearLayout)adapter.getView(r, null, list);
        TextView tv = (TextView)v.getChildAt(c + (outline ? 1 : 0));
        return tv instanceof UXCellText && ((UXCellText)tv).drawn ? "draw" : tv.getText().toString();
    }
    public int rowHeightDp(int r) {
        android.widget.LinearLayout v = (android.widget.LinearLayout)adapter.getView(r, null, list);
        return (int)(v.getMinimumHeight() / dp + 0.5f);
    }
    public int cellPixel(int r, int c, int x, int y) {
        android.widget.LinearLayout v = (android.widget.LinearLayout)adapter.getView(r, null, list);
        TextView tv = (TextView)v.getChildAt(c + (outline ? 1 : 0));
        int w = Math.max(1, colW(c)), h = (int)(Math.max(1, nativeRowHeight(id, r)) * dp);
        android.graphics.Bitmap b = android.graphics.Bitmap.createBitmap(w, h, android.graphics.Bitmap.Config.ARGB_8888);
        Canvas cv = new Canvas(b);
        nativeCellDraw(id, r, c, cv, w, h);
        int px = b.getPixel(Math.min(w - 1, (int)(x * dp)), Math.min(h - 1, (int)(y * dp)));
        b.recycle();
        return px & 0xFFFFFF;
    }
    // tests: a source-list row as "group selectable title|badge|image"
    public String sourceListRow(int r) {
        android.widget.LinearLayout v = (android.widget.LinearLayout)adapter.getView(r, null, list);
        int first = outline ? 1 : 0;
        TextView title = (TextView)v.getChildAt(first);
        boolean group = title.getTextSize() < 14 * getResources().getDisplayMetrics().scaledDensity;
        String badge = sourceList() ? ((TextView)v.getChildAt(v.getChildCount() - 1)).getText().toString() : "";
        boolean image = title.getCompoundDrawablesRelative()[0] != null;
        return (group ? 1 : 0) + " " + (adapter.isEnabled(r) ? 1 : 0) + " " + title.getText() + "|" + badge + "|" + (image ? 1 : 0);
    }
    public String cellText(int r, int c) {
        android.widget.LinearLayout v = (android.widget.LinearLayout)adapter.getView(r, null, list);
        return ((TextView)v.getChildAt(c + (outline ? 1 : 0))).getText().toString();
    }
    // tests: an outline row's arrow as shown ("" none, \u25B8 closed, \u25BE open), its indent
    // (the row's left padding, in dp), and where its arrow is on the screen, for a REAL tap
    public String arrowText(int r) {
        android.widget.LinearLayout v = (android.widget.LinearLayout)adapter.getView(r, null, list);
        return outline ? ((TextView)v.getChildAt(0)).getText().toString() : "";
    }
    public int indentDp(int r) {
        android.widget.LinearLayout v = (android.widget.LinearLayout)adapter.getView(r, null, list);
        return (int)(v.getPaddingLeft() / dp + 0.5f);
    }
    public int arrowScreenX(int r) { int[] p = new int[2]; View a = ((android.widget.LinearLayout)list.getChildAt(r)).getChildAt(0); a.getLocationOnScreen(p); return p[0] + a.getWidth() / 2; }
    public int arrowScreenY(int r) { int[] p = new int[2]; View a = ((android.widget.LinearLayout)list.getChildAt(r)).getChildAt(0); a.getLocationOnScreen(p); return p[1] + a.getHeight() / 2; }
    public void tap(int r) { list.performItemClick(adapter.getView(r, null, list), r, r); }
    // rows the list has really laid out (an empty data source shows none), and where row r is on
    // the screen in px, for a REAL tap from the gate (adb input tap)
    // Row pos's menu at the row's view (a quarter in, half down), in the window's dp.
    boolean rowMenu(View v, int pos) {
        View win = (View)getParent();
        if (v == null || win == null) return false;
        int[] a = new int[2];
        int[] b = new int[2];
        v.getLocationInWindow(a);
        win.getLocationInWindow(b);
        int x = (int)((a[0] - b[0] + v.getWidth() / 4) / dp);
        int y = (int)((a[1] - b[1] + v.getHeight() / 2) / dp);
        return nativeRowMenu(id, pos, x, y) != 0;
    }
    // For tests: a long press on visible row r, as the list reports one.
    // Scroll the least that brings row r into view: up to its top, or down to its bottom (the list's
    // position only; in touch mode the row is not selected by it).
    public void scrollToRow(int r) {
        if (r < 0 || r >= adapter.getCount()) return;
        int first = list.getFirstVisiblePosition(), h = list.getHeight() - list.getPaddingBottom();
        View c = list.getChildAt(0);
        int rh = c != null ? c.getHeight() : 0;
        if (r < first || (r == first && c != null && c.getTop() < list.getPaddingTop())) {
            list.setSelectionFromTop(r, list.getPaddingTop());
            return;
        }
        View rv = list.getChildAt(r - first);
        if (rv != null && rv.getBottom() <= h) return; // already whole in view
        list.setSelectionFromTop(r, h - (rv != null ? rv.getHeight() : rh) - list.getDividerHeight() * 0);
    }
    // tests: the rows shown whole (first and last, as first * 65536 + last), and a key at the list as a
    // hardware keyboard delivers it to the focused list
    public int testVisibleRows() {
        int first = list.getFirstVisiblePosition(), n = list.getChildCount(), h = list.getHeight() - list.getPaddingBottom();
        int f = -1, l = -1;
        for (int i = 0; i < n; i++) {
            View v = list.getChildAt(i);
            if (v.getTop() >= list.getPaddingTop() && v.getBottom() <= h) {
                if (f < 0) f = first + i;
                l = first + i;
            }
        }
        return f < 0 ? -1 : f * 65536 + l;
    }
    public int testTableKey(int code, int meta) {
        list.requestFocus();
        long t = android.os.SystemClock.uptimeMillis();
        boolean took = list.dispatchKeyEvent(new android.view.KeyEvent(t, t, android.view.KeyEvent.ACTION_DOWN, code, 0, meta));
        list.dispatchKeyEvent(new android.view.KeyEvent(t, t, android.view.KeyEvent.ACTION_UP, code, 0, meta));
        return took ? 1 : 0;
    }
    public int testCheckedRow() { return list.getCheckedItemPosition(); }
    public int testLongPress(int r) {
        int first = list.getFirstVisiblePosition();
        View v = list.getChildAt(r - first);
        return rowMenu(v, r) ? 1 : 0;
    }
    // A context menu (UXMenu.popUp, where the toolkit cannot wait for the pick): a PopupMenu from a 1-dp
    // anchor at (x, y) in the window, its items and separators (a new group) and disabled ones; the
    // pick, or -1 when it closes without one, goes back through nativeContextPick.  For tests, testPick
    // >= -1 answers at once (and testTitles keeps what it would have shown).
    static int testPick = -2;
    static String testTitles = "";
    public static void contextMenu(Context c, android.view.ViewGroup win, String[] titles, int[] flags, int xpx, int ypx) {
        if (testPick != -2) {
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < titles.length; i++)
                sb.append(i > 0 ? "|" : "").append((flags[i] & 1) != 0 ? "-" : (flags[i] & 8) != 0 ? "<" : titles[i]).append((flags[i] & 4) != 0 ? ">" : "");
            testTitles = sb.toString();
            int p = testPick;
            testPick = -2;
            nativeContextPick(p);
            return;
        }
        final View anchor = new View(c);
        android.widget.FrameLayout.LayoutParams lp = new android.widget.FrameLayout.LayoutParams(1, 1);
        lp.leftMargin = xpx;
        lp.topMargin = ypx;
        win.addView(anchor, lp);
        showContext(c, anchor, win, titles, flags, 0, titles.length);
    }
    // The end of the submenu whose entry is at `b`: the index of its matching end mark (flag 8).
    static int subEnd(int[] flags, int b, int to) {
        int depth = 1, e = b + 1;
        while (e < to && depth > 0) {
            if ((flags[e] & 4) != 0) depth++;
            else if ((flags[e] & 8) != 0) depth--;
            if (depth > 0) e++;
        }
        return e;
    }
    // Entries [from, to) of a context menu as a PopupMenu at the anchor: a submenu's entry ("Snooze ›")
    // opens a PopupMenu of its own entries (Android menus nest only one level, so they are chained).
    static void showContext(final Context c, final View anchor, final android.view.ViewGroup host, final String[] titles,
                            final int[] flags, int from, int to) {
        android.widget.PopupMenu pm = new android.widget.PopupMenu(c, anchor);
        final java.util.HashMap<Integer, Integer> subEnds = new java.util.HashMap<>();
        int group = 0;
        for (int i = from; i < to; i++) {
            if ((flags[i] & 8) != 0) continue;
            if ((flags[i] & 1) != 0) { group++; continue; }
            boolean sub = (flags[i] & 4) != 0;
            android.view.MenuItem mi = pm.getMenu().add(group, i, i, sub ? titles[i] + " \u203a" : titles[i]);
            if ((flags[i] & 2) != 0) mi.setEnabled(false);
            if (sub) { int e = subEnd(flags, i, to); subEnds.put(i, e); i = e; }
        }
        final boolean[] picked = { false };
        pm.setOnMenuItemClickListener(new android.widget.PopupMenu.OnMenuItemClickListener() {
            public boolean onMenuItemClick(android.view.MenuItem mi) {
                picked[0] = true; // a pick, or the way into a submenu: this one closes without a -1
                Integer e = subEnds.get(mi.getItemId());
                if (e != null) showContext(c, anchor, host, titles, flags, mi.getItemId() + 1, e);
                else { host.removeView(anchor); nativeContextPick(mi.getItemId()); }
                return true;
            }
        });
        pm.setOnDismissListener(new android.widget.PopupMenu.OnDismissListener() {
            public void onDismiss(android.widget.PopupMenu m) {
                if (!picked[0]) { host.removeView(anchor); nativeContextPick(-1); }
            }
        });
        pm.show();
    }
    public int shownRows() { return list.getChildCount(); }
    public int rowScreenX(int r) { int[] p = new int[2]; list.getChildAt(r).getLocationOnScreen(p); return p[0] + list.getChildAt(r).getWidth() / 4; }
    public int rowScreenY(int r) { int[] p = new int[2]; list.getChildAt(r).getLocationOnScreen(p); return p[1] + list.getChildAt(r).getHeight() / 2; }
}

// The app's menus: a phone has no menu bar, so they hang from an overflow button (the platform's
// "more options" mark, at the top right) as a PopupMenu with a submenu per title.  The driver hands
// them over as one string (UXMenuEncode.xc): a title, its items after US (0x1f), RS (0x1e) closing
// it; an item "-" is a separator, a leading 0x01 checked, a leading 0x02 disabled.  A pick goes
// back as (title, item) through nativeMenuPick; check and enable changes come in through state().
class UXMenuButton extends TextView implements View.OnClickListener,
        android.widget.PopupMenu.OnMenuItemClickListener {
    private static native void nativeMenuPick(int title, int item);
    private final java.util.ArrayList<String> titles = new java.util.ArrayList<>();
    private final java.util.ArrayList<java.util.ArrayList<String[]>> items = new java.util.ArrayList<>(); // {text, checked, disabled, sep, kind: "" an item, "s" a submenu opens, "e" it ends}
    android.widget.PopupMenu shown;
    public UXMenuButton(Context c) {
        super(c);
        setText("\u22EE");
        setTextSize(24);
        setTextColor(0xFF1C1B1F);
        setGravity(android.view.Gravity.CENTER);
        setContentDescription("Menu");
        setOnClickListener(this);
    }
    public void set(String enc) {
        titles.clear();
        items.clear();
        for (String group : enc.split("\u001e")) {
            if (group.isEmpty()) continue;
            String[] parts = group.split("\u001f", -1);
            titles.add(parts[0]);
            java.util.ArrayList<String[]> its = new java.util.ArrayList<>();
            for (int k = 1; k < parts.length; k++) {
                String p = parts[k];
                if (p.length() > 0 && p.charAt(0) == 4) { its.add(new String[] { "", "0", "0", "0", "e" }); continue; }
                String kind = "";
                if (p.length() > 0 && p.charAt(0) == 3) { kind = "s"; p = p.substring(1); }
                if (p.equals("-")) its.add(new String[] { "", "0", "0", "1", kind });
                else if (p.length() > 0 && p.charAt(0) == 1) its.add(new String[] { p.substring(1), "1", "0", "0", kind });
                else if (p.length() > 0 && p.charAt(0) == 2) its.add(new String[] { p.substring(1), "0", "1", "0", kind });
                else its.add(new String[] { p, "0", "0", "0", kind });
            }
            items.add(its);
        }
        setVisibility(titles.isEmpty() ? View.GONE : View.VISIBLE);
    }
    // what: 0 checked, 1 enabled
    public void state(int t, int j, int what, boolean on) {
        if (t < 0 || t >= items.size() || j < 0 || j >= items.get(t).size()) return;
        String[] it = items.get(t).get(j);
        if (what == 0) it[1] = on ? "1" : "0"; else it[2] = on ? "0" : "1";
    }
    // the end of the submenu whose entry is item j of title t: its end mark's index
    int subEnd(int t, int j) {
        java.util.ArrayList<String[]> its = items.get(t);
        int depth = 1, e = j + 1;
        while (e < its.size() && depth > 0) {
            if (its.get(e)[4].equals("s")) depth++;
            else if (its.get(e)[4].equals("e")) depth--;
            if (depth > 0) e++;
        }
        return e;
    }
    // Items [from, to) of title t into menu m: a separator starts a new group; a submenu's entry shows
    // "›" and, picked, opens a PopupMenu of its own items (Android menus nest only one level, which the
    // titles use, so deeper ones are chained).
    void fill(android.view.Menu m, int t, int from, int to) {
        java.util.ArrayList<String[]> its = items.get(t);
        int group = 0;
        for (int j = from; j < to; j++) {
            String[] it = its.get(j);
            if (it[4].equals("e")) continue;
            if (it[3].equals("1")) { group++; continue; }
            boolean sub = it[4].equals("s");
            android.view.MenuItem mi = m.add(group, (t << 8) | j, j, sub ? it[0] + " \u203a" : it[0]);
            if (it[1].equals("1")) { mi.setCheckable(true); mi.setChecked(true); }
            mi.setEnabled(!it[2].equals("1"));
            if (sub) j = subEnd(t, j);
        }
    }
    public void onClick(View v) {
        android.widget.PopupMenu pm = new android.widget.PopupMenu(getContext(), this);
        for (int t = 0; t < titles.size(); t++) {
            android.view.SubMenu sm = pm.getMenu().addSubMenu(0, 0x10000 + t, t, titles.get(t));
            fill(sm, t, 0, items.get(t).size());
            if (android.os.Build.VERSION.SDK_INT >= 28) sm.setGroupDividerEnabled(true);
        }
        pm.setOnMenuItemClickListener(this);
        shown = pm;
        pm.show();
    }
    // a submenu's own items, as a PopupMenu of their own
    int openSub(int t, int j) {
        if (t < 0 || t >= items.size() || j < 0 || j >= items.get(t).size() || !items.get(t).get(j)[4].equals("s")) return -1;
        android.widget.PopupMenu pm = new android.widget.PopupMenu(getContext(), this);
        fill(pm.getMenu(), t, j + 1, subEnd(t, j));
        pm.setOnMenuItemClickListener(this);
        shown = pm;
        pm.show();
        return pm.getMenu().size();
    }
    public boolean onMenuItemClick(android.view.MenuItem mi) {
        int id = mi.getItemId();
        if (id >= 0x10000) return false; // a title: its submenu opens
        int t = id >> 8, j = id & 0xFF;
        if (t < items.size() && j < items.get(t).size() && items.get(t).get(j)[4].equals("s")) {
            openSub(t, j);
            return true;
        }
        nativeMenuPick(t, j);
        return true;
    }
    // tests: the titles shown, an item as the menu would show it (1 there, 2 checked, 4 disabled)
    public int titleCount() { return getVisibility() == View.VISIBLE ? titles.size() : 0; }
    public String title(int t) { return t < titles.size() ? titles.get(t) : ""; }
    public int item(int t, int j) {
        if (t < 0 || t >= items.size() || j < 0 || j >= items.get(t).size()) return 0;
        String[] it = items.get(t).get(j);
        if (it[4].equals("e")) return 0;
        return it[3].equals("1") ? 0 : 1 | (it[1].equals("1") ? 2 : 0) | (it[2].equals("1") ? 4 : 0) | (it[4].equals("s") ? 8 : 0);
    }
    // where item j of title t is: its title and the submenus holding it, joined with ">"
    public String where(int t, int j) {
        if (t < 0 || t >= items.size() || j < 0 || j >= items.get(t).size()) return "";
        java.util.ArrayList<String> path = new java.util.ArrayList<>();
        path.add(titles.get(t));
        java.util.ArrayList<String[]> its = items.get(t);
        for (int k = 0; k < j; k++) {
            if (its.get(k)[4].equals("s")) path.add(its.get(k)[0]);
            else if (its.get(k)[4].equals("e") && path.size() > 1) path.remove(path.size() - 1);
        }
        return android.text.TextUtils.join(">", path);
    }
}

// UXScrollView's container (UXBridge.scroller): a ScrollView that clips what it scrolls to a rounded
// rect, when it has a radius, and strokes its edge OVER the content.  Clipping to the outline would
// not do: a software canvas (a snapshot, View.draw onto a Bitmap) ignores it, and a background is drawn
// beneath the children, which would cover the edge.
// A native control cut by the toolkit's clipping views (UXViewTree.setClipsOf; its clip bounds): a press
// that starts in the part cut away is not the control's.  The whole gesture goes to what lies under that
// point among the control's siblings (the window's or a scroll document's drawn view, or another control
// whose clip holds it), as if the control ended at its clip.
class UXClipTouch implements View.OnTouchListener {
    private View target;
    private boolean passing;
    static final UXClipTouch shared = new UXClipTouch();
    static void set(View v, boolean on) { v.setOnTouchListener(on ? shared : null); }
    @Override public boolean onTouch(View v, android.view.MotionEvent e) {
        if (e.getActionMasked() == android.view.MotionEvent.ACTION_DOWN) {
            android.graphics.Rect c = v.getClipBounds();
            passing = c != null && !c.contains((int) e.getX(), (int) e.getY());
            target = passing ? under(v, e) : null;
        }
        if (!passing) return false;
        if (target != null) {
            int[] a = new int[2], b = new int[2];
            v.getLocationOnScreen(a);
            target.getLocationOnScreen(b);
            android.view.MotionEvent m = android.view.MotionEvent.obtain(e);
            m.offsetLocation(a[0] - b[0], a[1] - b[1]);
            target.dispatchTouchEvent(m);
            m.recycle();
        }
        int act = e.getActionMasked();
        if (act == android.view.MotionEvent.ACTION_UP || act == android.view.MotionEvent.ACTION_CANCEL) { passing = false; target = null; }
        return true;
    }
    // the topmost sibling under the press, other than v, whose own clip (if any) holds it
    private static View under(View v, android.view.MotionEvent e) {
        if (!(v.getParent() instanceof android.view.ViewGroup)) return null;
        android.view.ViewGroup p = (android.view.ViewGroup) v.getParent();
        int[] a = new int[2], b = new int[2];
        v.getLocationOnScreen(a);
        int sx = a[0] + (int) e.getX(), sy = a[1] + (int) e.getY();
        for (int i = p.getChildCount() - 1; i >= 0; i--) {
            View s = p.getChildAt(i);
            if (s == v || s.getVisibility() != View.VISIBLE) continue;
            s.getLocationOnScreen(b);
            int x = sx - b[0], y = sy - b[1];
            if (x < 0 || y < 0 || x >= s.getWidth() || y >= s.getHeight()) continue;
            android.graphics.Rect c = s.getClipBounds();
            if (c != null && !c.contains(x, y)) continue;
            return s;
        }
        return null;
    }
}

class UXScroller extends android.widget.ScrollView {
    float radius, edgeW = 1f;
    int edgeRGB = -1;
    private final android.graphics.Path clip = new android.graphics.Path();
    private final android.graphics.Paint edge = new android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG);
    private final android.graphics.RectF box = new android.graphics.RectF();
    UXScroller(Context c) { super(c); }
    @Override protected void dispatchDraw(Canvas canvas) {
        // the visible rect, in the scrolled coordinates the children draw in
        box.set(getScrollX(), getScrollY(), getScrollX() + getWidth(), getScrollY() + getHeight());
        if (radius > 0) {
            clip.reset();
            clip.addRoundRect(box, radius, radius, android.graphics.Path.Direction.CW);
            canvas.save();
            canvas.clipPath(clip);
            super.dispatchDraw(canvas);
            canvas.restore();
        } else {
            super.dispatchDraw(canvas);
        }
        if (edgeRGB >= 0) {
            edge.setStyle(android.graphics.Paint.Style.STROKE);
            edge.setStrokeWidth(edgeW);
            edge.setColor(0xFF000000 | edgeRGB);
            float h = edgeW / 2f;
            box.inset(h, h);
            canvas.drawRoundRect(box, Math.max(0f, radius - h), Math.max(0f, radius - h), edge);
        }
    }
}

// A field (UXTextField): an EditText whose Cut, Copy and Paste go through the app's own clipboard while it
// has one (UXBridge.clipItem).
class UXField extends EditText {
    UXField(Context c) { super(c); }
    @Override public boolean onTextContextMenuItem(int item) {
        return UXBridge.clipItem(this, item) || super.onTextContextMenuItem(item);
    }
}

// The native text view (UXTextView): a multi-line EditText whose styles are spans.  The text crosses as
// UTF-8 bytes (not JNI's modified UTF-8, which splits an emoji in two) and style runs of five ints:
// byte start, byte length, flags (1 bold, 2 italic, 4 underline, 8 monospace, 64 strikethrough, the
// paragraph's alignment in bits 4-5, its quote level in bits 8-10 and 2048 a list item), colour (0, or
// 0x01RRGGBB) and size (0 = default, else dp).  A quote level is a leading margin; a list item's later
// lines hang past its marker.  A span is set
// EXCLUSIVE_INCLUSIVE, so text typed after a styled run takes its style; a style chosen at an empty
// selection is applied to the next insert.  The undo is the toolkit's: Control-Z and Control-Y go to it,
// and a caret moving because the text changed is not reported as the user moving it.
class UXTextEdit extends EditText implements TextWatcher {
    private static native void nativeTvChanged(int id);
    private static native void nativeTvSelected(int id);
    private static native void nativeTvUndo(int id, int redo);
    private static native int nativeTvEdge(int id, int edge);
    private static native void nativeTvClicked(int id, int byteOffset);
    static final java.nio.charset.Charset U8 = java.nio.charset.StandardCharsets.UTF_8;
    static final int SPAN = android.text.Spanned.SPAN_EXCLUSIVE_INCLUSIVE;
    final int id;
    int quiet;
    int lastLen;
    int[] typing;          // flags, colour, size for the next insert, or null
    int insAt = -1, insN;  // the insert in flight
    // the spans this view sets, told apart from any a paste brings
    static class Bold extends android.text.style.StyleSpan { Bold() { super(android.graphics.Typeface.BOLD); } }
    static class Italic extends android.text.style.StyleSpan { Italic() { super(android.graphics.Typeface.ITALIC); } }
    static class Under extends android.text.style.UnderlineSpan { }
    static class Mono extends android.text.style.TypefaceSpan { Mono() { super("monospace"); } }
    static class Colour extends android.text.style.ForegroundColorSpan { Colour(int c) { super(c); } }
    static class Size extends android.text.style.AbsoluteSizeSpan { final int dp; Size(int dp) { super(dp, true); this.dp = dp; } }
    static class Strike extends android.text.style.StrikethroughSpan { }
    // a run's font family (bits 17-22 of its flags: its index in FONTS, which setFontName fills)
    static final String[] FONTS = new String[64];
    static void setFontName(int index, String name) { if (index > 0 && index < 64) FONTS[index] = name; }
    static class Family extends android.text.style.TypefaceSpan {
        final int index;
        Family(int index) { super(FONTS[index] != null ? FONTS[index] : "sans-serif"); this.index = index; }
    }
    // a highlight: the size word's bits 8-31 (0xRRGGBB, 1 black)
    static class Back extends android.text.style.BackgroundColorSpan { Back(int c) { super(c); } }
    // a paragraph's quote level, list bit, heading level (bits 12-13; the heading's bold and size come
    // as its own spans) and indent steps (bits 14-16, an indent as a quote level is)
    static final int PARA = (7 << 8) | 2048 | (3 << 12) | (7 << 14);
    static class Para extends android.text.style.LeadingMarginSpan.Standard {
        final int flags;
        Para(int flags) {
            super(px(lead(flags)), px(lead(flags) + ((flags & 2048) != 0 ? 18 : 0)));
            this.flags = flags & PARA;
        }
        static int lead(int flags) { return (((flags >> 8) & 7) + ((flags >> 14) & 7)) * 24; }
        static int px(int dp) {
            return (int)(dp * android.content.res.Resources.getSystem().getDisplayMetrics().density + 0.5f);
        }
    }
    static class Align extends android.text.style.AlignmentSpan.Standard {
        final int code;
        Align(int code) {
            super(code == 1 ? android.text.Layout.Alignment.ALIGN_OPPOSITE
                  : code == 2 ? android.text.Layout.Alignment.ALIGN_CENTER : android.text.Layout.Alignment.ALIGN_NORMAL);
            this.code = code;
        }
    }

    UXTextEdit(Context c, int id) {
        super(c);
        this.id = id;
        setGravity(android.view.Gravity.TOP | android.view.Gravity.START);
        setInputType(android.text.InputType.TYPE_CLASS_TEXT | android.text.InputType.TYPE_TEXT_FLAG_MULTI_LINE |
                     android.text.InputType.TYPE_TEXT_FLAG_CAP_SENTENCES);
        setSingleLine(false);
        setHorizontallyScrolling(false);
        setTextSize(android.util.TypedValue.COMPLEX_UNIT_DIP, 14);
        setText("", BufferType.EDITABLE);
        addTextChangedListener(this);
    }

    // ---- offsets: UTF-8 bytes <-> chars ----
    static int charOf(byte[] u, int bytes) {
        if (bytes <= 0) return 0;
        if (bytes > u.length) bytes = u.length;
        while (bytes > 0 && bytes < u.length && (u[bytes] & 0xC0) == 0x80) bytes--;
        return new String(u, 0, bytes, U8).length();
    }
    static int byteOf(String s, int chars) {
        if (chars <= 0) return 0;
        if (chars >= s.length()) return s.getBytes(U8).length;
        if (Character.isLowSurrogate(s.charAt(chars))) chars--;
        return s.substring(0, chars).getBytes(U8).length;
    }

    // ---- styles ----
    static boolean ours(Object sp) {
        return sp instanceof android.text.style.StyleSpan || sp instanceof android.text.style.UnderlineSpan ||
               sp instanceof android.text.style.TypefaceSpan || sp instanceof android.text.style.ForegroundColorSpan ||
               sp instanceof android.text.style.AbsoluteSizeSpan || sp instanceof android.text.style.AlignmentSpan ||
               sp instanceof android.text.style.StrikethroughSpan || sp instanceof Para ||
               sp instanceof android.text.style.BackgroundColorSpan;
    }
    // chars [a, b) in this style: every style span cut back out of the range, then the new ones on
    static void style(Editable e, int a, int b, int flags, int colour, int size) {
        if (b <= a) return;
        for (Object sp : e.getSpans(a, b, Object.class)) {
            if (!ours(sp)) continue;
            int s = e.getSpanStart(sp), t = e.getSpanEnd(sp);
            if (t <= a || s >= b) continue;
            e.removeSpan(sp);
            if (s < a) e.setSpan(clone(sp), s, a, SPAN);
            if (t > b) e.setSpan(clone(sp), b, t, SPAN);
        }
        if ((flags & 1) != 0) e.setSpan(new Bold(), a, b, SPAN);
        if ((flags & 2) != 0) e.setSpan(new Italic(), a, b, SPAN);
        if ((flags & 4) != 0) e.setSpan(new Under(), a, b, SPAN);
        if ((flags & 8) != 0) e.setSpan(new Mono(), a, b, SPAN);
        else if (((flags >> 17) & 63) != 0) e.setSpan(new Family((flags >> 17) & 63), a, b, SPAN);
        if ((colour & 0x1000000) != 0) e.setSpan(new Colour(0xFF000000 | (colour & 0xFFFFFF)), a, b, SPAN);
        if ((size & 255) > 0) e.setSpan(new Size(size & 255), a, b, SPAN);
        int hi = (size >>> 8) & 0xFFFFFF;
        if (hi != 0) e.setSpan(new Back(0xFF000000 | (hi == 1 ? 0 : hi)), a, b, SPAN);
        int al = (flags >> 4) & 3;
        if (al != 0) e.setSpan(new Align(al), a, b, SPAN);
        if ((flags & 64) != 0) e.setSpan(new Strike(), a, b, SPAN);
        if ((flags & PARA) != 0) e.setSpan(new Para(flags), a, b, SPAN);
    }
    static Object clone(Object sp) {
        if (sp instanceof Size) return new Size(((Size)sp).dp);
        if (sp instanceof Family) return new Family(((Family)sp).index);
        if (sp instanceof android.text.style.BackgroundColorSpan) return new Back(((android.text.style.BackgroundColorSpan)sp).getBackgroundColor());
        if (sp instanceof Para) return new Para(((Para)sp).flags);
        if (sp instanceof android.text.style.StrikethroughSpan) return new Strike();
        if (sp instanceof Align) return new Align(((Align)sp).code);
        if (sp instanceof android.text.style.AbsoluteSizeSpan) return new android.text.style.AbsoluteSizeSpan(((android.text.style.AbsoluteSizeSpan)sp).getSize(), ((android.text.style.AbsoluteSizeSpan)sp).getDip());
        if (sp instanceof android.text.style.ForegroundColorSpan) return new Colour(((android.text.style.ForegroundColorSpan)sp).getForegroundColor());
        if (sp instanceof android.text.style.TypefaceSpan) return new Mono();
        if (sp instanceof android.text.style.UnderlineSpan) return new Under();
        if (sp instanceof android.text.style.StyleSpan) {
            int st = ((android.text.style.StyleSpan)sp).getStyle();
            return st == android.graphics.Typeface.ITALIC ? new Italic() : st == android.graphics.Typeface.BOLD_ITALIC
                   ? new android.text.style.StyleSpan(st) : new Bold();
        }
        if (sp instanceof android.text.style.AlignmentSpan) {
            android.text.Layout.Alignment a = ((android.text.style.AlignmentSpan)sp).getAlignment();
            return new Align(a == android.text.Layout.Alignment.ALIGN_OPPOSITE ? 1 : a == android.text.Layout.Alignment.ALIGN_CENTER ? 2 : 0);
        }
        return sp;
    }
    // the style of char i: flags, colour, size
    static int[] styleAt(android.text.Spanned e, int i) {
        int f = 0, c = 0, z = 0;
        for (Object sp : e.getSpans(i, i + 1, Object.class)) {
            int s = e.getSpanStart(sp), t = e.getSpanEnd(sp);
            if (s > i || t <= i) continue;
            if (sp instanceof android.text.style.StyleSpan) {
                int st = ((android.text.style.StyleSpan)sp).getStyle();
                if ((st & android.graphics.Typeface.BOLD) != 0) f |= 1;
                if ((st & android.graphics.Typeface.ITALIC) != 0) f |= 2;
            } else if (sp instanceof android.text.style.UnderlineSpan) f |= 4;
            else if (sp instanceof Family) f |= (((Family)sp).index & 63) << 17;
            else if (sp instanceof android.text.style.BackgroundColorSpan) {
                int hv = ((android.text.style.BackgroundColorSpan)sp).getBackgroundColor() & 0xFFFFFF;
                z = (z & 255) | ((hv != 0 ? hv : 1) << 8);
            }
            else if (sp instanceof android.text.style.TypefaceSpan) {
                if ("monospace".equals(((android.text.style.TypefaceSpan)sp).getFamily())) f |= 8;
            } else if (sp instanceof android.text.style.ForegroundColorSpan)
                c = 0x1000000 | (((android.text.style.ForegroundColorSpan)sp).getForegroundColor() & 0xFFFFFF);
            else if (sp instanceof Size) z = (z & ~255) | (((Size)sp).dp & 255);
            else if (sp instanceof android.text.style.StrikethroughSpan) f |= 64;
            else if (sp instanceof Para) f |= ((Para)sp).flags;
            else if (sp instanceof Align) f |= (((Align)sp).code & 3) << 4;
            else if (sp instanceof android.text.style.AlignmentSpan) {
                android.text.Layout.Alignment a = ((android.text.style.AlignmentSpan)sp).getAlignment();
                f |= (a == android.text.Layout.Alignment.ALIGN_OPPOSITE ? 1 : a == android.text.Layout.Alignment.ALIGN_CENTER ? 2 : 0) << 4;
            }
        }
        return new int[] { f, c, z };
    }
    void applyRuns(Editable e, byte[] u, int base, int[] runs) {
        for (int k = 0; k + 4 < runs.length; k += 5) {
            int a = base + charOf(u, runs[k]), b = base + charOf(u, runs[k] + runs[k + 1]);
            style(e, a, b, runs[k + 2], runs[k + 3], runs[k + 4]);
        }
    }

    // ---- the seam ----
    void setAll(byte[] text, int[] runs) {
        quiet++;
        android.text.SpannableStringBuilder b = new android.text.SpannableStringBuilder(new String(text, U8));
        setText(b, BufferType.EDITABLE);
        Editable e = getText();
        applyRuns(e, text, 0, runs);
        lastLen = e.length();
        typing = null;
        setSelection(0);
        quiet--;
    }
    void replace(int start, int len, byte[] text, int[] runs, boolean attrsOnly) {
        quiet++;
        Editable e = getText();
        byte[] cur = e.toString().getBytes(U8);
        int a = charOf(cur, start), b = charOf(cur, start + len);
        int s0 = getSelectionStart(), s1 = getSelectionEnd();
        if (!attrsOnly) e.replace(a, b, new String(text, U8));
        int end = a + new String(text, U8).length();
        style(e, a, end, 0, 0, 0);
        applyRuns(e, text, a, runs);
        if (attrsOnly && s0 >= 0) setSelection(Math.min(s0, e.length()), Math.min(s1, e.length()));
        lastLen = e.length();
        quiet--;
    }
    byte[] textBytes() { return getText().toString().getBytes(U8); }
    int[] runs() {
        Editable e = getText();
        String s = e.toString();
        java.util.ArrayList<Integer> out = new java.util.ArrayList<>();
        int i = 0, n = s.length(), at = 0;
        while (i < n) {
            int j = e.nextSpanTransition(i, n, Object.class);
            if (j <= i) j = n;
            int[] st = styleAt(e, i);
            int nb = s.substring(i, j).getBytes(U8).length;
            int k = out.size();
            if (k >= 5 && out.get(k - 3) == st[0] && out.get(k - 2) == st[1] && out.get(k - 1) == st[2]) {
                out.set(k - 4, out.get(k - 4) + nb);
            } else {
                out.add(at); out.add(nb); out.add(st[0]); out.add(st[1]); out.add(st[2]);
            }
            at += nb;
            i = j;
        }
        int[] r = new int[out.size()];
        for (int k = 0; k < r.length; k++) r[k] = out.get(k);
        return r;
    }
    int[] selectionBytes() {
        String s = getText().toString();
        int a = Math.max(0, getSelectionStart()), b = Math.max(0, getSelectionEnd());
        int x = byteOf(s, Math.min(a, b)), y = byteOf(s, Math.max(a, b));
        return new int[] { x, y - x };
    }
    void setSelectionBytes(int start, int len) {
        byte[] u = textBytes();
        quiet++;
        setSelection(charOf(u, start), charOf(u, start + len));
        quiet--;
    }
    void setTyping(int flags, int colour, int size) { typing = new int[] { flags, colour, size }; }

    // ---- from the user ----
    @Override protected void onSelectionChanged(int s, int e) {
        super.onSelectionChanged(s, e);
        if (quiet > 0 || id == 0) return;
        int len = length();
        if (len != lastLen) { lastLen = len; return; } // the caret moving with an edit
        typing = null;
        nativeTvSelected(id);
    }
    @Override public void beforeTextChanged(CharSequence s, int a, int b, int c) { }
    @Override public void onTextChanged(CharSequence s, int start, int before, int count) {
        if (quiet == 0 && count > 0) { insAt = start; insN = count; }
    }
    @Override public void afterTextChanged(Editable e) {
        if (quiet > 0) return;
        if (insAt >= 0 && typing != null) {
            quiet++;
            style(e, insAt, Math.min(e.length(), insAt + insN), typing[0], typing[1], typing[2]);
            quiet--;
            typing = null;
        }
        insAt = -1;
        nativeTvChanged(id);
    }
    // Control-Z, Shift-Control-Z and Control-Y: the toolkit's undo.  Android offers a Control key as a
    // shortcut first (where TextView's own editor would undo), and the key press after that.
    boolean tookUndoKey(int code, KeyEvent ev) {
        if (ev.isCtrlPressed() && (code == KeyEvent.KEYCODE_Z || code == KeyEvent.KEYCODE_Y)) {
            nativeTvUndo(id, (code == KeyEvent.KEYCODE_Y || ev.isShiftPressed()) ? 1 : 0);
            return true;
        }
        return false;
    }
    // Control-Tab (Shift-Control-Tab): out of the text to a document's next (previous) part, if the
    // toolkit takes it; wherever the caret is.
    boolean tookPartKey(int code, KeyEvent ev) {
        if (code != KeyEvent.KEYCODE_TAB || !ev.isCtrlPressed() || ev.isAltPressed() || ev.isMetaPressed()) return false;
        return nativeTvEdge(id, ev.isShiftPressed() ? 16 : 15) != 0;
    }
    // Control-B, -I, -U: the toolkit toggles the style over the selection, if it takes them.
    boolean tookFormatKey(int code, KeyEvent ev) {
        if (!ev.isCtrlPressed() || ev.isShiftPressed() || ev.isAltPressed() || ev.isMetaPressed()) return false;
        int edge = code == KeyEvent.KEYCODE_B ? 17 : code == KeyEvent.KEYCODE_I ? 18 : code == KeyEvent.KEYCODE_U ? 19 : 0;
        return edge != 0 && nativeTvEdge(id, edge) != 0;
    }
    @Override public boolean onKeyShortcut(int code, KeyEvent ev) {
        if (tookUndoKey(code, ev) || tookPartKey(code, ev) || tookFormatKey(code, ev)) return true;
        return super.onKeyShortcut(code, ev);
    }
    // the text menu's Undo and Redo, where a version has them: the toolkit's too; Cut, Copy and Paste
    // through the app's own clipboard while it has one (UXBridge.clipItem)
    @Override public boolean onTextContextMenuItem(int item) {
        if (UXBridge.clipItem(this, item)) return true;
        if (item == android.R.id.undo || item == android.R.id.redo) {
            nativeTvUndo(id, item == android.R.id.redo ? 1 : 0);
            return true;
        }
        return super.onTextContextMenuItem(item);
    }
    // Tab and Shift-Tab: typed by the view, or the keyboard moved on, as the toolkit's text view says
    // (UXTextView.acceptsTab).
    boolean tookTabKey(int code, KeyEvent ev) {
        if (code != KeyEvent.KEYCODE_TAB || ev.isCtrlPressed() || ev.isAltPressed() || ev.isMetaPressed()) return false;
        return nativeTvEdge(id, ev.isShiftPressed() ? 21 : 20) != 0;
    }
    @Override public boolean onKeyDown(int code, KeyEvent ev) {
        if (tookUndoKey(code, ev) || tookPartKey(code, ev) || tookFormatKey(code, ev) || tookTabKey(code, ev)) return true;
        if (ev.getMetaState() == 0 && tookEdge(code)) return true; // the toolkit moved on: the key is used
        if (ev.isShiftPressed() && !ev.isCtrlPressed() && !ev.isAltPressed() && !ev.isMetaPressed() && tookExtend(code))
            return true; // the selection went on into the next block: the view does not extend its own
        return super.onKeyDown(code, ev);
    }
    // Shift with an arrow, the selection's moving end at the text's edge (UXTextView's extend edges: 11 up
    // on the first line, 12 down on the last, 13 left at the start, 14 right at the end), or 0.
    int extendFor(int code) {
        int s = getSelectionStart(), e = getSelectionEnd(), n = length();
        if (s < 0) return 0;
        int a = Math.min(s, e), z = Math.max(s, e);
        android.text.Layout l = getLayout();
        if (code == KeyEvent.KEYCODE_DPAD_LEFT && a == 0) return 13;
        if (code == KeyEvent.KEYCODE_DPAD_RIGHT && z >= n) return 14;
        if (code == KeyEvent.KEYCODE_DPAD_UP && (l == null || l.getLineForOffset(a) == 0)) return 11;
        if (code == KeyEvent.KEYCODE_DPAD_DOWN && (l == null || l.getLineForOffset(z) >= l.getLineCount() - 1)) return 12;
        return 0;
    }
    boolean tookExtend(int code) {
        int edge = extendFor(code);
        return edge != 0 && nativeTvEdge(id, edge) != 0;
    }
    // The caret trying to leave the text (UXTextView's edges: 1 up on the first line, 2 down on the last,
    // 3 left at the start, 4 right at the end, 5 Backspace at the start, 6 Delete at the end; nothing
    // selected), or 0.
    int edgeFor(int code) {
        int s = getSelectionStart(), e = getSelectionEnd(), n = length();
        if (s != e || s < 0) return 0;
        android.text.Layout l = getLayout();
        int line = l != null ? l.getLineForOffset(s) : 0, last = l != null ? l.getLineCount() - 1 : 0;
        if (code == KeyEvent.KEYCODE_DPAD_LEFT && s == 0) return 3;
        if (code == KeyEvent.KEYCODE_DPAD_RIGHT && s >= n) return 4;
        if (code == KeyEvent.KEYCODE_DEL && s == 0) return 5;
        if (code == KeyEvent.KEYCODE_FORWARD_DEL && s >= n) return 6;
        if (code == KeyEvent.KEYCODE_DPAD_UP && line == 0) return 1;
        if (code == KeyEvent.KEYCODE_DPAD_DOWN && line >= last) return 2;
        return 0;
    }
    boolean tookEdge(int code) {
        int edge = edgeFor(code);
        return edge != 0 && nativeTvEdge(id, edge) != 0;
    }
    // The soft keyboard's Backspace and Delete come through the input connection: as text deleted round
    // the caret, or (with nothing there to delete) as a key event.  At the text's edge they are the
    // toolkit's first.
    @Override public android.view.inputmethod.InputConnection onCreateInputConnection(android.view.inputmethod.EditorInfo attrs) {
        // Read-only (no key listener): no input connection, so the soft keyboard cannot commit text
        // either (newer Android hands one out even then, and commitText edits the Editable directly).
        if (getKeyListener() == null) return null;
        android.view.inputmethod.InputConnection ic = super.onCreateInputConnection(attrs);
        if (ic == null) return null;
        return new android.view.inputmethod.InputConnectionWrapper(ic, true) {
            @Override public boolean deleteSurroundingText(int before, int after) {
                if (before > 0 && after == 0 && tookEdge(KeyEvent.KEYCODE_DEL)) return true;
                if (before == 0 && after > 0 && tookEdge(KeyEvent.KEYCODE_FORWARD_DEL)) return true;
                return super.deleteSurroundingText(before, after);
            }
            @Override public boolean sendKeyEvent(KeyEvent ev) {
                if (ev.getAction() == KeyEvent.ACTION_DOWN && ev.getMetaState() == 0
                    && (ev.getKeyCode() == KeyEvent.KEYCODE_DEL || ev.getKeyCode() == KeyEvent.KEYCODE_FORWARD_DEL)
                    && tookEdge(ev.getKeyCode())) return true;
                return super.sendKeyEvent(ev);
            }
        };
    }
    // the rigs': text typed at the caret, as the keyboard commits it
    // Read-only (UXTextView.setEditable(false)): no key listener, so no keyboard and no input connection,
    // and the user's edits are refused; the text still selects (EditText's movement method stays) and the
    // toolkit's own changes (setAll, replace) still go in, as they edit the Editable directly.
    // Embedded in a document (UXTextView.setEmbedded): no background (the underline EditText draws) and no
    // scroll bar; the document sizes it to its text and scrolls it.  Its padding is kept as it was.
    android.graphics.drawable.Drawable savedBg;
    void setEmbedded(boolean on) {
        int l = getPaddingLeft(), t = getPaddingTop(), r = getPaddingRight(), b = getPaddingBottom();
        if (on) {
            if (getBackground() != null) savedBg = getBackground();
            setBackground(null);
        } else if (savedBg != null) {
            setBackground(savedBg);
            savedBg = null;
        }
        setPadding(l, t, r, b);
        setVerticalScrollBarEnabled(!on);
        setHorizontalScrollBarEnabled(false);
        setOverScrollMode(on ? OVER_SCROLL_NEVER : OVER_SCROLL_IF_CONTENT_SCROLLS);
    }
    // Misspellings marked as the user types (UXTextView.setSpellChecking): the platform's spell checker
    // runs while suggestions are allowed.  The raw input type, so a read-only view's key listener stays
    // as it is.  It checks no grammar.
    void setSpelling(boolean on) {
        int was = getInputType();
        int t = on ? (was & ~android.text.InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS)
                   : (was | android.text.InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        if (t == was) return;
        setRawInputType(t);
        if (isFocused()) {
            android.view.inputmethod.InputMethodManager imm =
                (android.view.inputmethod.InputMethodManager) getContext().getSystemService(android.content.Context.INPUT_METHOD_SERVICE);
            if (imm != null) imm.restartInput(this);
        }
    }
    int spelling() { return (getInputType() & android.text.InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS) == 0 ? 1 : 0; }
    // the rigs': 1 with a background or a scroll bar, 0 with neither
    int testFramed() { return getBackground() != null || isVerticalScrollBarEnabled() ? 1 : 0; }
    // A tap (no move past the touch slop, nothing selected after it) in a view the user cannot edit: the
    // byte offset of the character under it, for the toolkit's links (UXTextView.nativeClicked).
    float downX, downY;
    int downChar = -1;
    @Override public boolean onTouchEvent(android.view.MotionEvent e) {
        int a = e.getActionMasked();
        if (a == android.view.MotionEvent.ACTION_DOWN) {
            downX = e.getX();
            downY = e.getY();
            downChar = getKeyListener() == null ? charUnder(e.getX(), e.getY()) : -1;
        }
        boolean r = super.onTouchEvent(e);
        if (a == android.view.MotionEvent.ACTION_UP && downChar >= 0) {
            int slop = android.view.ViewConfiguration.get(getContext()).getScaledTouchSlop();
            if (Math.abs(e.getX() - downX) <= slop && Math.abs(e.getY() - downY) <= slop
                && getSelectionStart() == getSelectionEnd())
                nativeTvClicked(id, byteOf(getText().toString(), downChar));
            downChar = -1;
        } else if (a == android.view.MotionEvent.ACTION_CANCEL) {
            downChar = -1;
        }
        return r;
    }
    // The char index under (x, y) of the view, or -1 off the text (past a line's end, below the last line).
    int charUnder(float x, float y) {
        android.text.Layout l = getLayout();
        if (l == null) return -1;
        int ly = (int)(y - getTotalPaddingTop() + getScrollY());
        if (ly < 0 || ly >= l.getHeight()) return -1;
        int line = l.getLineForVertical(ly);
        float lx = x - getTotalPaddingLeft() + getScrollX();
        if (lx < l.getLineLeft(line) || lx >= l.getLineRight(line)) return -1;
        int off = l.getOffsetForHorizontal(line, lx); // the nearest boundary: the char is the one it starts or ends
        if (off > l.getLineStart(line) && l.getPrimaryHorizontal(off) > lx) off--;
        return off < getText().length() ? off : -1;
    }
    // the rigs': a tap at the char at byte b (drag: a move of 80 px to the right before the release), through
    // the view's own touch handling
    void testTap(int b, boolean drag) {
        String s = getText().toString();
        android.text.Layout l = getLayout();
        if (l == null) return;
        int c = charOf(s.getBytes(U8), b);
        int line = l.getLineForOffset(c);
        float x = (l.getPrimaryHorizontal(c) + l.getPrimaryHorizontal(Math.min(c + 1, l.getLineEnd(line)))) / 2
                  + getTotalPaddingLeft() - getScrollX();
        float y = (l.getLineTop(line) + l.getLineBottom(line)) / 2f + getTotalPaddingTop() - getScrollY();
        long t = android.os.SystemClock.uptimeMillis();
        android.view.MotionEvent d = android.view.MotionEvent.obtain(t, t, android.view.MotionEvent.ACTION_DOWN, x, y, 0);
        onTouchEvent(d);
        d.recycle();
        float ux = drag ? x + 80 : x;
        if (drag) {
            android.view.MotionEvent m = android.view.MotionEvent.obtain(t, t + 50, android.view.MotionEvent.ACTION_MOVE, ux, y, 0);
            onTouchEvent(m);
            m.recycle();
        }
        android.view.MotionEvent u = android.view.MotionEvent.obtain(t, t + 100, android.view.MotionEvent.ACTION_UP, ux, y, 0);
        onTouchEvent(u);
        u.recycle();
    }
    android.text.method.KeyListener savedKeys;
    void setReadOnly(boolean ro) {
        if (ro) {
            if (getKeyListener() != null) savedKeys = getKeyListener();
            setKeyListener(null);
        } else if (savedKeys != null) {
            setKeyListener(savedKeys);
            savedKeys = null;
            setFocusable(true);
            setFocusableInTouchMode(true);
            setCursorVisible(true);
        }
    }
    // The height its text takes laid out at width px (its own width when 0), padding included (pixels):
    // a layout of its own text, paint and spacing at that width, so the answer does not wait for the
    // view to be given the width and laid out.
    int contentHeight(int width) {
        int w = width > 0 ? width : getWidth();
        int inner = Math.max(1, w - getCompoundPaddingLeft() - getCompoundPaddingRight());
        CharSequence t = getText();
        android.text.StaticLayout l = android.text.StaticLayout.Builder.obtain(t, 0, t.length(), getPaint(), inner)
                .setLineSpacing(getLineSpacingExtra(), getLineSpacingMultiplier())
                .setIncludePad(getIncludeFontPadding())
                .setBreakStrategy(getBreakStrategy())
                .setHyphenationFrequency(getHyphenationFrequency())
                .build();
        return l.getHeight() + getCompoundPaddingTop() + getCompoundPaddingBottom();
    }
    // For tests: typing as the keyboard does it, through the input connection the view offers (none
    // while it is read-only).
    void testType(byte[] text) {
        android.view.inputmethod.InputConnection ic = onCreateInputConnection(new android.view.inputmethod.EditorInfo());
        if (ic != null) ic.commitText(new String(text, U8), 1);
    }
    int testEditable() { return getKeyListener() != null ? 1 : 0; }
    // For tests: at byte b, the paragraph's first-line and later-line leading margins in dp (bits 0-11
    // and 12-23), struck through (bit 24), underlined (bit 25); -1 past the end.
    int testPara(int b) {
        android.text.Editable e = getText();
        byte[] u = e.toString().getBytes(U8);
        if (b < 0 || b >= u.length) return -1;
        int i = charOf(u, b);
        int first = 0, rest = 0, strike = 0, under = 0;
        float d = android.content.res.Resources.getSystem().getDisplayMetrics().density;
        for (Object sp : e.getSpans(i, i + 1, Object.class)) {
            if (e.getSpanStart(sp) > i || e.getSpanEnd(sp) <= i) continue;
            if (sp instanceof Para) {
                first = (int)(((Para)sp).getLeadingMargin(true) / d + 0.5f);
                rest = (int)(((Para)sp).getLeadingMargin(false) / d + 0.5f);
            } else if (sp instanceof android.text.style.StrikethroughSpan) strike = 1;
            else if (sp instanceof android.text.style.UnderlineSpan) under = 1;
        }
        return (first & 0xFFF) | ((rest & 0xFFF) << 12) | (strike << 24) | (under << 25);
    }
    // For tests: how byte b shows: its size (dp), 1 if bold, the highlight (0x01RRGGBB, 0 none), the
    // first-line leading margin (dp) and the alignment (UX_ALIGN_*, justified as its own code), in v;
    // its font family returned ("" for the view's).
    String testLook(int b, int[] v) {
        android.text.Editable e = getText();
        byte[] u = e.toString().getBytes(U8);
        if (b < 0 || b >= u.length || v == null || v.length < 5) return null;
        int i = charOf(u, b);
        float d = android.content.res.Resources.getSystem().getDisplayMetrics().density;
        v[0] = (int)(getTextSize() / d + 0.5f);
        v[1] = 0; v[2] = 0; v[3] = 0; v[4] = 0;
        String fam = "";
        for (Object sp : e.getSpans(i, i + 1, Object.class)) {
            if (e.getSpanStart(sp) > i || e.getSpanEnd(sp) <= i) continue;
            if (sp instanceof android.text.style.AbsoluteSizeSpan) v[0] = ((android.text.style.AbsoluteSizeSpan)sp).getSize();
            else if (sp instanceof android.text.style.StyleSpan && (((android.text.style.StyleSpan)sp).getStyle() & android.graphics.Typeface.BOLD) != 0) v[1] = 1;
            else if (sp instanceof android.text.style.BackgroundColorSpan) v[2] = 0x1000000 | (((android.text.style.BackgroundColorSpan)sp).getBackgroundColor() & 0xFFFFFF);
            else if (sp instanceof Para) v[3] = (int)(((Para)sp).getLeadingMargin(true) / d + 0.5f);
            else if (sp instanceof Align) v[4] = ((Align)sp).code;
            else if (sp instanceof Family) fam = ((android.text.style.TypefaceSpan)sp).getFamily();
        }
        return fam;
    }
    // For tests: a key as it reaches the view -- an arrow or Delete as a hardware key press (down, then
    // up), Backspace as the soft keyboard sends it (text deleted before the caret, through the input
    // connection).
    void testKey(int code) {
        if (code == KeyEvent.KEYCODE_DEL) {
            android.view.inputmethod.InputConnection ic = onCreateInputConnection(new android.view.inputmethod.EditorInfo());
            if (ic != null) ic.deleteSurroundingText(1, 0);
            return;
        }
        long t = android.os.SystemClock.uptimeMillis();
        dispatchKeyEvent(new KeyEvent(t, t, KeyEvent.ACTION_DOWN, code, 0));
        dispatchKeyEvent(new KeyEvent(t, t, KeyEvent.ACTION_UP, code, 0));
    }
}

// The sandboxed HTML view (UXHTMLView): a WebView with JavaScript off, network loads blocked, no file
// or content access, no storage, no windows, no Safe Browsing lookups.  The page's cid: parts come with
// it from the toolkit (addPart) and go in as data: addresses; shouldInterceptRequest, which runs on a
// WebView thread and so must not call into the app, gives every other request an empty 403.  A link
// the user taps goes to the app (nativeHtmlLink) and is not followed; a link to a place in the page
// (about:blank#name) scrolls.  The id is handle * 4096 + node.
class UXHtmlView extends android.webkit.WebView {
    private static native void nativeHtmlLink(int id, byte[] url);
    static final java.nio.charset.Charset U8 = java.nio.charset.StandardCharsets.UTF_8;
    final int id;
    final java.util.concurrent.ConcurrentHashMap<String, Object[]> parts = new java.util.concurrent.ConcurrentHashMap<>();
    volatile boolean loaded;
    Runnable onLoaded; // once, when the page has finished loading (a page being printed)

    UXHtmlView(Context c, int id) {
        super(c);
        this.id = id;
        android.webkit.WebSettings s = getSettings();
        s.setJavaScriptEnabled(false);
        s.setJavaScriptCanOpenWindowsAutomatically(false);
        s.setBlockNetworkLoads(true);
        s.setBlockNetworkImage(true);
        s.setAllowFileAccess(false);
        s.setAllowContentAccess(false);
        s.setDomStorageEnabled(false);
        s.setGeolocationEnabled(false);
        s.setSupportMultipleWindows(false);
        s.setMediaPlaybackRequiresUserGesture(true);
        s.setSafeBrowsingEnabled(false);
        s.setBuiltInZoomControls(true);
        s.setDisplayZoomControls(false);
        setWebViewClient(new Client());
    }
    void clearParts() { parts.clear(); }
    void addPart(byte[] url, byte[] mime, byte[] bytes) {
        parts.put(new String(url, U8), new Object[] { new String(mime, U8), bytes });
    }
    // The WebView sends no request for a scheme it does not know, so a cid: never reaches
    // shouldInterceptRequest: each part's references go in as data: addresses instead (as on the web).
    void load(byte[] html) {
        loaded = false;
        String page = new String(html, U8);
        for (java.util.Map.Entry<String, Object[]> e : parts.entrySet())
            page = page.replace(e.getKey(), "data:" + (String)e.getValue()[0] + ";base64,"
                    + android.util.Base64.encodeToString((byte[])e.getValue()[1], android.util.Base64.NO_WRAP));
        loadDataWithBaseURL("about:blank", page, "text/html", "utf-8", null);
    }
    class Client extends android.webkit.WebViewClient {
        @Override public android.webkit.WebResourceResponse shouldInterceptRequest(android.webkit.WebView v,
                android.webkit.WebResourceRequest r) {
            String u = r.getUrl().toString();
            Object[] p = parts.get(u);
            if (p != null)
                return new android.webkit.WebResourceResponse((String)p[0], null,
                        new java.io.ByteArrayInputStream((byte[])p[1]));
            if (u.startsWith("data:") || u.startsWith("about:")) return null;
            return new android.webkit.WebResourceResponse("text/plain", "utf-8", 403, "Blocked",
                    new java.util.HashMap<String, String>(), new java.io.ByteArrayInputStream(new byte[0]));
        }
        @Override public boolean shouldOverrideUrlLoading(android.webkit.WebView v, android.webkit.WebResourceRequest r) {
            String u = r.getUrl().toString();
            if (u.startsWith("about:blank#")) return false; // a place in the page
            if (r.isForMainFrame() && r.hasGesture()) nativeHtmlLink(id, u.getBytes(U8));
            return true;
        }
        @Override public void onPageFinished(android.webkit.WebView v, String url) {
            loaded = true;
            Runnable r = onLoaded;
            onLoaded = null;
            if (r != null) r.run();
        }
    }

    // For the tests: whether the page has finished loading; the colour at (x, y) in view pixels; a
    // real tap there, through the view's own touch handling.
    int testLoaded() { return loaded ? 1 : 0; }
    int testPixel(int x, int y) {
        if (getWidth() <= 0 || getHeight() <= 0) return 0;
        android.graphics.Bitmap b = android.graphics.Bitmap.createBitmap(getWidth(), getHeight(),
                android.graphics.Bitmap.Config.ARGB_8888);
        draw(new Canvas(b));
        int c = b.getPixel(Math.min(x, getWidth() - 1), Math.min(y, getHeight() - 1));
        b.recycle();
        return c;
    }
    void testTap(int x, int y) {
        long t = android.os.SystemClock.uptimeMillis();
        android.view.MotionEvent d = android.view.MotionEvent.obtain(t, t, android.view.MotionEvent.ACTION_DOWN, x, y, 0);
        android.view.MotionEvent u = android.view.MotionEvent.obtain(t, t + 60, android.view.MotionEvent.ACTION_UP, x, y, 0);
        d.setSource(android.view.InputDevice.SOURCE_TOUCHSCREEN);
        u.setSource(android.view.InputDevice.SOURCE_TOUCHSCREEN);
        dispatchTouchEvent(d);
        dispatchTouchEvent(u);
        d.recycle();
        u.recycle();
    }
}

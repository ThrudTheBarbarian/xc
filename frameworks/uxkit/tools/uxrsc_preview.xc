// uxrsc-preview — a JSON form (UXRSC-JSON.md) rendered to a PNG, so whoever wrote it (a person or a
// program) can look at it.  macOS: AppKit in capture mode, which shows no window and renders the
// real native controls offscreen.  The form is laid out by its rules at the width asked for, in the
// theme asked for, with this Mac's control sizes; a class the preview cannot make (the app's own)
// is a box titled with its name.
//
//   uxrsc-preview Pairing.rsc.json -o pairing.png [--form Pairing] [--theme phone] [--width 390] [--height 700]
#import <Stdio.xc>
#import "Foundation.xc"
#import "Files.xc"
#import "UXAppKitDriver.xc"
#import "UXWindow.xc"
#import "UXRsc.xc"
#import "UXRscJson.xc"
#import "UXRscWrite.xc"
#import "UXPng.xc"

void say(String* s)
    {
    String* line = s.copy();
    line.appendCString("\n");
    Stdio.error(line);
    }
class PreviewOwner : Object<UXDesignable>
    {
    bool setOutlet(u8* name, Object* value)
        {
        return true;
        }
    bool wireAction(u8* name, UXControl* control)
        {
        return true;
        }
    }
// The app's own classes are not here: each is a box titled with its class name, so the preview shows
// where it goes.  UXKit's own are made as usual.
Object* placeholder(u8* cls)
    {
    Object* known = UXRsc.makeUXKit(cls);
    if (known != (Object*)0)
        {
        return known;
        }
    if (cls == (u8*)0 || cls[0] != (u8)85 || cls[1] != (u8)88 || cls[2] == (u8)0)
        {
        // not a UX... class: the app's
        UXGroupBox* g = new UXGroupBox();
        g.setTitle(cls != (u8*)0 ? cls : (u8*)"?");
        return (Object*)g;
        }
    UXGroupBox* g = new UXGroupBox();
    g.setTitle(cls); // a UX class this preview was not built with (a newer UXKit's)
    return (Object*)g;
    }
i32 number(u8* s)
    {
    i32 v = (i32)0;
    for (i32 i = (i32)0; s[i] >= (u8)48 && s[i] <= (u8)57; i = i + (i32)1)
        {
        v = v * (i32)10 + (i32)(s[i] - (u8)48);
        }
    return v;
    }
i32 main(i32 argc, u8** argv)
    {
    if (argc < (i32)4)
        {
        say(String.withCString("usage: uxrsc-preview <form.json> -o <out.png> [--form NAME] [--theme desktop|tablet|phone[-portrait|-landscape]] [--width W] [--height H] [--strings en.json]"));
        return (i32)2;
        }
    String* inPath = String.withCString(argv[1]);
    String* out = (String*)0;
    String* formName = (String*)0;
    String* theme = String.withCString("desktop");
    i32 width = (i32)0;
    i32 height = (i32)0;
    for (i32 i = (i32)2; i + (i32)1 < argc; i = i + (i32)1)
        {
        String* a = String.withCString(argv[i]);
        if (String.withCString(argv[i]).equals(String.withCString("--strings")))
            {
            // the app's strings, so text is measured (and shown) as it reads, not as its key
            Data* sd = Files.readData(String.withCString(argv[i + (i32)1]));
            if (sd == (Data*)0 || !UXStrings.loadJSON((u8*)"en", sd))
                {
                say(String.withFormat("%s: cannot read it as a strings file", argv[i + (i32)1]));
                return (i32)2;
                }
            }
        if (a.equals(String.withCString("-o")))
            {
            out = String.withCString(argv[i + (i32)1]);
            }
        else if (a.equals(String.withCString("--form")))
            {
            formName = String.withCString(argv[i + (i32)1]);
            }
        else if (a.equals(String.withCString("--theme")))
            {
            theme = String.withCString(argv[i + (i32)1]);
            }
        else if (a.equals(String.withCString("--width")))
            {
            width = number(argv[i + (i32)1]);
            }
        else if (a.equals(String.withCString("--height")))
            {
            height = number(argv[i + (i32)1]);
            }
        }
    if (out == (String*)0)
        {
        say(String.withCString("uxrsc-preview: -o <out.png> is required"));
        return (i32)2;
        }
    String* text = Files.readText(inPath);
    if (text == (String*)0)
        {
        say(String.withFormat("%s: cannot read it", inPath.cString()));
        return (i32)1;
        }
    UXRscJson* c = new UXRscJson();
    bool ok = c.compile(text, inPath);
    for (u32 i = (u32)0; i < c.errors.count(); i = i + (u32)1)
        {
        say((String*)c.errors.get(i));
        }
    if (!ok)
        {
        return (i32)1;
        }
    i32 klass = (i32)0;
    i32 orient = (i32)0;
    if (!UXRscJson.themeKey(theme, &klass, &orient))
        {
        say(String.withFormat("uxrsc-preview: no theme '%s'", theme.cString()));
        return (i32)2;
        }
    // through the file, as an app loads it
    Data* bytes = UXRscWriter.write(c.doc);
    UXRscDoc* doc = UXRscReader.read(bytes.bytes(), (i32)bytes.length());
    i32 formId = (i32)-1;
    for (i32 f = (i32)0; f < doc.formCount(); f = f + (i32)1)
        {
        UXRscForm* fm = doc.formAt(f);
        if (formName == (String*)0 || String.withCString(fm.name).equals(formName))
            {
            formId = fm.formId;
            break;
            }
        }
    if (formId < (i32)0)
        {
        say(String.withFormat("uxrsc-preview: no form '%s'", formName != (String*)0 ? formName.cString() : (u8*)"(any)"));
        return (i32)1;
        }
    // the size asked for: every layout of the form takes it, and the rules lay it out
    UXRscForm* form = doc.formById(formId);
    for (i32 v = (i32)0; v < form.variantCount(); v = v + (i32)1)
        {
        UXRscObject* root = form.variantAt(v).tree.root;
        if (width > (i32)0)
            {
            root.w = width;
            }
        if (height > (i32)0)
            {
            root.h = height;
            }
        }
    UXRscObject* r0 = form.variantAt((i32)0).tree.root;
    UXRsc.registerViewFactory((pointer)&placeholder);
    ux_ak_set_capture((i32)1); // native controls, no window shown
    gDriver = new UXAppKitDriver();
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!gDriver.boot(&sw, &sh))
        {
        say(String.withCString("uxrsc-preview: AppKit did not start"));
        return (i32)1;
        }
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"preview", UXGeom.make((i16)0, (i16)60, (i16)r0.w, (i16)r0.h), content);
    UXRscInstance* ni = UXRsc.loadDocAs(doc, formId, klass, orient, (UXDesignable*)new PreviewOwner(), content);
    if (ni == (UXRscInstance*)0)
        {
        say(String.withCString("uxrsc-preview: the form did not load"));
        return (i32)1;
        }
    win.tree.finalise();
    win.displayAll();
    gDriver.windowInvalidate(win.handle);
    UXImage* img = win.snapshot((UXRect*)0);
    if (img == (UXImage*)0)
        {
        say(String.withCString("uxrsc-preview: no picture from the window"));
        return (i32)1;
        }
    Data* png = UXPng.encode(img);
    if (png == (Data*)0 || !Files.writeData(out, png))
        {
        say(String.withFormat("%s: cannot write it", out.cString()));
        return (i32)1;
        }
    return (i32)0;
    }

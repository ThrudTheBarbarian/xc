// UXKit.xc — the toolkit as ONE translation unit, for `xtc --emit-lib`.
//
// xcc's --emit-lib takes a single input, and #import is include-once, so this
// umbrella is the library.  Clients then say `#use <UXKit>` and link libUXKit.
//
// One library per target: UXPlatform brings in the driver for the target it is built for (and only
// that one), so libUXKit.dylib for arm64 is AppKit's, libUXKit.so for x86_64 is GTK's, and so on.
#import "UXPlatform.xc"
#if UX_PLATFORM_IOS
// the frameworks the iOS driver and its shim use, so libUXKit links them itself (a build of the
// library names the simulator's or the device's SDK with SDKROOT)
#import <UIKit>
#import <QuartzCore>
#import <CoreGraphics>
#endif
#if UX_PLATFORM_GEM
#import "UXGem.h.xc"
#endif
#import "UXVersion.xc"

// The LIBRARY half of the version gate: define the ABI symbol, and have it return the patch
// level. One line, now that xtc has `##` (XTC-BUGS #16) — it used to be a generated file.
i32 UXK_ABI_SYM(void)
    {
    return (i32)UXK_PATCH;
    }
#import "UXLibc.xc"
#import "UXGeometry.xc"
#import "UXString.xc"
#import "UXResponder.xc"
#import "UXViewTree.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXGraphics.xc"
#if UX_PLATFORM_GEM
#import "UXGemGraphics.xc"
#endif
#import "UXEvent.xc"
#import "UXViewDriver.xc"
#import "UXWindow.xc"
#import "UXApplication.xc"
#import "UXScreenSaver.xc"
#import "UXMenu.xc"
#import "UXAlert.xc"
#import "UXChoiceSheet.xc"
#import "UXDesignable.xc" // the ONE rsc-reflection protocol declaration libUXKit.so exports
#import "UXRsc.xc"
#if UX_PLATFORM_GEM
#import "UXRscGem.xc"
#endif
#import "UXTableView.xc"
#import "UXTextView.xc"
#import "UXHTMLView.xc"
#import "UXFind.xc"
#import "UXFindBar.xc"
#import "UXFormatPanels.xc"
#import "UXSpellCheck.xc"
#import "UXSpelling.xc"
#import "UXShortcutEditor.xc"
#import "UXOutlineView.xc"

// ---- the rest of the toolkit ------------------------------------------------
// These were kept OUT of the umbrella by bug 021: merging them pushed the translation
// unit past 1024 distinct method names, and the arm9 backend could not address a vtable
// slot past 4095 bytes, so libUXKit.so simply would not assemble.  That is fixed in the
// compiler (see doc/bugs/021), the cap is gone, and `#import <UXKit>` now means the whole
// toolkit rather than the third of it that happened to fit.
//
// Backend-specific files come in only through UXPlatform, for the target being built: a driver
// names its platform's system libraries, which do not exist elsewhere.  UXBoot is test scaffolding.
#import "UXAnimation.xc"
#import "UXFoldView.xc"
#import "UXBreadcrumb.xc"
#import "UXCollectionView.xc"
#import "UXColor.xc"
#import "UXColorList.xc"
#import "UXColorPanel.xc"
#import "UXComboBox.xc"
#import "Data.xc"
#import "UXDate.xc"
#import "UXDatePicker.xc"
#import "UXDateTimePicker.xc"
#import "UXTimePicker.xc"
#import "UXRule.xc"
#import "UXRuleEditor.xc"
#import "UXColorMap.xc"
#import "UXMesh.xc"
#import "UXModelRender.xc"
#import "UXModelView.xc"
#import "UXMapView.xc"
#import "UXSearchField.xc"
#import "UXDragSession.xc"
#import "UXEventRecorder.xc"
#import "UXFileChooser.xc"
#import "UXFilePanel.xc"
#import "UXFileIO.xc"    // whole files in and out; on the web, a download
#import "UXFont.xc"
#if UX_PLATFORM_GEM
#import "UXGem.xc"
#endif
#import "UXGradient.xc"
#import "UXImage.xc"
#import "UXJpeg.xc"   // the image decoders: JPEG (baseline) and PNG
#import "UXMovie.xc"  // frames to a WebM movie (VP8)
#import "UXKeyValueStore.xc"
#import "UXLayoutViews.xc" // UXStack (a live row or column), UXFormGrid, UXGrid
#import "UXMarkdown.xc"
#import "UXOpenPanel.xc"
#import "UXPasteboard.xc"
#import "UXWorkspace.xc"
#import "UXPng.xc"
#import "UXPopUpButton.xc"
#import "UXProgressBar.xc"
#import "UXScrollView.xc"
#import "UXSavePanel.xc"
#import "UXSegmentedControl.xc"
#import "UXShapePath.xc"
#import "UXSlider.xc"
#import "UXSound.xc"
#import "UXGraphLayout.xc"
#import "UXSequenceLayout.xc"
#import "UXDiagram.xc"
#import "UXDiagramView.xc"
#import "UXSplitView.xc"
#import "UXStatusItem.xc" // the menu-bar extra (macOS) and the tray icon (Windows)
#import "UXStepper.xc"
#import "UXTabView.xc"
#import "UXNavigationController.xc"
#import "UXText.xc"
#import "UXTextLayout.xc"
#import "UXTimer.xc"
#import "UXToolbar.xc"
#import "UXLoginItem.xc" // opening at login
#import "UXViewport.xc"
// QR: the camera's scanning (UXCamera comes in with it), the decoder it uses, and a code drawn, for a program that names
// them itself: nothing else in the library imports them
#import "UXQRScanner.xc"
#import "UXQRDecoder.xc"
#import "UXQRView.xc"    // a QR code drawn (a pairing code)
#import "UXVecCanvas.xc" // a drawing as polygons and text: the screen, SVG, and the same image bytes everywhere
#import "UXScore.xc"     // music from ABC notation, and UXStaffView
#import "UXChess.xc"     // a chess position (FEN) and UXChessBoardView
// The rest of the public API that nothing above happens to import, so a `#use <UXKit>` client can name it
// (check_library_exports.sh fails the build when a public file is missing here):
#import "UXDocPrint.xc"      // printing a document with live parts, or straight to a PDF
#import "UXFrameHud.xc"      // the on-screen frame-time readout
#import "UXShortcutsJSON.xc" // shortcut sets as JSON: presets and a user's own set
#import "UXRscWrite.xc"      // the classic .rsc writer
#import "UXPartBundle.xc"    // parts from bundles and plugins (it imports UXPartPlugin); loadAsyncThen's block
                             // reaches a client through the interface
// Public classes a platform's driver uses, imported here too so every target's library has them: a
// platform without the feature answers UX_AUTH_UNAVAILABLE, UX_NOTIFY_UNAVAILABLE or 0, and a client
// builds unchanged for every target (check_library_exports.sh fails when one is reached only under an #if)
#import "UXAuthSession.xc"       // sign-in through the system browser
#import "UXAuthLoopback.xc"      // the loopback redirect for it (no listener where there is no TCP)
#import "UXNotifier.xc"          // notifications and the icon badge
#import "UXBackgroundRefresh.xc" // work the system runs while the app is in the background
#import "UXPDF.xc"               // a picture saved as a one-page PDF
#import "UXMenuEncode.xc"        // the menus as one string, for the mobile drivers' native menus
#import "UXTouch.xc"             // touches on drawn content as mouse events, for the touch drivers

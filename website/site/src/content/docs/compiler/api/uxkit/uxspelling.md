---
title: UXSpelling
description: "An Edit menu's Spelling and Grammar submenu, for a UXTextView or a UXDocView."
---

`UXSpelling` adds the standard Spelling and Grammar submenu to an Edit menu. It
acts on a [`UXTextView`](/compiler/api/uxkit/uxtextview/) or a
[`UXDocView`](/compiler/api/uxkit/uxdocview/), or on whichever of them has the
keyboard.

```c
#import "UXSpelling.xc"
```

## Overview

```c
UXSpelling.addSpellingItems(editMenu, docView); // or nil: the text view in use
```

| Item | macOS | Elsewhere |
|---|---|---|
| Show Spelling and Grammar | ⌘: | F7 |
| Check Document Now | ⌘; | Ctrl+; |
| Check Spelling While Typing | a check mark | a check mark |
| Check Grammar With Spelling | a check mark | a check mark |

Show Spelling and Grammar opens the platform's spelling panel where it has
one (macOS). Elsewhere it selects the next misspelled word, where the platform
can find one. Check Document Now marks every misspelling. The two toggles turn
[`setSpellChecking`](/compiler/api/uxkit/uxtextview/#setspellchecking--setgrammarchecking)
and `setGrammarChecking` on and off for the view in use, and show its setting.

## Topics

[addSpellingItems](#addspellingitems) · [refreshChecks](#refreshchecks)

### addSpellingItems

```c
static UXSpelling* addSpellingItems(UXMenu* menu, UXView* target)
```

Adds the submenu to `menu`, acting on `target` (a `UXTextView` or a
`UXDocView`). With nil, it acts on whichever of them has the keyboard in the
key window; a text block acts as its whole document. Returns the controller.
A menu item never owns its target, so the controller is kept for the life of
the program.

### refreshChecks

```c
void refreshChecks(void)
```

Sets the two toggles' check marks from the view in use. Call it when the app
changes the setting itself, or when the target changes.

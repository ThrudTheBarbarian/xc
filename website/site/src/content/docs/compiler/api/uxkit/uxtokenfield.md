---
title: UXTokenField
description: "A field of tokens, as a mail client's To, Cc and Bcc lines are: chips with a remove button, completions while typing."
---

`UXTokenField` is a field of tokens, like the To, Cc and Bcc lines of a mail
client. Each token is a rounded chip with a remove button. After the chips
comes a text field for typing the next one.

```c
#import "UXTokenField.xc"
```

Typing a comma or a semicolon, or pressing Return, turns the typed text into
a token. While the user types, completions from the [delegate](#delegate)
show in a list under the field; Return takes the first one, and a press takes
any of them. A press on a chip selects it, and a press on its × removes it.

The chips are drawn by the toolkit and wrap onto as many lines as they need.
The typing goes into a [`UXTextField`](/compiler/api/uxkit/uxtextfield/), so it
is the platform's own text field on every backend that has one.

```c
UXTokenField* to = new UXTokenField();
content.addSubview(to, UXGeom.make((i16)80, (i16)10, (i16)400, (i16)28));
to.setDelegate(contacts);
to.setPlaceholder((u8*)"To");
...
for (i32 i = (i32)0; i < to.tokenCount(); i = i + (i32)1)
    {
    send(to.tokenAt(i));
    }
```

## Tokens

A token is a value, such as an address. What the chip shows is its label,
such as a name, and its style; the field asks the delegate for both.

```c
i32  tokenCount(void)
u8*  tokenAt(i32 i)          // the value
void addToken(u8* value)
void removeTokenAt(i32 i)
void removeAllTokens(void)
i32  selectedToken(void)     // the selected chip, or -1
void selectToken(i32 i)      // -1: none
i32  lastMenuToken           // the token whose menu was shown last, or -1
```

The value passed to `addToken` is copied. Each change, by the user or the
application, is announced to the delegate's `tokensDidChange`.

A chip whose style asks for a traffic light (`UX_TOKEN_LIGHTS`) draws it at
its left. A subclass draws its own by overriding both of these: the room the
light takes in the chip's width, and the light, given the chip's left and top.
By default they are 8 points and the toolkit's small light.

```c
i32  lightRoom(void)
void drawTokenLight(UXGraphics* g, i32 x, i32 y, i32 lit)
```

## Chips: clicks, menus and keys

A click on a chip selects it. With the delegate's `tokenActivated`, the click
also activates the token, every time; a double-click activates it once.
Without `tokenActivated`, a second click on the selected chip lets it go. A
click on a chip's × removes it. On iOS and Android the tap acts when the finger
lifts, so a long press can show the menu instead, and a touch that moves off
the chip before lifting does nothing.

With the delegate's `menuForToken`, a secondary click on a chip shows its menu
at the pointer; on iOS and Android a long press does. The chip is selected
first. In an item's action, `lastMenuToken` says which token the menu was for.

While a chip is selected, the keyboard goes to the chips:

| Key | Does |
|---|---|
| Backspace at the start of the typed text | selects the last chip |
| Left, Right | the chip before or after; Right past the last goes back to the text |
| Return, Space | activates the selected token |
| Backspace, Delete | removes the selected token |
| Escape | goes back to the text |
| the menu key, Shift-F10 | the selected token's menu |

On macOS, a chip's accessibility element answers VoiceOver's press with a
click, and its "show menu" with the chip's menu.

## Typing

```c
u8*          typedText(void)    // typed, and not yet a token
bool         commitTyped(void)  // as a comma does; false when refused or empty
void         setPlaceholder(u8* s)
UXTextField* textField(void)
i32          contentHeight(void)
```

The typed text is trimmed of spaces and tabs before it becomes a token. When
the delegate refuses it, it stays in the field for the user to correct.

`contentHeight` is the height that the chips and the text field take at the
field's width. Give the field that height to show every line.

```c
void setNote(u8* s)
```

A small, dim label after the chips, saying what is true of all of them: a Bcc
line's `sent separately`. `0` takes it off.

## Delegate

```c
protocol UXTokenFieldDelegate {
    optional u8*            labelForToken(UXTokenField* f, u8* value);
    optional i32            styleForToken(UXTokenField* f, u8* value);
    optional u8*            badgeForToken(UXTokenField* f, u8* value);
    optional u8*            valueForText(UXTokenField* f, u8* text);
    optional Array<String>* completionsFor(UXTokenField* f, u8* prefix);
    optional void           tokensDidChange(UXTokenField* f);
    optional void           tokenActivated(UXTokenField* f, i32 i);
    optional UXMenu*        menuForToken(UXTokenField* f, i32 i);
}
```

The field holds its delegate weakly. Keep the delegate in a field of your own.

- `labelForToken`: what the chip shows. Without it, or when it returns `0`, the chip shows the value.
- `styleForToken`: any of the flags below, or `0`.
- `badgeForToken`: a few words after the label, smaller and dimmer, such as `group` or `S/MIME`; `0` for none.
- `valueForText`: the typed text as a value. Return it trimmed, completed or corrected, or `0` to refuse it. Without it, the text is taken as typed.
- `completionsFor`: the completions for what is typed so far, most likely first. Return `0` or an empty array for none. The list shows up to six.
- `tokensDidChange`: a token was added or removed.
- `tokenActivated`: token `i` was activated: a click or tap on its chip, or Return or Space with it selected. A compose window opens the recipient's details from it.
- `menuForToken`: token `i`'s context menu, or `0` for none. See [Chips: clicks, menus and keys](#chips-clicks-menus-and-keys).

| Style | Shows |
|---|---|
| `UX_TOKEN_SECURE` | a small lock before the label, for a recipient who can receive encrypted mail |
| `UX_TOKEN_PROVISIONAL` | a dashed outline and no fill |
| `UX_TOKEN_INVALID` | the chip in red |
| `UX_TOKEN_STRUCK` | the label struck through |
| `UX_TOKEN_OPEN_LOCK` | an open lock before the label |
| `UX_TOKEN_HELD` | an envelope and a clock before the label |

The flags combine. A mail client's compose window might use:

| Recipient | Style | Badge |
|---|---|---|
| encrypted | `UX_TOKEN_SECURE` | |
| encrypted through a group | `UX_TOKEN_SECURE` | `group` |
| encrypted with S/MIME | `UX_TOKEN_SECURE` | `S/MIME` |
| introduction sent, message held | `UX_TOKEN_HELD` | |
| in the clear | `UX_TOKEN_OPEN_LOCK \| UX_TOKEN_PROVISIONAL` | |
| refused by policy | `UX_TOKEN_INVALID \| UX_TOKEN_STRUCK` | |

Put a [`UXBanner`](/compiler/api/uxkit/uxbanner/) above the recipients to say
what a state means for the whole message.

The completion list is drawn in the window's top view, over what lies under
the field. On a backend with native controls, a native control under the
field can show above the list. Leave room under a token field, or put the
field below the other controls.

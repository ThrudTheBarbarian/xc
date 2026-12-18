---
title: UXSearchField
description: "A search field with scope tokens: free text, and tokens such as \"From: Bob\" or \"Kiln: 3\" in scopes the app names."
slug: versions/1.1/compiler/api/uxkit/uxsearchfield
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXSearchField` is a search field with scope tokens. The user types free text,
and can turn it into a token that says where to look: "From: Bob" and
"Subject: invoice" in a mail client, "Kiln: 3" and "Shift: night" in a works log.

```c
#import "UXSearchField.xc"
```

The app gives the scopes: an id it chooses, and the name the user sees. The
field knows nothing else about them, and its query comes back in the app's ids.

```c
UXSearchField* find = new UXSearchField();
content.addSubview(find, UXGeom.make((i16)10, (i16)10, (i16)420, (i16)UX_SEARCH_H));
find.addScope((u8*)"from", (u8*)"From");
find.addScope((u8*)"subject", (u8*)"Subject");
find.setPlaceholder((u8*)"Search");
find.setOnSubmit(&self.search);
...
void search(UXSearchField* f)
    {
    for (i32 i = (i32)0; i < f.tokenCount(); i = i + (i32)1)
        {
        match(f.tokenScope(i), f.tokenValue(i)); // "from", "bob"
        }
    matchText(f.freeText());
    }
```

## Typing and tokens

As the user types, a list under the field offers the text in each scope:
"From: bob", "Subject: bob". Down and Up move through the list, and Return or a
press takes the lit line, which becomes a token. With no line lit, Return
searches, and the text stays free text.

Typing a scope's name or id and a colon first, such as `from:bob` or
`Subject: invoice` in any case, offers that scope's token at the top, already
lit, so Return makes it.

A token is a rounded chip, shown as "Name: value". A press on its × removes it.
Backspace at the start of the text selects the last token, and a second
Backspace removes it. Escape closes the list, or with no list open, clears the
search. The clear button at the right clears it too.

The typing is a [`UXTextField`](/versions/1.1/compiler/api/uxkit/uxtextfield/), the
platform's own field on every backend, with its input methods, selection and
on-screen keyboard. The magnifier, the chips, the clear button and the list are
drawn by the toolkit, as [`UXTokenField`](/versions/1.1/compiler/api/uxkit/uxtokenfield/)
draws its chips, so they look and behave the same everywhere. The field hears
Up, Down, Escape and Backspace through
[`setOnKey`](/versions/1.1/compiler/api/uxkit/uxtextfield/#setonkey).

## The query

The query is the tokens, each a scope id and a value, plus the free text. It is
delivered on every change, through `setOnChange` and the delegate's
`searchDidChange`, and on Return, through `setOnSubmit` and `searchSubmitted`.

For storage it goes to a string and back. Each token is `scope:"value"`, then
the free text is `"text"`, separated by spaces; a quote or a backslash inside a
value is escaped with a backslash.

```c
u8* stored = find.queryString();   // from:"bob" subject:"invoice" "march"
find.setQueryString(stored);       // the same tokens and text again
```

## The delegate

Every method is optional.

```c
protocol UXSearchFieldDelegate
    {
    optional Array<UXSearchSuggestion>* searchSuggestions(UXSearchField * f, u8* text, u8* scope);
    optional Array<UXSearchSuggestion>* searchRecent(UXSearchField * f);
    optional void searchDidChange(UXSearchField * f);
    optional void searchSubmitted(UXSearchField * f);
    }
```

- `searchSuggestions` gives the lines for the text typed so far, in place of
  the field's own "Name: text" for each scope. `text` is what follows a typed
  `scope:`, and `scope` is that scope's id, or nil. Return nil to keep the
  field's own offers. A typed `scope:` is still offered first.
- `searchRecent` gives what Down offers in an empty field: recent searches, as
  queries.
- `searchDidChange` and `searchSubmitted` mirror `setOnChange` and
  `setOnSubmit`.

A [`UXSearchSuggestion`](#uxsearchsuggestion) is a token to make, or, with no
scope, a whole query to put back.

## Accessibility

Each token reads as its words and "search token", such as "From: Bob, search
token", then the clear button as "Clear search". The list announces how many
lines it has when it opens, and the lit line as Up and Down move.

## In a form

A form can place one as class `UXSearchField`, with a `placeholder` and its
scopes as `scopes="from=From|subject=Subject"`. The owner can add scopes in
code instead.

## Topics

**Scopes** · [addScope](#addscope) · [removeAllScopes](#removeallscopes) · [scopeCount](#scopecount) · [scopeName](#scopename)
**Tokens** · [tokenCount](#tokencount) · [tokenScope](#tokenscope) · [tokenValue](#tokenvalue) · [tokenLabel](#tokenlabel) · [addToken](#addtoken) · [removeTokenAt](#removetokenat) · [selectedToken](#selectedtoken)
**Text** · [freeText](#freetext) · [setFreeText](#setfreetext) · [textField](#textfield) · [setPlaceholder](#setplaceholder)
**The query** · [queryString](#querystring) · [setQueryString](#setquerystring) · [clear](#clear) · [isEmpty](#isempty)
**Suggestions** · [suggestionsShown](#suggestionsshown) · [suggestionCount](#suggestioncount) · [suggestionLabel](#suggestionlabel) · [highlightedSuggestion](#highlightedsuggestion) · [chooseSuggestion](#choosesuggestion)
**Reporting** · [setOnChange](#setonchange) · [setOnSubmit](#setonsubmit) · [setDelegate](#setdelegate)

### addScope

```c
void addScope(u8* ident, u8* name)
```

A scope the user can search in: the app's id for it, and its name.

### removeAllScopes

```c
void removeAllScopes(void)
```

### scopeCount

```c
i32 scopeCount(void)
```

### scopeName

```c
u8* scopeName(u8* ident)
```

A scope's name for its id, or the id itself when there is no such scope.

### tokenCount

```c
i32 tokenCount(void)
```

### tokenScope

```c
u8* tokenScope(i32 i)
```

The id of token `i`'s scope.

### tokenValue

```c
u8* tokenValue(i32 i)
```

### tokenLabel

```c
u8* tokenLabel(i32 i)
```

What token `i`'s chip shows and a screen reader says: "Name: value". The text
lasts until the next call.

### addToken

```c
void addToken(u8* scope, u8* value)
```

### removeTokenAt

```c
void removeTokenAt(i32 i)
```

### selectedToken

```c
i32 selectedToken(void)
```

The token Backspace or a press selected, or -1.

### freeText

```c
u8* freeText(void)
```

What is typed and not a token.

### setFreeText

```c
void setFreeText(u8* s)
```

### textField

```c
UXTextField* textField(void)
```

The field the typing goes into.

### setPlaceholder

```c
void setPlaceholder(u8* s)
```

### queryString

```c
u8* queryString(void)
```

The query as a string, for storage. The text lasts until the next call.

### setQueryString

```c
bool setQueryString(u8* s)
```

Puts a stored query back: its tokens and text. Returns `false`, leaving the
field as it was, when `s` is not one.

### clear

```c
void clear(void)
```

Takes off every token and the text, and closes the list.

### isEmpty

```c
bool isEmpty(void)
```

### suggestionsShown

```c
bool suggestionsShown(void)
```

### suggestionCount

```c
i32 suggestionCount(void)
```

### suggestionLabel

```c
u8* suggestionLabel(i32 k)
```

Line `k` as the list shows it. The text lasts until the next call.

### highlightedSuggestion

```c
i32 highlightedSuggestion(void)
```

The lit line, or -1.

### chooseSuggestion

```c
void chooseSuggestion(i32 k)
```

Takes line `k`, as Return or a press does: its token, or the query it puts back.

### setOnChange

```c
void setOnChange(callback c void(UXSearchField* sender))
```

### setOnSubmit

```c
void setOnSubmit(callback c void(UXSearchField* sender))
```

### setDelegate

```c
void setDelegate(UXSearchFieldDelegate* d)
```

## UXSearchSuggestion

One line of the list.

```c
static UXSearchSuggestion* token(u8* scope, u8* value, u8* label)
static UXSearchSuggestion* query(u8* queryString, u8* label)
```

`token` makes a token for `scope` and `value` when taken. `query` puts a stored
query back whole, such as a recent search. A nil `label` shows "Name: value"
for a token, and the query string for a query.

---
title: UXAuthSession
description: "Signing in through the system browser (OAuth 2.0 for native apps): the provider's page in the user's own browser, the redirect handed back."
---

`UXAuthSession` signs the user in through the system browser, as
[RFC 8252](https://www.rfc-editor.org/rfc/rfc8252) asks of native apps. The
provider's authorisation page opens in the browser the user already trusts, with
their saved passwords and passkeys. When the browser comes back to the app's
callback scheme, the app gets the redirect URL carrying the code. The app never
sees the password, and the page is not a web view the app could read.

```c
#import "UXAuthSession.xc"
```

```c
void signedIn(UXAuthSession* s)
    {
    if (s.status() != UX_AUTH_OK)
        return;                              // cancelled, or not available here
    String* code = s.queryValue((u8*)"code"); // check s.queryValue("state") first
    exchange(code);                           // POST to the token endpoint, with the PKCE verifier
    }
...
UXAuthSession.start(window, authURL, (u8*)"com.example.mail", false, &self.signedIn);
```

| Backend | The sign-in |
|---|---|
| macOS, iOS | `ASWebAuthenticationSession`: a system sheet over the window, then the browser |
| Windows, Linux, Android, the web | not yet: `status()` is `UX_AUTH_UNAVAILABLE` |

### start

```c
static UXAuthSession* start(UXWindow* w, u8* url, u8* callbackScheme, bool ephemeral,
                            callback c void(UXAuthSession* s))
```

Opens `url`, the provider's authorisation request with your client id, redirect
URI, PKCE challenge and state, in the system browser over window `w`. `c` is
called when the browser comes back to `callbackScheme`, the scheme of your
redirect URI (for example `com.example.mail`), or when the sign-in ends any
other way. With `ephemeral`, no cookies are shared with the user's browser, so
each sign-in starts afresh.

The session keeps itself alive until it ends, so you need not hold it. One
sign-in runs at a time; a second started meanwhile ends at once with
`UX_AUTH_UNAVAILABLE`.

### status / callbackURL / queryValue

```c
i32     status(void)
String* callbackURL(void)
String* queryValue(u8* name)
```

`status` is `UX_AUTH_PENDING` until the sign-in ends, then one of:

| Status | Meaning |
|---|---|
| `UX_AUTH_OK` | the browser came back; `callbackURL` has the redirect |
| `UX_AUTH_CANCELLED` | the user closed the sheet or the browser, or the app cancelled |
| `UX_AUTH_UNAVAILABLE` | there is no system-browser sign-in here, or another is running |
| `UX_AUTH_FAILED` | the system could not run it |

`queryValue` reads a parameter of the callback URL's query (`code`, `state`,
`error`), percent-decoded, with `+` as a space. It is `0` when the parameter is
absent.

### cancel

```c
void cancel(void)
```

Gives up on a sign-in that is still running. The sheet closes, and `status` is
`UX_AUTH_CANCELLED`.

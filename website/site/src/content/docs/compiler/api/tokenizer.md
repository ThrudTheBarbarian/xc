---
title: Tokenizer
description: "Byte-level BPE tokenizers loaded from Hugging Face tokenizer.json files: text to token ids as a tensor<i32, 1> and back, with the ids the tokenizers package gives."
---

`Tokenizer` turns text into the token ids a language model reads, and ids back
into text. It loads the `tokenizer.json` file that comes with a model on
Hugging Face, and gives the same ids as the Hugging Face `tokenizers` package
for the same file and text. The ids are a
[`tensor<i32, 1>`](/compiler/language/tensors/), which an embedding lookup
takes as it is.

```c
#import "Tokenizer.xc"     // not in the Foundation umbrella: import it by name
```

## Overview

```c
try
    {
    Tokenizer* tok = Tokenizer.load("Qwen3.8-27B/tokenizer.json");
    tensor<i32, 1> ids = tok.encode(String.withCString("Hello, world!"));
    for (u64 i = 0; i < ids.count; i++)
        Stdio.printf("%d ", ids[i]);              // 9419 11 1814 0
    String* text = tok.decode(ids);               // "Hello, world!"
    Stdio.printf("\n%s, end of text %lld\n", text.cString(), tok.eosId());
    }
catch (TokenizerError err)
    {
    Stdio.printf("%s\n", err.message().cString());
    }
```

A tokenizer is a BPE model (a vocabulary and a list of merges), the added
tokens (such as `<|im_start|>`), and the steps around the model: a normaliser,
a pre-tokenizer and a decoder. `load` reads all of them from the file.

:::note[Availability]
Every target with tensors (all but xt6502).
:::

## Topics

**Loading** · [load](#load) · [withJSON](#withjson) · [What a file may hold](#what-a-file-may-hold)

**Encoding and decoding** · [encode](#encode) · [decode](#decode) · [setEncodeSpecialTokens](#setencodespecialtokens) · [How a text is encoded](#how-a-text-is-encoded)

**Tokens** · [tokenToId, idToToken](#tokentoid-idtotoken) · [bosId, eosId, padId, unkId](#bosid-eosid-padid-unkid) · [isSpecial](#isspecial) · [vocabSize, mergeCount, addedTokenCount](#vocabsize-mergecount-addedtokencount)

**The steps on their own** · [normalize](#normalize) · [preTokenize](#pretokenize)

**Errors** · [TokenizerError](#tokenizererror)

---

## Loading

### load
```c
static Tokenizer* load(String* path) throws
static Tokenizer* load(u8* path) throws
```
The tokenizer in the `tokenizer.json` file at `path`. When a
`tokenizer_config.json` is in the same directory, its `bos_token`,
`eos_token`, `pad_token` and `unk_token` give [bosId](#bosid-eosid-padid-unkid)
and the others. Throws a [`TokenizerError`](#tokenizererror) for a file that
cannot be read, is not valid JSON, or uses something `Tokenizer` does not
implement.

A tokenizer with a vocabulary of 248,044 tokens and 247,587 merges (12.8 MB
of JSON) loads in 140 ms on an M4 Max.

### withJSON
```c
static Tokenizer* withJSON(String* json) throws
static Tokenizer* withJSON(String* json, String* config) throws
```
The tokenizer whose `tokenizer.json` text is `json`, and, in the second form,
the special tokens of the `tokenizer_config.json` text `config`.

### What a file may hold

| Part | Read |
|---|---|
| `model` | `BPE`, with `unk_token`, `continuing_subword_prefix`, `end_of_word_suffix`, `fuse_unk`, `byte_fallback` and `ignore_merges`; merges as `"a b"` strings or `["a", "b"]` pairs |
| `added_tokens` | special or not, with `lstrip`, `rstrip`, `single_word` and `normalized` |
| `normalizer` | `null`, `NFC`, or a `Sequence` of those |
| `pre_tokenizer` | `null`, `Split`, `ByteLevel`, or a `Sequence` of those with `ByteLevel` last |
| `post_processor` | `null`, `ByteLevel`, or `TemplateProcessing` whose single template is the one sequence `A` with no special tokens (none adds tokens) |
| `decoder` | `null` or `ByteLevel` |

A `Split` takes a literal `String` pattern, the `Regex` of the Qwen 3.5 and
later tokenizers:

```
(?i:'s|'t|'re|'ve|'m|'ll|'d)|[^\r\n\p{L}\p{N}]?[\p{L}\p{M}]+|\p{N}| ?[^\s\p{L}\p{M}\p{N}]+[\r\n]*|\s*[\r\n]+|\s+(?!\S)|\s+
```

or the o200k expression of the gpt-oss and GPT-4o tokenizers:

```
[^\r\n\p{L}\p{N}]?[\p{Lu}\p{Lt}\p{Lm}\p{Lo}\p{M}]*[\p{Ll}\p{Lm}\p{Lo}\p{M}]+(?i:'s|'t|'re|'ve|'m|'ll|'d)?|[^\r\n\p{L}\p{N}]?[\p{Lu}\p{Lt}\p{Lm}\p{Lo}\p{M}]+[\p{Ll}\p{Lm}\p{Lo}\p{M}]*(?i:'s|'t|'re|'ve|'m|'ll|'d)?|\p{N}{1,3}| ?[^\s\p{L}\p{N}]+[\r\n/]*|\s*[\r\n]+|\s+(?!\S)|\s+
```

with any `behavior` (`Removed`, `Isolated`, `MergedWithPrevious`,
`MergedWithNext`, `Contiguous`) and `invert`. `ByteLevel` takes
`add_prefix_space` and `use_regex`. With `use_regex` `true` (the GPT-2,
GPT-NeoX, Pythia and OLMoE layout) it first splits the text by the GPT-2
expression:

```
's|'t|'re|'ve|'m|'ll|'d| ?\p{L}+| ?\p{N}+| ?[^\s\p{L}\p{N}]+|\s+(?!\S)|\s+
```

and then maps each piece's bytes. With `add_prefix_space`, a space is put
before the text and split with it.

Anything else (another model, normaliser, pattern or decoder, BPE dropout)
is refused with a message that names it, rather than encoded differently.
`truncation` and `padding` are not used.

---

## Encoding and decoding

### encode
```c
tensor<i32, 1> encode(String* text)
tensor<i32, 1> encode(String* text, bool addSpecialTokens)
```
The ids of `text`. `addSpecialTokens` asks the post-processor to add its
tokens; the post-processors `Tokenizer` reads add none, so both forms give the
same ids. A text that is not valid UTF-8 is read with each bad byte as
U+FFFD.

### decode
```c
String* decode(tensor<i32, 1> ids)
String* decode(tensor<i32, 1> ids, bool skipSpecialTokens)
```
The text of `ids`. With a `ByteLevel` decoder, each token maps back to bytes
through the byte-level alphabet (a token with a character outside it, such as
most added tokens, gives its own UTF-8), and the bytes are read as UTF-8 with
each invalid sequence as U+FFFD. With no decoder the tokens are joined by
spaces. An id that no token has is left out. With `skipSpecialTokens`,
special added tokens are left out too: the `tokenizers` package's own
`decode` does that by default.

For a text the package decodes back to itself, `decode(encode(text))` gives
the text. One it does not is a text NFC changes, such as `e` followed by a
combining acute accent, which comes back as `é`.

### setEncodeSpecialTokens
```c
void setEncodeSpecialTokens(bool on)
bool encodeSpecialTokens(void)
```
With `on`, `encode` reads special added tokens in the text as plain text, as
the package's `encode_special_tokens` does. Added tokens that are not special
are still found.

### How a text is encoded

As the `tokenizers` package does it:

1. **Added tokens** whose `normalized` is false are found in the raw text,
   leftmost first and the longest at a position, and become their ids. A
   `single_word` token is skipped where a word character (a letter or other
   Unicode `Alphabetic` character, a mark, a decimal digit, a connector such
   as `_`, or a joiner) touches it; `lstrip` and `rstrip` take the white space
   before or after it into the match.
2. **NFC.** Each piece between them is normalised, then searched for the
   added tokens whose `normalized` is true, in their normalised form.
3. **Pre-tokenizer.** The `Split` step cuts what is left into pieces; a
   `ByteLevel` with `use_regex` splits by the GPT-2 expression first;
   `ByteLevel` maps each piece's bytes to the 256 characters of GPT-2's
   byte-level alphabet (a space is `Ġ`).
4. **BPE.** Each piece starts as one symbol per character and is merged,
   pair by pair: the pair with the lowest rank in `merges` first, and the
   leftmost of equal ranks. Pieces of up to 24 bytes are cached.

The Qwen expression is followed by a scanner that gives the same pieces as
the package's regular expression engine for every text: letters and marks
with at most one other character before them, single digits, runs of
punctuation with any line breaks after them, white space up to its last line
break, and a contraction (`'s`, `'t`, `'re`, `'ve`, `'m`, `'ll`, `'d`, in
either case).

The GPT-2 expression is followed by its own scanner: a contraction in lower
case only; letters, numbers, or other characters (marks among them) with at
most one ASCII space before them; white space all but its last character,
unless it ends the text. Only an ASCII space joins the run after it, so a
run of spaces leaves its last space to the next piece.

The o200k expression has its own scanner too: letters and marks after at
most one character that is not a line break, letter or number — a run of
upper-case letters (and caseless ones, and marks) then a run of lower-case
letters (and caseless ones, and marks), or the upper run alone — with a
contraction (either case) after them; one to three numbers; other characters
(marks among them) after at most one ASCII space, then any line breaks and
slashes; and white space as in the Qwen expression.

Letters, marks, numbers, white space and word characters follow Unicode 16.0,
and NFC follows Unicode 9.0, as the package's regular expressions and its
normaliser do.

On an M4 Max, one thread encodes about 60 MB of English text or source code
a second, and 25 MB of Chinese.

---

## Tokens

### tokenToId, idToToken
```c
i64 tokenToId(String* token)
String* idToToken(i64 id)
```
The id of a token, written as the vocabulary writes it (`"Ġworld"`, with the
byte-level alphabet's `Ġ` for a space), or the content of an added token; -1
when there is none. `idToToken` gives the token of an id, or null.

### bosId, eosId, padId, unkId
```c
i64 bosId(void)
i64 eosId(void)
i64 padId(void)
i64 unkId(void)
```
The ids of the tokens `tokenizer_config.json` names, or -1 when it names none
or there is no such file. `unkId` falls back to the model's `unk_token`.

### isSpecial
```c
bool isSpecial(i64 id)
```
Whether `id` is a special added token's.

### vocabSize, mergeCount, addedTokenCount
```c
u32 vocabSize(void)
u32 mergeCount(void)
u32 addedTokenCount(void)
```
One more than the largest id (vocabulary and added tokens), the number of
merges, and the number of added tokens.

---

## The steps on their own

### normalize
```c
String* normalize(String* text)
```
The text after the normaliser: its NFC form, or the text itself when the
tokenizer has no normaliser.

### preTokenize
```c
Array* preTokenize(String* text)
```
The pieces the pre-tokenizer makes of the normalised text, as `String`s
written in the byte-level alphabet when the pre-tokenizer ends with
`ByteLevel`, as the package's `pre_tokenize_str` shows them. Added tokens are
not looked for.

---

## Errors

### TokenizerError
```c
class TokenizerError <Error>
```
What `load` and `withJSON` throw. The message names the file and what is
wrong:

```
tokenizer: model/tokenizer.json: not valid JSON at byte 1024: a string was expected
tokenizer: model/tokenizer.json: the normalizer 'Lowercase' is not supported
tokenizer: model/tokenizer.json: merge 17: 'q' is not in the vocabulary
```

A `Tokenizer` keeps working buffers and its cache in the object, so use each
one from one thread at a time.

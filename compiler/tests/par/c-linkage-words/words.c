/* c-linkage-words/words.c: string literals holding the words the C path
   takes out of a global's or a definition's linkage ("internal", "private",
   "linkonce_odr", ", comdat"), in globals and functions that themselves
   have that linkage. Only the linkage loses them (#1091; SQLite's
   "reserved for internal use" broke clang's half). */
#include <stdio.h>

static const char *words[] = {
    "reserved for internal use: %s",
    "a private matter",
    "linkonce_odr in a string",
    "one, comdat two",
    " internal  private  linkonce_odr , comdat ",
};

static const char tail[] = "x internal y private z";

static int count(const char *s)
{
    int n = 0;
    while (s[n])
        n++;
    return n;
}

static const char *pick(int k)
{
    return k ? "kept internal text" : "other";
}

int main(void)
{
    int total = 0;
    for (int i = 0; i < 5; i++)
        {
        printf("%d [%s]\n", count(words[i]), words[i]);
        total += count(words[i]);
        }
    printf("%d [%s]\n", count(tail), tail);
    printf("%s, %d\n", pick(1), total);
    return 0;
}

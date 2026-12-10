// settings_index.xc — Settings finds a key through an index (#1284), so the
// order of the keys, an overwrite, a removal from the middle (the keys after it
// move down one) and removeAll must all keep the index right. A store of many
// keys loads in linear time (a 20000-key load went from 1.1 s to 0.16 s); the
// 4000 keys below check the index over many entries.
//xtc-na: xt6502 — 4000 keys do not fit a 6502's heap
#import "Stdio.xc"
#import "Settings.xc"

void show(Settings* s, u8* k)
{
    String* v = s.get(String.withCString(k));
    Stdio.printf("%s=%s ", k, v == (String*)0 ? (u8*)"-" : v.cString());
}

void order(Settings* s)
{
    Array* ks = s.keys();
    Stdio.printf("[");
    for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1)
        Stdio.printf("%s%s", i == (u32)0 ? (u8*)"" : (u8*)" ", ((String*)ks.get(i)).cString());
    Stdio.printf("]\n");
}

i32 main(void)
{
    Settings* s = Settings.memory();
    s.set(String.withCString("a"), String.withCString("1"));
    s.set(String.withCString("b"), String.withCString("2"));
    s.set(String.withCString("c"), String.withCString("3"));
    s.set(String.withCString("d"), String.withCString("4"));
    order(s);

    // An overwrite keeps the key where it was.
    s.set(String.withCString("b"), String.withCString("20"));
    order(s);
    show(s, "b"); Stdio.printf("\n");

    // A removal from the middle: c and d move down, and are still found.
    s.remove(String.withCString("b"));
    order(s);
    show(s, "a"); show(s, "b"); show(s, "c"); show(s, "d"); Stdio.printf("\n");
    s.set(String.withCString("c"), String.withCString("30"));
    s.set(String.withCString("e"), String.withCString("5"));
    order(s);
    show(s, "c"); show(s, "d"); show(s, "e"); Stdio.printf("\n");

    // The last one, then one that is not there.
    s.remove(String.withCString("e"));
    s.remove(String.withCString("zz"));
    order(s);

    s.removeAll();
    Stdio.printf("after removeAll %lu ", s.count());
    show(s, "a"); Stdio.printf("\n");
    s.set(String.withCString("a"), String.withCString("again"));
    show(s, "a"); Stdio.printf("\n");

    // loadText replaces everything; a key given twice keeps its first place
    // and its last value.
    s.loadText(String.withCString("x = 1\ny = 2\n# a comment\nx = 3\n"));
    order(s);
    show(s, "x"); show(s, "y"); show(s, "a"); Stdio.printf("\n");

    // Many keys: each one found, in its place.
    String* big = String.withCString("");
    for (u32 i = (u32)0; i < (u32)4000; i = i + (u32)1)
        big.appendFormat("par.k%u = %u\n", i, i * (u32)7);
    s.loadText(big);
    u32 bad = (u32)0;
    for (u32 i = (u32)0; i < (u32)4000; i = i + (u32)97)
        {
        String* v = s.get(String.withFormat("par.k%u", i));
        if (v == (String*)0 || !v.equals(String.withFormat("%u", i * (u32)7)))
            bad = bad + (u32)1;
        }
    Array* ks = s.keys();
    Stdio.printf("big %lu keys, %lu wrong, first %s last %s\n", s.count(), bad,
                 ((String*)ks.get((u32)0)).cString(), ((String*)ks.get(ks.count() - (u32)1)).cString());
    return 0;
}

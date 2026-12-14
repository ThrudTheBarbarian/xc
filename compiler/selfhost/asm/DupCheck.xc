// DupCheck.xc — two objects defining one name from different sources (#663).
//
// Every in-house linker keeps the FIRST definition of a name two inputs
// define. That is right for the copies every `-c` object and split build
// carries (the standard library compiled into each module): they come from
// the same source. It is wrong when two modules each wrote a definition of
// their own: the program would silently run the first wherever the second
// was meant. The bytes cannot tell the two apart — each module compiles a
// library function with its own context — so each object records where its
// definitions came from (`<object>.xtc.origins`, sema/Origins.xc), and a link
// refuses a name two named objects define from different origins, naming the
// symbol, both objects and both origins. An object without the table (a C or
// foreign object) and an archive member keep first-wins.

#import "Foundation.xc"
#import "Files.xc"
#import <ElfObject> // ElfSymDef / ElfReloc: the ELF and COFF objects' shape

class DupCheck
    {
    // The origins table beside an object, or null when it has none.
    static Map* originsFor(String* objPath)
        {
        if (objPath == (String*)0)
            return (Map*)0;
        String* base = objPath;
        u32 dot = String.notFound();
        for (u32 i = (u32)0; i < objPath.byteLength(); i = i + (u32)1)
            {
            u8 c = objPath.byteAt(i);
            if (c == (u8)'.')
                dot = i;
            else if (c == (u8)'/')
                dot = String.notFound();
            }
        if (dot != String.notFound())
            base = objPath.substringBytes((u32)0, dot);
        String* p = String.withString(base);
        p.appendCString(".xtc.origins");
        if (!Files.exists(p))
            return (Map*)0;
        String* t = Files.readText(p);
        if (t == (String*)0)
            return (Map*)0;
        Map* m = new Map();
        Array* lines = t.splitOnByte((u8)'\n');
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1)
            {
            String* l = (String*)lines.get(i);
            u32 tab = l.byteIndexOf(String.withCString("\t"));
            if (tab == String.notFound())
                continue;
            m.set((Hashable*)l.substringBytes((u32)0, tab), (Object*)l.substringFromByte(tab + (u32)1));
            }
        return m;
        }

    // A symbol's origin; Mach-O names carry one leading underscore the table
    // does not.
    static String* originOf(Map* origins, String* sym, bool machO)
        {
        if (origins == (Map*)0 || sym == (String*)0)
            return (String*)0;
        String* k = sym;
        if (machO && k.hasPrefix(String.withCString("_")))
            k = k.substringFromByte((u32)1);
        return (String*)origins.get((Hashable*)k);
        }

    // The refusal, worded the same by every linker (each adds its own prefix).
    static String* message(String* name, String* first, String* firstOrigin,
                           String* second, String* secondOrigin)
        {
        String* e = String.withCString("'");
        e.append(name);
        e.appendCString("' is defined in both '");
        e.append(first);
        e.appendCString("' (");
        e.append(firstOrigin);
        e.appendCString(") and '");
        e.append(second);
        e.appendCString("' (");
        e.append(secondOrigin);
        e.appendCString("), from different sources. A name may be defined in several "
                        "objects only when every copy comes from the same source; rename one, "
                        "or keep one definition and declare it in the other module");
        return e;
        }

    // A class's method tables: its vtable, its interface table and each
    // protocol's itab. Two objects may each carry a library class (#663),
    // the first copy standing; that is sound only when the copies are the
    // same, which these checks make sure of (#1559).
    static bool isClassTable(String* nm)
        {
        return nm.hasSuffix(String.withCString("$vtbl")) || nm.hasSuffix(String.withCString("$itbl"))
               || nm.hasSuffix(String.withCString("$itab"));
        }

    // Where a definition at `start` of a blob ends: the next definition in
    // that blob after it (`starts`, of Number), or the blob's end.
    static u32 endOf(u32 start, Array* starts, u32 blobLen)
        {
        u32 end = blobLen;
        for (u32 i = (u32)0; i < starts.count(); i = i + (u32)1)
            {
            u32 o = ((Number*)starts.get(i)).asU32();
            if (o > start && o < end)
                end = o;
            }
        return end;
        }

    // A table at [start, end) of a blob, as what a link must keep the same:
    // "<offset>=<target>" for each relocation in it (`offs`
    // of Number, `targets` of String, in any order), in offset order.
    static Array* slots(u32 start, u32 end, Array* offs, Array* targets)
        {
        Array* picked = new Array();
        for (u32 i = (u32)0; i < offs.count(); i = i + (u32)1)
            {
            u32 o = ((Number*)offs.get(i)).asU32();
            if (o < start || o >= end)
                continue;
            // insertion by offset
            u32 at = picked.count();
            while (at > (u32)0 && ((Number*)((Array*)picked.get(at - (u32)1)).get((u32)0)).asU32() > o)
                at = at - (u32)1;
            Array* pair = new Array();
            pair.add((Object*)Number.withU32(o));
            pair.add(targets.get(i));
            picked.insert(at, (Object*)pair);
            }
        // Not the size: where a table ends is the next definition's start,
        // which takes in the alignment padding after it.
        Array* out = new Array();
        for (u32 i = (u32)0; i < picked.count(); i = i + (u32)1)
            {
            Array* pair = (Array*)picked.get(i);
            out.add((Object*)String.withFormat("%u=%s", ((Number*)pair.get((u32)0)).asU32() - start,
                                               ((String*)pair.get((u32)1)).cString()));
            }
        return out;
        }

    // The error when the copy of a class table a link keeps and the one it
    // drops differ (#1559), or null when they are the same. Each object
    // built its copy for what it uses (one pruned, numbered or laid out
    // otherwise), so code from the dropped one would call through the kept
    // one's slots: #1555, where a par block called Log.warning.
    static String* tableMismatch(String* nm, Array* kept, String* keptObj, Array* dropped, String* droppedObj)
        {
        bool same = kept.count() == dropped.count();
        String* diff = (String*)0;
        for (u32 i = (u32)0; i < kept.count() && i < dropped.count(); i = i + (u32)1)
            if (!((String*)kept.get(i)).equals((String*)dropped.get(i)))
                {
                same = false;
                if (diff == (String*)0)
                    diff = String.withFormat("%s against %s", ((String*)kept.get(i)).cString(),
                                             ((String*)dropped.get(i)).cString());
                }
        if (same)
            return (String*)0;
        if (diff == (String*)0)
            diff = String.withFormat("%u slots against %u", kept.count(), dropped.count());
        String* e = String.withCString("the class table '");
        e.append(nm);
        e.appendCString("' differs between '");
        e.append(keptObj);
        e.appendCString("' and '");
        e.append(droppedObj);
        e.appendCString("' (");
        e.append(diff);
        e.appendCString("): the objects were built with different options or by different compilers, and code "
                        "from one would call through the other's slots; build them alike, or in one xcc command");
        return e;
        }

    // A data relocation's target as a table slot holds it: a global by name
    // (and addend), a local only as such, since local labels and section
    // offsets differ between two objects whose tables are the same.
    static String* slotTarget(String* name, bool ext, i64 addend)
        {
        if (ext)
            return addend == (i64)0 ? name : String.withFormat("%s@%ld", name.cString(), addend);
        if (name.byteLength() > (u32)0 && !name.hasPrefix(String.withCString(".")) && !name.hasPrefix(String.withCString("L")))
            return String.withCString("local ").appending(name);
        return String.withCString("local");
        }

    // An ELF or COFF object's data definition `si` as table slots, or null
    // when it is not in data.
    static Array* elfSlots(Array* sdefs, Array* drel, u32 si, u32 dataLen)
        {
        ElfSymDef* sd = (ElfSymDef*)sdefs.get(si);
        if (sd.where() != (u32)2)
            return (Array*)0;
        Array* starts = new Array();
        for (u32 i = (u32)0; i < sdefs.count(); i = i + (u32)1)
            {
            ElfSymDef* d = (ElfSymDef*)sdefs.get(i);
            if (d.where() == (u32)2 && d.name().byteLength() > (u32)0)
                starts.add((Object*)Number.withU32(d.off()));
            }
        Array* offs = new Array();
        Array* targets = new Array();
        for (u32 k = (u32)0; k < drel.count(); k = k + (u32)1)
            {
            ElfReloc* r = (ElfReloc*)drel.get(k);
            offs.add((Object*)Number.withU32(r.off()));
            ElfSymDef* t = r.sym() < sdefs.count() ? (ElfSymDef*)sdefs.get(r.sym()) : (ElfSymDef*)0;
            targets.add((Object*)(t == (ElfSymDef*)0 ? String.withCString("local")
                                                     : DupCheck.slotTarget(t.name(), t.ext() || t.where() == (u32)0, r.addend())));
            }
        return DupCheck.slots(sd.off(), DupCheck.endOf(sd.off(), starts, dataLen), offs, targets);
        }

    // A class table's copy from object `obj` (#1559): the first is kept in
    // `firsts` (name -> [object, slots]); a later one must match it. The
    // error when it does not, else null.
    static String* checkTable(Map* firsts, String* nm, String* obj, Array* slots)
        {
        if (slots == (Array*)0)
            return (String*)0;
        Array* f = (Array*)firsts.get((Hashable*)nm);
        if (f == (Array*)0)
            {
            Array* fa = new Array();
            fa.add((Object*)obj);
            fa.add((Object*)slots);
            firsts.set((Hashable*)nm, (Object*)fa);
            return (String*)0;
            }
        return DupCheck.tableMismatch(nm, (Array*)f.get((u32)1), (String*)f.get((u32)0), slots, obj);
        }
    }

// test_submenu.xc — submenus in the menu model (UXMenu.addSubmenu), headless: the flattened list the
// backends are given (a submenu's entries in line, closed by an end mark), the encoding with and
// without submenus at the same ordinals, the pop-up flags, a submenu with nothing enabled encoded
// disabled, copied titles, itemNamed reaching nested items' action names, and a pick by ordinal firing only an item.
#import <Stdio.xc>
#import "UXMenu.xc"

i32 gFails;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
bool same(u8* a, u8* b)
    {
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
    }
i32 gFired;
class Ctl : Object
    {
    void fired(UXMenuItem* s)
        {
        gFired = gFired + (i32)1;
        }
    }
// the flat list as one string: each entry encoded, joined with "|", control bytes shown as ^n
u8 gOut[512];
u8* joined(UXMenu* m, bool nested)
    {
    Array<UXMenuItem>* f = m.flatten();
    i32 at = (i32)0;
    for (u32 i = (u32)0; i < f.count(); i = i + (u32)1)
        {
        UXMenuItem* it = (UXMenuItem* ?)f.get(i);
        u8* e = nested ? it.encoded() : it.encodedFlat();
        if (i > (u32)0)
            {
            gOut[at] = (u8)'|';
            at = at + (i32)1;
            }
        for (i32 k = (i32)0; e[k] != (u8)0 && at < (i32)500; k = k + (i32)1)
            {
            if (e[k] < (u8)32)
                {
                gOut[at] = (u8)'^';
                gOut[at + (i32)1] = (u8)'0' + e[k];
                at = at + (i32)2;
                }
            else
                {
                gOut[at] = e[k];
                at = at + (i32)1;
                }
            }
        }
    gOut[at] = (u8)0;
    return &gOut[0];
    }
void main(void)
    {
    Ctl* c = new Ctl();
    u8 name[16];
    name[0] = (u8)'S';
    name[1] = (u8)'n';
    name[2] = (u8)'o';
    name[3] = (u8)0;
    UXMenu* message = new UXMenu();
    message.addItem((u8*)"Mark Read", &c.fired);
    UXMenu* snooze = message.addSubmenu(&name[0]);
    name[0] = (u8)'X';
    snooze.addItem((u8*)"Later", &c.fired);
    UXMenuItem* weekend = snooze.addItem((u8*)"Weekend", &c.fired);
    weekend.enabled = false;
    UXMenu* more = snooze.addSubmenu((u8*)"More");
    UXMenuItem* custom = more.addItem((u8*)"Custom", &c.fired);
    custom.setName((u8*)"snoozeCustom");
    UXMenu* remind = message.addSubmenu((u8*)"Remind");
    UXMenuItem* days = remind.addItem((u8*)"Days", &c.fired);
    days.enabled = false;
    message.addItem((u8*)"Archive", &c.fired);
    message.flatten(); // what install and popUp do: the ordinals index this

    ck(same(snooze.title, (u8*)"Sno") && same(message.flatAt((i32)1).title, (u8*)"Sno"), (u8*)"addSubmenu copies its title (the menu's and its item's)");
    ck(message.flatAt((i32)1).submenu() == snooze, (u8*)"the item's submenu() is the menu addSubmenu gave");
    ck(same(joined(message, true), (u8*)"Mark Read|^3Sno|Later|^2Weekend|^3More|Custom|^4|^4|^3^2Remind|^2Days|^4|Archive"),
       (u8*)"flattened with submenus: entries in line, end marks, Remind (nothing enabled) disabled");
    Stdio.printf("    (%s)\n", joined(message, true));
    ck(same(joined(message, false), (u8*)"Mark Read|^2Sno|Later|^2Weekend|^2More|Custom|-|-|^2Remind|^2Days|-|Archive"),
       (u8*)"...and without: disabled headers and separators at the same ordinals");
    Stdio.printf("    (%s)\n", joined(message, false));
    ck(message.flatIndexOf(custom) == (i32)5 && message.flatIndexOf(days) == (i32)9 && message.flatAt((i32)11).title[0] == (u8)'A',
       (u8*)"flatIndexOf and flatAt agree (Custom 5, Days 9, Archive 11)");
    ck(message.itemNamed((u8*)"snoozeCustom") == custom, (u8*)"itemNamed finds an action name two levels down");
    ck(UXMenu.popFlags(message.flatAt((i32)1), true) == (i32)4 && UXMenu.popFlags(message.flatAt((i32)8), true) == (i32)6
       && UXMenu.popFlags(message.flatAt((i32)7), true) == (i32)8 && UXMenu.popFlags(message.flatAt((i32)3), true) == (i32)2,
       (u8*)"pop-up flags: 4 opens, 6 a disabled one, 8 ends, 2 a disabled item");
    ck(UXMenu.popFlags(message.flatAt((i32)1), false) == (i32)2 && UXMenu.popFlags(message.flatAt((i32)7), false) == (i32)1,
       (u8*)"...without submenus: 2 a header, 1 a separator");
    days.enabled = true;
    message.flatten();
    ck(same(message.flatAt((i32)8).encoded(), (u8*)"\x03Remind"), (u8*)"Remind is enabled again with one of its items");
    gFired = (i32)0;
    message.picked((i32)5);
    message.picked((i32)1);
    message.picked((i32)3);
    message.picked((i32)6);
    message.picked((i32)11);
    ck(gFired == (i32)2, (u8*)"a pick fires Custom and Archive; a submenu's item, a disabled one and an end mark do not");
    Stdio.printf(gFails == (i32)0 ? "PASS: submenus in the menu model\n" : "FAIL: %d\n", gFails);
    }

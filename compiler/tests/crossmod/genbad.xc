// genbad.xc — a client of iface-generics.sh that gets a library's typed
// collections wrong, as a build from source is told: a String added to the
// library's Array<Item> field, and an element of its Array<String> result
// taken as an Item.
#import "Stdio.xc"
#import <GenLib>

i32 main(void)
    {
    Shelf* sh = new Shelf();
    sh.items.add(String.withCString("x"));
    Item* i = sh.names((Data*)0).get(0);
    return 0;
    }

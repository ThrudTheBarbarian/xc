// A secret given to a Coder encode method other than encodeSecret warns
// (#1605, part 5); encodeSecret and a declassified value do not.
#import "Coder.xc"
class Rec : Object <Codable>
    {
    secret: Data* key;
    secret: u32 pin;
    void encodeWithCoder(Coder* c)
        {
        c.encodeObject((Object*)key, "a");
        c.encodeU32(pin, "b");
        c.encodeSecret(key, "c");
        c.encodeU32(declassify(pin), "d");
        }
    void initWithCoder(Coder* c)
        {
        }
    }
i32 main(void)
    {
    return 0;
    }

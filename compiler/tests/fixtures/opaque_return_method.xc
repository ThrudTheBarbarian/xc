// A method whose return type is a pointer to a class declared only forward
// (`class Missing;`, #1755): both parsers read it as a method; the reference
// used to read it as fields and report every token after it. (Undeclared, the
// name is an unknown type now, where it used to become a pointer.)

class Missing;

class Holder
{
    u32 n;
    Missing* find(u32 d)
        {
        return (Missing*)0;
        }
}

use Stdio;

void main(void)
{
    Holder* h = new Holder();
    h.n = 3;
    printf("%u %u\n", h.n, h.find(1) == (Missing*)0 ? 1 : 0);
}

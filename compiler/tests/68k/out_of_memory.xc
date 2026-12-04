// An allocation the machine has no room for stops the program (#925): a
// message, then Pterm with ENSMEM (-39), seen as exit status 217. Before, the
// allocation returned 0 and the program went on with an object at address 0.
class Block { u8 b[1024]; }
i32 main(void)
{
    Block* big = new Block[10000];   // 10 MB: more than the simulator's 4 MB
    big[9999].b[0] = 1;
    return 0;
}

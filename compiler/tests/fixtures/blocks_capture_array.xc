// blocks_capture_array.xc — #1619. A block captures a local fixed-size array
// by value, as any local: a snapshot of its elements taken when the literal
// runs. Changing the array afterwards does not reach the block, and the block
// reads the elements, not the bytes of the array's address.
#import "Stdio.xc"
#import "Foundation.xc"

i32 main(void)
    {
    i32 one[3]; one[0] = 4; one[1] = 5; one[2] = 6;
    block b3 i32(i32 n) = { return one[0] + one[2] + n; }
    one[0] = 100;
    Stdio.printf("snapshot %d\n", b3(10));
    Stdio.printf("array now %d\n", one[0]);

    for (i32 k = 0; k < 3; k++)
        {
        u8 arr[3]; arr[0] = (u8)(k + 1); arr[1] = (u8)0; arr[2] = (u8)9;
        block b2 u32(u16 n) = { return (u32)arr[0] + (u32)arr[2] + (u32)n; }
        Stdio.printf("loop %u\n", b2(10));
        }

    i64 grid[6];
    for (i32 r = 0; r < 2; r++)
        for (i32 c = 0; c < 3; c++)
            grid[r * 3 + c] = (i64)(r * 10 + c);
    block g i64(i32 r, i32 c) = { return grid[r * 3 + c]; }
    grid[5] = (i64)-1;
    Stdio.printf("grid %ld %ld %ld\n", g(0, 1), g(1, 0), g(1, 2));
    return 0;
    }

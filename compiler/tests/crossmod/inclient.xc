// inclient.xc — a client of libInLib, reached through a symlink (install-name.sh).
#use Stdio
#import <InLib>
i32 main(void)
    {
    printf("answer %u\n", InLib.answer());
    return 0;
    }

// A predefined mx name is tensor storage too.
// xtc: error "block-scaled formats are tensor storage; use tensor<mxfp8, R>"
#import "Stdio.xc"
f32 first(mxfp8 x)
{
    return 0.0;
}
i32 main(void)
{
    return 0;
}

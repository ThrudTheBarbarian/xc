// The tensor cast to and from mx keeps the rank.
// xtc: error "a cast to 'tensor<mxfp4, 2>' keeps the rank"
#import "Stdio.xc"
i32 main(void)
{
    tensor<f32, 1> a = new tensor<f32, 1>(32);
    tensor<mxfp4, 2> q = (tensor<mxfp4, 2>)a;
    return 0;
}

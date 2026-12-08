// qr_make.m -- a QR code made by a generator that is not ours (Core Image's CIQRCodeGenerator), drawn grey
// into a picture for UXQRDecoder's gate: qr_make <text> <level L|M|Q|H> <px a module> <degrees> <out>.
// The picture: a quiet zone round the code, turned by the degrees, written as an 8-byte header (width,
// height, u32 little-endian) then one byte a pixel, 0 black.
#import <Foundation/Foundation.h>
#import <CoreImage/CoreImage.h>
#import <math.h>
int main(int argc, char** argv)
    {
    @autoreleasepool
        {
        if (argc != 6)
            return 2;
        NSData* text = [[NSString stringWithUTF8String:argv[1]] dataUsingEncoding:NSUTF8StringEncoding];
        CIFilter* f = [CIFilter filterWithName:@"CIQRCodeGenerator"];
        [f setValue:text forKey:@"inputMessage"];
        [f setValue:[NSString stringWithUTF8String:argv[2]] forKey:@"inputCorrectionLevel"];
        CIImage* img = f.outputImage; // a module a pixel, with Core Image's own 1-module margin
        int mods = (int)img.extent.size.width;
        CIContext* ctx = [CIContext contextWithOptions:nil];
        CGImageRef cg = [ctx createCGImage:img fromRect:img.extent];
        unsigned char* m = calloc(mods * mods, 1);
        CGColorSpaceRef gs = CGColorSpaceCreateDeviceGray();
        CGContextRef c = CGBitmapContextCreate(m, mods, mods, 8, mods, gs, 0);
        CGContextDrawImage(c, CGRectMake(0, 0, mods, mods), cg);
        double px = atof(argv[3]);
        double a = atof(argv[4]) * M_PI / 180.0;
        int full = mods + 6; // 3 more modules of margin: a 4-module quiet zone in all
        int w = (int)(full * px * 1.45) + 8;
        unsigned char* out = malloc(w * w);
        for (int y = 0; y < w; y++)
            for (int x = 0; x < w; x++)
                {
                double dx = x - w / 2.0, dy = y - w / 2.0;
                double u = (dx * cos(a) + dy * sin(a)) / px + mods / 2.0;
                double v = (-dx * sin(a) + dy * cos(a)) / px + mods / 2.0;
                int mx = (int)floor(u), my = (int)floor(v);
                int dark = mx >= 0 && my >= 0 && mx < mods && my < mods && m[my * mods + mx] < 128;
                out[y * w + x] = dark ? 30 : 230;
                }
        FILE* o = fopen(argv[5], "wb");
        unsigned int hdr[2] = {(unsigned int)w, (unsigned int)w};
        fwrite(hdr, 4, 2, o);
        fwrite(out, 1, w * w, o);
        fclose(o);
        return 0;
        }
    }

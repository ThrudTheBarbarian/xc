// qr_read.m -- for run_qrcode.sh only: decode the QR code in each PNG named, with Core Image's
// detector, and print its message (or "NONE").  A reader that is not ours, to check UXQRCode against.
#import <Foundation/Foundation.h>
#import <CoreImage/CoreImage.h>
int main(int argc, char** argv)
    {
    @autoreleasepool
        {
        CIDetector* d = [CIDetector detectorOfType:CIDetectorTypeQRCode context:nil options:@{CIDetectorAccuracy : CIDetectorAccuracyHigh}];
        for (int i = 1; i < argc; i++)
            {
            CIImage* im = [CIImage imageWithContentsOfURL:[NSURL fileURLWithPath:@(argv[i])]];
            NSArray* fs = im ? [d featuresInImage:im] : @[];
            CIQRCodeFeature* f = fs.count ? fs[0] : nil;
            printf("%s\n", f.messageString ? f.messageString.UTF8String : "NONE");
            }
        }
    return 0;
    }

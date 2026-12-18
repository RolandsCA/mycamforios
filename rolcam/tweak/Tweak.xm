#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>

static NSString *const kImagePath = @"/var/mobile/Library/Preferences/rolcam_image.jpg";
static NSString *const kEnabledPath = @"/var/mobile/Library/Preferences/rolcam_enabled";

static BOOL RolCamEnabled(void) {
    @try {
        NSString *s = [NSString stringWithContentsOfFile:kEnabledPath encoding:NSUTF8StringEncoding error:nil];
        return s.length > 0 && [s hasPrefix:@"1"];
    } @catch (NSException *e) {
        return NO;
    }
}

static UIImage *RolCamImage(void) {
    @try {
        if (!RolCamEnabled()) return nil;
        NSData *data = [NSData dataWithContentsOfFile:kImagePath];
        if (!data.length) return nil;
        return [UIImage imageWithData:data];
    } @catch (NSException *e) {
        return nil;
    }
}

// Spoof the standard iOS camera picker (used by Hoop and many apps):
// pressing the shutter returns the RolCAM picture instead of taking a photo.
%hook UIImagePickerController
- (void)takePicture {
    UIImage *img = RolCamImage();
    if (!img) {
        %orig;
        return;
    }
    id delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(imagePickerController:didFinishPickingMediaWithInfo:)]) {
        NSDictionary *info = @{
            UIImagePickerControllerMediaType: @"public.image",
            UIImagePickerControllerOriginalImage: img,
            UIImagePickerControllerEditedImage: img,
        };
        [delegate imagePickerController:self didFinishPickingMediaWithInfo:info];
        return;
    }
    %orig;
}
%end

%ctor {
    %init;
}

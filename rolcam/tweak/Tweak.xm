#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>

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

static NSData *RolCamImageData(void) {
    @try {
        if (!RolCamEnabled()) return nil;
        NSData *data = [NSData dataWithContentsOfFile:kImagePath];
        return data.length ? data : nil;
    } @catch (NSException *e) {
        return nil;
    }
}

// 1) Standard iOS camera picker (Hoop and many apps):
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

// 2) Custom AVFoundation camera capture (react-native-vision-camera / BeFriend):
// the delegate receives a fake AVCapturePhoto whose fileDataRepresentation is
// our selected image.
%hook AVCapturePhoto
- (NSData *)fileDataRepresentation {
    NSData *fake = RolCamImageData();
    if (fake) return fake;
    return %orig;
}

- (CGImageRef)CGImageRepresentation {
    UIImage *img = RolCamImage();
    if (img && img.CGImage) return CGImageRetain(img.CGImage);
    return %orig;
}
%end

%hook AVCapturePhotoOutput
- (void)capturePhotoWithSettings:(AVCapturePhotoSettings *)settings delegate:(id<AVCapturePhotoCaptureDelegate>)delegate {
    NSData *fakeData = RolCamImageData();
    if (!fakeData || !delegate) {
        %orig;
        return;
    }
    AVCapturePhoto *fake = nil;
    @try {
        // Raw instance without running AVCapturePhoto's unavailable init;
        // fileDataRepresentation is overridden above to return our image.
        fake = (AVCapturePhoto *)class_createInstance([AVCapturePhoto class], 0);
    } @catch (NSException *e) {
        fake = nil;
    }
    if (!fake) {
        %orig;
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            if ([delegate respondsToSelector:@selector(photoOutput:didFinishProcessingPhoto:error:)]) {
                [delegate photoOutput:self didFinishProcessingPhoto:fake error:nil];
            } else if ([delegate respondsToSelector:@selector(captureOutput:didFinishProcessingPhoto:error:)]) {
                [(id)delegate captureOutput:self didFinishProcessingPhoto:fake error:nil];
            }
        } @catch (NSException *e) {
        }
    });
}
%end

%ctor {
    %init;
}

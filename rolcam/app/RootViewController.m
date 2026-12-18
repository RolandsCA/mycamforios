#import "RootViewController.h"

static NSString *const kImagePath = @"/var/mobile/Library/Preferences/rolcam_image.jpg";
static NSString *const kEnabledPath = @"/var/mobile/Library/Preferences/rolcam_enabled";

@interface RootViewController ()
@property (nonatomic, strong) CAGradientLayer *gradient;
@property (nonatomic, strong) UIImageView *preview;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UILabel *previewHint;
@property (nonatomic, strong) UIButton *spoofButton;
@property (nonatomic, strong) UIButton *unspoofButton;
@property (nonatomic, strong) UIButton *galleryButton;
@property (nonatomic, strong) UIImage *selectedImage;
@end

@implementation RootViewController

- (BOOL)prefersStatusBarHidden { return NO; }
- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:0.02 green:0.05 blue:0.12 alpha:1.0];

    self.gradient = [CAGradientLayer layer];
    self.gradient.colors = @[
        (id)[UIColor colorWithRed:0.03 green:0.08 blue:0.18 alpha:1.0].CGColor,
        (id)[UIColor colorWithRed:0.05 green:0.13 blue:0.28 alpha:1.0].CGColor,
        (id)[UIColor colorWithRed:0.02 green:0.04 blue:0.10 alpha:1.0].CGColor
    ];
    self.gradient.startPoint = CGPointMake(0, 0);
    self.gradient.endPoint = CGPointMake(1, 1);
    [self.view.layer insertSublayer:self.gradient atIndex:0];

    UILabel *title = [[UILabel alloc] init];
    title.text = @"RolCAM";
    title.textColor = [UIColor colorWithRed:0.88 green:0.94 blue:1.0 alpha:1.0];
    title.font = [UIFont systemFontOfSize:34 weight:UIFontWeightHeavy];
    title.textAlignment = NSTextAlignmentCenter;
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:title];

    UILabel *subtitle = [[UILabel alloc] init];
    subtitle.text = @"Fake camera for your jailbroken iPhone";
    subtitle.textColor = [UIColor colorWithRed:0.55 green:0.69 blue:0.90 alpha:1.0];
    subtitle.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    subtitle.textAlignment = NSTextAlignmentCenter;
    subtitle.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:subtitle];

    self.preview = [[UIImageView alloc] init];
    self.preview.contentMode = UIViewContentModeScaleAspectFill;
    self.preview.clipsToBounds = YES;
    self.preview.backgroundColor = [UIColor colorWithRed:0.06 green:0.12 blue:0.24 alpha:1.0];
    self.preview.layer.cornerRadius = 22;
    self.preview.layer.borderWidth = 1.5;
    self.preview.layer.borderColor = [UIColor colorWithRed:0.25 green:0.47 blue:0.85 alpha:0.55].CGColor;
    self.preview.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.preview];

    self.previewHint = [[UILabel alloc] init];
    self.previewHint.text = @"No picture selected yet";
    self.previewHint.textColor = [UIColor colorWithRed:0.50 green:0.64 blue:0.86 alpha:0.85];
    self.previewHint.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    self.previewHint.textAlignment = NSTextAlignmentCenter;
    self.previewHint.numberOfLines = 0;
    self.previewHint.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.previewHint];

    self.galleryButton = [self makeButton:@"Open gallery"
                                    color:[UIColor colorWithRed:0.16 green:0.36 blue:0.78 alpha:1.0]
                             textColor:UIColor.whiteColor];
    [self.galleryButton addTarget:self action:@selector(openGallery) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.galleryButton];

    self.statusLabel = [[UILabel alloc] init];
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    self.statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.statusLabel];

    self.spoofButton = [self makeButton:@"Spoof"
                                  color:[UIColor colorWithRed:0.05 green:0.55 blue:0.44 alpha:1.0]
                              textColor:UIColor.whiteColor];
    [self.spoofButton addTarget:self action:@selector(spoofTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.spoofButton];

    self.unspoofButton = [self makeButton:@"Unspoof"
                                    color:[UIColor colorWithRed:0.20 green:0.10 blue:0.16 alpha:0.95]
                                textColor:[UIColor colorWithRed:1.0 green:0.62 blue:0.62 alpha:1.0]];
    self.unspoofButton.layer.borderWidth = 1;
    self.unspoofButton.layer.borderColor = [UIColor colorWithRed:0.75 green:0.22 blue:0.28 alpha:0.8].CGColor;
    [self.unspoofButton addTarget:self action:@selector(unspoofTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.unspoofButton];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [title.topAnchor constraintEqualToAnchor:safe.topAnchor constant:14],
        [title.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20],
        [title.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-20],

        [subtitle.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:2],
        [subtitle.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20],
        [subtitle.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-20],

        [self.preview.topAnchor constraintEqualToAnchor:subtitle.bottomAnchor constant:18],
        [self.preview.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:22],
        [self.preview.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-22],
        [self.preview.heightAnchor constraintEqualToAnchor:self.preview.widthAnchor multiplier:1.15],

        [self.previewHint.centerXAnchor constraintEqualToAnchor:self.preview.centerXAnchor],
        [self.previewHint.centerYAnchor constraintEqualToAnchor:self.preview.centerYAnchor],
        [self.previewHint.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.preview.leadingAnchor constant:18],
        [self.previewHint.trailingAnchor constraintLessThanOrEqualToAnchor:self.preview.trailingAnchor constant:-18],

        [self.galleryButton.topAnchor constraintEqualToAnchor:self.preview.bottomAnchor constant:16],
        [self.galleryButton.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:22],
        [self.galleryButton.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-22],
        [self.galleryButton.heightAnchor constraintEqualToConstant:52],

        [self.statusLabel.topAnchor constraintEqualToAnchor:self.galleryButton.bottomAnchor constant:14],
        [self.statusLabel.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:22],
        [self.statusLabel.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-22],

        [self.unspoofButton.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-18],
        [self.unspoofButton.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:22],
        [self.unspoofButton.heightAnchor constraintEqualToConstant:54],

        [self.spoofButton.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-18],
        [self.spoofButton.leadingAnchor constraintEqualToAnchor:self.unspoofButton.trailingAnchor constant:12],
        [self.spoofButton.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-22],
        [self.spoofButton.widthAnchor constraintEqualToAnchor:self.unspoofButton.widthAnchor],
        [self.spoofButton.heightAnchor constraintEqualToConstant:54],
    ]];

    [self loadSavedState];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    self.gradient.frame = self.view.bounds;
}

- (UIButton *)makeButton:(NSString *)title color:(UIColor *)bg textColor:(UIColor *)fg {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:fg forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightBold];
    b.backgroundColor = bg;
    b.layer.cornerRadius = 16;
    b.layer.masksToBounds = YES;
    b.translatesAutoresizingMaskIntoConstraints = NO;
    return b;
}

- (BOOL)isSpoofEnabled {
    NSString *s = [NSString stringWithContentsOfFile:kEnabledPath encoding:NSUTF8StringEncoding error:nil];
    return s.length > 0 && [s hasPrefix:@"1"];
}

- (void)refreshStateUI {
    BOOL enabled = [self isSpoofEnabled];
    BOOL hasImage = (self.selectedImage != nil);
    if (enabled) {
        self.statusLabel.text = hasImage ? @"● Camera is SPOOFED with your picture" : @"● Spoof enabled (no picture saved)";
        self.statusLabel.textColor = [UIColor colorWithRed:0.25 green:0.90 blue:0.70 alpha:1.0];
    } else {
        self.statusLabel.text = @"○ Camera is normal (not spoofed)";
        self.statusLabel.textColor = [UIColor colorWithRed:0.58 green:0.70 blue:0.88 alpha:1.0];
    }
    self.previewHint.hidden = hasImage;
}

- (void)loadSavedState {
    NSData *data = [NSData dataWithContentsOfFile:kImagePath];
    if (data.length) {
        self.selectedImage = [UIImage imageWithData:data];
        self.preview.image = self.selectedImage;
    }
    [self refreshStateUI];
}

- (void)openGallery {
    UIImagePickerController *picker = [[UIImagePickerController alloc] init];
    picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    picker.delegate = self;
    picker.allowsEditing = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey,id> *)info {
    UIImage *image = info[UIImagePickerControllerOriginalImage];
    [picker dismissViewControllerAnimated:YES completion:^{
        if (!image) return;
        self.selectedImage = image;
        self.preview.image = image;
        [self saveSelectedImage];
        [self refreshStateUI];
    }];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
}

- (void)saveSelectedImage {
    if (!self.selectedImage) return;
    NSData *data = UIImageJPEGRepresentation(self.selectedImage, 0.92);
    NSError *err = nil;
    BOOL ok = [data writeToFile:kImagePath options:NSDataWritingAtomic error:&err];
    if (!ok) {
        [self showAlertWithTitle:@"Could not save image" message:err.localizedDescription ?: kImagePath];
    }
}

- (void)writeEnabled:(BOOL)enabled {
    NSString *val = enabled ? @"1\n" : @"0\n";
    NSError *err = nil;
    BOOL ok = [val writeToFile:kEnabledPath atomically:YES encoding:NSUTF8StringEncoding error:&err];
    if (!ok) {
        [self showAlertWithTitle:@"Could not update spoof state" message:err.localizedDescription ?: kEnabledPath];
    }
}

- (void)spoofTapped {
    if (!self.selectedImage) {
        [self showAlertWithTitle:@"No picture selected" message:@"Press Open gallery and pick a picture first."];
        return;
    }
    [self saveSelectedImage];
    [self writeEnabled:YES];
    [self refreshStateUI];
}

- (void)unspoofTapped {
    [self writeEnabled:NO];
    [self refreshStateUI];
}

- (void)showAlertWithTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end

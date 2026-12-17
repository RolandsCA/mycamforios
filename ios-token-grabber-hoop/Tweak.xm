#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

// Hoop (com.dazz.hoop) iOS token grabber.
//
// - Auth token: from the live Authorization: Bearer <jwt> header.
// - Refresh token: from Firebase's live securetoken.googleapis.com response
//   (top-level refresh_token / id_token). Keychain is NOT touched.
// - Waits 40 seconds after the first API request before copying so Hoop is
//   fully loaded. Clipboard always has `auth: ...` (plus refresh token if seen).
// - Never copies refresh-token-only.

static NSString *gLastIdToken = nil;
static NSString *gLastRefreshToken = nil;
static NSString *gLastClipboard = nil;
static BOOL gReady = NO;
static BOOL gDelayScheduled = NO;
static NSTimeInterval gLastPopup = 0;

static NSString *Base64URLToBase64(NSString *value) {
    NSString *out = [value stringByReplacingOccurrencesOfString:@"-" withString:@"+"];
    out = [out stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    NSUInteger remainder = out.length % 4;
    if (remainder) {
        out = [out stringByPaddingToLength:out.length + (4 - remainder) withString:@"=" startingAtIndex:0];
    }
    return out;
}

static BOOL IsHoopToken(NSString *value) {
    if (![value isKindOfClass:NSString.class]) return NO;
    if (value.length < 100 || value.length > 4096) return NO;
    if (![value hasPrefix:@"eyJ"]) return NO;
    NSArray<NSString *> *parts = [value componentsSeparatedByString:@"."];
    if (parts.count != 3) return NO;
    NSData *data = [[NSData alloc] initWithBase64EncodedString:Base64URLToBase64(parts[1]) options:0];
    if (!data.length) return NO;
    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!json) return NO;
    NSString *lower = [json lowercaseString];
    return [lower containsString:@"securetoken.google.com"] && [lower containsString:@"hoop"];
}

static UIWindow *HoopKeyWindow(void) {
    UIApplication *application = UIApplication.sharedApplication;
    UIWindow *fallback = nil;
    for (UIScene *scene in application.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.isKeyWindow) return window;
            if (!fallback) fallback = window;
        }
    }
    return fallback;
}

static void ShowToast(NSString *message) {
    UIWindow *window = HoopKeyWindow();
    if (!window) return;
    UILabel *label = [[UILabel alloc] init];
    label.text = message;
    label.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    label.textColor = UIColor.whiteColor;
    label.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.85];
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;
    label.layer.cornerRadius = 10;
    label.layer.masksToBounds = YES;
    label.alpha = 0;

    CGSize fitted = [label sizeThatFits:CGSizeMake(260, 160)];
    label.bounds = CGRectMake(0, 0, fitted.width + 32, fitted.height + 20);
    label.center = CGPointMake(CGRectGetMidX(window.bounds), CGRectGetMaxY(window.bounds) - 150);
    [window addSubview:label];

    [UIView animateWithDuration:0.25 animations:^{ label.alpha = 1; } completion:^(BOOL finished) {
        [UIView animateWithDuration:0.3 delay:2.2 options:0 animations:^{ label.alpha = 0; } completion:^(BOOL done) {
            [label removeFromSuperview];
        }];
    }];
}

static void UpdateClipboard(void) {
    if (!gReady) return;
    NSString *idToken = gLastIdToken;
    NSString *refreshToken = gLastRefreshToken;
    if (!idToken.length) return; // never copy refresh-only

    NSMutableString *payload = [NSMutableString stringWithFormat:@"auth: %@", idToken];
    if (refreshToken.length) [payload appendFormat:@"\nrefresh token: %@", refreshToken];

    if (gLastClipboard && [gLastClipboard isEqualToString:payload]) return;
    gLastClipboard = payload;

    dispatch_async(dispatch_get_main_queue(), ^{
        [UIPasteboard generalPasteboard].string = payload;
        NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
        if (now - gLastPopup < 2.0) return;
        gLastPopup = now;
        ShowToast(refreshToken.length ? @"Auth + refresh token copied" : @"Auth token copied");
    });
}

static void ScheduleReadyIfNeeded(void) {
    if (gDelayScheduled) return;
    gDelayScheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(40.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        gReady = YES;
        UpdateClipboard();
    });
}

static void SetIdToken(NSString *token) {
    if (!IsHoopToken(token)) return;
    ScheduleReadyIfNeeded();
    if (gLastIdToken && [gLastIdToken isEqualToString:token]) return;
    gLastIdToken = token;
    UpdateClipboard();
}

static void SetRefreshToken(NSString *token) {
    if (token.length < 20 || token.length > 2048) return;
    if (gLastRefreshToken && [gLastRefreshToken isEqualToString:token]) return;
    gLastRefreshToken = token;
    UpdateClipboard();
}

static NSString *TokenFromHeaders(NSDictionary *headers) {
    if (![headers isKindOfClass:NSDictionary.class]) return nil;
    for (id key in headers) {
        if (![key isKindOfClass:NSString.class]) continue;
        if (![[(NSString *)key lowercaseString] isEqualToString:@"authorization"]) continue;
        id value = headers[key];
        if (![value isKindOfClass:NSString.class]) continue;
        NSString *trimmed = [(NSString *)value stringByTrimmingCharactersInSet:
            NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSRange space = [trimmed rangeOfString:@" "];
        if (space.location != NSNotFound && space.location > 0) {
            NSString *rest = [[trimmed substringFromIndex:space.location + 1]
                stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (IsHoopToken(rest)) return rest;
        }
        if (IsHoopToken(trimmed)) return trimmed;
    }
    return nil;
}

static void HandleRequest(NSURLRequest *request) {
    if (!request) return;
    NSString *token = TokenFromHeaders(request.allHTTPHeaderFields);
    if (token) SetIdToken(token);
}

%hook NSURLSessionTask
- (void)resume {
    HandleRequest(self.originalRequest);
    HandleRequest(self.currentRequest);
    %orig;
}
%end

// Only inspect top-level refresh_token / id_token keys (Firebase securetoken
// responses). No recursive walking, no keychain access.
%hook NSJSONSerialization
+ (id)JSONObjectWithData:(NSData *)data options:(NSJSONReadingOptions)opt error:(NSError **)error {
    id obj = %orig;
    @try {
        if ([obj isKindOfClass:NSDictionary.class]) {
            NSDictionary *dict = (NSDictionary *)obj;
            id rt = dict[@"refresh_token"];
            id idt = dict[@"id_token"];
            if ([idt isKindOfClass:NSString.class] && IsHoopToken((NSString *)idt)) SetIdToken((NSString *)idt);
            if ([rt isKindOfClass:NSString.class] && [(NSString *)rt length] >= 20) SetRefreshToken((NSString *)rt);
        }
    } @catch (NSException *e) {
    }
    return obj;
}
%end

%ctor {
    %init;
}

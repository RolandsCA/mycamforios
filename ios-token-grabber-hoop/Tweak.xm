#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>

// Hoop (com.dazz.hoop) iOS token grabber - crash-safe version.
//
// Only hooks the original stable NSURLSessionTask resume Authorization hook.
// The refresh token is read safely from FirebaseAuth's own current user
// (FIRAuth.auth.currentUser.refreshToken) on the main thread - no keychain,
// no Security framework, no NSJSONSerialization hook, no timers.

static NSString *gLastToken = nil;
static NSString *gLastClipboard = nil;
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
    if (value.length < 100) return NO;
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

/// Read the current user's Firebase refresh token from FirebaseAuth itself.
/// Safe ObjC runtime calls only, guarded with respondsToSelector / @try.
static NSString *FirebaseRefreshToken(void) {
    @try {
        Class authClass = NSClassFromString(@"FIRAuth");
        if (!authClass) return nil;
        SEL authSel = NSSelectorFromString(@"auth");
        if (![authClass respondsToSelector:authSel]) return nil;
        id auth = ((id (*)(id, SEL))objc_msgSend)(authClass, authSel);
        if (!auth) return nil;
        SEL curSel = NSSelectorFromString(@"currentUser");
        id user = [auth respondsToSelector:curSel]
            ? ((id (*)(id, SEL))objc_msgSend)(auth, curSel) : nil;
        if (!user) return nil;
        SEL rtSel = NSSelectorFromString(@"refreshToken");
        id rt = [user respondsToSelector:rtSel]
            ? ((id (*)(id, SEL))objc_msgSend)(user, rtSel) : nil;
        if (![rt isKindOfClass:NSString.class]) {
            rt = [user valueForKey:@"refreshToken"];
        }
        if ([rt isKindOfClass:NSString.class] && [(NSString *)rt length] >= 20) {
            return (NSString *)rt;
        }
    } @catch (NSException *e) {
    }
    return nil;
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

    CGSize fitted = [label sizeThatFits:CGSizeMake(260, 200)];
    label.bounds = CGRectMake(0, 0, fitted.width + 32, fitted.height + 20);
    label.center = CGPointMake(CGRectGetMidX(window.bounds), CGRectGetMaxY(window.bounds) - 150);
    [window addSubview:label];

    [UIView animateWithDuration:0.25 animations:^{ label.alpha = 1; } completion:^(BOOL finished) {
        [UIView animateWithDuration:0.3 delay:2.5 options:0 animations:^{ label.alpha = 0; } completion:^(BOOL done) {
            [label removeFromSuperview];
        }];
    }];
}

static void CopyToken(NSString *token) {
    BOOL tokenChanged = NO;
    @synchronized ([NSString class]) {
        if (![gLastToken isEqualToString:token]) {
            gLastToken = token;
            tokenChanged = YES;
        }
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *rt = FirebaseRefreshToken();
        NSString *payload = rt.length
            ? [NSString stringWithFormat:@"auth: %@\nrefresh token: %@", token, rt]
            : token;
        BOOL changed = NO;
        @synchronized ([NSString class]) {
            if (![gLastClipboard isEqualToString:payload]) {
                gLastClipboard = payload;
                changed = YES;
            }
        }
        if (!changed && !tokenChanged) return;
        [UIPasteboard generalPasteboard].string = payload;
        NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
        if (!changed || (now - gLastPopup) < 2.0) return;
        gLastPopup = now;
        ShowToast(rt.length
            ? @"Auth + refresh token copied"
            : [NSString stringWithFormat:@"Token copied to clipboard (%lu chars)", (unsigned long)token.length]);
    });
}

static void HandleRequest(NSURLRequest *request) {
    if (!request) return;
    NSString *token = TokenFromHeaders(request.allHTTPHeaderFields);
    if (token) CopyToken(token);
}

%hook NSURLSessionTask
- (void)resume {
    HandleRequest(self.originalRequest);
    HandleRequest(self.currentRequest);
    %orig;
}
%end

%ctor {
    %init;
}

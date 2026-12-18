#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

// Grabs the Hoop (com.dazz.hoop) session token out of the app's own
// Authorization header and copies it to the clipboard.
//
// Hoop sends:  Authorization: Bearer <Firebase ID token>
// The ID token is a three-part JWT for Firebase project hoop-prod:
//   iss  = https://securetoken.google.com/<project>
//   aud  = <project>
// So a value is accepted only if it is a JWT whose payload names both
// securetoken.google.com and hoop. App Check tokens (also JWTs, but sent in
// X-Firebase-AppCheck) and Apple's appl_... request ids cannot match.

static NSString *gLastToken = nil;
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

/// YES only for a real Hoop session token (Firebase ID token of hoop-prod).
static BOOL IsHoopToken(NSString *value) {
    if (![value isKindOfClass:NSString.class]) return NO;
    if (value.length < 100) return NO;
    if (![value hasPrefix:@"eyJ"]) return NO;

    NSArray<NSString *> *parts = [value componentsSeparatedByString:@"."];
    if (parts.count != 3) return NO;

    NSString *payload = Base64URLToBase64(parts[1]);
    NSData *data = [[NSData alloc] initWithBase64EncodedString:payload options:0];
    if (!data.length) return NO;

    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!json) return NO;

    NSString *lower = [json lowercaseString];
    return [lower containsString:@"securetoken.google.com"] && [lower containsString:@"hoop"];
}

/// Only the Authorization header counts for Hoop: other JWTs (App Check,
/// analytics) live in their own headers and must never be copied.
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

    // A plain label in the window, not a presented view controller: presenting
    // an alert from inside a network hook can crash the app mid-transition.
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
    label.center = CGPointMake(CGRectGetMidX(window.bounds),
                               CGRectGetMaxY(window.bounds) - 150);
    [window addSubview:label];

    [UIView animateWithDuration:0.25 animations:^{
        label.alpha = 1;
    } completion:^(BOOL finished) {
        [UIView animateWithDuration:0.3 delay:2.5 options:0 animations:^{
            label.alpha = 0;
        } completion:^(BOOL done) {
            [label removeFromSuperview];
        }];
    }];
}

static void CopyToken(NSString *token) {
    BOOL changed = NO;
    @synchronized ([NSString class]) {
        if (![gLastToken isEqualToString:token]) {
            gLastToken = token;
            changed = YES;
        }
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        [UIPasteboard generalPasteboard].string = token;

        // Only speak up when the token actually changed, and never more than
        // once every 30 seconds, so a chatty app cannot spam the screen.
        NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
        if (!changed && (now - gLastPopup) < 30.0) return;
        gLastPopup = now;

        ShowToast([NSString stringWithFormat:@"Token copied to clipboard (%lu chars)", (unsigned long)token.length]);
    });
}

static void HandleRequest(NSURLRequest *request) {
    if (!request) return;
    NSString *token = TokenFromHeaders(request.allHTTPHeaderFields);
    if (token) CopyToken(token);
}

// Every request the app makes goes through a task, whatever API created it.
// The request is complete here, so the header holds the full token.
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

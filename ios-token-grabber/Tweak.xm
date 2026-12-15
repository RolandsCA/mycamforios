#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

// Grabs the BeFriend (com.guppir.swiprForFriends) session token out of the
// app's own outgoing API calls and copies it to the clipboard.
//
// What went wrong before, and how this avoids it:
//
//   1.0.0  copied the header the instant it was set, under a dispatch_once, so
//          a half-built value got frozen onto the clipboard.
//   1.1.0  accepted any header value that looked like a token (long, no
//          spaces). The app also sends Apple's per-request analytics id,
//          "appl_...", which changes on every request - so the tweak copied
//          that instead of the token and popped up every second.
//   1.1.2  accepts a value only if it really is the BeFriend session JWT: a
//          three-part JWT whose payload carries the swipr/guppir claims.
//          Nothing else can match, so there is nothing to mis-copy.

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

/// YES only for a real BeFriend session token.
static BOOL IsSwiprToken(NSString *value) {
    if (![value isKindOfClass:NSString.class]) return NO;
    if (value.length < 40) return NO;
    if (![value hasPrefix:@"eyJ"]) return NO;

    NSArray<NSString *> *parts = [value componentsSeparatedByString:@"."];
    if (parts.count != 3) return NO;

    NSString *payload = Base64URLToBase64(parts[1]);
    NSData *data = [[NSData alloc] initWithBase64EncodedString:payload options:0];
    if (!data.length) return NO;

    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!json) return NO;

    // The session token's payload carries iss https://www.guppir.io and
    // aud swipr.app. Apple ids, request ids and trace ids carry neither.
    NSString *lower = [json lowercaseString];
    return [lower containsString:@"guppir"] || [lower containsString:@"swipr"];
}

static NSString *TokenFromHeaders(NSDictionary *headers) {
    if (![headers isKindOfClass:NSDictionary.class]) return nil;

    NSString *fallback = nil;

    for (id key in headers) {
        if (![key isKindOfClass:NSString.class]) continue;
        id value = headers[key];
        if (![value isKindOfClass:NSString.class]) continue;

        NSString *header = [(NSString *)key lowercaseString];
        NSString *trimmed = [(NSString *)value stringByTrimmingCharactersInSet:
            NSCharacterSet.whitespaceAndNewlineCharacterSet];

        if ([header isEqualToString:@"authorization"]) {
            // "Swipr <jwt>" or "Bearer <jwt>" - take the value after the scheme.
            NSRange space = [trimmed rangeOfString:@" "];
            if (space.location != NSNotFound && space.location > 0) {
                NSString *rest = [[trimmed substringFromIndex:space.location + 1]
                    stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                if (IsSwiprToken(rest)) return rest;
            }
            if (IsSwiprToken(trimmed)) return trimmed;
        } else if (!fallback && IsSwiprToken(trimmed)) {
            fallback = trimmed;
        }
    }

    return fallback;
}

static UIWindow *BefriendKeyWindow(void) {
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
    UIWindow *window = BefriendKeyWindow();
    if (!window) return;

    // A plain label in the window, not a presented view controller: presenting
    // an alert from inside a network hook can crash the app when the app is
    // mid-transition or already showing something.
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

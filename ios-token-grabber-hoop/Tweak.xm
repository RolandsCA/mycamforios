#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <Security/Security.h>

// Hoop (com.dazz.hoop) iOS token grabber - persistent "Copy tokens" bar.
//
// Nothing is copied until the bar is tapped. Auth token is remembered from
// Hoop's Authorization header; refresh token comes from either:
//   1) the app's own securetoken.googleapis.com refresh request body, or
//   2) a simple keychain scan performed only when the button is tapped.
// No NSJSONSerialization hook, no timers in ctor, no recursive archive walk.

static NSString *gLastToken = nil;
static NSString *gLastRefreshToken = nil;
static UIButton *gCopyBar = nil;
static NSTimer *gBarTimer = nil;
static void PlaceCopyBar(void);

@interface HoopCopyHandler : NSObject
- (void)copyTapped;
- (void)barTick;
@end

static void ShowToast(NSString *message);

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
    if (value.length < 100 || value.length > 5000) return NO;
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

static NSString *RefreshTokenFromText(NSString *content) {
    if (![content isKindOfClass:NSString.class] || content.length < 20) return nil;
    NSString *c = [content stringByRemovingPercentEncoding] ?: content;
    c = [c stringByReplacingOccurrencesOfString:@"\\\"" withString:@"\""];
    c = [c stringByReplacingOccurrencesOfString:@"&quot;" withString:@"\""];
    NSRegularExpression *keyRe = [NSRegularExpression regularExpressionWithPattern:
        @"(?i)refresh[_-]?token[\\\"'\\s:=]+([A-Za-z0-9._\\-/+=]{20,})" options:0 error:NULL];
    for (NSTextCheckingResult *m in [keyRe matchesInString:c options:0 range:NSMakeRange(0, c.length)]) {
        if (m.numberOfRanges > 1) {
            NSString *v = [c substringWithRange:[m rangeAtIndex:1]];
            if (v.length >= 20 && v.length <= 2048) return v;
        }
    }
    NSRegularExpression *prefixRe = [NSRegularExpression regularExpressionWithPattern:
        @"(?:AMf-vB|AEu4|1//0)[A-Za-z0-9._\\-/+=]{15,}" options:0 error:NULL];
    NSTextCheckingResult *m = [prefixRe firstMatchInString:c options:0 range:NSMakeRange(0, c.length)];
    if (m) return [c substringWithRange:m.range];
    return nil;
}

static NSString *RefreshFromRequestBody(NSURLRequest *request) {
    @try {
        NSString *url = request.URL.absoluteString.lowercaseString;
        if (!url.length) return nil;
        if (![url containsString:@"securetoken"] && ![url containsString:@"identitytoolkit"]) return nil;
        NSData *body = request.HTTPBody;
        if (!body.length) return nil;
        NSString *text = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
        if (!text.length) return nil;
        return RefreshTokenFromText(text);
    } @catch (NSException *e) {
        return nil;
    }
}

/// Simple one-shot keychain scan (done only on button tap, on a background queue).
static NSString *RefreshFromKeychain(void) {
    @try {
        NSDictionary *query = @{
            (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
            (__bridge id)kSecReturnData: @YES,
            (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitAll,
        };
        CFTypeRef result = NULL;
        OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
        if (status != errSecSuccess || !result) return nil;
        id items = (__bridge id)result;
        if ([items isKindOfClass:NSDictionary.class]) items = @[items];
        NSString *found = nil;
        if ([items isKindOfClass:NSArray.class]) {
            for (id item in (NSArray *)items) {
                if (found) break;
                if (![item isKindOfClass:NSData.class]) continue;
                NSData *data = (NSData *)item;
                @try {
                    NSString *raw = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                    if (!raw) raw = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
                    if (raw.length && raw.length <= 300000) found = RefreshTokenFromText(raw);
                    if (found) break;
                    id plist = [NSPropertyListSerialization propertyListWithData:data
                        options:NSPropertyListImmutable format:NULL error:NULL];
                    if ([plist isKindOfClass:NSDictionary.class]) {
                        id objs = ((NSDictionary *)plist)[@"$objects"];
                        if ([objs isKindOfClass:NSArray.class]) {
                            for (id obj in (NSArray *)objs) {
                                if (![obj isKindOfClass:NSString.class]) continue;
                                NSString *s = (NSString *)obj;
                                if ([s hasPrefix:@"AMf-vB"] || [s hasPrefix:@"AEu4"] || [s hasPrefix:@"1//0"]) {
                                    found = s;
                                    break;
                                }
                            }
                        }
                    }
                } @catch (NSException *e) {
                }
            }
        }
        CFRelease(result);
        return found;
    } @catch (NSException *e) {
        return nil;
    }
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
        [UIView animateWithDuration:0.3 delay:4.0 options:0 animations:^{ label.alpha = 0; } completion:^(BOOL done) {
            [label removeFromSuperview];
        }];
    }];
}

static void FinishCopy(NSString *token, NSString *rt) {
    NSString *payload;
    if (token.length && rt.length) {
        payload = [NSString stringWithFormat:@"auth: %@\nrefresh token: %@", token, rt];
    } else if (token.length) {
        payload = [NSString stringWithFormat:@"auth: %@", token];
    } else {
        payload = [NSString stringWithFormat:@"refresh token: %@", rt];
    }
    [UIPasteboard generalPasteboard].string = payload;
    if (token.length && rt.length) {
        ShowToast(@"Auth + refresh token copied");
    } else if (token.length) {
        ShowToast(@"Auth token copied (no refresh token found)");
    } else {
        ShowToast(@"Refresh token copied");
    }
}

@implementation HoopCopyHandler
- (void)barTick {
    PlaceCopyBar();
}
- (void)copyTapped {
    NSString *token = nil, *rt = nil;
    @synchronized ([NSString class]) {
        token = gLastToken;
        rt = gLastRefreshToken;
    }
    if (!token.length && !rt.length) {
        ShowToast(@"Open Hoop fully, then tap Copy tokens again");
        return;
    }
    if (rt.length) {
        FinishCopy(token, rt);
        return;
    }
    // Keychain scan only on tap, on a background queue so the UI never blocks.
    ShowToast(@"Reading tokens...");
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSString *found = RefreshFromKeychain();
        dispatch_async(dispatch_get_main_queue(), ^{
            @synchronized ([NSString class]) {
                if (found.length) gLastRefreshToken = found;
            }
            NSString *tok = nil;
            @synchronized ([NSString class]) {
                tok = gLastToken;
            }
            FinishCopy(tok, found);
        });
    });
}
@end

static HoopCopyHandler *gCopyHandler = nil;

static void PlaceCopyBar(void) {
    UIWindow *window = HoopKeyWindow();
    if (!window) return;
    if (!gCopyHandler) gCopyHandler = [[HoopCopyHandler alloc] init];
    if (!gCopyBar) {
        gCopyBar = [UIButton buttonWithType:UIButtonTypeCustom];
        gCopyBar.backgroundColor = [UIColor colorWithRed:0.06 green:0.08 blue:0.12 alpha:0.92];
        [gCopyBar setTitle:@"Copy tokens" forState:UIControlStateNormal];
        [gCopyBar setTitleColor:[UIColor colorWithRed:0.55 green:0.75 blue:1.0 alpha:1.0] forState:UIControlStateNormal];
        gCopyBar.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        gCopyBar.layer.cornerRadius = 17;
        gCopyBar.layer.masksToBounds = YES;
        gCopyBar.layer.borderWidth = 1;
        gCopyBar.layer.borderColor = [UIColor colorWithRed:0.35 green:0.55 blue:0.95 alpha:0.55].CGColor;
        [gCopyBar addTarget:gCopyHandler action:@selector(copyTapped) forControlEvents:UIControlEventTouchUpInside];
    }
    CGFloat topInset = window.safeAreaInsets.top;
    if (topInset <= 0) topInset = 20;
    CGFloat width = 128, height = 34;
    gCopyBar.frame = CGRectMake((window.bounds.size.width - width) / 2.0, topInset + 6, width, height);
    gCopyBar.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    gCopyBar.hidden = NO;
    gCopyBar.alpha = 1.0;
    if (gCopyBar.superview != window) {
        [gCopyBar removeFromSuperview];
        [window addSubview:gCopyBar];
    }
    [window bringSubviewToFront:gCopyBar];
    if (!gBarTimer) {
        gBarTimer = [NSTimer scheduledTimerWithTimeInterval:0.5 target:gCopyHandler selector:@selector(barTick) userInfo:nil repeats:YES];
    }
}

static void EnsureCopyBar(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        PlaceCopyBar();
    });
}

static void HandleRequest(NSURLRequest *request) {
    if (!request) return;
    NSString *token = TokenFromHeaders(request.allHTTPHeaderFields);
    if (token) {
        @synchronized ([NSString class]) {
            gLastToken = token;
        }
        EnsureCopyBar();
    }
    NSString *rt = RefreshFromRequestBody(request);
    if (rt.length) {
        @synchronized ([NSString class]) {
            gLastRefreshToken = rt;
        }
        EnsureCopyBar();
    }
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

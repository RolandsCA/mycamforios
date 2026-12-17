#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <Security/Security.h>

// Hoop (com.dazz.hoop) iOS token grabber - minimal, crash-safe version.
//
// Waits 40 seconds after Hoop starts so the app is fully loaded, then copies:
//   auth: <Firebase ID token from Authorization header>
//   refresh token: <Firebase refresh token from Hoop's keychain>
// to the clipboard. Never copies refresh-token-only.

static NSString *gLastIdToken = nil;
static NSString *gLastRefreshToken = nil;
static NSString *gLastClipboard = nil;
static BOOL gReady = NO;
static BOOL gScanStarted = NO;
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

static NSString *RefreshTokenFromString(NSString *content) {
    if (![content isKindOfClass:NSString.class] || content.length < 20) return nil;
    NSString *c = [content stringByReplacingOccurrencesOfString:@"\\\"" withString:@"\""];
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

static void SetIdToken(NSString *token) {
    if (!IsHoopToken(token)) return;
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

/// Scans a keychain item's bytes for the refresh token without walking any
/// recursive/cyclic structure: regex on the raw string plus top-level strings
/// from a property list ($objects for NSKeyedArchiver archives).
static NSString *RefreshTokenFromData(NSData *data) {
    if (!data.length || data.length > 2 * 1024 * 1024) return nil;
    @try {
        NSString *raw = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!raw) raw = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
        if (raw.length && raw.length <= 200000) {
            NSString *rt = RefreshTokenFromString(raw);
            if (rt.length) return rt;
        }
        id plist = [NSPropertyListSerialization propertyListWithData:data
            options:NSPropertyListImmutable format:NULL error:NULL];
        if ([plist isKindOfClass:NSDictionary.class]) {
            id objs = ((NSDictionary *)plist)[@"$objects"];
            if ([objs isKindOfClass:NSArray.class]) {
                for (id obj in (NSArray *)objs) {
                    if ([obj isKindOfClass:NSString.class]) {
                        NSString *s = (NSString *)obj;
                        if ([s hasPrefix:@"AMf-vB"] || [s hasPrefix:@"AEu4"] || [s hasPrefix:@"1//0"]) return s;
                    }
                }
            }
        }
    } @catch (NSException *e) {
    }
    return nil;
}

static void ScanKeychainForRefreshToken(void) {
    if (gLastRefreshToken.length) return;
    @try {
        NSDictionary *query = @{
            (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
            (__bridge id)kSecReturnData: @YES,
            (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitAll,
        };
        CFTypeRef result = NULL;
        OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
        if (status != errSecSuccess || !result) return;
        id items = (__bridge id)result;
        if ([items isKindOfClass:NSDictionary.class]) items = @[items];
        if ([items isKindOfClass:NSArray.class]) {
            for (id item in (NSArray *)items) {
                if ([item isKindOfClass:NSData.class]) {
                    NSString *rt = RefreshTokenFromData((NSData *)item);
                    if (rt.length) {
                        SetRefreshToken(rt);
                        break;
                    }
                }
            }
        }
        CFRelease(result);
    } @catch (NSException *e) {
    }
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
    if (!token) return;
    SetIdToken(token);
    if (gReady && !gLastRefreshToken.length && !gScanStarted) {
        gScanStarted = YES;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            ScanKeychainForRefreshToken();
        });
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
    // Wait 40 seconds after Hoop starts before touching keychain/clipboard.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(40.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        gReady = YES;
        if (!gLastRefreshToken.length && !gScanStarted) {
            gScanStarted = YES;
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                ScanKeychainForRefreshToken();
                dispatch_async(dispatch_get_main_queue(), ^{
                    UpdateClipboard();
                });
            });
        } else {
            UpdateClipboard();
        }
    });
}

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <Security/Security.h>

// Hoop (com.dazz.hoop) iOS token grabber.
//
// Copies a single clipboard block with:
//   auth: <Firebase ID token>
//   refresh token: <Firebase refresh token>
//   api key: <Firebase API key>   (when seen in the securetoken request URL)
//
// The Hoop Dashboard parses this block directly in Add Account.

static NSString *gLastIdToken = nil;
static NSString *gLastRefreshToken = nil;
static NSString *gLastApiKey = nil;
static NSString *gLastClipboard = nil;
static BOOL gRefreshFromResponse = NO;
static NSTimeInterval gLastPopup = 0;
static NSTimeInterval gLastKeychainScan = 0;
static BOOL gReady = NO;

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
            if (v.length >= 20) return v;
        }
    }
    NSRegularExpression *prefixRe = [NSRegularExpression regularExpressionWithPattern:
        @"(?:AMf-vB|AEu4|1//0)[A-Za-z0-9._\\-/+=]{15,}" options:0 error:NULL];
    NSTextCheckingResult *m = [prefixRe firstMatchInString:c options:0 range:NSMakeRange(0, c.length)];
    if (m) return [c substringWithRange:m.range];
    return nil;
}

static NSString *HoopTokenFromString(NSString *content) {
    if (![content isKindOfClass:NSString.class] || content.length < 100 || content.length > 200000) return nil;
    NSRegularExpression *jwtRe = [NSRegularExpression regularExpressionWithPattern:
        @"eyJ[A-Za-z0-9_-]+\\.[A-Za-z0-9_-]+\\.[A-Za-z0-9_-]+" options:0 error:NULL];
    for (NSTextCheckingResult *m in [jwtRe matchesInString:content options:0 range:NSMakeRange(0, content.length)]) {
        NSString *candidate = [content substringWithRange:m.range];
        if (IsHoopToken(candidate)) return candidate;
    }
    return nil;
}

static void ShowToast(NSString *message) {
    UIWindow *window = nil;
    UIApplication *application = UIApplication.sharedApplication;
    for (UIScene *scene in application.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (w.isKeyWindow) { window = w; break; }
            if (!window) window = w;
        }
        if (window) break;
    }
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
    NSString *idToken, *refreshToken, *apiKey;
    @synchronized (NSString.class) {
        idToken = gLastIdToken;
        refreshToken = gLastRefreshToken;
        apiKey = gLastApiKey;
    }
    // Wait until the 15s startup delay finishes so Hoop is fully loaded.
    if (!gReady) return;
    // Never write refresh-only to the clipboard; wait for the auth token.
    if (!idToken.length) return;

    NSMutableString *payload = [NSMutableString stringWithFormat:@"auth: %@", idToken];
    if (refreshToken.length) [payload appendFormat:@"\nrefresh token: %@", refreshToken];
    if (apiKey.length) [payload appendFormat:@"\napi key: %@", apiKey];

    BOOL changed = NO;
    @synchronized (NSString.class) {
        if (![gLastClipboard isEqualToString:payload]) {
            gLastClipboard = payload;
            changed = YES;
        }
    }
    if (!changed) return;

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
    @synchronized (NSString.class) {
        if ([gLastIdToken isEqualToString:token]) return;
        gLastIdToken = token;
    }
    UpdateClipboard();
}

static void SetRefreshToken(NSString *token, BOOL fromResponse) {
    if (token.length < 20 || token.length > 2048) return;
    @synchronized (NSString.class) {
        if (fromResponse) {
            gRefreshFromResponse = YES;
        } else if (gRefreshFromResponse && gLastRefreshToken.length) {
            return; // live response token beats keychain copy
        }
        if ([gLastRefreshToken isEqualToString:token]) return;
        gLastRefreshToken = token;
    }
    UpdateClipboard();
}

static void SetApiKey(NSString *key) {
    if (key.length < 30 || key.length > 120 || ![key hasPrefix:@"AIza"]) return;
    @synchronized (NSString.class) {
        if ([gLastApiKey isEqualToString:key]) return;
        gLastApiKey = key;
    }
    UpdateClipboard();
}

/// Bounded walk of plist/JSON objects collecting Hoop JWT + refresh token strings.
/// No UID resolution / no cycle chasing, so it cannot explode or recurse forever.
static void CollectTokensFromPlist(id node, NSMutableSet *seen, int depth, NSUInteger *budget,
                                   NSString **outJwt, NSString **outRefresh) {
    if (!node || depth > 6 || *budget == 0 || (*outJwt && *outRefresh)) return;
    (*budget)--;
    if ([node isKindOfClass:NSString.class]) {
        NSString *s = (NSString *)node;
        if (s.length >= 20 && s.length <= 4096) {
            if (!*outRefresh && ([s hasPrefix:@"AMf-vB"] || [s hasPrefix:@"AEu4"] || [s hasPrefix:@"1//0"])) {
                *outRefresh = s;
            } else if (!*outRefresh) {
                NSString *rt = RefreshTokenFromString(s);
                if (rt.length) *outRefresh = rt;
            }
            if (!*outJwt && [s hasPrefix:@"eyJ"]) {
                NSString *jwt = HoopTokenFromString(s);
                if (jwt.length) *outJwt = jwt;
            }
        }
        return;
    }
    if ([node isKindOfClass:NSDictionary.class]) {
        if ([seen containsObject:@((uintptr_t)(__bridge void *)node)]) return;
        [seen addObject:@((uintptr_t)(__bridge void *)node)];
        NSDictionary *d = (NSDictionary *)node;
        for (id key in d) {
            if (*budget == 0) return;
            if ([key isKindOfClass:NSString.class]) {
                NSString *ks = (NSString *)key;
                if (ks.length >= 20 && ([ks hasPrefix:@"AMf-vB"] || [ks hasPrefix:@"eyJ"])) {
                    CollectTokensFromPlist(ks, seen, depth + 1, budget, outJwt, outRefresh);
                }
            }
            CollectTokensFromPlist(d[key], seen, depth + 1, budget, outJwt, outRefresh);
        }
        return;
    }
    if ([node isKindOfClass:NSArray.class]) {
        if ([seen containsObject:@((uintptr_t)(__bridge void *)node)]) return;
        [seen addObject:@((uintptr_t)(__bridge void *)node)];
        for (id item in (NSArray *)node) {
            if (*budget == 0) return;
            CollectTokensFromPlist(item, seen, depth + 1, budget, outJwt, outRefresh);
        }
    }
}

static void ScanDataForTokens(NSData *data) {
    if (!data.length || data.length > 2 * 1024 * 1024) return;
    @try {
        NSString *raw = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!raw) raw = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
        if (raw.length && raw.length <= 200000) {
            NSString *rt = RefreshTokenFromString(raw);
            if (rt.length) SetRefreshToken(rt, NO);
            NSString *jwt = HoopTokenFromString(raw);
            if (jwt.length) SetIdToken(jwt);
        }
        id plist = [NSPropertyListSerialization propertyListWithData:data
            options:NSPropertyListImmutable format:NULL error:NULL];
        if (plist) {
            NSMutableSet *seen = [NSMutableSet set];
            NSUInteger budget = 4000;
            NSString *jwt = nil;
            NSString *rt = nil;
            CollectTokensFromPlist(plist, seen, 0, &budget, &jwt, &rt);
            if (jwt.length) SetIdToken(jwt);
            if (rt.length) SetRefreshToken(rt, NO);
        }
    } @catch (NSException *e) {
    }
}

static void ScanKeychainForRefreshToken(void) {
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (now - gLastKeychainScan < 20.0) return;
    gLastKeychainScan = now;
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
                if ([item isKindOfClass:NSData.class]) ScanDataForTokens((NSData *)item);
                if (gLastRefreshToken.length && gLastIdToken.length) break;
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
    if (token) SetIdToken(token);

    NSString *url = request.URL.absoluteString;
    if (url.length && [url.lowercaseString containsString:@"key=aiza"]) {
        NSURLComponents *comp = [NSURLComponents componentsWithURL:request.URL resolvingAgainstBaseURL:NO];
        for (NSURLQueryItem *item in comp.queryItems) {
            if ([item.name isEqualToString:@"key"] && [item.value hasPrefix:@"AIza"]) {
                SetApiKey(item.value);
            }
        }
    }

    if (gReady && !gLastRefreshToken.length) {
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

// Firebase refreshes its session via securetoken.googleapis.com and parses the
// small JSON response with NSJSONSerialization. Only inspect top-level keys
// (refresh_token / id_token) so this never walks large unrelated JSON.
%hook NSJSONSerialization
+ (id)JSONObjectWithData:(NSData *)data options:(NSJSONReadingOptions)opt error:(NSError **)error {
    id obj = %orig;
    @try {
        if ([obj isKindOfClass:NSDictionary.class]) {
            NSDictionary *dict = (NSDictionary *)obj;
            id rt = dict[@"refresh_token"];
            id idt = dict[@"id_token"];
            if ([idt isKindOfClass:NSString.class] && IsHoopToken((NSString *)idt)) SetIdToken((NSString *)idt);
            if ([rt isKindOfClass:NSString.class] && [(NSString *)rt length] >= 20) SetRefreshToken((NSString *)rt, YES);
        }
    } @catch (NSException *e) {
    }
    return obj;
}
%end

%ctor {
    %init;
    // Wait 15 seconds after Hoop starts so the app is fully open before
    // touching the clipboard or keychain.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        @synchronized (NSString.class) {
            gReady = YES;
        }
        UpdateClipboard();
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            ScanKeychainForRefreshToken();
        });
    });
}

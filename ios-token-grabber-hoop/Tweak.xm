#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <Security/Security.h>

// Grabs the Hoop (com.dazz.hoop) Firebase ID token from its Authorization
// header and its long-lived Firebase refresh token from the token refresh
// response / keychain, then copies both to the clipboard as:
//
//   auth: <Firebase ID token>
//   refresh token: <Firebase refresh token>
//
// The Hoop Dashboard understands this combined format when pasted into the
// Add Account token box (it extracts both values).

static NSString *gLastIdToken = nil;
static NSString *gLastRefreshToken = nil;
static NSString *gLastClipboard = nil;
static NSTimeInterval gLastPopup = 0;
static NSTimeInterval gLastKeychainScan = 0;
static BOOL gRefreshFromResponse = NO;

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

static NSString *ExtractHoopJwt(NSString *content) {
    if (![content isKindOfClass:NSString.class] || content.length < 100) return nil;
    NSError *err = nil;
    NSRegularExpression *jwtRe = [NSRegularExpression regularExpressionWithPattern:
        @"eyJ[A-Za-z0-9_-]+\\.[A-Za-z0-9_-]+\\.[A-Za-z0-9_-]+" options:0 error:&err];
    NSArray<NSTextCheckingResult *> *matches = [jwtRe matchesInString:content options:0 range:NSMakeRange(0, content.length)];
    for (NSTextCheckingResult *m in matches) {
        NSString *candidate = [content substringWithRange:m.range];
        if (IsHoopToken(candidate)) return candidate;
    }
    return nil;
}

static BOOL IsRefreshKey(id key) {
    if (![key isKindOfClass:NSString.class]) return NO;
    NSString *lower = [(NSString *)key lowercaseString];
    return [lower containsString:@"refreshtoken"] || [lower containsString:@"refresh_token"]
        || [lower containsString:@"refresh-token"];
}

static NSString *ExtractRefreshFromString(NSString *content) {
    if (![content isKindOfClass:NSString.class] || content.length < 20) return nil;
    NSString *c = [content stringByReplacingOccurrencesOfString:@"\\\"" withString:@"\""];
    c = [c stringByReplacingOccurrencesOfString:@"\\/" withString:@"/"];
    c = [c stringByReplacingOccurrencesOfString:@"&quot;" withString:@"\""];

    NSError *err = nil;
    NSRegularExpression *keyRe = [NSRegularExpression regularExpressionWithPattern:
        @"(?i)refresh[_-]?token[\\\"'\\s:=]+([A-Za-z0-9._\\-/+=]{20,})" options:0 error:&err];
    NSArray<NSTextCheckingResult *> *matches = [keyRe matchesInString:c options:0 range:NSMakeRange(0, c.length)];
    for (NSTextCheckingResult *m in matches) {
        if (m.numberOfRanges > 1) {
            NSString *v = [c substringWithRange:[m rangeAtIndex:1]];
            NSString *lower = [v lowercaseString];
            if (![lower hasPrefix:@"null"] && ![lower hasPrefix:@"true"] && ![lower hasPrefix:@"false"]) {
                return v;
            }
        }
    }

    NSRegularExpression *prefixRe = [NSRegularExpression regularExpressionWithPattern:
        @"(?:AMf-vB|AEu4|1//0)[A-Za-z0-9._\\-/+=]{15,}" options:0 error:&err];
    NSTextCheckingResult *m = [prefixRe firstMatchInString:c options:0 range:NSMakeRange(0, c.length)];
    if (m) return [c substringWithRange:m.range];
    return nil;
}

static id ResolveArchiveUID(id value, NSArray *objects) {
    if (![value isKindOfClass:NSDictionary.class] || !objects) return value;
    id uid = ((NSDictionary *)value)[@"CF$UID"];
    if (![uid isKindOfClass:NSNumber.class]) return value;
    NSUInteger idx = [(NSNumber *)uid unsignedIntegerValue];
    if (idx < objects.count) return objects[idx];
    return value;
}

static NSString *StringFromArchiveValue(id value, NSArray *objects) {
    id v = ResolveArchiveUID(value, objects);
    if ([v isKindOfClass:NSString.class]) return (NSString *)v;
    if ([v isKindOfClass:NSData.class]) {
        NSString *s = [[NSString alloc] initWithData:(NSData *)v encoding:NSUTF8StringEncoding];
        if (s) return s;
        return [[NSString alloc] initWithData:(NSData *)v encoding:NSISOLatin1StringEncoding];
    }
    return nil;
}

static void ScanArchiveNode(id node, NSArray *objects, int depth, NSString **outRefresh);

static void CheckKeyValue(id key, id value, NSArray *objects, int depth, NSString **outRefresh) {
    if (*outRefresh) return;
    id k = ResolveArchiveUID(key, objects);
    if (!IsRefreshKey(k)) return;
    NSString *s = StringFromArchiveValue(value, objects);
    if (s.length >= 20) *outRefresh = s;
}

static void ScanArchiveNode(id node, NSArray *objects, int depth, NSString **outRefresh) {
    if (*outRefresh || depth > 10 || !node) return;
    node = ResolveArchiveUID(node, objects);

    if ([node isKindOfClass:NSDictionary.class]) {
        NSDictionary *d = (NSDictionary *)node;
        for (id key in d) {
            CheckKeyValue(key, d[key], objects, depth + 1, outRefresh);
            if (*outRefresh) return;
        }
        id keys = d[@"NS.keys"];
        id values = d[@"NS.objects"];
        if ([keys isKindOfClass:NSArray.class] && [values isKindOfClass:NSArray.class]) {
            NSArray *ks = (NSArray *)keys;
            NSArray *vs = (NSArray *)values;
            NSUInteger n = MIN(ks.count, vs.count);
            for (NSUInteger i = 0; i < n && !*outRefresh; i++) {
                CheckKeyValue(ks[i], vs[i], objects, depth + 1, outRefresh);
            }
            if (*outRefresh) return;
        }
        id archiveObjects = d[@"$objects"];
        if ([archiveObjects isKindOfClass:NSArray.class]) {
            NSArray *objs = (NSArray *)archiveObjects;
            for (id obj in objs) {
                ScanArchiveNode(obj, objs, depth + 1, outRefresh);
                if (*outRefresh) return;
            }
        }
        for (id key in d) {
            if ([key isEqual:@"$objects"] || [key isEqual:@"NS.keys"] || [key isEqual:@"NS.objects"]) continue;
            ScanArchiveNode(d[key], objects, depth + 1, outRefresh);
            if (*outRefresh) return;
        }
    } else if ([node isKindOfClass:NSArray.class]) {
        for (id item in (NSArray *)node) {
            ScanArchiveNode(item, objects, depth + 1, outRefresh);
            if (*outRefresh) return;
        }
    }
}

static NSString *FindRefreshTokenInObject(id obj, int depth) {
    if (!obj || depth > 8) return nil;
    if ([obj isKindOfClass:NSDictionary.class]) {
        NSDictionary *d = (NSDictionary *)obj;
        for (id key in d) {
            if (IsRefreshKey(key)) {
                NSString *s = StringFromArchiveValue(d[key], nil);
                if (s.length >= 20) return s;
            }
        }
        for (id key in d) {
            NSString *found = FindRefreshTokenInObject(d[key], depth + 1);
            if (found) return found;
        }
    } else if ([obj isKindOfClass:NSArray.class]) {
        for (id item in (NSArray *)obj) {
            NSString *found = FindRefreshTokenInObject(item, depth + 1);
            if (found) return found;
        }
    } else if ([obj isKindOfClass:NSData.class]) {
        NSData *data = (NSData *)obj;
        NSString *s = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        NSString *found = ExtractRefreshFromString(s);
        if (found) return found;
        id plist = [NSPropertyListSerialization propertyListWithData:data
            options:NSPropertyListImmutable format:NULL error:NULL];
        if (plist) {
            NSString *out = nil;
            NSArray *objs = [plist isKindOfClass:NSDictionary.class] && [plist[@"$objects"] isKindOfClass:NSArray.class]
                ? plist[@"$objects"] : nil;
            ScanArchiveNode(plist, objs, 0, &out);
            if (out) return out;
        }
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

static void UpdateClipboard(void) {
    NSString *idToken, *refreshToken;
    @synchronized (NSString.class) {
        idToken = gLastIdToken;
        refreshToken = gLastRefreshToken;
    }
    // Never overwrite the clipboard with a refresh-token-only value: the
    // dashboard needs the auth token too, so wait until an Authorization
    // request (or the refresh response id_token) arrives.
    if (!idToken.length) return;

    NSString *payload;
    if (refreshToken.length) {
        payload = [NSString stringWithFormat:@"auth: %@\nrefresh token: %@", idToken, refreshToken];
    } else {
        payload = [NSString stringWithFormat:@"auth: %@", idToken];
    }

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
        NSString *msg = (idToken.length && refreshToken.length)
            ? @"Auth + refresh token copied"
            : @"Auth token copied (refresh token not found yet)";
        ShowToast(msg);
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
    if (token.length < 20) return;
    @synchronized (NSString.class) {
        // A live securetoken refresh response always wins over keychain copies;
        // a keychain copy must not overwrite a token already seen in a response.
        if (fromResponse) {
            gRefreshFromResponse = YES;
        } else if (gRefreshFromResponse && gLastRefreshToken.length) {
            return;
        }
        if ([gLastRefreshToken isEqualToString:token]) return;
        gLastRefreshToken = token;
    }
    UpdateClipboard();
}

static void ScanDataForTokens(NSData *data) {
    if (!data.length) return;
    @try {
        id plist = [NSPropertyListSerialization propertyListWithData:data
            options:NSPropertyListImmutable format:NULL error:NULL];
        if (plist) {
            NSString *rt = nil;
            NSArray *objs = ([plist isKindOfClass:NSDictionary.class] && [plist[@"$objects"] isKindOfClass:NSArray.class])
                ? plist[@"$objects"] : nil;
            ScanArchiveNode(plist, objs, 0, &rt);
            if (rt.length) { SetRefreshToken(rt, NO); return; }
        }
        NSString *raw = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!raw) raw = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
        NSString *rt = ExtractRefreshFromString(raw);
        if (rt.length) SetRefreshToken(rt, NO);
        NSString *jwt = ExtractHoopJwt(raw);
        if (jwt.length) SetIdToken(jwt);
    } @catch (NSException *e) {
        // ignore malformed entries
    }
}

static void ScanKeychainForRefreshToken(void) {
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (now - gLastKeychainScan < 15.0) return;
    gLastKeychainScan = now;

    @try {
        NSDictionary *query = @{
            (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
            (__bridge id)kSecReturnAttributes: @YES,
            (__bridge id)kSecReturnData: @YES,
            (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitAll,
        };
        CFTypeRef result = NULL;
        OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
        if (status != errSecSuccess || !result) return;
        id items = (__bridge id)result;
        if ([items isKindOfClass:NSDictionary.class]) items = @[items];
        if ([items isKindOfClass:NSArray.class]) {
            for (NSDictionary *item in (NSArray *)items) {
                if (![item isKindOfClass:NSDictionary.class]) continue;
                id data = item[(__bridge id)kSecValueData];
                if ([data isKindOfClass:NSData.class]) ScanDataForTokens((NSData *)data);
                if (gLastRefreshToken.length) break;
            }
        }
        CFRelease(result);
    } @catch (NSException *e) {
        // keychain not accessible, JSON/defaults hooks still work
    }
}

static void ScanUserDefaultsForRefreshToken(void) {
    @try {
        NSDictionary *defaults = [[NSUserDefaults standardUserDefaults] dictionaryRepresentation];
        NSString *rt = FindRefreshTokenInObject(defaults, 0);
        if (rt.length) SetRefreshToken(rt, NO);
        NSData *d = [NSJSONSerialization isValidJSONObject:defaults]
            ? [NSJSONSerialization dataWithJSONObject:defaults options:0 error:NULL] : nil;
        if (d.length) {
            NSString *raw = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
            NSString *jwt = ExtractHoopJwt(raw);
            if (jwt.length) SetIdToken(jwt);
        }
    } @catch (NSException *e) {
    }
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

static void HandleRequest(NSURLRequest *request) {
    if (!request) return;
    NSString *token = TokenFromHeaders(request.allHTTPHeaderFields);
    if (token) SetIdToken(token);
    if (!gLastRefreshToken.length) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            ScanKeychainForRefreshToken();
            ScanUserDefaultsForRefreshToken();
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

// Firebase refreshes its ID token via securetoken.googleapis.com; the response
// JSON contains refresh_token (and the new id_token). Parsing goes through
// NSJSONSerialization in Firebase Auth, so this catches every refresh without
// depending on which HTTP stack made the call.
%hook NSJSONSerialization
+ (id)JSONObjectWithData:(NSData *)data options:(NSJSONReadingOptions)opt error:(NSError **)error {
    id obj = %orig;
    @try {
        NSString *rt = FindRefreshTokenInObject(obj, 0);
        if (!rt.length && data.length) {
            NSString *raw = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            rt = ExtractRefreshFromString(raw);
        }
        if (rt.length) SetRefreshToken(rt, YES);
        if ([obj isKindOfClass:NSDictionary.class]) {
            id idToken = ((NSDictionary *)obj)[@"id_token"];
            if ([idToken isKindOfClass:NSString.class] && IsHoopToken(idToken)) SetIdToken(idToken);
        }
    } @catch (NSException *e) {
    }
    return obj;
}
%end

// Firebase sometimes persists auth state in NSUserDefaults.
%hook NSUserDefaults
- (void)setObject:(id)value forKey:(NSString *)defaultName {
    %orig;
    @try {
        NSString *rt = FindRefreshTokenInObject(value, 0);
        if (rt.length) SetRefreshToken(rt, NO);
    } @catch (NSException *e) {
    }
}
%end

%ctor {
    %init;
}

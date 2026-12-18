#import <Foundation/Foundation.h>

// Hoop (com.dazz.hoop) token grabber - file-based version (no UI, no keychain,
// no Security, no timers, no pasteboard, no JSON hooks).
//
// It only remembers the Hoop Authorization token from live requests and writes
// a plain text file into Hoop's Documents folder:
//
//   Documents/hoop_tokens.txt
//
//   auth: <Firebase ID token>
//   refresh token: <refresh token if seen in a securetoken request body>
//
// Open Filza -> Apps -> Hoop -> Documents -> hoop_tokens.txt, copy the text and
// paste it into the Hoop Dashboard Add Account box.

static NSString *gLastToken = nil;
static NSString *gLastRefreshToken = nil;
static NSString *gLastWritten = nil;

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
    NSRegularExpression *keyRe = [NSRegularExpression regularExpressionWithPattern:
        @"(?i)refresh[_-]?token[\\\"'\\s:=&]+([A-Za-z0-9._\\-/+=]{20,})" options:0 error:NULL];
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

static void WriteTokensFile(void) {
    @try {
        NSString *token = nil, *rt = nil;
        @synchronized ([NSString class]) {
            token = gLastToken;
            rt = gLastRefreshToken;
        }
        if (!token.length) return;
        NSMutableString *content = [NSMutableString stringWithFormat:@"auth: %@\n", token];
        if (rt.length) [content appendFormat:@"refresh token: %@\n", rt];
        @synchronized ([NSString class]) {
            if ([gLastWritten isEqualToString:content]) return;
            gLastWritten = content;
        }
        NSArray *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
        if (!docs.count) return;
        NSString *path = [docs[0] stringByAppendingPathComponent:@"hoop_tokens.txt"];
        [content writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    } @catch (NSException *e) {
    }
}

static void HandleRequest(NSURLRequest *request) {
    if (!request) return;
    @try {
        NSString *token = TokenFromHeaders(request.allHTTPHeaderFields);
        BOOL changed = NO;
        if (token.length) {
            @synchronized ([NSString class]) {
                if (![gLastToken isEqualToString:token]) {
                    gLastToken = token;
                    changed = YES;
                }
            }
        }
        NSString *url = request.URL.absoluteString.lowercaseString;
        if (url.length && ([url containsString:@"securetoken"] || ![url containsString:@"identitytoolkit"] == NO)) {
            NSData *body = request.HTTPBody;
            if (body.length) {
                NSString *text = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
                NSString *rt = RefreshTokenFromText(text);
                if (rt.length) {
                    @synchronized ([NSString class]) {
                        if (![gLastRefreshToken isEqualToString:rt]) {
                            gLastRefreshToken = rt;
                            changed = YES;
                        }
                    }
                }
            }
        }
        if (changed || token.length) WriteTokensFile();
    } @catch (NSException *e) {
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

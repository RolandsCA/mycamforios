#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

// Grabs the BeFriend (com.guppir.swiprForFriends) session token out of the
// app's own outgoing API calls and copies it to the clipboard.
//
// The old grabber copied the token at the instant the header was *set*, which
// is before the header holds its final value, and it did it under a
// dispatch_once - so the first, half-built value it saw is what stayed on the
// clipboard for the whole app session. This one reads the header from the
// finished request instead, so the value is complete.
//
// The app sends `Authorization: Swipr <jwt>`.

static NSString *gLastToken = nil;

// The session token is a JWT: three dot-separated base64 parts starting eyJ.
static BOOL LooksLikeJWT(NSString *value) {
    if (value.length < 40) return NO;
    if (![value hasPrefix:@"eyJ"]) return NO;
    return [value componentsSeparatedByString:@"."].count == 3;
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
            // "Swipr <jwt>" or "Bearer <jwt>" - the app's own auth header.
            NSRange space = [trimmed rangeOfString:@" "];
            if (space.location != NSNotFound && space.location > 0) {
                NSString *scheme = [[trimmed substringToIndex:space.location] lowercaseString];
                if ([scheme isEqualToString:@"swipr"] || [scheme isEqualToString:@"bearer"]) {
                    NSString *rest = [[trimmed substringFromIndex:space.location + 1]
                        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                    if (rest.length) return rest;
                }
            }
            if (LooksLikeJWT(trimmed)) return trimmed;
        } else if (!fallback && LooksLikeJWT(trimmed)) {
            // A JWT under some other header name.
            fallback = trimmed;
        }
    }

    // Anything that is not a JWT is ignored on purpose: the app sends other
    // identifiers (Apple's "appl_..." analytics id, request ids) and those
    // change on every request.
    return fallback;
}

static void CopyToken(NSString *token) {
    @synchronized ([NSString class]) {
        if ([gLastToken isEqualToString:token]) return;
        gLastToken = token;
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        [UIPasteboard generalPasteboard].string = token;

        UIWindow *window = nil;
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class]) continue;
            for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
                if (candidate.isKeyWindow) { window = candidate; break; }
                if (!window) window = candidate;
            }
            if (window) break;
        }
        if (!window) return;

        UIViewController *controller = window.rootViewController;
        while (controller.presentedViewController) {
            controller = controller.presentedViewController;
        }
        if (!controller) return;

        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:@"Befriend Bot"
            message:@"Token copied to clipboard"
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [controller presentViewController:alert animated:YES completion:nil];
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

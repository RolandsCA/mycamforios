# BeFriend Token Grab (iOS tweak)

A jailbreak tweak for **Dopamine** (rootless, ElleKit) that watches the BeFriend
app's outgoing API calls, pulls the session token out of the `Authorization`
header and copies it to the clipboard. A toast says "Token copied to clipboard"
so you know it worked, and you can paste it straight into the panel.

It is the iPhone equivalent of the Android token extractor in
`Hoop Dashboard/Verify bot hoop/android-token-extractor/`.

## How it works

The app sends every request with `Authorization: Swipr <jwt>`. This tweak hooks
`-[NSURLSessionTask resume]` and reads the header off the **finished** request,
so it catches every call the app makes whatever built it (NSURLSession,
Alamofire, a React Native bridge, upload tasks, background sessions).

### What the old grabber (1.0.0) got wrong

Decompiled with Zword, the old `com.befriend.tokengrabber` did this:

```objc
// NSMutableURLRequest setValue:forHTTPHeaderField:
%orig;
if ([field isEqualToString:@"Authorization"] && [value hasPrefix:@"Swipr "]) {
    copyToken([value substringFromIndex:6]);   // copyToken uses dispatch_once
}
```

Two problems, and together they explain a token that arrives cut short:

1. It copies **while the header is being set**, not after the request is
   finished - so it can see a value that is not the final one.
2. `copyToken` wraps the work in `dispatch_once`, so only the **first** value it
   ever sees is copied, for the rest of the app's lifetime.

It also looked the header up with an exact-case subscript, so a lowercase
`authorization` header was missed entirely.

This version reads the header from the completed request, looks it up
case-insensitively, takes everything after the `Swipr `/`Bearer ` scheme, and
re-copies whenever the token actually changes (so a refresh updates the
clipboard too).

## Requirements

- iOS 16 or newer, jailbroken with **Dopamine** (rootless)
- **ElleKit** (Dopamine installs it, and provides the `mobilesubstrate` package
  the tweak depends on)
- The BeFriend app installed from the App Store - bundle id
  **`com.guppir.swiprForFriends`** (`com.guppir.swipr` is in the filter too)
- `developer mode` enabled if iOS asks for it

## Install

1. Get `BefriendTokenGrab_1.0.0_iphoneos_arm64.deb` (see **Build** below).
2. AirDrop / email / Telegram it to the phone, or put it in iCloud Drive.
3. Tap it on the phone - Sileo (or Filza) opens and offers to install it.
4. If Sileo is not the handler: open Filza, tap the .deb, install.
5. Kill the BeFriend app (swipe it away) so the tweak is injected on next launch.

## Use

1. Open BeFriend and let it load - the first API call is enough.
2. A toast appears: **Token copied to clipboard**.
3. Paste it into the panel (`web/app.py` stores the raw token in `Value`, the
   C# app in the token field).

The token changes when the app refreshes it, so the clipboard updates and the
toast shows again when that happens.

## Build

### GitHub Actions (no Mac needed)

The `build-tweak.yml` workflow in the repo root builds the .deb on GitHub's
macOS runners. Open **Actions -> Build BeFriend token grabber -> Run workflow**,
then download the `BefriendTokenGrab-deb` artifact.

### On a Mac with Theos

```bash
export THEOS=~/theos
git clone --depth 1 https://github.com/theos/theos.git $THEOS
cd $THEOS && bash bin/install-theos $THEOS
cd ios-token-grabber
export THEOS=~/theos
make package FINALPACKAGE=1
```

The .deb lands in `packages/`.

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| No toast at all | The filter only injects into `com.guppir.swipr`. If your build has a different bundle id, change `BefriendTokenGrab.plist` and `INSTALL_TARGET_PROCESSES` in the Makefile and rebuild. |
| Toast says nothing copied | The app had not made an API call yet - open a screen that loads data (feed, profile) and wait for it. |
| Tweak does not load | Check `Settings -> General -> VPN & Device Management` or the Sileo list: ElleKit has to be installed. On rootless, a tweak needs `Depends: ellekit`. |
| Clipboard empty | iOS 16 shows a paste notification; tap it to paste. |

## Files

| File | |
| --- | --- |
| `Tweak.xm` | the hooks and the toast |
| `BefriendTokenGrab.plist` | filter - injects only into the BeFriend app |
| `control` | package metadata, depends on ElleKit |
| `Makefile` | Theos build, arm64, deployment target 16.0 |

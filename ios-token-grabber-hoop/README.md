# Hoop Token Grab (iOS tweak)

Jailbreak tweak for **Dopamine** (rootless, ElleKit) that copies the Hoop
Firebase **ID token** and **refresh token** to the clipboard. It is the Hoop
counterpart of `../ios-token-grabber` (BeFriend).

## How it works

Hoop sends every API call with `Authorization: Bearer <Firebase ID token>`.
The tweak hooks `-[NSURLSessionTask resume]` and reads the header from the
finished request, so it catches every call regardless of the HTTP stack.

The long-lived **Firebase refresh token** is picked up from:
- the `securetoken.googleapis.com` refresh response (`refresh_token` / `id_token`)
  via a `NSJSONSerialization` hook,
- Hoop's keychain entries (Firebase Auth archive) and `NSUserDefaults`.

Clipboard format (pasted straight into Hoop Dashboard → Add Account → Bearer Token):

```text
auth: <Firebase ID token>
refresh token: <Firebase refresh token>
```

The dashboard parses both lines and stores the refresh token for the **Refresh
Token** button. When the refresh token isn't known yet, the clipboard has just
`auth: <id token>`.

A value is accepted only when it is a three-part JWT whose payload names
**both** `securetoken.google.com` and `hoop` (the ID token of Firebase project
`hoop-prod`). App Check tokens and Apple `appl_…` request ids can never match,
and only the `Authorization` header is read.

## Requirements

- iOS 16+, jailbroken with Dopamine
- ElleKit (`mobilesubstrate` provider)
- Hoop installed from the App Store (`com.dazz.hoop`)

## Install / use

1. Build the `.deb` (see below) and install it on the phone (Sileo/Filza).
2. Kill Hoop and reopen it.
3. A toast appears: **Token copied to clipboard**.
4. Paste it into the Hoop Dashboard (token field) together with the account's
   `device_id` / `user_uid`.

## Build with GitHub Actions (no Mac needed)

The workflow is in `.github/workflows/build-tweak.yml` and builds the `.deb`
on a macOS runner with Theos.

1. Create a new GitHub repo and push this folder as the repo root
   (or copy the workflow into your existing tweak repo's `.github/workflows/`).
2. Repo -> **Actions** -> **Build Hoop token grabber** -> **Run workflow**.
3. When it finishes, open the run and download the artifact
   **`HoopTokenGrab-deb`** - it contains `com.hoop.tokengrabber_1.0.0_iphoneos-arm64.deb`.
4. Send the `.deb` to the phone and install it with Sileo/Filza, then kill and
   reopen Hoop.

## Build on a Mac with Theos

```bash
export THEOS=~/theos
cd ios-token-grabber-hoop
make package FINALPACKAGE=1
```

The `.deb` lands in `packages/`.

## Files

| File | |
| --- | --- |
| `Tweak.xm` | hooks + token validation + toast |
| `HoopTokenGrab.plist` | filter: injects only into `com.dazz.hoop` |
| `control` | package metadata |
| `Makefile` | Theos build (arm64, iOS 16.0, rootless) |

# Emulate Camera

An iOS app that shows a picture from your library as if the camera were live, so you can take a "photo" or "video" of it and send it to your friends.

No jailbreak, no fake hardware: the picture is rendered by the app itself.

## How it works

1. Tap **Emulate Camera** -> the system photo picker opens (no photo library permission needed).
2. Pick a picture -> it becomes the camera feed, with a slow zoom so it looks alive.
3. **Shutter button** -> shares a picture of the camera screen, exactly as it looks.
4. **Red button** -> records a 5 second clip with the slow zoom (no camera chrome, so it reads as a real video).
5. The bottom-left thumbnail opens the picker again to swap pictures.

Every shot is also saved to your photo library, and the share sheet opens right after so you can send it on.

---

## Get the .ipa

You need a Mac with Xcode to compile an iOS app. Two ways to do it without owning a Mac:

### Option A - GitHub Actions (free, works from Windows)

1. Create a free GitHub account and a new (empty) repository.
2. Upload this folder to it. Easiest on Windows: install **GitHub Desktop**, choose *File > Add local computer*, and point it at this folder, then *Publish repository*. (No Git installed? The GitHub website also accepts drag and dropped files, but it flattens folders - GitHub Desktop is the easy path.)
3. Open the **Actions** tab, pick **Build IPA**, click **Run workflow**.
4. When it finishes, download the `EmulateCam-ipa` artifact from the run summary. Unzip it: you get `EmulateCam.ipa`.

### Option B - a Mac (any Mac, ~2 minutes)

```bash
./scripts/build-ipa.sh
```

That produces `EmulateCam.ipa` in the project folder. It needs Xcode 14 or newer; the app targets iOS 16.0 so it runs on iPhone 8 / iOS 16.7.16.

### What the script does

`xcodebuild` builds the app for the device (arm64) with signing turned off, then the `.app` is zipped as `Payload/EmulateCam.app` inside `EmulateCam.ipa`. That is exactly the layout Impactor expects:

- the archive is a plain zip
- it contains `Payload/EmulateCam.app/Info.plist` (two slashes, no wrapping folder)
- `CFBundleIdentifier`, `CFBundleDisplayName` and `CFBundleShortVersionString` come from that plist, and Impactor lets you rewrite all three
- the icon is read from `CFBundleIcons` in the same plist
- the app ships **unsigned** - Impactor signs it with your Apple ID itself

## Install it with Impactor

Impactor (the Rust one at `declaration/impactor`, now `khcrysalis/Impactor`) is a cross-platform sideloader: it registers your iPhone with Apple, asks Apple for a certificate and a provisioning profile using **your** Apple ID, signs the ipa with `apple-codesign-rs`, and installs it over USB with `idevice`.

1. Install Impactor for Windows. It needs **iTunes installed** for the Apple device drivers.
2. On the iPhone: **Settings > Privacy & Security > Developer Mode > On**, then reboot and confirm. iOS 16 refuses sideloaded apps until this is on.
3. Plug in the iPhone, unlock it, tap **Trust** when it asks about the computer.
4. In Impactor, open the gear icon -> **Add Account** -> your Apple ID (a free one is fine; two-factor codes come from your other devices).
5. Pick the iPhone in the device dropdown.
6. Drag `EmulateCam.ipa` into Impactor.
7. Optional but fun: rename the app and change its icon on the package screen, so it shows up on the home screen as something innocent.
8. Press **Install**. Impactor requests the certificate, registers the device, signs the app and pushes it over.
9. On the iPhone: **Settings > General > VPN & Device Management** -> tap your Apple ID -> **Trust**.

### Free account limits (Apple's rules, not Impactor's)

- The app stops launching after **7 days** unless you refresh it. Impactor has an **Auto Refresh** option (still beta) that re-signs it while the phone is plugged in.
- **3 sideloaded apps** maximum.
- A paid developer account gives 365 days and no app limit.

## Files

| File | What it does |
| --- | --- |
| `EmulateCam/EmulateCamApp.swift` | App entry point |
| `EmulateCam/ContentView.swift` | Home screen + photo picker |
| `EmulateCam/FakeCameraScreen.swift` | The fake camera UI, the picture capture |
| `EmulateCam/Media.swift` | Video recorder, share sheet, photo library saving |
| `scripts/build-ipa.sh` | Builds the ipa on a Mac |
| `.github/workflows/build-ipa.yml` | Builds the ipa on GitHub's macOS runners |

## Honest limits

- iOS does not let an app feed a fake camera into other apps (WhatsApp, Instagram) without a jailbreak. Everything here happens inside this app.
- The "video" is the still picture with a slow zoom, not a real recording.
- The video takes a few seconds to encode on an iPhone 8.
- The code was written on Windows and has never been compiled. Expect to fix a warning or two on the first build.

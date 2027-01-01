# Booth Studio for the Mac App Store

The App Store version of Booth is **Quick Vocal**: drop in a beat, sing over it, pick a vocal sound, check the mix and
save a mastered song. It needs no music program, no internet and no AI. The studio (guided steps, Ask Booth, versions)
drives an Ardour build that an App Store app can't start, so it stays in the build-from-source app and in the
direct-download build.

Files used by `scripts/build-appstore.sh`:

| File | What it is |
|---|---|
| `Info.plist` | The app's Info.plist. The script fills in the bundle ID, version and build number. Display name: **Booth Studio**. |
| `Booth-AppStore.entitlements` | App Sandbox, the microphone, `~/Music` for songs, and files the singer picks or drops in. No network. |
| `Booth-DeveloperID.entitlements` | Direct download outside the App Store: hardened runtime with the microphone, no sandbox, the whole app. |
| `PrivacyInfo.xcprivacy` | Privacy manifest: no tracking and no data collected; UserDefaults and free disk space reasons. |

## What the App Store build changes

Built with `-DAPPSTORE`:

* The window is Quick Vocal and nothing else. There's no Settings window and no Open in Ardour command.
* Booth never starts or installs another program, and doesn't download llama.cpp or a model (Guideline 2.5.2).
* Songs stay in `~/Music/Booth`, through the Music folder entitlement.

Every build now asks before Ask Booth sends anything to Claude: **Send my asks to Claude** in Settings has to be on
(Guideline 5.1.2(i)). The App Store build has no Ask Booth, so this only matters in the other builds.

## Build

On a Mac with Xcode 16 or later, the certificates in your login keychain and the provisioning profile downloaded:

```bash
swift build && swift test          # the app, Booth's own tests, and the sound engine's tests
TEAM_ID=ABCDE12345 PROFILE=~/Downloads/Booth_Studio_Mac_App_Store.provisionprofile \
  VERSION=1.0.0 ./scripts/build-appstore.sh appstore
# then drag build/BoothStudio.pkg into Transporter

NOTARY_PROFILE=booth ./scripts/build-appstore.sh developer-id   # notarized zip for a website download
```

To try the App Store version without signing it: `APPSTORE=1 ./scripts/build-app.sh`, then `open build/Booth.app`
(it needs the app bundle, which carries the microphone permission text). The script builds for Apple silicon and Intel, signs and checks the signature. It uploads nothing.

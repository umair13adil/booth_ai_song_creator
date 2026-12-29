# Booth Studio for the Mac App Store

Files used by `scripts/build-appstore.sh`:

| File | What it is |
|---|---|
| `Info.plist` | The app's Info.plist. The script fills in the bundle ID, version and build number. Display name: **Booth Studio**. |
| `Booth-AppStore.entitlements` | App Sandbox, microphone, network client (Claude, and Ollama or LM Studio on 127.0.0.1), `~/Music` for songs, and files the singer picks. |
| `Booth-DeveloperID.entitlements` | Direct download outside the App Store: hardened runtime with the microphone, no sandbox. |
| `PrivacyInfo.xcprivacy` | Privacy manifest: no tracking; "Other user content" sent to Anthropic only when the singer turns on Ask Booth with Claude; UserDefaults and free disk space reasons. |

## What the App Store build changes

Built with `-DAPPSTORE`:

* Booth never starts or installs another program. It doesn't download llama.cpp or a model file of its own. Ask Booth
  on this Mac uses Ollama or LM Studio when the singer already has one running, and can still ask Ollama to pull a model.
  (App Review Guideline 2.5.2: apps may not download or run code.)
* Songs stay in `~/Music/Booth`, through the Music folder entitlement.

Every build now asks before Ask Booth sends anything to Claude: **Send my asks to Claude** in Settings has to be on
(Guideline 5.1.2(i) on sharing personal data with a third-party AI).

## Still in the way of App Review

Every way to start a song except **Jam live** needs the Ardour fork built from source, and Keep this jam does too.
A sandboxed App Store app can't launch that build, and Guideline 2.4.5 doesn't let an App Store app depend on
installing other software. The App Store build needs a way to make a song without Ardour before it can pass review.

## Build

On a Mac with Xcode 16 or later, the certificates in your login keychain and the provisioning profile downloaded:

```bash
TEAM_ID=ABCDE12345 PROFILE=~/Downloads/Booth_Studio_Mac_App_Store.provisionprofile \
  VERSION=1.0.0 ./scripts/build-appstore.sh appstore
# then drag build/BoothStudio.pkg into Transporter

NOTARY_PROFILE=booth ./scripts/build-appstore.sh developer-id   # notarized zip for a website download
```

The script builds for Apple silicon and Intel, signs, and checks the signature. It uploads nothing.

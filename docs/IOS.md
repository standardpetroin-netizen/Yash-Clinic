# Yash Clinic on iPhone

The app is the same Flutter code on Android, iPhone and the web. One code opens the
desk that code belongs to.

## The iPhone project is in the repo

`app/ios/` is a complete Xcode project:

| What | Value |
| --- | --- |
| Bundle id | `in.yashclinic.yash_clinic` (same as Android) |
| Display name | Yash Clinic |
| Deployment target | iOS 15 and newer |
| Icon | the clinic mark, all iPhone and iPad sizes, no alpha channel |
| Launch screen | ivory-blue ground with the clinic mark (no white flash) |
| Permissions declared | camera, photo library (read and add), microphone, speech, location, Bluetooth |
| Privacy manifest | `Runner/Resources/PrivacyInfo.xcprivacy`, no tracking, health and contact data for app functionality |
| Encryption | `ITSAppUsesNonExemptEncryption = false` (HTTPS only) |

Push needs no `GoogleService-Info.plist`: the app reads the Firebase config from
`/api/public/firebase-config` at run time. For iOS, Firebase still needs an APNs key
pasted in the Firebase console (Project settings -> Cloud Messaging -> Apple app
configuration), otherwise `getToken()` returns an error and the app carries on
without push. Nothing crashes.

## Building the .ipa

Apple only allows an iOS binary to be built on macOS with Xcode. A Linux server
cannot produce one. Two ways to get the file:

### 1. On any Mac, one command

```bash
./scripts/build-ios.sh            # unsigned .ipa
./scripts/build-ios.sh --signed   # App Store / TestFlight (needs APPLE_TEAM_ID)
```

The unsigned file lands in `dist/yash-clinic-<version>-unsigned.ipa`. Install it on
an iPhone with AltStore or Sideloadly, which re-sign it with the owner's own Apple
ID (free Apple ID works, the app then needs re-signing every 7 days; a paid developer
account signs for a year).

### 2. On GitHub's Mac runner, free

`docs/ci/ios-ipa.yml` is ready. GitHub refuses to let an API token create files under
`.github/workflows/`, so it has to be added once through the web UI:

1. Open https://github.com/standardpetroin-netizen/Yash-Clinic
2. Add file -> Create new file, name it `.github/workflows/ios-ipa.yml`
3. Paste the contents of `docs/ci/ios-ipa.yml`, commit.

After that, Actions -> "iOS ipa" -> Run workflow builds the .ipa in about six
minutes, and every `v*` tag also attaches the .ipa to that release, next to the APK.
The download then sits at
`https://github.com/standardpetroin-netizen/Yash-Clinic/releases/latest/download/yash-clinic-2.6.1-unsigned.ipa`.

## Without any build at all: install the web app on the iPhone today

Safari -> open https://justdeal24x7.com/app -> Share -> **Add to Home Screen**.
It gets the clinic icon, the name Yash Clinic, a full-screen window with no browser
bars, and the same desks. This needs no Apple account and no .ipa.

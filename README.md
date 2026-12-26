# mac-app-kit

How the w0ts Mac apps are packaged, signed, released and updated: one place instead of a copy in each repo.

| Path | What |
|---|---|
| `.github/workflows/release.yml` | The release, called by each app on a tag `vX.Y.Z`: tests, build, sign, notarize, DMG and zip, GitHub Release |
| `scripts/` | `package.sh` (notarize, `.dmg`, `.zip`, checksums), `sign.sh`, `keychain.sh` (the certificate on a CI Mac) |
| `dmg/` | The disk image and its window: background, places of the icons. Opens no Finder window |
| `opener/` | A tiny app for a disk image that opens a folder in the user's own home, which a link cannot do |
| `Sources/AppUpdater/` | Swift package: "Update to …" in the app, installed in place from the release's zip |

## Use it in an app

1. **`mac-app.json`** in the app's repo:

   ```json
   {
     "name": "Caps Canaveral",
     "app": "build/release/Caps Canaveral.app",
     "file": "Caps-Canaveral-v{version}",
     "dmg": { "accent": "#ff6b3d", "icon": "AppIcon.icns", "hint": "Drag the app into Applications, then press Caps Lock." }
   }
   ```

   `icon` is in the app's `Contents/Resources`. Optional: `extras`, a folder whose contents go beside the app (then
   `dmg.extras` names the one that gets a place below, e.g. `["Licences"]`). For any other window give `dmg.items`
   (`name`, `x`, `y`, and `link` for a symlink), `arrows` (`from`, `to`, `y`), `labels` (`text`, `x`, `y`), `width`,
   `height`, `iconSize`.

2. **`.github/workflows/release.yml`** in the app's repo:

   ```yaml
   on:
     push:
       tags: ['v[0-9]+.[0-9]+.[0-9]+']
     workflow_dispatch:
   jobs:
     release:
       permissions:
         contents: write
       uses: w0ts/mac-app-kit/.github/workflows/release.yml@v1
       with:
         test: swift test -j "$JOBS"
         build: scripts/build-release.sh
       secrets: inherit
   ```

   `build` leaves the signed app where `mac-app.json` says, with version `$VERSION`. It gets `DEVELOPER_ID_APP`,
   `DEVELOPMENT_TEAM`, `CODESIGN_KEYCHAIN`, `BUILD_NUMBER` and `JOBS`. An app that Xcode does not sign can use
   `.mac-app-kit/scripts/sign.sh <app> <entitlements.plist>`.

3. **Updates**, for a Swift app: add the package and

   ```swift
   let updater = Updater(UpdateSource(name: "Caps Canaveral", repo: "w0ts/caps-canaveral", zipPrefix: "Caps-Canaveral-"))
   updater.start()                 // at launch, then every six hours
   updater.updateItem()            // for the top of the menu; nil when there is nothing newer
   updater.settingItem()           // the "Check for updates" switch
   ```

   The new version is copied completely and checked before it takes the old one's place, and the widgets the user has
   placed stay.

   It only installs a zip from that repo's releases whose checksum GitHub confirms, and whose app is a newer version of
   the same app, signed by the same team.

4. **An app with widgets** calls `WidgetKeeper`, or macOS deletes the placed widgets when somebody drags a new copy over
   the old one in Finder:

   ```swift
   if AppInstaller.isInstalled(source) { WidgetKeeper.appLaunched() }   // at launch
   if AppInstaller.isInstalled(source) { WidgetKeeper.appQuits() }      // in applicationWillTerminate
   ```

5. **An app that installs itself** when it is opened from its disk image, instead of being dragged:

   ```swift
   if AppInstaller.takesOver(source) { return }   // first in applicationDidFinishLaunching
   ```

   Its disk image needs no Applications folder and no arrow: give `dmg.items` with only the app (and any extras),
   `"arrows": []` and a fitting `hint`.

## Check a disk image by hand

```bash
dmg/make-dmg.sh mac-app.json <folder with the app> /tmp/test.dmg
swift test && Tests/disk-image.sh
```

## Versions

`1.x.y` tags are for the Swift package; `v1` moves with them and is what the workflow uses.

MIT.

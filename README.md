# Arche

Independent mobile client for OpenCloud. Arche talks directly to each account's own instance.

## Overview

| Files | Spaces | Destination picker | Transfers |
| --- | --- | --- | --- |
| <img src="docs/illustrations/files.png" alt="List of files and folders" width="200"> | <img src="docs/illustrations/spaces.png" alt="List of project spaces" width="200"> | <img src="docs/illustrations/share.png" alt="Creating a folder in the destination picker" width="200"> | <img src="docs/illustrations/transfers.png" alt="Transfer list with progress" width="200"> |

Screenshots are rendered in English with a fictional account and sample files.

The [presentation site](https://simon-verbois.github.io/arche/) also covers the readers, Android sharing and offline use, in the app's seven languages.

## Development

Android prerequisites: Flutter 3.47, JDK 17 or later, Android SDK 36 and a device or emulator.

```sh
flutter pub get
flutter devices
flutter run -d <device>
```

In a `flutter run` session, `r` hot-reloads the UI and Dart code and `R` restarts the app. Native Kotlin, manifest or dependency changes need a rebuild.

```sh
scripts/check.sh
flutter build apk --debug
```

To release from a clean `main` branch, fill in the `[Unreleased]` section of
[CHANGELOG.md](CHANGELOG.md), then run `scripts/release.sh`. The script picks the
next `YYYY.W.ID` number of the ISO week, runs `scripts/check.sh` (format, analysis,
tests), updates `VERSION`, then pushes the commit and the tag together. Forgejo
runs the same checks on pull requests. On version tags it builds and signs the APK
and publishes the source and the APK to GitHub.
The job runs on the `arche-android` runner label, whose image (Flutter, Android SDK,
JDK, `gh`) is defined in `.forgejo/image` and rebuilt with `.forgejo/image/build.sh <tag>`
when a pinned version changes.

## Updates

On Android, Arche checks the project's latest GitHub release at launch (the check can be turned off in Settings) and offers a newer version once. Settings → Updates checks on demand, downloads `eu.arche.arche_<code>.apk`, verifies its SHA-256 against the hash GitHub publishes (or `SHA256SUMS`) and hands it to the system installer. Android only accepts the update if it is signed with the same key as the installed app. Only the repository's own `releases/download/<tag>/` files are accepted. The first release containing this feature has to be installed by hand. This is a feature of the GitHub APK only: it is compiled in with `flutter build apk --dart-define=ARCHE_SELF_UPDATE=true` (what the release pipeline does), which also adds the `REQUEST_INSTALL_PACKAGES` permission. Without that flag (F-Droid, Play Store, `flutter run`) neither the check nor the permission exist, and the store updates the app. The download has its own notification category and follows the Notifications setting.

## Signing in

Enter the instance's HTTPS URL, then authenticate in the browser. Arche discovers the issuer, client ID and scopes through WebFinger and uses the OIDC flow with PKCE. The instance must allow the OpenCloud Android client's redirect to `oc://android.opencloud.eu`. An OpenCloud app token can also be used.

External images in Markdown documents are blocked by default. They can be allowed in the reader settings. On iOS, a privacy screen hides the content in the app switcher.

## Testing against an OpenCloud instance

The Android integration test covers WebDAV, Graph and UI flows against a test instance. Prepare a project space and the files `Documents/README.md` and `Notes.txt` in the account's personal files. Prepare a local JSON file with `ARCHE_TEST_SERVER`, `ARCHE_TEST_USER`, `ARCHE_TEST_TOKEN` and `ARCHE_TEST_CA` (a Base64-encoded PEM certificate).

```sh
flutter test integration_test/opencloud_test.dart -d <device> --dart-define-from-file=/path/to/fixture.json
```

The test certificate is loaded by the integration test only. Use a dedicated account and instance: the scenario creates temporary files and an ephemeral share link.

## Editing and Android transfers

The menu of an editable TXT or Markdown file opens the built-in editor, which accepts UTF-8 text up to 4 MB. In Markdown, the image button embeds a gallery photo at the cursor as a base64 `data:` image, reduced to at most about 300 KB of text. A save joins the transfer queue and keeps the starting version as a server-side condition. On conflict, the local edit can be uploaded under another name from the Tasks tab.

Android schedules the resumption of transfers and the refresh of pinned copies after the process ends, depending on network availability and system constraints. After a force stop from Android settings, Arche must be reopened to re-enable these tasks. Direct downloads, transfers and sync use separate notification channels, adjustable from Arche's or Android's settings.

On Android, each Arche space appears in the file picker and in the Files app. A file that is not on the phone is downloaded when opened, a pinned offline copy is used without network, and files dropped or edited by another app are uploaded in the background. If the file changed on the server in the meantime, the local edit is kept in a "conflict" copy. The "Show in the Files app" setting hides this provider, which is also hidden while the app lock is on.

Shares received from other Android apps are limited to 50 files, 2 GiB per file and 2 GiB in total. The limit does not apply to imports from the file picker.

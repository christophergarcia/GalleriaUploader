<h1 align="center">
  <img src="Website/assets/icon-256.png" width="80" alt=""><br>
  Galleria Uploader
</h1>

<p align="center">Send photos from an iPhone, iPad, or Mac straight to an album on your own Galleria site. Pick images in Photos or Files, drop them into the Mac menu bar app, or share them from Finder.</p>

<p align="center">
  <a href="https://cmgarcia.com/galleriauploader/">Product page</a> ·
  <a href="https://cmgarcia.com/galleriauploader/#tour">iOS and Mac tour</a> ·
  <a href="https://cmgarcia.com/">Christopher Garcia’s gallery</a>
</p>

<p align="center">
  <img src="Website/assets/ios_light.png" width="32%" alt="iPhone photo picker and upload queue for the Sierra Nevada album">
  &nbsp;
  <img src="Website/assets/mac_popover.png" width="50%" alt="Mac menu bar window with a drop area, album picker, and per-photo upload progress">
</p>

## Upload your first photos

You’ll need a [Galleria server](https://github.com/BuiltByTed/Galleria) and an account with permission to upload photos.

1. **Choose your server first.** Expand **Server URL** on the sign-in screen. The default is `https://cmgarcia.com`. If you host your own gallery, replace it with your site’s HTTPS address before entering credentials.
2. **Sign in.** Use your Galleria username or email and password. If prompted, enter a six-digit authentication code or a backup code. **Stay signed in (Keychain)** saves your password in Apple Keychain.
3. **Choose a destination.** Select a **Target Album** or use the **+** button to create a new one.
4. **Add photos.** On iPhone or iPad, pick from Photos or import from Files. On Mac, drop images into the menu bar window or use the Share extension in Finder.
5. **Check the album name on the upload button**, then start the transfer. If a photo fails, start the upload again with the same album selected. The queue skips completed items and retries failed ones.

## What happens to each file

| Input | What the app sends |
| --- | --- |
| JPEG, PNG, GIF | The original image bytes with a cleaned-up filename |
| HEIC, HEIF, WebP, TIFF, and supported RAW files | A JPEG converted on the device with ImageIO at 92% quality |

[ImageNormalizer](Shared/ImageNormalizer.swift) makes local preview thumbnails and preserves supported image metadata during conversion. **Check metadata before publishing** if you want to keep location or camera details private. The app can carry that information into the uploaded file.

[UploaderStore](Shared/UploaderStore.swift) keeps the selected album and the last 20 successful uploads separately for each server and identified account. [GalleriaClient](Shared/GalleriaClient.swift) handles sign-in, album selection, and multipart uploads directly to the configured server.

**Upgrading from 1.0** may require signing in again and selecting your album. Earlier saved logins, album choices, and upload history remain on the device. The app leaves them unused because it cannot verify which server and account they belong to. New saved passwords are tied to the server address and username. Editing either clears the password and verification code fields.

## Run in Xcode

Open `GalleriaUploader.xcodeproj` in Xcode and choose a shared scheme. Both build with Xcode 27.2.

| Scheme | Destination | What runs |
| --- | --- | --- |
| `GalleriaUploader` | iOS or iPadOS 17 or later | The Photos and Files uploader |
| `GalleriaUploaderMac` | macOS 14 or later | The menu bar app with its [Share extension](macOS/ShareExtension/) |

Press **⌘R** to run. For a signed build, select your development team for the app and any embedded extension. On Mac, look for the app in the menu bar.

```sh
xcodebuild -project GalleriaUploader.xcodeproj -scheme GalleriaUploader \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project GalleriaUploader.xcodeproj -scheme GalleriaUploaderMac \
  -destination 'generic/platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

## Offline tests

### Every build

Every iOS, Mac and Share extension build depends on `GalleriaChecks`. It runs the [regular XCTest suite](Tests/GalleriaUploaderTests.swift) on the Mac before compiling app sources, including incremental and Release builds. SwiftPM reuses compiled host objects and excludes the fuzz harness from these builds. The tests use synthetic images, an intercepted URL session and isolated preferences. Run `Scripts/check.sh --quick` for the same checks independently. When adding shared source files or regular host tests, include them in [the sandbox input list](Scripts/Checks.xcfilelist).

### Pushes

Committing runs no extra tests. Install the [pre-push hook](Scripts/pre-push) once per clone after setting up the browser dependencies below. The hook checks each distinct outgoing revision in a clean directory on a disposable iPhone 17 Simulator and in Chrome. Include the scripts and test sources in the outgoing commit. Uncommitted changes stay out of the run.

```sh
install -m 755 Scripts/pre-push "$(git rev-parse --git-path hooks/pre-push)"
```

The hook uses `~/.cache/app-checks/venv/bin/python` by default. Set `APP_CHECKS_PYTHON` to an absolute Python path for another virtual environment.

Run `Scripts/verify.sh --push` with one iPhone Simulator booted or pass its identifier as `Scripts/verify.sh --push "$SIM_UDID"`. The command runs the shared host suite with [100,000 seeded cases](Tests/UploaderFuzzTests.swift) once. Each app build still runs its regular unit checks. The iOS Simulator, Mac menu and Share extension receive functional and accessibility checks. Performance limits apply at release.

The review uses a short queue for the contrast audit, keeping both ready and completed statuses above the upload bar. It uses 64 synthetic items for enlarged text, scrolling, navigation and queue edits. Run `Scripts/verify-mac.sh --push` for just the Mac UI and accessibility checks. The [Mac review](Scripts/verify-mac.sh) builds the Mac app and extension, then hosts their actual SwiftUI views in an isolated optimized harness. It checks button names, enabled states and frames, verifies that the first filename is visible with at least 4.5 to 1 contrast in both views, drives queue actions with seed `20261224`, and checks share cancellation. The harness avoids the system share picker and makes no uploads.

### Before release

Run [`Scripts/verify.sh`](Scripts/verify.sh) or `Scripts/verify.sh "$SIM_UDID"` for the complete push suite plus performance checks. The command uses a Release build and checks measurements in a fresh Xcode result bundle. Tested with Xcode 27 and Python 3.

The Simulator limits are 8 seconds to usable content and 9 seconds for the first and each repeated fast swipe pair, including XCTest waits. The check also requires at least two recorded measurements of each metric. Peak physical memory must stay at or below 96 MB and scroll plus deceleration at or below 3.4 seconds. On the Mac, limits are 3 seconds to the first usable menu, 256 MB peak process RSS and 1 second per scroll round trip including settling. The Mac-only command is `Scripts/verify-mac.sh`. Screen-reader review and physical-device profiling remain separate.

### Product page

Install Google Chrome and run `python -m pip install playwright==1.66.1 axe-playwright-python==0.1.10` in a Python 3.12 virtual environment. For pushes, run `python Scripts/check_web.py --push`. For a full release review, run `Scripts/verify.sh && python Scripts/check_web.py`.

[The browser checks](Scripts/check_web.py) load only local files. They exercise light and dark previews, playback, keyboard and touch navigation, reduced motion, and axe WCAG audits on phone and desktop layouts. They check that the GitHub link includes its visible label, the header wraps at 200% text size and small accent text meets the 4.5 to 1 contrast minimum. Use `--seed 20261224` to replay the tour order.

Release limits are 2.5 seconds to usable controls, 32 MiB of JavaScript heap sampled before and after interaction, and 500 ms to respond to each fast scroll.

### Host replay and manual inspection

Run the full host suite independently from the repository root with Xcode selected.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
Scripts/check.sh --full
GALLERIA_FUZZ_SEED=42 Scripts/check.sh
```

The default seed is `20261224`. Replace `42` with the decimal seed from a failure to replay it. Each pass exercises 80,000 queue and progress scenarios, 10,000 filename boundaries, 9,750 album decoding cases, and 250 save, retry, and recovery sequences. Without a seed or `--full`, `Scripts/check.sh` runs the regular suite.

Choose an iPhone Simulator in the iOS scheme and press **⌘U** to build a fresh test app and run the hosted suite and [UI test](Tests/UI/GalleriaUploaderUITests.swift). The UI test uses seed `20261224` to vary account navigation, album selection, queue edits, and fast swipes. Add `-GalleriaOffline` to the launch arguments to inspect its 64-item sample queue manually in Simulator or Debug builds. The fixture disables Keychain access and intercepts network requests.

## License

The [MIT License](LICENSE) permits free use, modification, and distribution, including in commercial products. Keep Christopher Garcia’s copyright notice and the MIT permission notice in all copies or substantial portions of the software.

The [Galleria server](https://github.com/BuiltByTed/Galleria/blob/master/LICENSE) has its own license.

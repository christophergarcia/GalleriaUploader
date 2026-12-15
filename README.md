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

[UploaderStore](Shared/UploaderStore.swift) tracks each transfer and saves the last 20 successful uploads locally. [GalleriaClient](Shared/GalleriaClient.swift) handles sign-in, album selection, and multipart uploads directly to the configured server.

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

To run the [tests](Tests/GalleriaUploaderTests.swift), choose the iOS scheme and press **⌘U**. The tests check image conversion, metadata, filenames, and upload requests using a simulated server. They don’t publish photos to a live gallery.

## License

The [MIT License](LICENSE) permits free use, modification, and distribution, including in commercial products. Keep Christopher Garcia’s copyright notice and the MIT permission notice in all copies or substantial portions of the software.

The [Galleria server](https://github.com/BuiltByTed/Galleria/blob/master/LICENSE) has its own license.

# xvid

**Paste a link. Keep the original.**

Xvid saves videos and photos from public X and Instagram posts. Paste a link on
the web, or send it to Xvid from the iPhone Share Sheet. Both use the same Zig
code to find the available originals. On iPhone, that code runs on the phone.

**[Open the web app](https://xvid.plosca.ru/)** · [Build for iPhone](ios/README.md) · [Run the server](docs/DEVELOPMENT.md)

<p align="center">
  <img src="docs/images/xvid-home.png" width="608" alt="Xvid's web start screen with a link field, a Choose resolution switch and a Paste button.">
</p>

## On the web

Paste a post link to get the best available version. Turn on **Choose resolution**
to pick a smaller video. The link stays in the field so you can try another size.
For an X post with several photos, **Download all** saves a ZIP on desktop.
For an Instagram carousel, pick the photo or video you want.

<p align="center">
  <img src="docs/images/xvid-download.png" width="900" alt="A completed web download with the original link, Share and Download controls, and a video preview.">
</p>

One Zig server resolves the post and serves the result page. For an X original,
your browser downloads the file directly from X. The video or photo never passes
through the server's disk. For Instagram, the server downloads the selected
item and serves it from the temporary result page. Result pages expire.

## On iPhone

Choose **Xvid** in the system Share Sheet, or paste the link into the SwiftUI app.
A single item starts downloading immediately. An Instagram carousel opens an
item picker. The app and Share Extension both link the Zig resolver and use
URLSession to fetch the file from the provider. Neither needs an Xvid server.

Xvid asks PhotoKit for add-only access to save the original to Photos. If you
decline, open **Downloads** in the app and choose **Export original**.

The iOS 17+ app is a development build. It has been installed and launched on an
iPhone. Live provider downloads and background completion on hardware still need
testing. There is no TestFlight or App Store release.
[Build and install](ios/README.md) · [Device and simulator results](docs/ios/VALIDATION.md)

## Where the file goes

Both builds compile the provider code in [src/x.zig](src/x.zig) and
[src/instagram.zig](src/instagram.zig). The native build exposes it to Swift
through [src/native.zig](src/native.zig).

```text
                         Resolver runs on       Media travels from
Web app                  Zig server             X CDN ──────────► browser
                                                Instagram CDN ──► server ──► browser

iPhone app or extension  iPhone                 X or Instagram CDN ──► iPhone ──► Photos
```

## What it does not do

- Xvid works with public post links. Private posts, login walls and provider
  restrictions can prevent a download. Instagram profiles and Stories are
  outside its scope.
- Choosing a resolution selects a file the provider already offers. The app
  does not recompress it.
- Browser preparation for an X download or share is limited to 64 MiB, including
  all files in a ZIP. For larger X videos, **Download** can stream up to 4 GiB
  to disk in desktop browsers with a File System Access save picker. Other
  browsers open the original and use their own save controls.

## Development and operations

- [Build, run and test the web app on Linux](docs/DEVELOPMENT.md)
- [Build the iOS core, app and Share Extension](ios/README.md)
- [Deploy, back up and roll back the server](OPERATIONS.md)
- Provider notes for [X](docs/x/UPSTREAM.md) and [Instagram](docs/instagram/UPSTREAM.md)

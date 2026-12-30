<a id="readme-top"></a>

<div align="center">
  <a href="https://simon-verbois.github.io/arche/">
    <img src="docs/favicon.svg" alt="Arche logo" width="80" height="80">
  </a>
  <h1>Arche</h1>
  <p>Your OpenCloud files and spaces on your phone: browse, share, read and keep working offline.</p>
  <p>
    <a href="#getting-started"><strong>Get started</strong></a>
    · <a href="https://simon-verbois.github.io/arche/">Website</a>
    · <a href="https://github.com/simon-verbois/arche/issues">Report an issue</a>
  </p>
</div>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="License: MIT"></a>
  <a href="#prerequisites"><img src="https://img.shields.io/badge/Android-7.0%2B-3ddc84" alt="Android 7.0 or newer"></a>
  <a href="https://github.com/simon-verbois/arche/releases/latest"><img src="https://img.shields.io/github/v/release/simon-verbois/arche" alt="Latest release"></a>
</p>

<details>
  <summary>Table of contents</summary>

- [About the project](#about-the-project)
- [Getting started](#getting-started)
- [Usage](#usage)
- [Roadmap](#roadmap)
- [Contributing](#contributing)
- [License](#license)
- [Support the project](#support-the-project)
- [Contact](#contact)
- [Acknowledgments](#acknowledgments)

</details>

## About the project

| Files | Spaces | Destination picker | Transfers |
| --- | --- | --- | --- |
| <img src="docs/illustrations/files.png" alt="List of files and folders with an upload in progress" width="200"> | <img src="docs/illustrations/spaces.png" alt="List of project spaces" width="200"> | <img src="docs/illustrations/share.png" alt="Creating a folder in the destination picker" width="200"> | <img src="docs/illustrations/transfers.png" alt="Transfer list with progress" width="200"> |

Screenshots are rendered in English with a fictional account and sample files.

Arche is an independent mobile client for [OpenCloud](https://opencloud.eu/). It talks directly to
each account's own instance: there is no Arche server in between, and Arche does not provide
storage or a hosted OpenCloud.

- **Files and spaces**: personal files, project spaces, favorites, tags, trash, several accounts.
- **Sharing**: share with people or groups, invite guests when the server allows it, create links
  with a password, an expiry date and permissions.
- **Offline**: browse folders you have already seen, search them, and pin files to keep them on the
  phone.
- **Transfers**: queued uploads and downloads with progress, resumed after interruptions.
- **Add**: import files, folders, photos and videos, scan paper to PDF, create documents.
- **Read and edit**: PDF, images, video, audio, Markdown, text and ZIP; TXT and Markdown can be
  edited.
- **Android integration**: share into Arche from other apps, and open your spaces from the Files
  app.
- Light and dark glass interface, app lock, and seven languages: English, French, German, Spanish,
  Italian, Dutch and Portuguese (Portugal).

### Built with

[Flutter](https://flutter.dev/) and [Dart](https://dart.dev/), with Kotlin for the Android
integration.

## Getting started

### Prerequisites

- An Android 7.0 or newer phone or tablet. iOS is in the sources but has not been validated on a
  device, and no iOS build is published.
- An account on an OpenCloud instance reachable over HTTPS.

### Installation

1. Download `eu.arche.arche_<code>.apk` from the
   [latest release](https://github.com/simon-verbois/arche/releases/latest).
2. Open it on the phone and allow the installation when Android asks.
3. Enter your instance's HTTPS address and sign in through the browser, or with an OpenCloud app
   token.

Later versions can be installed from inside the app (Settings → Updates). Sign-in requirements on
the server side are described in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md#signing-in).

To build from the sources:

```sh
git clone https://github.com/simon-verbois/arche.git
cd arche
flutter pub get
flutter run -d <device>
```

## Usage

To keep a project at hand when travelling: open its space, use the menu of a folder to make it
available offline, and follow the download under **Tasks**. The files then open without a network,
and an edit made offline is uploaded later. If the file changed on the server in the meantime, your
version is kept as a separate copy instead of overwriting it.

Files received from other apps are limited to 50 files and 2 GiB in total. External images in
Markdown documents are blocked unless you allow them.

## Roadmap

See the [open issues](https://github.com/simon-verbois/arche/issues) and the
[changelog](CHANGELOG.md).

## Contributing

Report bugs and ideas in the [issues](https://github.com/simon-verbois/arche/issues). This GitHub
repository is an export made at each release: open an issue before writing a pull request, so that
the change can be applied upstream.

```sh
scripts/check.sh
```

Build, test and release notes are in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## License

Distributed under the [MIT License](LICENSE).
The bundled Inter font is under the [SIL Open Font License](assets/fonts/OFL.txt); other
dependencies keep their own licenses.

## Support the project

If Arche is useful to you, you can
[buy me a coffee](https://buymeacoffee.com/simonverbois).
Reporting issues, sharing the project and contributing also help.

<a href="https://buymeacoffee.com/simonverbois"><img src="docs/assets/buy-me-a-coffee.png" width="178" height="50" alt="Support the project on Buy Me a Coffee"></a>

## Contact

[Simon Verbois](https://github.com/simon-verbois) ·
[Project issues](https://github.com/simon-verbois/arche/issues)

## Acknowledgments

- [OpenCloud](https://opencloud.eu/), the server Arche is a client of. Arche is not affiliated with it.
- [pdfrx](https://pub.dev/packages/pdfrx), [Lucide](https://lucide.dev/) and
  [Inter](https://rsms.me/inter/).
- [Best-README-Template](https://github.com/othneildrew/Best-README-Template) for the README structure.

<p align="right"><a href="#readme-top">Back to top</a></p>

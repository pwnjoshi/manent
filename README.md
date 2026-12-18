# Manent

[![iOS CI](https://github.com/pwnjoshi/Manent/actions/workflows/build_ios.yml/badge.svg?branch=main)](https://github.com/pwnjoshi/Manent/actions/workflows/build_ios.yml?query=branch%3Amain)
[![iOS 17+](https://img.shields.io/badge/iOS-17%2B-1d4ed8)](#requirements)
[![License: MIT](https://img.shields.io/badge/License-MIT-16a34a)](LICENSE)

Manent is an iPhone meeting recorder that writes meeting minutes
entirely on the device. It records a meeting, transcribes English, Hindi and mixed Hindi–English speech,
separates the speakers, and drafts minutes with decisions and owned action items. No account, no server
and no cloud speech service is involved: recordings, transcripts and minutes never leave the phone.

## Features

- **Recording:** AAC recording with live level metering, pause and resume, and crash-safe recovery of
  an interrupted recording.
- **Transcription:** offline Whisper (large-v3 turbo, via WhisperKit) after recording, with an optional
  on-device Apple Speech live preview. Hindi stays in Devanagari, English in Latin script.
- **Speakers:** on-device speaker separation (FluidAudio), with manual naming and correction.
- **Minutes:** a local Qwen3-1.7B model writes a cited overview, decisions and action items. Every
  generated item quotes the transcript line it came from and stays a suggestion until the user reviews it.
- **Action items:** owners are chosen in two checked model steps from the meeting's attendees, backed by
  English and Hindi phrase rules. Reassignments ("X will take the UI, Y the backend") replace earlier owners.
- **Hindi:** Hindi turns are translated to English for the minutes model only; task finding always reads
  the spoken words.
- **Vidur:** ask questions about past meetings and get answers grounded in the transcripts.
- **Sharing:** PDF and Markdown export, email draft text, and optional export of actions to Apple Reminders.

## Requirements

- iPhone with iOS 17 or later. An iPhone 15 or newer is recommended for the on-device models.
- About 1.9 GB of free space for the models, downloaded once on first use.
- To build: macOS with Xcode 26 (Swift 6.2 toolchain; the code uses the Swift 5 language mode).

## Build

```sh
git clone https://github.com/pwnjoshi/Manent.git
cd Manent
bash Scripts/prepare_llama.sh   # downloads and checksums the llama.cpp runtime
open Manent.xcodeproj
```

Select the **Manent** scheme and an iOS 17+ simulator or a signed iPhone, then build (⌘B) and run the
tests (⌘U). See [docs/TESTING.md](docs/TESTING.md) for command-line builds, CI and the test data rule.

Every push to `main` builds the app in GitHub Actions and uploads an **unsigned** IPA. To install it on
your own iPhone, re-sign it with your Apple ID (for example with Sideloadly) and keep the same bundle
identifier between updates so your data is preserved.

## Privacy

- All processing happens on the device. The only network use is downloading the public model files.
- Recordings and transcripts are stored with iOS file protection and are never uploaded.
- The privacy policy is in [docs/privacy-policy.md](docs/privacy-policy.md).

Please don't attach real recordings or transcripts to issues. Use invented sample data instead.

## Documentation

| Document | Contents |
|---|---|
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | How the app and the offline engine fit together |
| [docs/TECH_STACK.md](docs/TECH_STACK.md) | Models, libraries and why they were chosen |
| [docs/VIDUR.md](docs/VIDUR.md) | The meeting question-answering assistant |
| [docs/TESTING.md](docs/TESTING.md) | Tests, CI and test data |
| [docs/EVALUATION.md](docs/EVALUATION.md) | Measuring transcription and minutes quality on a device |
| [docs/QUALIFICATION.md](docs/QUALIFICATION.md) | Device qualification results |
| [docs/architecture/roadmap-v2.md](docs/architecture/roadmap-v2.md) | Planned architecture |

## Repository layout

```
Manent/            SwiftUI app: App, Models, Services, ViewModels, Views, DesignSystem, Resources
ManentTests/       XCTest unit and integration tests for the app
OfflineEngineKit/    Swift package: speech, speakers, local language model, minutes and Vidur engines
Scripts/             Build, project, release and evaluation tools
docs/                Architecture, testing, evaluation, privacy and App Store material
```

## Team

- Pawan Joshi ([@pwnjoshi](https://github.com/pwnjoshi))
- Aaditya Uniyal ([@AadityaUniyal](https://github.com/AadityaUniyal))

## Contributing and support

- Read [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request.
- Report security issues privately as described in [SECURITY.md](SECURITY.md).
- Ask questions in [Discussions](https://github.com/pwnjoshi/Manent/discussions) and report bugs as
  [issues](https://github.com/pwnjoshi/Manent/issues/new/choose).

## License

Manent is released under the [MIT License](LICENSE). The bundled and downloaded third-party
components (WhisperKit, FluidAudio, llama.cpp, Whisper, Qwen3 and the speaker-separation models) keep
their own licenses, listed in
[OfflineEngineKit/Sources/OfflineEngineKit/Resources/notices.txt](OfflineEngineKit/Sources/OfflineEngineKit/Resources/notices.txt).

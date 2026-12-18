# Testing

## What runs where

| Suite | Location | Runs on |
|---|---|---|
| App unit and integration tests | `ManentTests` (XCTest) | iOS Simulator, in CI and Xcode |
| Engine tests | `OfflineEngineKit/Tests` | `swift test` in CI, or Xcode |
| Launch smoke test | CI step "Smoke test onboarding and repeated main-tab launches" | iOS Simulator |
| Structure checks | `Scripts/verify_project.py`, `Scripts/register_new_sources.py --check`, `Scripts/docs_catalog.py --check`, `Scripts/validate_ipa.py` | any OS with Python 3, and in CI |
| Script tests | `Scripts/test_*.py` (unittest, synthetic data only) | any OS with Python 3, and in CI |
| Model quality evaluation | `Scripts/task_eval`, `Scripts/device_eval.py` | PC with llama.cpp, or a physical iPhone |

The app tests use in-memory SwiftData containers and injected test doubles. They cover models,
service contracts, view models, view construction and end-to-end workflows such as onboarding,
recording completion, transcript search, local summaries, PDF export and preference persistence.
They do not replace testing on a physical device: microphone, thermal and memory behaviour need a
real iPhone (see [EVALUATION.md](EVALUATION.md)).

## Running the tests

Requirements: macOS with Xcode 26 (Swift 6.2 toolchain).

```sh
bash Scripts/prepare_llama.sh          # once: checksummed llama.cpp runtime
swift test --package-path OfflineEngineKit
xcodebuild test -project Manent.xcodeproj -scheme Manent \
  -destination 'platform=iOS Simulator,name=iPhone 15' \
  -resultBundlePath build/TestResults.xcresult
```

Pick any simulator listed by `xcrun simctl list devices available`.

Cross-platform checks (CI runs the first four before it builds the app, so run them before pushing):

```sh
python -X utf8 Scripts/verify_project.py
python -X utf8 Scripts/register_new_sources.py --check
python -X utf8 Scripts/docs_catalog.py --check
python -X utf8 -m unittest discover -s Scripts -p 'test_*.py'
python -X utf8 Scripts/validate_ipa.py Manent/Resources/Info.plist
python -X utf8 Scripts/validate_ipa.py path/to/Manent.ipa
```

These check the source tree, the project file, the file catalog in [ARCHITECTURE.md](ARCHITECTURE.md),
the Python tools and the bundled declarations. They do not run the app. If the catalog check fails, run
`python -X utf8 Scripts/docs_catalog.py` to refresh it.

## Continuous integration

`.github/workflows/build_ios.yml` runs on every push to `main` and every pull request, except changes
that only touch Markdown files, `docs/` or `LICENSE`.

- **Pull requests** run the checks and tests only: the structure checks, the Python script tests, the
  engine tests and the app's XCTest suite on a simulator. That's about half the time of a full build.
- **Pushes to `main`** also build the Release app, validate the compiled `Info.plist`, launch the app on
  a simulator (onboarding plus repeated main-tab launches), and upload an unsigned IPA, screenshots and
  release symbols.
- **To get an IPA from a branch before merging**, run the workflow by hand (Actions → Build iOS App →
  Run workflow) on that branch and leave "Build the installable IPA" ticked.

A green compile step alone is not a passing build: check the whole workflow.

## Test data

Only synthetic data belongs in the repository. Never commit real recordings, transcripts or the names
of real meeting participants, in tests, fixtures, scripts or commit messages. Use invented names and
wording.

## Testing a real meeting on a connected iPhone without tapping

Development builds (Debug, or the CI IPA built with `MANENT_DIAGNOSTICS`) can open, and optionally reprocess, a
meeting by title when launched from a PC. The App Store build ignores this.

```
build/device-tools/Scripts/python.exe -m pymobiledevice3 developer dvt launch com.manent.app.<team> \
    --env "MANENT_DIAG_MEETING=<part of the title>" --env MANENT_DIAG_REPROCESS=1
```

The app reprocesses the newest matching meeting exactly as More > Reprocess Minutes does, then opens it on the
Meetings tab. Read the screen with `pymobiledevice3 developer dvt screenshot` or the accessibility inspector
(`developer accessibility list-items`). The log says only whether the meeting was found and whether reprocessing
worked; it never records the title or content. Screenshots of real meetings stay on the PC and never go into the
repository.

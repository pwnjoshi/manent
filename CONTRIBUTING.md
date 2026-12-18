# Contributing to Manent

Thanks for helping. This guide covers setup, the workflow and the rules every change must follow.

## Setup

1. macOS with Xcode 26.
2. `bash Scripts/prepare_llama.sh` to fetch and checksum the llama.cpp runtime.
3. Open `Manent.xcodeproj` and run the **Manent** scheme.

New Swift files must be added to the Xcode project. `python Scripts/register_new_sources.py` registers
files you created outside Xcode, and `python -X utf8 Scripts/verify_project.py` checks the project file.
After adding, removing or splitting Swift files, run `python -X utf8 Scripts/docs_catalog.py` to refresh the
file catalog in `docs/ARCHITECTURE.md`; CI fails when it is out of date.

## Workflow

- `main` is protected. Every change needs the **Build Manent iOS IPA** check to pass.
- Keep a change focused on one thing, with tests for any behaviour you change.
- Write commit messages in the imperative ("Fix the owner check for first-person lines"). The first line
  is a short summary; the body explains why.
- Run the tests before pushing (see [docs/TESTING.md](docs/TESTING.md)).

## Code style

- Swift: follow the existing code and the [Swift API Design Guidelines](https://www.swift.org/documentation/api-design-guidelines/).
  Four-space indentation, no force unwraps or `try!` in shipping code, and `os.Logger` with
  `privacy: .private` for anything derived from user content.
- Keep types `internal` unless another module needs them.
- Diagnostic, benchmark and evaluation code must not be reachable in App Store builds.
- Python scripts: a `main()` with `argparse`, and no hard-coded local paths.

## Privacy rules

Manent handles private conversations, so these rules are strict:

- Never commit real recordings, transcripts, or the names of real meeting participants: not in tests,
  fixtures, scripts, docs or commit messages. Use invented names and clearly different wording.
- Keep evaluation recordings and results outside the repository (the `build/` folder is ignored).
- Don't add network calls that send user data anywhere.

## Reporting bugs

Use the issue templates. Include your iOS version, device model and steps to reproduce, and describe
the meeting content in your own invented words.

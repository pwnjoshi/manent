# Changelog

Notable changes to Manent. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased] — 1.0.0 (build 22)

### Added
- Two-step on-device task finding: the model marks task lines, then picks each owner from the
  meeting's attendees; reducer checks guard owners, acknowledgements and questions.
- Hindi request rules for second-person future forms ("तुम … समझोगी") and names Whisper shortens.
- On-device Hindi→English translation for the minutes model, with evidence mapped back to the spoken words.
- Cited meeting overview with grouped next steps.
- Onboarding pages and motion matching the design.

### Changed
- Saved minutes and exports no longer have separate Discussion and Open Issues sections.
- Later task swaps replace earlier owners, including loosely worded swaps.
- A first-person line ("I should take …") keeps its speaker as owner.

### Fixed
- Minutes generation no longer crashes on a deleted or detached summary.
- Lowercase names and "<Name> will be doing …" assignments are recognised.

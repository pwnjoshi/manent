# Security policy

## Supported versions

Only the latest build from `main` receives security fixes.

## Reporting a vulnerability

Please report security issues privately through
[GitHub private vulnerability reporting](https://github.com/pwnjoshi/Manent/security/advisories/new),
not as a public issue. Include the affected version, the steps to reproduce and the impact.

Never send real recordings, transcripts or personal data with a report. If a reproduction needs
meeting content, describe it with invented sample data.

You can expect an acknowledgement within seven days and a status update once the issue is assessed.

## Scope

Manent processes meetings entirely on the device. Issues of particular interest:

- any path that sends recordings, transcripts or minutes off the device;
- weaknesses in on-device storage protection;
- model downloads that skip integrity (checksum) verification;
- crashes that can be triggered by crafted audio or model files.

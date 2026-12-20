# Contributing to Breeze

Start with a small change and describe the behavior you observed. For a bug, include a regression test when possible. Use the Swift package for tests and the app bundle for visual checks.

```sh
swift test
swift scripts/CheckDemos.swift
scripts/build.sh
```

These commands work without administrator privileges. CI builds and tests the software without touching fan controls. Never run a live fan test in CI.

For demo changes, replay recorded readings in the native views and keep the menu bar synchronized. The demo check decodes the GIFs and measures changes inside chart and menu regions. Inspect click timing, captions and values visually too. Keep raw recordings out of Git.

## Hardware reports

For a compatibility report, run the following read-only command. Review the output before posting it.

```sh
/Applications/Breeze.app/Contents/MacOS/Breeze --diagnostics
```

Include the model identifier, OS build, counts of readable sensors and fan limits. Keep device serial numbers, user names, local paths and unrelated screen content out of reports. Use a cropped image of the panel for UI changes.

## Control changes

Keep the model allowlist, peer checks, dual-fan bounds, coverage checks, deadlines and independent recovery path intact. Explain what happens on a missing reading, a competing writer, an interrupted connection and a return to System. Include mock tests. A model report alone is insufficient evidence for enabling writes on another Mac.

Document any new permissions, storage, dependencies and network use. Describe the checks you ran and which require hardware. Leave recording files, local preferences, build output and signing material out of commits. Preserve both MIT notices.

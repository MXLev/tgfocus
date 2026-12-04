# Contributing to TGFocus

Bug reports, documentation fixes, and pull requests are welcome. Russian and English are both fine. The project is licensed under MIT; contributions are submitted under the same license.

## Development

Use a branch in your clone or fork and open a pull request to `main`. Describe the user-visible problem, the change, and how you tested it. Discuss large changes in an issue first.

Python worker development works on Linux or macOS with Python 3.13:

```sh
python3.13 -m venv .venv
.venv/bin/python -m pip install Telethon==1.45.0 certifi==2026.10.23
.venv/bin/python -m unittest discover -s source/tests -p 'test_*.py' -v
```

The Windows tray client lives in `source/Windows`; see [WINDOWS.ru.md](WINDOWS.ru.md). On Windows x64 with Python 3.13 run `py -3.13 source/Windows/build.py` to build/test a self-contained portable ZIP. Qt-specific tests skip if PySide6 is absent from Linux/macOS environments. The Windows workflow tests real DPAPI and frozen imports/GUI/worker on the hosted Windows image; visible Windows 11 notifications and Do Not Disturb behavior require a desktop check. Never use real keys or accounts in CI.

The offline performance benchmark compares message processing, tray history and idle worker memory across checkouts. The report includes the workloads, measured timings and reproduction commands. [Performance report (Russian)](reports/performance-2026-12-04.ru.md)

Building the native app requires an Apple Silicon Mac, macOS 14+, Python 3.13, and Xcode Command Line Tools. To package a DMG, also install [Homebrew](https://brew.sh/) and GNU coreutils. These are build tools, not requirements for users installing the DMG:

```sh
python3.13 source/build.py
brew install coreutils
bash source/package_dmg.sh
bash source/tests/smoke_dmg.sh
```

The build runs Python tests, native Swift tests, and packaged-worker checks. The DMG smoke test verifies the checksum, mounts the image, checks its contents, copies the app to a temporary directory, detaches the image, and exercises the copied worker. It does not modify `/Applications` or connect to a Telegram account.

Run relevant checks before pushing. Pull-request CI repeats Python tests and builds/tests the macOS DMG before merge. Hosted CI requires pushing a branch; a public release is a separate step. CI artifacts are test builds, not published releases.

## Before publishing a release

### Get a test installer without installing developer tools

The workflow files must first be committed and pushed to a development branch on GitHub. Open a pull request to `main`; no tag or release is needed. In the PR, open the **macOS app and DMG** check, or go to **Actions → CI** and select that run. After it succeeds, download **TGFocus-test-DMG** from the run's **Artifacts** section (GitHub sign-in is required). Unzip the artifact to find `TGFocus-unsigned-arm64.dmg`.

Open that DMG on an Apple Silicon Mac running macOS 14+. You should see the app on the left, an arrow, and Applications on the right. Drag the app to Applications, eject the disk image, then launch the installed app. Python and Xcode are not needed for this test. Follow [INSTALL.ru.md](INSTALL.ru.md) if Gatekeeper blocks the first launch.

Check that the menu-bar icon appears, settings open, and rule simulation works without logging in. To verify Telegram login and actual notifications, connect your own account and grant notification permission. Record the macOS version and results in the PR. Quit an existing installed copy before testing; copying over it replaces that app, so keep a copy first if you need to retain it.

The CI job validates the DMG automatically, but only this test on your Mac validates the visible installer, downloaded-app security prompts, and notification permissions. Uploading a CI artifact does not publish a GitHub Release.

### Launch, update, and notification regression checks

- Open settings from the menu bar, close them, and open them again. Closing settings must not stop filtering.
- Try launching the app directly from the read-only DMG: it should explain installation and exit before starting a worker or loading credentials.
- With an installed copy running, launch a second copy from a different writable folder. It should explain how to quit the first copy and exit without starting another worker.
- The free ad-hoc build must launch without the restricted time-sensitive entitlement. CI verifies the installed app signature, starts its actual signed executable and worker, and opens/reopens settings on macOS 15 and 26 using the same DMG. This test uses an isolated data directory and does not access credentials or request notification permissions.
- Manual filtering remains the default. Optional Shortcuts automation must accept only explicit ON/OFF, pause on unknown/error/timeout, reset after sleep, and stop polling when the master switch is off. Test Get Current Focus off/on/off and on app restart on a real Mac; CI validates the child process protocol, not Apple's action. Optional AI stays off by default; verify excluded/muted chats never reach the transport, provider failure uses local rules, and rule/pause changes discard in-flight results. Synthetic mocked API tests run without keys. Never use private conversations or real keys in CI.
- Existing settings migration: New installs start with the master switch off. An old experimental `onlyDuringFocus: true` preference migrates to manual mode with the filter off, retaining rules and credentials. Existing manual preferences keep their enabled state. There must be no native Focus Filter or developer signing setup in the app; Shortcuts is an independent opt-in integration. See AUTOMATION.ru.md and AI.ru.md for user checks.
- Test the master switch from both settings and the menu: off must stop delivery, both labels must update, and the template menu icon must change between outlined and filled. For Focus use, allow TGFocus in Allowed Apps, mute ordinary Telegram, and turn the filter off manually before leaving Focus to avoid duplicates.
- Check mention-only and reply-only switches independently, including a reply that also explicitly mentions you. Check inherited chat/category mute settings, a muted forum topic in an unmuted group, an explicitly unmuted topic, and the General topic.
- While the app is running, a source build must refuse to replace it. Run two source builds concurrently: the second must stop before touching shared output. The runtime lock covers the entire first build through installation. Python tests exercise copy/validation failures, rollback, and lock contention throughout the build.

### Windows release checklist

1. Set `source/Windows/version.py` to a new version. Review the code, privacy/system changes and dependency notices; run the full tests and Windows build.
2. Test the downloaded package on Windows 11: first launch, Telegram login, notifications, muted chats/topics, AI opt-in and exclusions, DND, startup if changed, and update/removal. Record the actual scope, including any preceding build used for a functional check. Do not infer a manual pass from CI.
3. Push `windows-v<version>` for that exact reviewed commit. **Windows build and checks** verifies both EXE versions, frozen runtime/integration tests and Defender evidence with updated definitions, then creates a **draft prerelease** with an unchanged, versioned ZIP, SHA-256, manifest, scan report and provenance. The tag and version must match.
4. Review the draft, CI result, source commit and asset digest. Publish manually when ready. A regular release requires maintainer review of the manual-check scope; new draft builds do not become stable automatically. Windows v0.1.0 was published unsigned and later promoted after the maintainer requested the public release; its notes distinguish the functional check from the version/metadata rebuild.
5. Keep published files/tags unchanged. A later signed build receives a new version and hashes. Signing remains unavailable until the account/MFA/provider steps in [the policy](CODE_SIGNING_POLICY.md) are complete; every future signing request still needs human approval.

Windows and macOS have separate versions and tags. A Windows release does not publish a new Mac DMG. The Windows workflow can also create test artifacts on pull requests or manual dispatch; those are not releases.

### macOS release checklist

1. Run the full macOS build and DMG smoke test above, or download the successful CI run's DMG artifact.
2. On a Mac, test the downloaded DMG: drag to Applications, eject the image, and launch the installed app. Check the expected Gatekeeper prompt and the documented first-launch steps. Automated tests do not validate Gatekeeper or the graphical interface.
3. Test notifications, settings, and (with your own credentials) Telegram login. Never share account credentials, session strings, login codes, or private messages in issues or logs.
4. Keep the version in `source/build.py` consistent with the release tag. Push a version tag to create a draft release, then review the artifacts and notes before publishing it.

For security-sensitive reports, read [SECURITY.md](SECURITY.md). Keep discussion respectful and focused on the work.

### Idle resource diagnostic

The installed-app smoke test closes settings, disables the master filter, and keeps the app and worker alive for 25 seconds without a Telegram account. It reports summed resident memory, memory change, and average CPU time for the app process tree after startup warmup as a GitHub Actions notice. This short disconnected sample does not prove the absence of long-term leaks or represent an active Telegram account.

With the master switch off, the worker skips message/entity/mute processing and IPC events. The Telegram connection stays available for fast resumption; its keepalive/reconnect traffic remains. No App Intents registration runs. Shortcuts polling runs only when explicitly enabled and the master switch is on; it pauses during sleep. AI runs only when explicitly enabled and runtime delivery is active, with two calls maximum and no message queue. Decision history and worker caches are bounded; the IPC decoder drops frames over 1 MiB and recovers at the next newline.

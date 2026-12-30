# Headphoner update design

**Status:** Built, with one change of mind. On 2026-12-30 the owner chose automatic checks and test versions, so the manual-only parts and "no beta feeds" below no longer hold: Headphoner looks once a day, and Settings can turn that off. Installing still always asks. How it works now is in [local-update-build.md](local-update-build.md).

## Recommendation

Use Sparkle 2 for a manual **Check for Updates…** command in the app menu and the General pane of Settings, separate from the headphone picker. No network check at launch or in the background; no automatic download or install. A user-triggered check shows an available stable version and release notes; the user decides whether to install and relaunch. The app otherwise remains local and works offline.

If release signing is not ready, start with a clearly labeled **Open Releases Page** link after there is a real release. That path leaves downloading and installation to the user, and does not download or run a binary inside the app. Do not write a home-grown ZIP installer, auto-launch a downloaded file, or use an ad-hoc signed app as the trust anchor.

## Build and distribution

- The source import uses an Objective-C/AppKit app built by a shell script, with Apple silicon as the initial target and macOS 14.2 as its minimum. The local test app is ad-hoc signed and has no embedded updater. Keep a dependency-free local build available. For a future updater-enabled release, pin a reviewed current Sparkle release, verify the upstream dependency, embed its framework, and sign the embedded components and app consistently for distribution.
- Keep the existing bundle identifier on the first updater-enabled release if keeping the current local presets is the priority. Renaming the app's display name can be treated separately. A stable identifier preserves the settings namespace, but do not promise that switching from an ad-hoc build to Developer ID will preserve System Audio Recording permission. Test the signed transition and handle a new prompt. An installed legacy build cannot update itself until the first signed updater-enabled version is installed manually.
- Sign the app with Developer ID and notarize the distributed package. Separately sign its final immutable update archive with Sparkle EdDSA. Embed only the public verification key. Keep the private key out of Git, plan an offline backup and documented key recovery, and don't assume existing signing credentials or newly authorize cost. Never rely on a checksum alone for installing code.
- Use one stable HTTPS appcast URL, likely a repository-owned static location, with versioned GitHub Release assets. No publishing configuration is part of this proposal. Sign the appcast and release notes, validate before extraction, and pin the feed's bundle identifier where supported. Build versions increase monotonically via `CFBundleVersion`; keep the human version separate. Include OS and architecture eligibility. Keep the previous artifact available for recovery, but do not offer automatic downgrades. For this small app, start with full archives and skip deltas, beta feeds, telemetry, automatic scheduling, and unattended releases.
- Proposed Sparkle settings: disable `SUEnableAutomaticChecks`, `SUAutomaticallyUpdate`, and `SUAllowsAutomaticUpdates`; enable `SUVerifyUpdateBeforeExtraction` and `SURequireSignedFeed`. Evaluate `SURequireFeedBundleIdentifier` against the chosen stable release. Use the standard AppKit update controller; delegate any lifecycle handling without running it in the realtime audio callback.

## Safety and acceptance

1. Signing and feed: on a local or staging feed, check that a supported N→N+1 update verifies, gives an explicit choice, installs and relaunches. Corrupt the test archive and test wrong signing key, wrong bundle ID, stale/downgrade, wrong architecture/OS, offline and unavailable feed; none should replace the running app. Use only benign fixtures. Verify no network traffic before the menu command, including relaunch.
2. Audio and profiles: confirm checking does not interrupt playback, and cancel is inert. During an approved relaunch, tear down the tap so direct playback returns before replacing the app. Verify a denied recording permission stays on direct audio, and that presets, mappings and shortcuts survive upgrades. On relaunch, start in bypass as usual.
3. UI: use the standard update dialog on the supported macOS versions, confirm the settings entry is discoverable, and check its active/inactive states before shipping. No live feed or package is needed for this design PR.

## Decisions before implementation

Confirm manual-only behavior, the first stable signed distribution and feed owner, whether to retain the prototype bundle identifier, and who holds and backs up the Sparkle signing key. Pick Release-page-only first if a signed fixture or stable feed cannot be verified. Setup, credentials, changes to CI and the first release are separate actions.

References: [Sparkle app integration](https://sparkle-project.org/documentation/programmatic-setup/), [Sparkle settings](https://sparkle-project.org/documentation/customization/), [publishing a signed update](https://sparkle-project.org/documentation/publishing/), [Apple Developer ID notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution), [GitHub releases](https://docs.github.com/en/repositories/releasing-projects-on-github/about-releases).

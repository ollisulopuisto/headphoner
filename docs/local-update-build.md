# Build and sign Headphoner on your Mac

`./build-mac.sh` remains a local, dependency-free build and never embeds an updater. The updater variant needs an official pinned Sparkle distribution and a Developer ID Application certificate already available in the local keychain. It does not publish or notarize anything itself.

1. Get `Sparkle-2.11.0.tar.xz` from [the upstream release](https://github.com/sparkle-project/Sparkle/releases/tag/2.11.0). Check its SHA-256 before extracting: `34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e`. Use `shasum -a 256` on the downloaded archive. Extract into a dedicated local directory.
2. Keep the Developer ID and update signing keys local. `security find-identity -v -p codesigning` lists signing identity labels. In the verified Sparkle directory use `bin/generate_keys` when a new app-specific Ed25519 key is needed; it saves the private key in Keychain and prints the public key. Keep a secure offline backup and do not paste or commit any private key. Select a stable HTTPS feed URL before making a distributable build. Use a staging feed/key to test the first upgrades.
3. Supply the local inputs and build (all placeholder values must be replaced):

   ```sh
   export HEADPHONER_SPARKLE_DIR="$HOME/path/to/extracted/Sparkle"
   export HEADPHONER_SIGN_IDENTITY='Developer ID Application: YOUR IDENTITY (TEAMID)'
   export HEADPHONER_UPDATE_FEED='https://your-host.example/appcast.xml'
   export HEADPHONER_UPDATE_PUBLIC_KEY='YOUR_PUBLIC_SPARKLE_KEY'
   ./tests/run.sh
   ./build-mac.sh --with-updater
   ```

4. With your existing `notarytool` keychain profile, submit a temporary ZIP, then staple the app and make a **new** final ZIP. Do not sign the temporary ZIP as a Sparkle update. Do not alter the app or the final archive after signing it.

   ```sh
   app='build/updater/Headphoner.app'
   /usr/bin/ditto -c -k --sequesterRsrc --keepParent "$app" build/updater/notary-submission.zip
   xcrun notarytool submit build/updater/notary-submission.zip --keychain-profile YOUR_NOTARY_PROFILE --wait
   # Continue only if Apple reports Accepted.
   xcrun stapler staple "$app"
   xcrun stapler validate "$app"
   /usr/bin/codesign --verify --deep --strict "$app"
   /usr/sbin/spctl --assess --type execute --verbose=2 "$app"
   /usr/bin/ditto -c -k --sequesterRsrc --keepParent "$app" build/updater/Headphoner-0.4.0.zip
   ```

5. Before any publication, create and verify the signed archive metadata and signed appcast following [Sparkle publishing](https://sparkle-project.org/documentation/publishing/). The feed channel must declare `sparkle:bundleIdentifier` as `local.jackpeq.prototype`, use increasing numeric `CFBundleVersion` values, declare macOS 14.2/arm64 eligibility and refer to the exact final archive bytes. Sign linked release notes if present. Use a local or staging network fixture to test an actual update before distributing. Feed hosting, publication and releases are separate from this PR.

## Native acceptance checklist

- Launch and let it idle: the feed is read once a day and nothing else is requested. When an older build finds an update while another app is in front, no window opens and the menu shows Update to …; choosing it opens the update. Turn off the daily check in Settings > General: then only Check for Updates (there or in the app menu) contacts the feed. There is no install until accepted. Try cancel, no update, offline, a valid update and an unsigned/mismatched fixture. Invalid fixtures must never install. Test on a real Mac; a cross-link is not a notarization, Gatekeeper, network or install test.
- Check and cancel while EQ is playing: those should leave normal audio flow alone. On an approved install/relaunch, verify the tap releases and direct audio survives. Existing local presets and shortcuts should remain because the bundle identifier is unchanged; macOS may ask for System Audio Recording again. Start in bypass after relaunch.
- Existing local 0.3.1 has no updater. The first signed updater-enabled app needs a manual install; quit the former Jack PEQ app first. This build uses Headphoner for display and executable names but retains the established bundle identifier.

## GitHub Actions release

`.github/workflows/ci.yml` runs the portable tests and the ad-hoc local build on every push and PR. `.github/workflows/release.yml` repeats steps 1–5 on a `macos-15` runner when a `vX.Y.Z` tag matching `CFBundleShortVersionString` is pushed, and attaches the notarized ZIP, its Sparkle signature and SHA-256, plus a signed and notarized DMG for first installs (Selkeä's installer window, `packaging/dmg/`), to a **draft** release. Running it manually produces only a workflow artifact.

Publishing the draft release runs `.github/workflows/appcast.yml`: it downloads the release ZIP, checks its SHA-256, runs Sparkle's `generate_appcast` with `SPARKLE_ED_PRIVATE_KEY` (signing the archive and the feed, with `sparkle:bundleIdentifier`) and deploys `appcast.xml` to GitHub Pages, which serves `HEADPHONER_UPDATE_FEED`. The feed lists the latest release and, while its build number is higher, the latest test version. Pages must use **GitHub Actions** as its source, and the `github-pages` environment must allow `v*` tags to deploy. To republish an existing release's feed, run the workflow by hand; it always takes the latest ones.

Repository secrets (same names as kuulas, solmu and postilaatikko): `BUILD_CERTIFICATE_BASE64` (base64 of the Developer ID .p12), `P12_PASSWORD`, `APPLE_ID`, `APPLE_APP_PASSWORD` (app-specific password) and `SPARKLE_ED_PRIVATE_KEY` (`bin/generate_keys -x`). Repository variables: `APPLE_TEAM_ID`, `HEADPHONER_SIGN_IDENTITY`, `HEADPHONER_UPDATE_FEED`, `HEADPHONER_UPDATE_PUBLIC_KEY`.

To release without pushing a tag, run `release.yml` by hand on `main` with **draft_release** ticked. It makes the same draft for the version in `Info.plist`; publishing the draft creates the tag, and the run that tag starts stops at once because the release exists.

### Test versions

A test version reaches only people who turned on **Offer test versions too** in Settings > General. The repository is public, so anyone can still download it.

1. Raise `CFBundleVersion` in `Info.plist` (and the date, if it has changed) and merge.
2. Run `release.yml` by hand on `main` with **draft_release** and **test_version** ticked. It makes a draft pre-release tagged `vX.Y.Z-test.BUILD`.
3. Publish the draft and leave **Set as a pre-release** ticked. The feed then has it on Sparkle's `test` channel.

The release after it needs a higher `CFBundleVersion` again; the workflow stops if the number is not above everything in the feed. Sparkle never goes back: someone who turns test versions off keeps theirs until a newer release.

CI makes a feed with Sparkle's own tools and a throwaway key (`tests/appcast_feed.sh`), so the channel and the signature are checked before anything is published.

## Versioning

Use the Helsinki release date in `YYYY.M.D` calendar format for `CFBundleShortVersionString` (`2026.12.16`, for example). `CFBundleVersion` remains a monotonically increasing integer; bump it for every distributed build, including another build on the same date. A release tag is `v` followed by the three-part calendar version. A test version's tag also ends in `-test.` and its build number. Never reuse a build number for a different distributed binary.

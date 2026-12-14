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

- Launch and let it idle: no requests without a click. Click Check for Updates in Manage Presets and confirm only the deliberate check contacts the feed. There is no install until accepted. Try cancel, no update, offline, a valid update and an unsigned/mismatched fixture. Invalid fixtures must never install. Test on a real Mac; a cross-link is not a notarization, Gatekeeper, network or install test.
- Check and cancel while EQ is playing: those should leave normal audio flow alone. On an approved install/relaunch, verify the tap releases and direct audio survives. Existing local presets and shortcuts should remain because the bundle identifier is unchanged; macOS may ask for System Audio Recording again. Start in bypass after relaunch.
- Existing local 0.3.1 has no updater. The first signed updater-enabled app needs a manual install; quit the former Jack PEQ app first. This build uses Headphoner for display and executable names but retains the established bundle identifier.

## GitHub Actions release

`.github/workflows/ci.yml` runs the portable tests and the ad-hoc local build on every push and PR. `.github/workflows/release.yml` repeats steps 1–5 on a `macos-15` runner when a `vX.Y.Z` tag matching `CFBundleShortVersionString` is pushed, and attaches the notarized ZIP, its Sparkle signature and SHA-256 to a **draft** release. Running it manually produces only a workflow artifact. Appcast publication stays manual.

Create a `release` environment (Settings > Environments, ideally with required reviewers) and add:

| Kind | Name | Value |
| --- | --- | --- |
| Secret | `MACOS_CERT_P12_BASE64` | `base64 -i DeveloperID.p12` of the exported Developer ID Application cert + key |
| Secret | `MACOS_CERT_PASSWORD` | the .p12 export password |
| Secret | `ASC_KEY_P8_BASE64` | `base64 -i AuthKey_XXXX.p8` (App Store Connect API key, Developer role) |
| Secret | `ASC_KEY_ID` | that key's ID |
| Secret | `ASC_ISSUER_ID` | the App Store Connect issuer ID |
| Secret | `SPARKLE_ED_PRIVATE_KEY` | output of `bin/generate_keys -x key.txt` (then delete `key.txt`) |
| Variable | `HEADPHONER_SIGN_IDENTITY` | `Developer ID Application: NAME (TEAMID)` |
| Variable | `HEADPHONER_UPDATE_FEED` | HTTPS appcast URL |
| Variable | `HEADPHONER_UPDATE_PUBLIC_KEY` | the Sparkle public key |

Storing the private keys in GitHub is a trade-off against keeping them local only; restrict the environment to tags and required reviewers.

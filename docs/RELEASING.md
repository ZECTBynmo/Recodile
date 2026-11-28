# Releasing Recodile

The tag-triggered [release workflow](../.github/workflows/release.yml) runs tests, builds a universal Release app, verifies the signature and both architectures, and publishes a DMG, ZIP, and SHA-256 checksums. It uses GitHub's built-in token; no personal access token is needed.

## Prepare a version

1. Update `CFBundleShortVersionString` in `Resources/Info.plist` and increment `CFBundleVersion`.
2. Add `docs/releases/vX.Y.Z.md` with release notes and installation instructions.
3. Run `./scripts/test.sh` and `./scripts/package-release.sh vX.Y.Z` locally. Use Xcode 26+; override `DEVELOPER_DIR` if needed.
4. Commit and push the changes, then create and push the matching tag:

   ```sh
   git tag -a vX.Y.Z -m "Recodile X.Y.Z"
   git push origin vX.Y.Z
   ```

The workflow rejects a tag that doesn't match the app version or lacks release notes. Watch the Actions run through completion and verify the downloadable assets on the release page. Only a fully tested and packaged build reaches the publish step. GitHub CLI uploads the assets to a draft before publishing the release.

To publish an existing tag manually, open **Actions → Release macOS app → Run workflow** on `main` and enter the version tag. The workflow checks out that exact tag; it does not package the current `main` branch. Use this if the initial tag push did not start a run. For a failed run, fix the cause and rerun it before a release has been published.

## Local output

`./scripts/package-release.sh` writes to `build/release/vX.Y.Z/` without replacing the development app in `build/Recodile.app`:

- `Recodile-macOS-universal.dmg`: app, Applications shortcut, license, and install instructions.
- `Recodile-macOS-universal.zip`: the same app bundle, including its license.
- `SHA256SUMS.txt`: checksums for both downloads.

Asset names remain stable so the README's latest-release download link keeps working. A published version should not be replaced; publish a new version for fixes.

## Signing status

Current releases use ad-hoc signatures with the hardened runtime and the microphone/camera entitlements. They are **not Developer ID signed or notarized**, so users may need Apple's **Open Anyway** flow on first launch. This limitation must remain in the README and release notes until signing changes.

To remove that first-launch exception, configure a Developer ID Application certificate and Apple notarization credentials. Update the packaging workflow to sign with that identity, notarize the app, staple and validate its ticket, then package the app and notarize/staple the DMG before generating checksums. Never commit certificates, private keys, or credentials. See [Apple's notarization guide](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).

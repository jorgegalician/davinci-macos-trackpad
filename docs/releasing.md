# Releasing

Run `scripts/publish.sh patch` to publish the next bug-fix release. Use `minor` for new features, `major` for a breaking change, or an exact higher version such as `scripts/publish.sh 1.2.3`. Running the command authorizes publication. No job runs on push.

The checkout must be clean and at the pushed `main` commit. The publisher runs `scripts/verify.sh`, builds and signs a DMG and Sparkle feed, uploads them to a draft, checks the uploaded files, publishes, then downloads the public files to compare them. Non-merge commit subjects become the public notes.

**Rehearse without uploading** with `scripts/publish.sh --dry-run patch`.

If a check fails, read the printed error and the [release list](https://github.com/jorgegalician/davinci-macos-trackpad/releases). A failed upload may leave a draft, which blocks the next run until you inspect it. The command never rolls back a public release. Keep old versioned downloads available.

For local packaging only, `scripts/release.sh 1.0.1 2 notes.txt` writes a DMG and feed under `dist/releases/1.0.1/`.

## Signing keys

Releases need the build tools, Python 3.11+, an authenticated GitHub CLI, and two items from the login Keychain:

| Keychain item | Purpose | If lost |
| --- | --- | --- |
| Private key for signing Sparkle updates, account `com.resolvetrackpad.app` | Proves an update is genuine | Installed apps reject every later update |
| `ResolveTrackpad Release Signing` certificate and key | Keeps the app's identity constant so macOS keeps its Accessibility permission | Every user must grant Accessibility again |

Back up both outside the checkout:

- Sparkle key: `.build/artifacts/sparkle/Sparkle/bin/generate_keys --account com.resolvetrackpad.app -x FILE`
- Certificate: in Keychain Access, select it under **My Certificates** and export a password-protected `.p12`.

Never commit either one or attach it to a release.

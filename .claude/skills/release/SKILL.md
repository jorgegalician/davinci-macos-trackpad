---
name: release
description: Publish a new version of ResolveTrackpad, or rehearse one. Use only when the user asks to publish, release or ship a version, or to do a release dry run.
---

# Release ResolveTrackpad

The result is a public GitHub release that installed apps offer as a Sparkle update. `scripts/publish.sh` runs the checks and verifies the commit, draft and public downloads itself. `docs/releasing.md` covers its requirements.

- **Version:** use `scripts/publish.sh patch` unless the user asks for `minor`, `major` or an exact X.Y.Z. If they only want a rehearsal, use `scripts/publish.sh --dry-run patch`.
- **Before starting:** read the commit subjects since the latest release and tell the user about any that would read badly, because they become the public notes. If unrelated work is in the way, leave it alone and ask.
- **If a check fails:** fix the cause instead of working around the check. Never replace the Sparkle key or the signing certificate: installed apps would reject updates or lose Accessibility permission.
- **Before retrying a failure:** look at the GitHub releases for a draft or a version that already went live. Ask before deleting a draft or tag or replacing an asset.
- **Afterwards:** report the version, build number, release and download links, which checks ran, and any that failed or were blocked.

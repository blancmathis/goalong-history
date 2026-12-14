# Releasing the single Goalong app

The public app is one universal Community Build (pinned Apple Development identity, team 2L5SSLPX46; not Apple-notarized).

## Sync code

Keep one durable branch, `main`. Work locally and integrate through the required GitHub checks.
The required `prepare` check builds the PR merge tree for Apple Silicon and Intel with ad-hoc
integrity signatures and the committed Sparkle public key. It checks the ZIP, the extracted app
and helpers, and the disk image. This job has read-only repository access, uses no release
credentials, uploads no package and creates no release draft. Its result cannot serve as signing input.
Pushing a branch, merging to `main`, and pushing a tag never publish a release.
Installing locally with `make local` leaves the remote branches unchanged.

## Publish only on explicit owner request

Verify the current `main` revision and its checks. In Actions, select **Continuous Community macOS release**,
choose **main**, enter the reviewed commit in **expected_sha** and check **publish**. Leaving **expected_sha**
empty selects the revision GitHub assigns to that manual run. The equivalent command for a reviewed SHA is

```sh
gh workflow run continuous-release.yml --repo blancmathis/goalong-history --ref main -f publish=true -f "expected_sha=${REVIEWED_SHA:?Set the reviewed main commit}"
```

The workflow rechecks the remote revision and builds from source unless a matching, previously
signed and attested candidate passes every promotion check. The pinned certificate and authenticated
Sparkle updates are mandatory in both cases. If the hosted signing certificate is unavailable,
follow [the local signing steps](FREE-UPDATES.md). An expired pinned certificate requires a reviewed
[identity transition](PERMISSION_LIFECYCLE.md) before publication.
Confirm the final public feed and archive verification before reporting delivery.
For a separate stable GitHub release, use **Community macOS release** on **main**, supply **version** and
confirm **publish**. The workflow creates the version tag at the approved commit.

## Signing and verification

Required GitHub secrets are `SPARKLE_PRIVATE_ED_KEY` and `SPARKLE_PUBLIC_ED_KEY` (the public
key may alternatively be a repository variable for compatibility), plus `MACOS_SIGNING_CERTIFICATE_P12`
and `MACOS_SIGNING_CERTIFICATE_PASSWORD` for the pinned Apple Development identity (CI refuses ad-hoc
public releases; see `STABLE_RELEASE_IDENTITY.md`). No Developer ID or notarization credential is required.
The repository remains public; Actions need contents, id-token, attestations and artifact-metadata
write permissions. Private keys must never be logged, committed, or passed on command lines.

The rolling workflow runs the full test suite, audits the bundle and capabilities, creates ZIP/DMG,
signs the archive and appcast, checks the signature against the embedded key, then generates
inventories and GitHub provenance attestations. It uploads the ZIP to an immutable `main-RUN_ID-ATTEMPT`
release, with signed deltas from the three previous builds when they can be made (see
`UPDATE-SECURITY.md`). Manual-download assets follow; the authenticated `community-appcast.xml` is uploaded last,
then `latest-main` moves to the commit. Do not overwrite immutable archives or reorder these steps.
Publication is not cancelled midway when a new commit arrives.

Build numbers use migration epoch `20260913`, followed by `RUN_ID / 10000` and
`(RUN_ID % 10000) * 100 + ATTEMPT`. GitHub run IDs order both tagged installers and rolling
releases; workflow-local run numbers cannot safely order two workflows. Attempts must be 1–99.
Do not revert to `5000.x.y`: public `20260912.4` installs compare newer than that old range.
Marketing versions alone cannot fix detection. Superseded or non-main runs cannot replace the feed.

Before publication run `make test`, `python3 scripts/test_update_policy.py`,
`python3 scripts/test_site_submission_policy.py`, `scripts/verify_source_security.sh` and the
release/signing script checks. Export integration tests run under UTC, America/Chicago and Europe/Paris;
their synthetic fixtures must use the runtime timezone, while DST-specific fixtures remain fixed.
Never weaken the production timezone/privacy checks or skip failing tests to publish an update.

Release notes must disclose initial bootstrap installation for old no-updater builds, user-approved
installation, configurable hourly checks, that the build is Apple Development-signed but not notarized, and the permission limits: updates keep the pinned identity, a one-time approval may be needed when leaving a legacy ad-hoc build, and a future identity change would ask again. Preserve
bundle identity and application data. Never claim Apple notarization or guaranteed permission continuity.
See `UPDATE-SECURITY.md` for authentication and remaining publisher trust.

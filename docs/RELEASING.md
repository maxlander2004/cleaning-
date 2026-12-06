# Releasing Vesper Player

APKs are distributed **only** as GitHub Release assets built by CI
(`.github/workflows/android-release.yml`). They are never committed to git.

## Standard release

1. Bump the version in `pubspec.yaml`:
   ```
   version: X.Y.Z+N
   ```
2. Commit and push:
   ```
   git add pubspec.yaml
   git commit -m "Bump version to X.Y.Z"
   git push origin main
   ```
3. Tag and push the tag:
   ```
   git tag vX.Y.Z
   git push origin vX.Y.Z
   ```
4. The workflow builds the APK, runs the verification gates, attaches
   `app-release.apk` plus `SHA256SUMS` to the GitHub Release for the tag, and
   refreshes `check.json` on `main`.

Automation: `scripts/release.sh X.Y.Z` does steps 1–3 after checking the
working tree is clean and that the tag does not already exist.

## Following a run

- Open the repository's **Actions** tab and select the "Android APK" workflow.
- Click the run for your tag (or the latest `main` push) to see step logs.
- The "Verify APKs and build checksums" step prints the package id, versionCode,
  signer fingerprint and SHA256SUMS.
- If a step fails, fix the cause, push a new commit or tag, and re-run via the
  "Re-run all jobs" button on the failed run (or `gh run rerun <id>`).

## Optional: purge old APKs from history

The six historical APKs (~98 MB each) still live in git history even though
they are no longer tracked. Approximate clone-size impact: ~590 MB of pack
data. Purging rewrites history and requires a force push; collaborators must
re-clone. Do **not** do this unless you accept those consequences.

Exact steps (run locally, then force-push):

```
git filter-repo --path releases/ --invert-paths
git reflog expire --expire=now --all
git gc --prune=now --aggressive
git push origin --force --all
git push origin --force --tags
```

Risks: rewrites every commit SHA, breaks open pull requests, requires all
collaborators to re-clone, and cannot be undone without a backup. Keep a
mirror clone before running.
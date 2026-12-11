# CI and Release Pipeline

This repository uses three GitHub Actions workflows.

## 1) Luacheck (`.github/workflows/luacheck.yml`)

- Triggered on pushes to `master`
- Triggered on all pull requests
- Runs:
  - `luacheck VolumeSliders spec`

## 2) Busted + Coverage (`.github/workflows/busted.yml`)

- Triggered on pushes to `master`
- Triggered on all pull requests
- Runs:
  - `busted . --verbose --coverage`
  - `luacov`
  - coverage parser gate (minimum **80%** line coverage)

Coverage config is defined in `.luacov`.
The initial 80% gate is applied to the core module scope declared there.

## 3) Package and Release (`.github/workflows/release.yml`)

- Stable tags such as `v3.13.0` publish to GitHub Releases and CurseForge after lint and tests pass. The tagged commit must be on `origin/master`.
- Beta tags such as `v3.13.0-beta6` can publish from development commits. Both stable and beta tags must match the TOC version and the newest changelog heading.
- **Run workflow** runs lint and tests and attaches the preview ZIP to the Actions run. BigWigs runs with `-d` to skip publishing.
- The publish job uses the `release` environment, which allows `v*` tags, and its `CURSEFORGE_TOKEN` secret.

Release packaging uses BigWigs. Workflow actions are pinned to commit SHAs, and Dependabot groups version updates into one monthly pull request.

## Changelog Extraction Behavior

The release workflow trims `CHANGELOG.md` down to the latest `## v...` section before packaging so release notes contain only the newest version entry.

## Release Policy

Update release metadata for user-facing fixes or features that are ready to ship, or when the maintainer explicitly requests it.

Before opening a release PR:

1. Start from a clean `dev/*` branch based on current `origin/master`.
2. Apply the code, docs, and test changes.
3. Choose the next semantic version for the scope:
   - Patch (`x.y.Z`) for user-facing bug fixes.
   - Minor (`x.Y.0`) for user-facing features or notable behavior changes.
   - Major (`X.0.0`) only for breaking saved-variable or compatibility changes.
4. Synchronize release metadata:
   - `VolumeSliders/VolumeSliders.toc` `## Version:`
   - `CHANGELOG.md` title and newest release section
   - `local_dev_assets/dev_changelog.md` when present and relevant
   - `README.md` only when user-facing feature status or install guidance changes
5. Run local validation:
   - `luacheck VolumeSliders spec`
   - `busted . --verbose`
6. Verify the PR will contain only intended commits with `git log origin/master...HEAD`.
7. Open a PR targeting `master` and include the validation results, manual in-game testing when applicable, and linked issue closure text.

Only the human maintainer may squash-merge pull requests on GitHub.

After the maintainer confirms the merge:

1. Run `git fetch origin --prune`.
2. Switch to `master` and run `git pull --ff-only`.
3. Verify `HEAD`, `CHANGELOG.md`, and `VolumeSliders/VolumeSliders.toc` match the intended release version.
4. Delete the merged local `dev/*` branch. Squash merges usually require `git branch -D` because the exact branch commit is not an ancestor of `master`.
5. Ask explicit permission before creating and pushing the annotated release tag for the exact version, for example `v3.9.1`.

After tagging, confirm the ZIP appears in [GitHub Releases](https://github.com/SheldonMichaels/WoW-Volume-Sliders/releases) and the expected release or beta channel on [CurseForge](https://www.curseforge.com/wow/addons/volume-sliders/files/all). If a job fails before either upload, fix the cause and rerun it. If only one destination has the ZIP, check its upload log and recover the missing upload with the verified ZIP before retrying publication.

## Local Equivalents

Run these before opening a PR:

- `luacheck VolumeSliders spec`
- `busted . --verbose`

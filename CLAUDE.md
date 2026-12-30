# Working on SermonRecord

A Mac app for church volunteers. See README.md for what it does and how the code is laid out.

## Release notes: part of every push

Every push includes an update to `CHANGELOG.md`, in the same commit as the change.

- The top section is the next version: `## v1.3.0: Short title`. If the top version already has a git tag, start a new section above it. Raise the last number for fixes and the middle one for new features, and adjust it if a bigger change joins the section.
- Give the section a title that says what is in it for the people using the app, in at most 70 characters. Update the title when the section grows.
- Write for volunteers, in plain words: **New**, **Improved**, **Fixed** and **Good to know**, leaving out empty ones. Say what changed for them, not how the code changed. If nothing changed in the app, say so.
- Be honest: list known problems and anything not tested on real equipment, and don't call a problem fixed until it is known to be.
- Leave out names, email addresses, church details and anything from someone's troubleshooting log. This repository is public.
- Check with `scripts/release-notes-test.sh`.

Commit subjects are titles too: one plain sentence that says what changed.

## The disk image: everything in one download

`SermonRecord.dmg` has everything people need, in every release: the app, the helper, `Read Me First.txt`, and both Companion modules with their readmes.

- A new file for people to download also goes into the disk image, with a place in `installer/dmg-settings.py` and a check in `scripts/build-dmg.sh`. The release stops if it would attach a file that the disk image lacks.
- When a change affects installing, updating, setting up or weekly use, update `installer/Read Me First.txt` in the same commit.
- **Settings > Updates** in the app downloads the file named `SermonRecord.dmg` from the newest release. Don't rename it, and keep tags such as `v1.10.0`.

## Build once

GitHub is often short of Macs, so each commit is built and tested once, on its branch. `main` and the release use the files of that build (`scripts/find-build.sh`).

- Collect changes and push them together. A new push to a branch cancels its running build.
- Merge into `main` by fast-forward only, and only the exact commit that passed. A merge commit, squash or rebase makes a new commit, which has to be built again. If `main` has moved on, bring the branch up to date first and let that build pass.
- The app gets its version from the top of `CHANGELOG.md`. If the release tag is another version, the release builds the app again.
- Keep everything that needs a Mac in the one `app` job.

## Releasing

1. Merge into `main` only with the owner's approval, after the checks pass. The `release` job on `main` then checks the files, which takes about a minute.
2. Tell the owner which version number to publish. It must match the top of `CHANGELOG.md`.
3. The owner publishes a release on GitHub from `main` with that tag. The title and notes can stay empty: the release job fills them in and attaches the files. Anything typed there is kept.
4. Check the release: the files, the version, the title, the notes, what is in the disk image, and that `releases/latest/download/SermonRecord.dmg` leads to it.

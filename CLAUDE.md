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

## Releasing

1. Merge into `main` only with the owner's approval, after the checks pass.
2. Tell the owner which version number to publish. It must match the top of `CHANGELOG.md`.
3. The owner publishes a release on GitHub from `main` with that tag. The title and notes can stay empty: the build fills them in and attaches the files. Anything typed there is kept.
4. Check the release: the files, the version, the title and the notes.

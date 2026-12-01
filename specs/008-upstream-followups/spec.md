# Spec 008: Follow-ups from the upstream review (CI checks, status of the open list, Open Library authors)

Status: **approved in chat on 2026-12-01** (points 1–3 of the second upstream pass). Decisions of the product owner are in section 5.

## 1. Goal
Three small leftovers of the Openreads review (Spec 007): CI that actually checks the code, a new book that lands in the list the user is looking at, and no author-less books from an Open Library edition.

## 2. Requirements

### P1 CI (upstream `e1a87309`, `475f6f14`, `3a1c0148`)
- **FR-08-01** Every push and pull request to master runs `dart format`, `flutter analyze` and `flutter test` (live-network tests stay skipped). Workflows get read-only repository rights, actions are pinned to a commit, Flutter analytics are off.
- **FR-08-02** The Openreads leftovers go: the release workflow (Play Store secrets OpenShelf does not have), the app bundle job (no Play Store) and the CI step that cut the signing config out of `build.gradle` (unneeded since the build falls back to the debug key).

### P2 Status of the open list (upstream `0a64cd89`)
- **FR-08-03** Adding a book ("+" → search or manual) while the library is filtered by a status starts the new book with that status instead of the default status from the settings. "Re-reading" becomes "reading" (a new book is not read again). Without a status filter the setting applies as before. The user can still change it in the form.

### P3 Open Library authors (upstream `9c9b5978`)
- **FR-08-04** An Open Library edition looked up by its OLID that lists no authors takes the authors of its work. Network errors or a work without authors leave the authors empty, as before.

## 3. Non-goals
Share sheet for the year review and updates through Obtainium (parked by the product owner). The book screen redesign (cards, parallax cover) waits for a design draft. Location filter as default location of a new book.

## 4. Constitution check
- I.1/I.2: no new network use in the app; P3 adds one work request and up to three author requests, only for an edition that lists no authors, within a lookup the user started.
- I.3, II.3: no schema change.
- III: Open Library stays the last source; P3 only fills an empty field.
- IV.2: unit tests for the status rule and the author fallback; IV.3: the fallback fails gracefully.
- V: no new UI elements.
- CI changes are configuration: TDD does not apply (CLAUDE.md exception); verified by YAML parsing and the first CI run.

## 5. Decisions
- One branch with Spec 007 (`feat/upstream-ports`): the PR was not opened yet.
- The test build keeps a single APK job, without signing tricks.

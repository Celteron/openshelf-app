# Spec 010: Predictable flows

Status: **requested in chat on 2027-01-01** ("fix everything" after the UI/UX findings); this text still needs a review.

Covers only what is new behaviour. Plain bug fixes in the same change have a regression test and no requirement here.

## Requirements
- **FR-10-01** Dismissing a sheet or dialog never changes data. The bulk location sheet offers "No location" as an explicit choice.
- **FR-10-02** Back ends a running selection, then returns to the home tab, then leaves the app.
- **FR-10-03** The book form needs a title, rejects an invalid ISBN and a start after the end, and says so. An odd ISBN that came with an import may stay. Save is always visible.
- **FR-10-04** Leaving the form with unsaved changes asks first; without changes it closes at once.
- **FR-10-05** A metadata lookup on an existing book never replaces a field the user edited.
- **FR-10-06** Stopping the timer asks for the page reached, unless it was already entered. Dismissing keeps the timer running.
- **FR-10-07** Deleting a reading session or a note asks first, as neither has a trash.
- **FR-10-08** Locations can be renamed and are shown with their full path wherever one is picked or displayed.
- **FR-10-09** The book page shows location, series and, for read books, the finish date. Dates include the year.
- **FR-10-10** A search or filter without a match says so and offers to reset the filters.

## Non-goals
Series and tags in the form, an expected return date for lendings, cleaning up files of replaced covers.

## Constitution check
I: no new network access. II: no schema change. III.2: stricter than before (FR-10-05). V.2: new confirmations only where data is lost for good. V.3: no overflow at 1.6 times text size on a small phone.

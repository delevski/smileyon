# Editable captions and full-slot photos (app 0.11.2+16)

Short design, approved in conversation on 10 December 2026. App only (`app/`); no server change, no new dependency, no Gemini call added.

## Intent

Two additions to the book tab, asked for by the owner:

1. In a page layout with a caption, the agent's caption is the default text. A customer who is not happy with it gets a pencil icon next to it and can write their own.
2. A photo placed in a layout slot must take the whole slot. Today some photos are drawn smaller than their slot, which leaves white gaps and makes photos on one page look unequal and crooked.

## Goals

- Every photo slot is filled edge to edge, in the on-screen page preview and in the exported PDF alike.
- Every caption on a book page can be edited by the customer, and the edit survives an app restart.
- A photo with no agent caption can still get one from the customer.

## Non-goals

- No sync of edited captions to the server or between devices (see Approaches).
- No change to layout geometry (`layouts_data.dart`), to the cover designer, or to the web wizard.
- No warning mark on pages where a face is cropped (option "b" was not chosen).
- No cleanup of stored captions whose uploaded object has expired; the map is tiny.

## Anti-goals

- A photo box that is smaller than its slot, in any case.
- English text in the UI.
- The pencil or the "add a caption" placeholder appearing in the PDF.

## Approaches

**Filling the slot.** The owner chose "always fill" over "fill and warn when a face is cut" and over "slots resize to the photos" (bigger work, layouts stop being fixed). Accepted cost: in a layout the customer picked by hand, a wide group photo in a tall slot can lose a person at the edge.

**Where the customer's caption is kept.**

1. On the device, in SharedPreferences next to the cover settings, keyed by uploaded object name. Chosen: no server, no cost, same pattern as `BookCfg`. Cost: reinstall or another device loses the edits.
2. In the scan cache. Rejected: "סריקה מלאה מחדש" would delete what the customer wrote.
3. Synced to the server. Rejected for now: needs a server change and deploy, and the server source in this repo may be older than what is deployed.

## Design

### Fill (`app/lib/layout_fit.dart`, callers in `pages.dart` and `book.dart`)

- `fitBox` always returns the slot itself as the box. The 20% crop cap (`kMaxCrop`) and the shrinking steps go away.
- The visible window of the photo is centred on the face area (`PhotoInfo.focus`, with its existing margin) and clamped to the photo; with no face it is centred.
- `Fit` reports whether the face area is not fully inside the visible window. `fitCost` = cropped fraction + a fixed penalty when a face is cut, large enough that a face-cutting assignment loses to any assignment that cuts none. So the automatic flow and `_bestAssign` keep choosing the layout and slot order with the least crop, and cut a face only when no candidate avoids it.
- Both call sites already draw with cover fit and `Alignment(f.ax, f.ay)`, so preview and PDF change together.

### Captions (`app/lib/book.dart`, `pages.dart`, `main.dart`)

- `BookCfg` gets a map object name -> caption text, saved and loaded with the other book settings (one JSON string).
- `AppState.captionFor(o)` returns the customer's text when the map has the object, otherwise the agent's caption as today. Preview and PDF both go through it.
- `BookPageView`: every caption slot shows a pencil icon beside the text and the whole slot is tappable. An empty caption shows the placeholder "הוסיפו כיתוב" in a muted colour. The PDF path (`CaptionPainter`) draws neither.
- Tap opens a bottom sheet (RTL): a text field with the current text, "שמירה", and "חזרה לכיתוב המקורי" (removes the customer's entry; shown only when one exists).
- Saving empty text is kept as an explicit "no caption" for that photo.
- Length: the sheet measures the text against the current slot with the same metrics as the print caption (4 lines); when it does not fit, it shows "הטקסט ארוך מדי למקום הזה" and "שמירה" is disabled. If the layout changes later to a smaller caption slot, the preview shows the same ellipsis the PDF will print.
- Logout clears the map, like the album and the cart (my call: object names do not survive a logout anyway).

### Version and docs

- `0.11.2+16` in `pubspec.yaml` and the header label in `main.dart`.
- `CLAUDE.md`: the book paragraph and the repo-state paragraph describe the new fill rule and the caption map.

## Left to the builder

- The exact penalty constant, and whether `Fit.boxFrac` is removed or kept at 1.
- Pencil size and placement inside narrow caption slots (side captions are 32% of the page width).
- The SharedPreferences key name and the field's character cap.

## Tests

- Unit: for a spread of photo aspects, slot aspects and face areas, `fitBox` returns a box equal to the slot; the face area is inside the visible window whenever it can fit; the cost prefers an assignment that cuts no face.
- Unit: `BookCfg` caption map round-trips through save and load.
- Widget (fictional demo data): pencil opens the sheet, a saved text is shown on the page, "חזרה לכיתוב המקורי" restores the agent's caption, an empty caption shows the placeholder.
- Existing `flow_test.dart` expectations that rely on the shrinking box are updated.

## Untested

Nothing here will have run on a phone. Owed on a real device: how face-centred crops look on real family photos, the keyboard over the caption sheet, and the printed result of the PDF.

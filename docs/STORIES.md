# User stories

## Select all leftovers from removed apps

As someone reviewing leftovers from removed apps, I can select every listed
leftover at once so I can move them all to the Trash without ticking each row.

Acceptance:

- The footer of the **Leftovers from removed apps** sheet shows **Select All**
  whenever the report has items and no leftover scan is running.
- **Select All** selects every listed item, including **Deep scan candidates**.
  Opening the sheet or finishing a scan still selects nothing.
- When all listed items are selected, the footer button reads **Deselect All**
  and clears the selection. A partial selection still reads **Select All**.
- **⌘A** (Select → Select All) selects all listed leftovers while the sheet is
  open, and **⌘⇧A** (Select → Deselect All) clears them. The Uninstaller list's
  own selection is unchanged.
- **Move to Trash…** stays disabled until at least one item is selected and
  still opens the existing confirmation with the item count, size, details and
  the Deep scan warning when relevant.
- Ignoring or removing one selected leftover drops its selection and leaves
  the remaining selection consistent.
- The Maintenance page's Select All includes Deep scan candidates while
  informational and protected rows remain excluded.

UX:

- Flow: Uninstaller → **Scan for leftovers…** → **Select All** → **Move to Trash…** → confirm
- Surface: footer of the existing **Leftovers from removed apps** sheet
- States: scanning and empty report hide Select All; partial or empty selection reads **Select All**; all selected reads **Deselect All**; Move to Trash disabled only with nothing selected
- Words: **Select All**, **Deselect All**, **Move to Trash…**; tooltips **Select all listed leftovers (⌘A)** and **Deselect all listed leftovers (⌘⇧A)**
- Access: button is keyboard reachable; ⌘A / ⌘⇧A route through the Select menu; VoiceOver reads the button label and the row checkboxes keep their own labels

## Consistent Select All across every selectable list

As someone working through findings, I get the same Select All / Deselect All
behavior wherever rows have checkboxes, without losing picks hidden by a
filter or changing a list behind an open sheet.

Acceptance:

- Maintenance's page-level Select All includes selectable Deep scan candidates.
- Optimize has persistent Select All / Deselect All toggles in Heavy &
  background apps, Startup agents, Caches/logs/broken startup files, and Quick
  user cache resets. Partial selections can add the remaining matching rows.
- Privacy, Disk Cleanup, Maintenance, Uninstaller and App Updater apply Select
  All / Deselect All to the current search/category results only. Hidden picks
  remain selected; bottom-bar Clear clears everything.
- Select All is disabled when no row is selectable in Disk Cleanup, Privacy,
  Maintenance and Uninstaller.
- Uninstaller review's Select All includes app data; associations cannot be
  selected while their app is unchecked. App Updater review's Select All and
  Deselect All disable themselves when they would be no-ops.
- Health's free-memory sheet has a disabled state for Select All when empty and
  supports ⌘A / ⌘⇧A.
- The Select menu applies to the active sheet or main list only. With a
  confirmation, outcome, item detail, skipped, settings or menu-bar window
  active, it does not mutate the hidden main list.
- Command-A on Optimize remains **Select Safe Cleanup**, matching the page's
  safe-cleanup button and the Select menu title on that page.

UX:

- Flow: select rows in any supported list or sheet → Select All / Deselect All (button or ⌘A / ⌘⇧A) → review and confirm the action
- Surface: existing controls inline in each card/list header and sheet footer; no new sheets
- States: no selectable rows → button disabled; some visible selected → Select All adds the rest; all visible selected → label becomes Deselect All; hidden picks remain while the filter is active
- Words: **Select All**, **Deselect All**, **Clear**, **Select Safe Cleanup**; tooltips name the scope (visible/matching/listed)
- Access: buttons expose help text, row checkboxes stay labelled, ⌘A selects text when a text field has focus and otherwise targets the active selection surface

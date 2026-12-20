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
- The Maintenance page's Select All still skips Deep scan candidates.

UX:

- Flow: Uninstaller → **Scan for leftovers…** → **Select All** → **Move to Trash…** → confirm
- Surface: footer of the existing **Leftovers from removed apps** sheet
- States: scanning and empty report hide Select All; partial or empty selection reads **Select All**; all selected reads **Deselect All**; Move to Trash disabled only with nothing selected
- Words: **Select All**, **Deselect All**, **Move to Trash…**; tooltips **Select all listed leftovers (⌘A)** and **Deselect all listed leftovers (⌘⇧A)**
- Access: button is keyboard reachable; ⌘A / ⌘⇧A route through the Select menu; VoiceOver reads the button label and the row checkboxes keep their own labels

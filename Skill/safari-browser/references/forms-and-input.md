# Forms, keys, rich text, uploads, downloads, dialogs

## Input order

1. Use `--background` on every input below. Check `read --diff` or the field value before retrying. Even a blocked popup can follow a successful action.
2. If ignored, try `click e4 --background --ax` or `fill e5 Ada --background --ax` on a plain button, checkbox or text input with a unique HTML id in the top document. Requires Accessibility and a selected tab in inactive Safari. No multi-fill, `--submit`, `--answer`, `--right` or coordinates. Never switch tabs to enable AX.
3. Use `--os` only as a last resort if the user allows interruption and the verb supports it. Remove both background flags. Safari comes forward. Accessibility is required.

## Fields

- `safari t5 fill e4="Ada Lovelace" e5=Large e6=true --background` sets text, a select option and a checkbox. `fill` replaces at once; `type` appends key by key (suggestion lists react). Preserve existing filters.
- `check e6` / `uncheck e6` are repeatable. `click` toggles. To clear a radio choose another.
- `· also changed: …` lists fields the page changed (autofill, resets): check them before submitting.
- Some fields commit only when you leave them (cart quantities): `fill e7 2 && key Tab e7`, then check the result.
- `select e5 "Large"` picks an option of a `<select>`; a miss lists the options. Custom dropdowns (react-select etc.) are not `<select>`: `fill e18 Maths && key Enter e18`, or `click` the box, then `read -q` the option and `click` it.
- Date pickers: type the date into the field (`fill e18 "10 Dec 1815" && key Enter e18`) instead of paging months. If typing is refused, open the picker, `select` its month and year boxes, then `click` the day (`read -q '/^15$/'`).
- A search box missing from `read` is often behind a search button: click that, then `read -q search`.
- To edit a list item that opens on double-click, `dblclick` its label, not its checkbox.

## Clicks and pointer

- `click e12 --right` opens a context menu. `drag e4 --to e6` (or `--to '#column-b'`) drags and drops.
- `hover e5 --background` applies readable CSS hover rules. Check the menu with `read`.
- `scroll` (one screen), `scroll -400`, `scroll e30` (into view), `scroll e30 400` (the box that holds it).

## Keys and rich text

- `key Enter` (or `cmd+a`, `Escape`, `Tab`, `shift+Tab`); add a ref to target a field. Enter in a field submits its form. A key without a ref goes to the field you last acted on.
- Editing keys work in fields and editors: `key cmd+a e4` then `key Backspace` clears.
- Rich text: `select e4 "some words"`, then `key cmd+b e4` (or `cmd+i`, `cmd+u`) reports `(bold on)`; `text --ref e4` shows `**bold**`.
- `(handled by page)`: the page's code took the key. Sliders take arrows, `Home`, `End`.

## Waiting

`wait "Order placed"` (or `--ref`, `--sel`, `--gone`, `--timeout S` up to 30). `already present` means it was there before: wait for something only the new state has.

## Files

- Upload: `upload e9 a.pdf b.png` (an `<input type=file>`, 10 MB total). Drop zones without one: `drop` (see `storage-and-files.md`).
- A click that starts a download ends with `· downloaded: PATH` (slow: `downloads --wait`). Background guards can block download links. Check before retrying.

## Dialogs (alert / confirm / prompt)

- In tabs you work in: `alert` acknowledged, `confirm`/`prompt` **dismissed** by default, each reported as `⚠ dialog …`.
- To accept: `click e12 --answer accept` (or a prompt reply: `--answer "Ada"`), or `safari t5 dialog accept` before the click. Accept only when the user wants that action.
- A native dialog may require showing the tab. Stop and tell the user if background input cannot handle it.
- Prompt in a cross-origin frame: use its frame ref (`click f1e3 --answer "Ada"`).

## Recipe: check a form flow

`read` → `fill e4=… e5=…` → `click` submit → read the result line; if the outcome comes later, `wait "<success text>"` then `read --diff` → `logs --errors` if anything fails.

# Acting on a page: results, waits, blocks, dialogs

## Moving around

- `go URL`, `go back`, `go forward`, `go reload` load and wait. Reuse your tab rather than opening many.
- Every element argument is a ref (`e12`), `--sel CSS` or `--xy X,Y`: `fill --sel '#q' "text"`, `check --sel '#agree'`.

In a tab that is showing, trusted input plays at a person's pace with a drawn pointer (about 1 s more per click, typing about 8 keys a second); tabs in the background stay fast.

## Reading an action's result

`click e12` (and every other action) ends its line with what happened:

- `→ title | url`: the page changed; brave already waited for it.
- `· new text: …`: lines that appeared on the same page.
- `· also changed: …`: other fields the action changed (an address lookup).
- `· failed: n7 POST 400 …`: requests the page made that failed (`logs --id n7` for details).
- `· downloaded: PATH`: the click started a download (`· download waiting`: Brave asks the user where to save it).
- In a tab that is not showing, animations and CSS transitions do not run and a timer can be 0.1 s late; `show` the tab if a page depends on them.
- `→ opened t6: …`: a popup opened as your tab; close it when done.
- `(no change on the page yet)`: nothing reacted. `wait` for what you expect, then `read --diff`.

Do not `wait` right after a click that navigated.

## Forms

- `fill e4=Ada e5=Large e6=true` fills a form (true/false for checkboxes). `check e6`/`uncheck e6` set a box.
- `type` appends key by key (`type "text"` goes into the focused field); `fill` replaces at once.
- `--submit` on `fill`/`type` presses Enter afterwards: `fill e2="buy milk" --submit && type "walk dog" --submit`.
- `select e5 "Large"`; `key Enter e4`.
- Dates: type them into the field. Dropdowns that filter as you type: `fill e18 Maths && key Enter e18`.
- More (pickers, rich text, uploads, `--os`): `forms-and-input.md`.

## Waiting

`wait "Order placed"` (or `--sel CSS`, `--gone`, `--load`, `--timeout S`). Prefer it to sleeping.

## Checks, blocks, popups

- A bot check that passes is waited out. One that stays (a captcha) exits 1: ask the user to solve it, `show` the tab only if they ask, then `wait --load`.
- A block page ("you have been blocked") exits 1 at once and holds the site's loads for 15 min. Do not reload, retry or re-submit; tell the user.
- A blocked popup (`· popup blocked: URL`): repeat the click with `--popups`. `--background refused a new tab…`: check the page, then repeat without `--background`; the tab comes back as `→ opened tN` (`selectors.md`).

## Dialogs

Dialogs in your tabs are answered for you and reported as `⚠ dialog …`: alerts accepted, `confirm` **dismissed**, prompts cancelled. To accept, `click e12 --answer accept` (for a prompt, `--answer "text"`), and only when the user wants that action.

## Chaining

Chain known steps with `&&`; it stops at the first failure. Shell calls have time limits: run long loops in the background and write to files.

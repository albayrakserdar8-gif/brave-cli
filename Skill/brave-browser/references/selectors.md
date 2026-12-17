# Stable selectors, highlighting, elements in js, window size

## `locator`: a selector that outlives the page

Refs (`e12`) die on every page load. For a script or a sequence you will run again, turn a ref into a CSS selector:

```bash
brave t5 locator e10        # --sel 'button[data-testid="buy"]'  e10 button "Buy"
brave t5 click --background --sel 'button[data-testid="buy"]'
```

Plain text has refs too: `read -q "some words"` lists it as `eN text "…"`, for `locator`, `highlight` and `js`.

It prefers test hooks (`data-testid`, `data-test`, `data-qa`, `data-cy`), stable ids, `name`, `aria-label`, `placeholder`, `href`, then a short path from the nearest stable id (`#login > button`, `form:nth-of-type(2) > input`), and checks that the selector matches only that element. The last kind breaks when the layout changes, so re-check it after site updates. Elements in a shadow root have no `--sel`; use refs there. `--sel` looks in the top page only.

## `highlight`: show the user an element

```bash
brave t5 highlight e10             # red box for 5 s
brave t5 highlight e10 --for 0     # until: brave t5 highlight --hide
```

Use it before asking the user to confirm something ("I will click this"). It draws in the tab, so the user sees it only when the tab is visible (`brave t5 show`, if they want to look).

## `js` on one element

An element after the code is `el` inside it:

```bash
brave t5 js 'el.value' e4
brave t5 js 'getComputedStyle(el).color' --sel '#logo'
brave t5 js 'el.dataset' --xy 300,200
```

Refs inside frames (`f1e4`) cannot be `el`: js runs in the top page.

## Window size (responsive checks)

`resize` sets the viewport of a tab you opened. It resizes the whole window, so a tab that shares one first moves into a window of its own; the user's windows keep their size:

```bash
brave t7 resize 600 844   # → moved t7 to a window of its own · t7 viewport 600x844
brave t7 shot --background
```

The page sees a narrow desktop Brave: no phone user agent, no touch. Brave's windows are at least 500 px wide; a narrower size comes back as 500 with a note.

## Cleaning up

`brave close --agents` closes every tab opened with `open` that is not on screen or `show`n (plus windows that hold only agent tabs). It lists the ones it kept.

## Several agents at once

Each agent should name its tab: `brave t5 read`. `BRAVE_TAB=t5` in the environment makes t5 the tab for every command that names none, where the environment lasts between commands (not in harnesses that start a new shell per call); an explicit tab id still wins.

## Popups and new tabs

- `--background` blocks new-window links and synchronous popup requests. Inspect `read --diff` and `links` first. A handler may already have changed the page. For an ordinary link you intended to follow, open its verified URL with `brave open URL --id-only`. Never replay a submission just to open a popup.
- If a command reports `→ opened t6`, use that id and close the tab when done. A popup warning alone is never a reason to switch to `--os`: repeat the click with `--popups` (the new tab has no `window.opener`, so login popups that report back to the page need `--os`).

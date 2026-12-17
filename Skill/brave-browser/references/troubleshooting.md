# Troubleshooting

- `brave status` shows whether the Brave CLI Bridge extension is connected; `brave stop` restarts the daemon on the next command.
- "Brave CLI Bridge extension is not connected": brave cannot work without it. The message says what is missing (Brave not running, the extension not loaded at `brave://extensions`, `make install` not run); pass it to the user.
- "may not run scripts yet", or `status` says so: the user must turn on **Allow User Scripts** in the extension's Details at `brave://extensions` (and **Allow in Private** for `--private`).
- `file://` pages are refused: serve the folder with `python3 -m http.server` and open `http://127.0.0.1:8000/…`.
- `brave://` pages and the Web Store cannot be read or scripted.
- An error naming an out-of-date extension or main.js: `make install` in the brave-cli folder (or `brave --ext reload`), then reload the page.
- Logs, dialogs or routes missing on a page loaded before the extension was loaded or reloaded: reload the page.
- A tab is gone: run `brave tabs`; never guess another id.
- A call without a tab id goes to the last tab anyone used, and fails once that tab closed or several agent tabs are open: always name your tab.
- Output cut short: the `… N more chars; --offset K` note is on stderr (merged into stdout, it comes after the data as `note: …`). `--max 0` lifts the cap, `-o FILE` writes it all (`reading.md`).
- Exit status: 0 ok, 1 the action failed (message on stderr), 2 wrong usage. `| head` hides the status of the command before it and `>/dev/null` hides a failure; keep action results visible.
- A site ignores clicks or typing: `brave status`; with `input: in-page`, ask the user to run `brave relaunch` (`forms-and-input.md`).

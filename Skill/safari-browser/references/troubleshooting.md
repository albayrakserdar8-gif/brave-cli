# Troubleshooting

- `safari status` shows whether the Safari CLI Bridge extension is connected; `safari stop` restarts the daemon on the next command.
- "Safari CLI Bridge extension is not connected": ask the user to enable it in Safari > Settings > Extensions (safari cannot work without it).
- `file://` pages are refused: serve the folder with `python3 -m http.server` and open `http://127.0.0.1:8000/…`.
- `tabs` lists only a web app's page, or `open` loses its tab at once: an old extension build is connected from a Safari web app; rebuild it with `Extension/build.sh`.
- "no access to this site": the user must allow the extension on every website.
- Logs, dialogs or routes missing on a page loaded before the extension was enabled: reload it.
- A tab is gone: run `safari tabs`; never guess another id.
- A call without a tab id goes to the last tab anyone used, and fails once that tab closed or several agent tabs are open: always name your tab.
- Output cut short: the `… N more chars; --offset K` note is on stderr (merged into stdout, it comes after the data as `note: …`). `--max 0` lifts the cap, `-o FILE` writes it all (`reading.md`).
- Exit status: 0 ok, 1 the action failed (message on stderr), 2 wrong usage. `| head` hides the status of the command before it and `>/dev/null` hides a failure; keep action results visible.

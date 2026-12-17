# Tab identity, owners and profiles

Read before changing tab lookup, `sync`, `reconnected`, `TabOwners.swift`, groups, handoff or profiles.

## Tab identity (`Tools+Tabs.swift`)

Brave only addresses tabs by `window id` + index, which shifts when tabs open, close or move. brave gives the model stable ids (`t3`) and maps them to positions:

- `sync()` re-lists tabs and carries ids over by Brave's tab id (`xid`). After an extension reconnect (new tab ids), `reconnected` keeps a tab whose URL is unique in both lists; tabs we have worked in are kept unconfirmed (`xid` nil) and found again by the handle stored in the page agent (`__smcp.h`) before anything acts on them (`resolve`/`live` sync first). Others are dropped and the model gets a "gone" error.
- `exec` runs checked JS (count + URL), `poll` runs it with the URL check off for use while a navigation is in flight, and both keep the tracked URL fresh. `guardedOp` is the same retry-after-`sync` loop for non-JS operations.
- `Expect.xid` goes with every tab op as `x`, and `tabAt` in `background.js` refuses a position holding another tab. An extension from before this answers `tabs` without `v: 2` (`checksXid` false): `relistOnce` and `guardedOp` then re-list first, which narrows the race but does not close it.
- `open --private` into an existing private window opens blank and loads the URL only after the list reports the tab private; otherwise it closes the tab. `tabs.json` stores private tabs without their URL and keeps `shown` (`s`).
- Tabs are never matched by position or by guessing. This strictness is deliberate: losing an id costs the model one `tabs` call, adopting the wrong tab acts on the user's page.
- `tabs new private:true` reuses a window whose tabs are private, else `Browser.newPrivateWindow` (extension, `windows.create({incognito})`; it needs "Allow in Private"). The Accessibility fallback (`Capture.newPrivateWindow`, File > New Private Window by its shift-cmd-N shortcut) is still there from Safari and untested in Brave. `Tab.priv` comes from the extension (`p`) or from having opened the tab so; Normal `tabs new` never opens into a private window.
- Ids survive the daemon: `next-tab` in `~/.config/brave-cli/` keeps the counter, so an id is never reused, and `tabs.json` keeps id, URL and page handle of tabs we worked in (and `opened`). A new daemon gives a tab its old id when the page still carries that handle and is on the same site (Brave's extension tab ids change between connections, so they are not used for this). `tabs new` stamps the handle right after the load.
- The default tab is the last one used. Once it is closed, `defaultLost` makes calls without `tab` fail instead of falling back to the user's visible tab. Agents in a profile share one daemon. Ambiguity checks count the active owner’s open tabs only. Use explicit tab IDs when there is more than one.

## Owners, profiles and visual groups

- Client.send puts BRAVE_OWNER on every request (including reserve). Daemon.handle scopes TabOwners.active to this request. Do not read the spawning client's owner in the daemon. TabOwners.swift scopes implicit defaults, visibility, explicit resolution, popups, handoff and bulk close. A named owner cannot fall back to a personal tab. Unnamed callers retain the legacy interface but cannot select named tabs. Normal idle reaping covers every owner. Only IDs recovered by sync retain ownership across restart. Handoff removes the tab from opened without activating or closing it.
- Names are cooperative labels, not credentials. The same profile shares cookies, rate limits, downloads, daemon lifecycle and global effects. Never use owner names as a security boundary. Grouping checks the caller's IDs and one window in Tools, then checks the daemon’s agent IDs, window and pin status again in the extension. It uses chrome.tabs.group/ungroup and does not request tabGroups permission.
- Set distinct labels in the extension options per profile (0–16 lowercase ASCII letters and digits, initial letter, empty for the original profile). BRAVE_PROFILE selects a separate socket directory under p-LABEL. Both HMAC inputs include the label for named profiles. Unlabeled profiles retain the old protocol and the oldest authenticated connection wins if labels collide. The shared token still lives at ~/.config/brave-cli/token. No profile names are inferred from private account data. The bridge has nine ports. Changing labels reconnects the extension. Never pass tab IDs between profiles.
- Tests/owners.py runs from Tests/live.sh. Use temporary distinct owner names and exercise negative cases, including attempted access from an unnamed client. Tests/Unit/OwnerTests.swift covers restoration and proof formats.

## Read-only diagnostics

The ax and metrics commands share ExtBrowser.inspect and the extension's guarded debugger session. They require cdpDown() == nil. axText filters the top document's Accessibility.getFullAXTree in the service worker. It emits names, roles and selected states, excluding raw values, and paginates by Unicode code point. These are not action refs. Use read for frames and interaction. Performance.getMetrics needs Performance.enable during the call on Brave. Disable it in finally. The result is a point-in-time counter snapshot.

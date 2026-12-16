# Emulation: media features, viewport, network

## Media features (`emulate`)

```bash
safari t5 emulate dark                      # prefers-color-scheme: dark
safari t5 emulate light reduced-motion      # several at once
safari t5 emulate print                     # print styles on screen (screen rules stop)
safari t5 emulate off                       # the page's own media again
```

- Values: `dark`/`light`, `reduced-motion`/`motion` (no-preference), `print`/`screen`. One `emulate` replaces the last; `off` stands alone.
- The result counts the stylesheets rewritten and the cross-origin ones left as they are (their rules cannot be read; a CDN stylesheet keeps the system's scheme). `matchMedia` follows too.
- It lasts for the tab: reloads, and other sites the tab goes to (sent again after the command that took it there, so a script that read `matchMedia` while that page loaded saw the real value). A site the tab left keeps it up to 37 minutes unless you come back and `emulate off`.
- Not changed: built-in colours of form controls and scrollbars (`color-scheme`), `<picture><source media>`, and media listeners the page added before `emulate`.
- Check the effect with `shot`, or `js 'getComputedStyle(document.body).backgroundColor'`.

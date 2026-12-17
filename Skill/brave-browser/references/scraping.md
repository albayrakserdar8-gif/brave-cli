# Tables, paged lists and slow scraping

## `table`: rows as data

```bash
brave t5 table                     # TSV of the biggest visible table (or repeated cards), plus link and id columns
brave t5 table --json -o rows.json   # a JSON array in the file; --json alone prints {"ok":…,"rows":[…]}
brave t5 table --rows ".card"      # a list of cards: one row per match
brave t5 table --sel "#results table"
```

Without a table of 3+ rows, `table` guesses repeated cards (a product grid, results) and names them on stderr: `20 rows from cards article.product_pod (guessed; pin with --rows 'article.product_pod')`. Card columns are named after the card's parts (`h3`, `product_price`); button text is left out. Compare the row count with the results the page shows: if it picked the wrong list, give `--rows` with the selector of one result (Amazon: `--rows 'div[data-component-type="s-search-result"]'`) before writing your own `js`; pass the same `--rows` to `crawl` when the guess could change between pages. Ad and separator rows and empty columns are dropped. `link` is the row's main link (the one with the most text, not an icon or a vote/hide/cart action); `id` comes from `data-id`, `data-asin`, `data-sku` or another `data-*id` on the row or its outer card, or a numeric element id; a row whose id came earlier (a sponsored copy) is left out and counted in the note. Two-row records (a title row, then a details row under an empty first cell, as on Hacker News) come out as one row. Tables used for page layout are read poorly; use `text` there.

Duplicate headers get suffixes (`Price_2`). `table --json --max N` fits whole rows in N characters (0 for all, otherwise at least 2). Check notes for omissions. Character offsets require TSV. `crawl` reorders TSV columns by name and fails on added or missing columns. Use JSON if columns vary. On extraction failure `crawl -o FILE` keeps the old file and returns partial rows on stdout.

## Pacing per site

Sites that block fast crawling get a pace: seconds between page loads, saved.

```bash
brave rate example.com 8-14    # random 8-14 s between loads on example.com and its subdomains
brave rate                     # list
brave rate example.com off
brave t5 go URL --delay 8-14   # one call only
```

`go` and `open` wait for the site's slot (`(waited 9.4 s: pacing …)`). The daemon hands out slots, so several agents on one site queue up. A site without a rule gets 2-4 s between loads (not `localhost` or `127.*`); `--delay 0` skips that, but not a slot already booked. A bot check or a 429/503 answer slows the site down for the session. Clicks that load a page are not paced.

## Blocked

A block page ("Sorry, you have been blocked", access denied; HTTP 403 usually) is not a check that passes: `go`, `open`, `click`, `js` and `crawl` exit 1 at once (`kind` `blocked` with `--json`), and loads of the site from any tab are refused for 15 min (`go back`/`forward` still work). Do not reload, retry, re-submit or switch tabs to get around it; brave does not try to evade blocks. Tell the user. `brave rate SITE` shows the hold; `brave rate SITE reset` ends it and any session slowdown, keeping a saved rule; use it only when the user says so.

## `crawl`: a paged list in one command

```bash
brave t5 crawl --pages 5 -o rows.tsv          # from this page: table, next page, repeat
brave t5 crawl --next "Sonraki" --rows ".card" --json -o rows.json
```

It follows `rel=next` or a link named "Next"/"Sonraki" (or `--next TEXT`), merges the rows and drops duplicates by `id`. Progress goes to stderr (`notes` with `--json`). Unpaced sites get 3-6 s between pages. A crawl of many pages takes minutes: run it in the background, or give the call a long timeout.

## Loops

Loops, in the shell or a script, keep bulk output out of the conversation:

```bash
for u in $(cat urls.txt); do brave t5 go "$u" >/dev/null && brave t5 text --max 2000 >> pages.md; done
```

Write to files and grep them instead of printing everything.

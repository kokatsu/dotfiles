# Browser Research Reference

Deeper agent-browser operations. Read this only when the quick path in `SKILL.md`
(read → fall back to open → extract → close) is not enough.

Commands below act on the session opened in `SKILL.md` step 2: add the same
`--session "<name>"` to each of them, including every command in a chain. Do not
re-open the session, and close it once as in step 3.

## Get detailed content

Get text from specific element:

```bash
agent-browser get text "@ref"
```

Get page metadata:

```bash
agent-browser get title && agent-browser get url
```

Find an element by role, text, or label and read its text. The trailing `text` is the action; without one, `find` clicks the first match:

```bash
agent-browser find role heading text
agent-browser find text "keyword" text
```

## Handle long pages

Scroll to load more content:

```bash
agent-browser scroll down 500 && agent-browser snapshot -c
```

Scroll a specific element into view:

```bash
agent-browser scrollintoview "@ref" && agent-browser snapshot -c
```

## Observe network traffic (SPAs / API-heavy pages)

When `eval` and `snapshot` cannot reveal dynamically loaded data, watch the underlying network calls to identify the real data source.

Capture HAR while interacting with the page:

```bash
agent-browser network har start
# perform navigation / scroll / clicks here
agent-browser network har stop "/tmp/<name>.har"   # <name>: the session name
```

Inspect requests inline (no HAR file needed):

```bash
agent-browser network requests --type xhr,fetch --status 2xx
agent-browser network request <requestId>   # full request/response detail
```

Filter flags: `--type` (e.g. `xhr,fetch`, `document`, `script`), `--method` (e.g. `POST`), `--status` (e.g. `2xx`, `400-499`).

Use this to locate the JSON endpoint behind a SPA list, then fetch it with `agent-browser read "<endpoint-URL>" --raw` for the cleanest data extraction.

## Navigate to linked pages

Click a link:

```bash
agent-browser click "@ref"
```

If the click succeeded, wait and take a snapshot. A `wait` timeout is fine; after a failed click, the snapshot would show the old page:

```bash
agent-browser wait --load networkidle --timeout 15000; agent-browser snapshot -c
```

Go back:

```bash
agent-browser back && agent-browser snapshot -c
```

## Research additional URLs

Use tabs to research multiple pages without losing previous context:

```bash
agent-browser tab new && agent-browser open "<next-URL>"
```

If both succeeded, wait and take a snapshot as after a click.

Switch between tabs or close current tab:

```bash
agent-browser tab list
agent-browser tab t2   # an id from the list
agent-browser tab close
```

## Save page as PDF

When the user requests a saved copy:

```bash
agent-browser pdf "/path/to/output.pdf"
```

## Additional Useful Commands

- `screenshot --full` — Capture full page screenshot
- `screenshot --annotate` — Screenshot with numbered element labels
- `diff snapshot` — Compare current page state against previous snapshot
- `console` — View browser console logs (useful for debugging)
- `errors` — View page errors
- `get count "<sel>"` — Count matching elements

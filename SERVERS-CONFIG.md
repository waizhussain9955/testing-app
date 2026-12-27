# Server list config (servers.json)

The mobile app reads `servers.json` from this repo on GitHub when it
starts. Editing that one file changes the server list for everyone —
**no app update needed**. If the file cannot be fetched or has a
mistake, the app quietly keeps the last good copy (or its built-in
defaults), so a bad edit cannot empty the server list.

## How to edit (simple)

Open `servers.json` on GitHub, tap the pencil, change, commit.

- **Turn a server off:** `"enabled": false`
- **Server is dead:** `"status": "dead"` (hidden until you set it back)
- **Server is slow/lagging:** `"status": "slow"` (pushed further back)
- **Change order:** smaller number = earlier.
  `orderEnglish` is for English mode, `orderHindi` for Hindi mode.
  Current plan: English = VidLink first, HD Hindi last.
  Hindi = HD Hindi (Play4u) first, VidFast last.
- **Change a label:** edit `"label"` (Hindi label: `"labelHindi"`).
- **Add a new backup embed server:** copy an embed block, give it a
  new `id`, label, order numbers and URL templates. Placeholders:
  `{tmdb}` `{imdb}` `{season}` `{episode}` `{season2}` `{episode2}`
  (season2/episode2 are zero-padded, like `01`).

## Notes

- `kind: "provider"` servers (MovieBox, NetMirror, HDHub4u) are
  resolved inside the app; only their label/order/on-off come from
  this file. New providers still need app code.
- HD Hindi (Play4u) and HDHub4u only show when the movie is actually
  available there, whatever the order says.
- Keep the JSON valid: commas between blocks, quotes around text.
  If in doubt, change one thing at a time and open the app to check.

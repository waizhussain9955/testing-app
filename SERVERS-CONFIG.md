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
  Current plan: English = VidLink, VidZee, VidSrc, Videasy,
  VidSrc 2, HD Hindi Multi (Nxsha), Smashy, 2Embed, MultiEmbed,
  MovieBox, NetMirror, HDHub4u, VidFast, HD Hindi last.
  Hindi = HD Hindi (Play4u) first, HD Hindi Multi (Nxsha),
  HDHub4u, MovieBox, NetMirror, Smashy, VidZee, VidLink,
  VidSrc, Videasy, VidSrc 2, 2Embed, MultiEmbed, VidFast last.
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

## Automatic health check (Phase 2)

GitHub checks every server by itself **every 6 hours**
(`.github/workflows/server-health-check.yml` runs
`tool/check_servers.py`). Nobody has to manage it and it is free.

- A server is marked `"dead"` only after **2 failed checks in a
  row**, so one bad moment cannot hide a good server.
- When a dead server answers again, it comes back automatically.
- A server answering very slowly twice becomes `"slow"` and moves
  back. A slow server returns to normal only after 3 fast checks,
  so one quick answer cannot promote a lagging server (VidFast).
- Some servers block GitHub's cloud machines by region while
  working fine in Pakistan. Those answers are treated as
  **"cannot tell"** — the status is left exactly as it was, never
  marked dead from a region block.
- A momentary server error (like Cloudflare 520) is checked once
  more after a short pause before it counts as a failure, and
  "page not found" words hidden inside a player page's code do not
  count — only what a user would actually see counts.
- Each server records `lastChecked`, `lastLatencyMs`,
  `consecutiveFailures` and a short `healthNote` so you can see
  what the checker found.
- To run a check yourself: GitHub repo → **Actions** tab →
  **Server health check** → **Run workflow**. The result table is
  in that run's log, and `servers.json` updates itself if anything
  changed.
- To pin a status by hand so the checker never changes it, add
  `"manualStatus": true` to that server and set `"status"`
  yourself. Remove the line to hand control back.

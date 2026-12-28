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
  Only the **best 5** servers show in the app (server sheet,
  download sheet, failover banner); the rest of the pool stays
  hidden and is used by auto-fallback when a visible server
  fails. The playing server and the Game of Thrones Hindi pin
  always stay visible even beyond the cap.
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
  available there, whatever the order says. ScreenScape only shows
  when an IMDb id is known for the title. VidSrc Buzz only shows
  for the one Urdu title (TMDB 233732) it is kept for.
- A server that fails for one title (not-found page, wrong movie,
  browser-block page, timeout) is hidden for that title and
  playback auto-falls-back through the hidden pool; it comes back
  after the failure memory expires (1 day for a timeout, 7 days
  for a definite failure) or as soon as it plays successfully.
- Keep the JSON valid: commas between blocks, quotes around text.
  If in doubt, change one thing at a time and open the app to check.

## Lineup (2026-12-28 scorecard)

Visible best 5 (when available for the title):

| Mode | 1 | 2 | 3 | 4 | 5 |
|---|---|---|---|---|---|
| English | VidLink HD | HD Multi (BingeAPI) | HD StreamFlix | HD Player (XXIKU) | HD VidSrc (vidsrc.sh, provisional) |
| Hindi | HD Hindi (Play4u, availability-checked) | HDHub4u Hindi Watch (when a watch page resolves) | HD Hindi Dub (ScreenScape, IMDb id needed) | Multi Language (Viduki2) | MovieBox (guarded, when a stream resolves) |

Hidden fallback pool, in order:

- English: HD Videasy, HD Backup (EmbedMaster, slow), HD Multi 2
  (Viduki1), HD Core (VidCore), HD Up (VidUp), HD Prime
  (VidSrc.pm), VidFast HD (slow, proven), MovieBox (when a stream
  resolves), HD Smashy (slow), HD 2Embed, NetMirror, HDHub4u,
  Nxsha, ScreenScape, Viduki2, HD Hindi (Play4u) last.
- Hindi: VidLink, BingeAPI, StreamFlix, Nxsha (demoted
  2026-12-28: repeated fake-captcha/18+ ads and wrong-movie
  risk on phone; Hindi coverage kept as fallback only), XXIKU,
  NetMirror, Smashy, VidFast last-ish, then the English backups.
- VidSrc Buzz sits at English order 15 but is only ever added
  for the one Urdu title (TMDB 233732).

Disabled by the scorecard (`enabled: false`, kept in the file so
they can be re-enabled if they recover):

- **VidZee** — HTTP 520 plus fetching/basketball/error on phone.
- **VidSrc.cc** — timeout on all cloud checks.
- **MultiEmbed** — Cloudflare bot-wall plus redirects.

New candidates added 2026-12-28 (cloud exact-title check, no ad
scripts seen; phone test pending): BingeAPI, StreamFlix, XXIKU,
EmbedMaster (slow/ads backup rank), Viduki1, Viduki2 (Hindi
test), VidCore, VidUp, VidSrc.pm. ScreenScape is a Hindi
candidate with an inconclusive cloud check.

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
  **"cannot tell"** — never marked dead from a region block. But
  4 "cannot tell" runs in a row demote a server to **slow**
  (pushed back, still shown) so an unconfirmable server does not
  keep a top slot forever; a clear answer resets the streak.
- The checker probes both the movie and TV templates (Avengers:
  Endgame + Game of Thrones S1E1) and checks the page really
  names that title; a wrong-movie page or a visible
  "open in Chrome" / browser-block page counts as a failure.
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

# Server list config (servers.json)

The mobile app, the TV app (`streammax_tv/`) and the streaming
website (`streammax_web/`) all read `servers.json` from this repo
on GitHub (Backend Phase 5, 2026-12-29). Editing that one file
changes the server list for everyone — **no app update needed**.
If the file cannot be fetched or has a mistake, each client
quietly keeps the last good copy (cached up to 7 days) or its
built-in defaults, so a bad edit cannot empty the server list.

How each client shows the list:

- **Mobile (Abdul plan 2027-01-01):** one backend, two clear
  categories (`categories.hindi` / `categories.english`, and each
  server's `languages` field). Details page has only a Hindi |
  English box. The selected language's category is tried first,
  then every other backend server is also searched as backup, so
  the movie plays from wherever it is found first. Availability
  of the first 12 embed servers is checked in parallel and a
  confirmed server jumps to the front. Player Change Server
  shows about 10 servers; real names stay hidden.
- **TV:** English Server 1-5, then HD Hindi Server 1-5 (once the
  title's IMDb id is known), same remote/focus buttons as before.
- **Website:** English Server 1-5 first, HD Hindi Server 1-5
  **last**, and only when Hindi is confirmed available for the
  title; manual per-title Hindi links sit between the two groups.
- `kind: "provider"` servers are mobile-only (resolved in the
  mobile app); TV and website skip them and fill the slot with
  the next embed backup.

## How to edit (simple)

Open `servers.json` on GitHub, tap the pencil, change, commit.

- **Turn a server off:** `"enabled": false`
- **Server is dead:** `"status": "dead"` (hidden until you set it back)
- **Server is slow/lagging:** `"status": "slow"` (pushed further back)
- **Change order:** smaller number = earlier.
  `orderEnglish` is for English mode, `orderHindi` for Hindi mode.
  On mobile about **10** servers show in Change Server; the rest
  stays hidden and is used by auto-fallback. The playing server and the Game of Thrones Hindi pin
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

## Mobile fixed lineup (Abdul, 2026-12-31)

Mobile visible servers are fixed by order; health/score cannot
renumber them. A dead/unavailable visible server hides and the
next backup fills the slot / auto-fallback takes over. Real names
are config notes only — mobile shows Server 1-3 in both Hindi
and English (the same three servers); a playing backup is
labelled Backup Server.

| Mode | 1 | 2 | 3 |
|---|---|---|---|
| Hindi | Play4u (availability-checked) | VidSrc.pk | Vidrift (movies) |
| English | Play4u (availability-checked) | VidSrc.pk | Vidrift (movies) |

Backup pool, in order:

- Hindi: VUMETO, OllyEmbed, FlaxMovies, APIPlayer, Nxsha,
  ZxcStream, then the older pool below them in the file.
- English: BingeAPI, StreamFlix, VidLink, XPass, BeamCube,
  VidFast, Hexa, CinemaOS, VidMeth, Vidly, then the older pool.

TV and website still show their own best-5 lists from this file.

Disabled / dead entries stay in the file so they can be revived
by config alone (`enabled: true` / `status: "alive"`); the health
check below also revives dead servers automatically when they
answer again.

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

## Backend Phase 3/4 (2026-12-29)

- `backend.workersUrl`: khali = GitHub-only mode (abhi ki halat).
  `workers/` deploy karke URL yahan likho to app pehle Worker
  `/config` legi, fail par GitHub raw, phir `backend.mirrorConfigUrl`
  (jsDelivr mirror), phir phone cache, phir built-in defaults.
  Deploy steps: `workers/README.md`. Detail: `BACKEND-PHASE34.md`.
- Health fields (`status`, `consecutiveFailures`, `lastLatencyMs`)
  ab app ranking mein use hote hain: slow/failing server peeche.
- Phone apna local score (success/fail/ads/slow, region/device
  bucket) ranking mein lagata hai, tier lock ke andar. Anonymous
  reports queue hoti hain; Workers URL set hote hi bheji jati hain.

## Ads control (mobile, TV, website — 2026-12-30)

The `ads` block in `servers.json` controls ads on all three
surfaces from the backend. Edit, commit on GitHub, done:
mobile/TV pick it up on next launch, the website on refresh.
No app update for switches or unit ids.

- **Mobile** `ads.mobile`: `enabled: false` = all mobile ads off.
  Each format has its own switch (`banner`, `native`, `rewarded`,
  `rewardedInterstitial`, `appOpen`). `unitIds` empty = built-in
  AdMob ids; write `ca-app-pub-.../...` to use a new unit.
  Default ON, and a missing/broken block also means ON.
- **TV** `ads.tv`: default **OFF** with empty unit ids, so the TV
  is unchanged until you act. To turn TV ads on: write real
  AdMob unit ids in `unitIds.banner` / `unitIds.interstitial`,
  set `enabled: true`. `banner` / `interstitial` switch each
  format; `interstitialCooldownMinutes` (default 10) caps the
  full-screen ad. The banner never takes remote focus.
  **One-time limit:** the TV AdMob App ID must be added in
  `streammax_tv/android/app/src/main/AndroidManifest.xml` in one
  build first (marked in that file). The backend cannot change
  the App ID; after that one build, everything is backend-only.
- **Website** `ads.web`: default **OFF**. Write an AdSense
  `adsenseClient` (`ca-pub-...`) and `adsenseSlot` (numbers), or
  an https `scriptUrl` banner script, then `enabled: true`.
  Empty ids = nothing shows. `banner: false` hides it again.

Keep ids exact: a wrongly formatted unit id is ignored, so a
typo cannot break the app or the site.

## Publisher ads (Adsterra / AdX / Admaven / Galaksion — 2027-01-01)

`ads.publishers` mein chaar publisher hain: `adsterra`, `adx`,
`admaven`, `galaksion`. Sab default **OFF** hain aur koi ID/script
nahi laga, is liye app mein kuch nahi dikhta.

Lagana ho to backend mein sirf ye karo, app update nahi chahiye:

1. Publisher ka `enabled: true` karo.
2. Placement chuno aur us ka `enabled: true` karo. Placement:
   `homeTop`, `homeMiddle`, `homeBottom`, `details`, `search`,
   `profile` (app mein wired), `downloads`, `sideBanner`,
   `stickyBottom` (backend option tayyar, slot lagana ho to bolo),
   aur script format `popunder`, `push`, `interstitial`.
3. Us placement mein publisher ka https `scriptUrl` likho, `zoneId`
   ho to wo bhi, ya `directLink` likho. `format`, `width`, `height`
   apne banner size ke hisab se rakho (masalan 320x50, 300x250,
   side banner 120x600).
4. Save/commit karo. App agli launch par khud le legi.

Ek placement par pehla enabled publisher chalega (order: adsterra,
adx, admaven, galaksion), is liye ek jagah ek hi publisher on rakho.
Band karna ho to publisher ya placement ka `enabled: false` kar do.
Sirf https script/link chalega; ghalat ya khali value ignore ho
jayegi, app nahi toote gi. Web-push script in-app push notification
nahi bhej sakta (us ke liye browser service worker chahiye); push
slot in-page script ke liye hai.

#!/usr/bin/env python3
"""Unit tests for check_servers.py verdict logic. No network.

Run: python3 tool/test_check_servers.py
"""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import check_servers as c

FAILURES = []


def check(name, got, want):
    if got != want:
        FAILURES.append(f"{name}: got {got!r}, want {want!r}")
    else:
        print(f"ok  {name}")


# Nxsha regression: a Next.js player page embeds a hidden not-found
# boundary ("PAGE NOT FOUND") inside its script payload even when the
# player is fine. That must not fail the server.
nxsha_like = (
    "<html><head><title>Watch Avengers: Endgame</title></head><body>"
    "<h1>Watch Avengers: Endgame</h1><p>Almost Ready</p>"
    '<script>self.__next_f.push([1,"notFound:0:children:\\"PAGE NOT FOUND\\""])</script>'
    "</body></html>"
)
check("nxsha-like player page is ok",
      c.classify(200, nxsha_like, 500).verdict, "ok")

# A real placeholder page shows the words visibly: still a failure.
check("visible page-not-found still fails",
      c.classify(200, "<html><body><h1>Page not found</h1></body></html>", 500).verdict,
      "fail")
check("visible video-not-found still fails",
      c.classify(200, "<html><body>Video not found</body></html>", 500).verdict,
      "fail")
check("parked domain still fails",
      c.classify(200, "<html><body>This domain is parked</body></html>", 500).verdict,
      "fail")

# Region/bot blocks stay inconclusive, never a failure.
check("403 inconclusive", c.classify(403, "blocked", 500).verdict, "inconclusive")
check("region text inconclusive",
      c.classify(200, "Service not available in current region", 500).verdict,
      "inconclusive")

# Transient 5xx detection for the one-retry rule.
check("520 is transient", c._transient_code(c.Result("fail", "HTTP 520")), 520)
check("503 is transient", c._transient_code(c.Result("fail", "HTTP 503")), 503)
check("500 is not transient", c._transient_code(c.Result("fail", "HTTP 500")), None)
check("404 is not transient", c._transient_code(c.Result("fail", "HTTP 404")), None)
check("ok is not transient", c._transient_code(c.Result("ok", "HTTP 200")), None)

# Retry behaviour: transient fail then success -> ok; transient fail
# twice -> fail (a really-down origin still gets sided after 2 runs).
answers = iter([c.Result("fail", "HTTP 520", 500), c.Result("ok", "HTTP 200", 400)])
orig_once, orig_sleep = c._probe_once, c.time.sleep
c._probe_once = lambda server: next(answers)
c.time.sleep = lambda s: None
try:
    check("520 then ok revives in same run",
          c.probe({"id": "vidzee", "kind": "embed"}).verdict, "ok")
    answers = iter([c.Result("fail", "HTTP 520", 500),
                    c.Result("fail", "HTTP 520", 500)])
    check("520 twice still fails",
          c.probe({"id": "vidzee", "kind": "embed"}).verdict, "fail")
finally:
    c._probe_once, c.time.sleep = orig_once, orig_sleep

# Anti-flap rules unchanged: dead only after 2 failed runs, revive on ok.
srv = {"id": "x", "status": "alive", "consecutiveFailures": 0}
c.apply_result(srv, c.Result("fail", "HTTP 500", 500), "2026-12-28")
check("one failure keeps alive", srv["status"], "alive")
c.apply_result(srv, c.Result("fail", "HTTP 500", 500), "2026-12-28")
check("two failures mark dead", srv["status"], "dead")
c.apply_result(srv, c.Result("ok", "HTTP 200", 500), "2026-12-28")
check("success revives", (srv["status"], srv["consecutiveFailures"]), ("alive", 0))
srv2 = {"id": "y", "status": "alive", "consecutiveFailures": 1}
c.apply_result(srv2, c.Result("inconclusive", "HTTP 403", 500), "2026-12-28")
check("inconclusive keeps status and count",
      (srv2["status"], srv2["consecutiveFailures"]), ("alive", 1))

if FAILURES:
    print("\nFAILURES:")
    for f in FAILURES:
        print(" -", f)
    sys.exit(1)
print("\nall checks passed")

# Visual regression reference

These captures are the **owner-approved Phase 00 homepage** (gate approved
2026-11-14). Treat them as the visual baseline for later phases. Any
intentional change to the hero, header or teaser should be reviewed against
them, and the reference should be replaced only with explicit owner
approval.

| File | What |
| --- | --- |
| `desktop-1440x900.png` | First view at the authoritative 1440×900 viewport. This is the comparison target |
| `desktop-1440-full.png` | Full page at 1440 wide, for context |

Both were captured in Chromium (Playwright 1.49.1) at device scale 1 by
`tools/screenshots/capture.py`, against the static preview.

## Checking for regressions

```sh
docker compose run --rm site-build
docker compose up -d preview
docker compose --profile tools run --rm screenshots
docker compose --profile tools run --rm art python3 tools/art/regression.py
```

`regression.py` compares `design/proof/latest/desktop-first-view.png` (written by the
screenshots service; git-ignored) with
`desktop-1440x900.png`. It reports two values:

- the mean absolute luminance difference (limit 1.5/255);
- the worst 32×32 tile (limit 12/255), which catches local breakage that a
  whole-frame mean would hide.

It also writes `design/proof/latest/regression-diff.png`. A failure means "look at
the diff". Content changes that the owner has approved are expected to fail
it; refresh the reference only after that approval.

## Launch (Coming Soon) investigation, 2026-12-19

The reference was **not** regenerated. Against the production build at
1440×900 (capture as `tools/screenshots/capture.py` takes it):

| Region | Mean \|dL\| | Worst 32×32 tile | Verdict |
| --- | --- | --- | --- |
| Hero art, role, name, divider, thesis, disciplines (rows 64–319, `--hero-art`) | 0.18 | 1.27 | **Unchanged** (antialiasing only; art outside the text column is identical) |
| Navigation row (rows 0–63) | 1.53 | 18.21 | Changed by design: Home, About \| Resume, Contact |
| Calls to action (rows 320–415) | 6.86 | 39.28 at 544,352 | Changed by design: the reference's "Explore selected work" and "About & Contact" are now the single "About me" |
| Below the hero | — | — | Changed by design: the Black teaser became "More to come." |

The earlier "pre-existing" hero-band failure (worst tile at 448,352) lies
in the calls-to-action row, and is explained by the button labels approved
after Phase 00, not by a rendering regression. `--hero-band` therefore keeps
failing until the owner approves a new reference; `--hero-art` is the gate
for the frozen hero itself.

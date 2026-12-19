# ADR 0005 — Publication mode and automatic deployment

**Status:** accepted for owner review, 2026-12-19
**Context:** the site launches before its project dossiers and writing are
ready to show, and production moves from manual releases to deployment on
every push to `main`.

## Decisions

1. **A typed publication mode decides what is generated.**
   `data Publication = ComingSoon | Portfolio` in `Site.Settings`, set by
   `ownerSettings.settingsPublication`; production is `ComingSoon`.
   `Site.Definition.siteFromSettings` assembles pages, assets and media from
   the mode, so the manifest, sitemap, package and smoke tests follow it.
   Unpublished sections are absent, never hidden with CSS.
2. **The portfolio pipeline is preserved, not forked.** `Portfolio` builds
   exactly the previous site. The existing test suites run in that mode;
   `ComingSoonTests` covers production. Switching back is one reviewed
   line.
3. **No hard-coded project feature.** The named Black teaser of ADR 0002
   is removed in both modes. Any future homepage showcase must be selected
   from content (as Selected Work already is), not written into
   `Site.Pages.Home`.
4. **Navigation follows the mode.** `ComingSoon`: Home, About, Resume,
   Contact. Contact is always the current page's footer `#contact`; the
   résumé always opens in a new tab with `rel="noopener noreferrer"` and a
   visible-to-assistive-technology note.
5. **`main` is production.** `.github/workflows/site.yml` verifies pull
   requests without credentials and deploys every verified push to `main`
   through `scripts/ci-deploy.sh`, which reuses `scripts/release.sh deploy`
   unchanged except for the opt-in `--verify-remote` freshness check. The
   previous decision to defer CI (deployment guide, former section 11) is
   withdrawn.

# Deployment and release operations

The site is hosted on **Cloudflare Workers Static Assets** as an assets-only
Worker named `tylerbaum`. The Haskell generator is the only thing that
produces the site. Cloudflare serves the files it produced, packaged by
`scripts/release.sh`, and nothing builds on Cloudflare.

**`main` is production.** Every push to `main` runs the GitHub Actions
workflow [`.github/workflows/site.yml`](../../.github/workflows/site.yml):
verification first, then, only if it passed, an automatic deployment of
that exact commit. There is no approval step. Pull requests are verified
the same way, without credentials, and never deploy.

```text
pull request to main ──► verify ─────────────────────────────► pass / fail
push to main ──────────► verify ──► deploy (environment "production")
                                     scripts/ci-deploy.sh SHA
                                       └► scripts/release.sh deploy --confirm SHA --verify-remote
```

Branch protection (section 13, step 6) decides **who** can update `main`;
the workflow deploys **any** valid new tip of `main`, documentation-only
changes included.

> **Status:** the workflow, the CI entry point and the release tooling are
> complete and tested with fake Docker, Git and Wrangler, and the release
> dry run passes against local Cloudflare emulation. **No Cloudflare
> account, token, Worker, domain, DNS record, GitHub environment or secret
> has been created or changed by the implementation, and nothing has been
> deployed.** The first real deployment happens when the owner completes
> [Owner setup](#13-owner-setup) and merges into `main`. Operations that
> need a real account are marked *untested on Cloudflare* below.

## Contents

1. [Prerequisites](#1-prerequisites)
2. [Cloudflare authentication](#2-cloudflare-authentication)
3. [Account and domain setup](#3-account-and-domain-setup)
4. [Running tests](#4-running-tests)
5. [Packaging](#5-packaging)
6. [Dry run](#6-dry-run)
7. [Manual production release (fallback)](#7-manual-production-release-fallback)
8. [Post-release verification](#8-post-release-verification)
9. [Rollback](#9-rollback)
10. [Recovery from partial failure](#10-recovery-from-partial-failure)
11. [Automatic deployment from main](#11-automatic-deployment-from-main)
12. [Known provider-specific limitations](#12-known-provider-specific-limitations)
13. [Owner setup](#13-owner-setup)
14. [Inspecting a failed deployment](#14-inspecting-a-failed-deployment)

Reference: [Security headers](#security-headers), [Caching](#caching),
[HTTPS and HSTS](#https-and-hsts), [What gets published](#what-gets-published).

---

## 1. Prerequisites

- Docker with Compose v2, and Git. Nothing else is needed on the host.
  - Haskell runs in the `site-build` image.
  - Packaging and smoke tests run in the tools image.
  - Wrangler runs in its own image.
- The images build on first use:

  ```sh
  docker compose build site-build
  docker compose --profile release build release wrangler
  ```

Pinned versions:

| Tool | Version | Pinned in |
| --- | --- | --- |
| Wrangler | 4.156.2 | `release/package.json` and `release/package-lock.json` (integrity hashes) |
| Node (Wrangler only) | 22.12.0, bookworm-slim, by digest | `release/Dockerfile` |
| GHC / Stack | 9.10.3 / 3.7.1 | `Dockerfile` (by digest) |
| Workers compatibility date | 2026-11-09 | `wrangler.toml` |

To upgrade Wrangler:

1. Change both `package.json` and the lockfile. To regenerate the
   lockfile:

   ```sh
   docker run --rm -v "$PWD/release:/r" -w /r node:22.12.0-bookworm-slim npm install --package-lock-only --ignore-scripts
   ```

2. Rebuild the image.
3. Run `scripts/release.sh dry-run`.

The compatibility date must not be later than the newest date the pinned
runtime supports. Otherwise `wrangler dev` refuses to start, and the dry run
fails.

## 2. Cloudflare authentication

Deployment uses an **API token** from the environment. It never uses an
interactive browser login, and it never uses a token stored in a file in
this repository. For automatic deployments the token and account ID are
secrets of the GitHub `production` environment ([Owner setup](#13-owner-setup)).

Steps 1–3 are done **in the Cloudflare dashboard** and create the token.
Step 4 is **in your own shell**, and only for a manual release from your
machine; for automatic deployments the token goes into GitHub instead
(section 13, step 4). Labels follow Cloudflare's
[Create API token](https://developers.cloudflare.com/fundamentals/api/get-started/create-token/)
guide as of 2026-12-18; the dashboard's wording changes from time to time.

Use a **user API token** (it starts with `cfut_`), not an Account API token
(`cfat_`): the deploy's account check (`wrangler whoami`) relies on the
user-level **Memberships Read** permission, which Account API tokens do
not offer.

1. **In Cloudflare:** the profile icon at the top right → **Settings** →
   **User settings** → **API credentials** → **API tokens** (direct link:
   <https://dash.cloudflare.com/?to=/:account/settings/profile/api-tokens>)
   → **Create token**. Give it a name, such as
   `github-actions-tylerbaum-deploy`.
2. **In Cloudflare, under Policies**, choose the **Edit Cloudflare Workers**
   template (Cloudflare's own choice for deploying Workers from GitHub
   Actions). Per Cloudflare's
   [template reference](https://developers.cloudflare.com/fundamentals/api/reference/template/)
   it grants: Workers Scripts Write, Workers KV Storage Write, Workers R2
   Storage Write, Workers Tail Read and Account Settings Read (account);
   Workers Routes Write (zone); User Details Read and User Memberships Read
   (user). The deploy needs Workers Scripts, Account Settings and
   Memberships; the rest is broader than necessary but limited to Workers
   products. Where the form lets you choose resources, choose **your
   account** only (not all accounts), and only the `tylerbaum.dev` zone
   (not all zones). Cloudflare's documentation does not describe the
   policy editor's controls in detail, so trimming the unused permissions
   is optional; the template is what Cloudflare documents.

   *Untested on Cloudflare:* if a command reports a missing permission,
   add only the one it names.
3. **In Cloudflare:** under **Token expiration**, choose a period you are
   willing to rotate by. Leave **Client IP address filtering** unset:
   GitHub-hosted runners have no fixed addresses. **Continue to summary**
   → **Create token**. Cloudflare shows the token only once.
4. **Manual releases only, in your own shell:** export the token and
   account ID in the shell that runs the release:

   ```sh
   export CLOUDFLARE_API_TOKEN=...      # never commit, never paste into files in the repo
   export CLOUDFLARE_ACCOUNT_ID=...     # Account ID from the dashboard sidebar
   ```

How the credentials are handled:

- `scripts/release.sh` checks only that both variables are set. It never
  prints, logs or records their values.
- In GitHub Actions only the `deploy` job, which runs in the `production`
  environment, can read the two secrets, and only two of its steps receive
  them: the check that they are configured, and the deployment itself. The
  `verify` job, and so every pull request, runs with none.
- Only the `wrangler-deploy` Compose service receives them, and only
  `deploy`, `versions` and `rollback` use that service.
- The `wrangler` and `wrangler-dev` services that run dry runs and local
  emulation get no credentials. They see only `wrangler.toml` and the
  package, never the repository, so a stray `.env` cannot reach them.
- `.env`, `.env.*` and `.dev.vars` are ignored by Git. If you keep
  credentials in a local `.env` for Compose, it stays on your machine.

The deploy refuses if `wrangler whoami` with the token does not list
`CLOUDFLARE_ACCOUNT_ID`. That catches a token for the wrong account.

## 3. Account and domain setup

These are owner actions. The release script never performs them.

1. **The Worker.** The first `deploy` (normally the first automatic
   deployment after the owner merges) creates the `tylerbaum` Worker in the
   account. No dashboard step is needed beforehand. Do **not** connect the
   repository to Cloudflare's own Git integration (Workers Builds): GitHub
   Actions is the only deployment pipeline.
2. **workers.dev.** By default, Cloudflare also serves a deployed Worker at
   `https://tylerbaum.<your-subdomain>.workers.dev`.
   - That address is useful for the first deploy: smoke-test it before
     attaching the real domain (section 7).
   - Pages declare `https://tylerbaum.dev` as canonical, so the
     workers.dev copy does not compete in search.
   - To turn it off later: Worker → **Settings → Domains & Routes**, then
     disable workers.dev. Do not add `workers_dev` to `wrangler.toml`; the
     release script rejects that file if it changes routing.
3. **The custom domain `tylerbaum.dev`.** This needs `tylerbaum.dev` to be
   a zone in the same Cloudflare account.
   1. Go to Worker `tylerbaum` → **Settings → Domains & Routes → Add →
      Custom Domain** and enter `tylerbaum.dev`.
   2. Cloudflare then creates the DNS record and certificate for the apex.
      - It refuses if a conflicting A, AAAA or CNAME record already exists
        on the apex. Review that record before removing it.
      - According to Cloudflare's documentation, attaching a Worker custom
        domain does not touch MX and TXT records (mail, verification).
        Check them before and after, and do not delete them.
4. **`www`.** Optional, and later. To send `www.tylerbaum.dev` to the apex,
   add a **Redirect Rule** (or a second custom domain plus a rule) in the
   dashboard.
   - Do not create `www` records that conflict with existing DNS or mail
     configuration.
   - It is not part of this repository.
5. **HTTPS** is automatic for custom domains. For HSTS, see
   [HTTPS and HSTS](#https-and-hsts).

The repository deliberately contains no `account_id`, `routes`, custom
domain or `workers_dev` setting. `release.sh` refuses a `wrangler.toml`
that adds any of them, so a deploy can never move DNS or traffic routing as
a side effect.

## 4. Running tests

| What | Command |
| --- | --- |
| Haskell tests | `docker compose run --rm site-build stack test` |
| Content, routes and rendered-page validation | `docker compose run --rm site-build stack exec -- site check` |
| Release guardrail tests: 82 cases with fake `docker`, `git` and `wrangler`, which never reach Docker, Git, the network or Cloudflare (including the CI entry point `scripts/ci-deploy.sh`: events, branches, stale and superseded commits, missing secrets, wrong account, failed Wrangler deploys, smoke failures, rollback information) | `docker compose --profile release run --rm -T release sh tests/release/run-tests.sh` |
| Workflow guardrails: the structure of `.github/workflows/site.yml` (triggers without path filters, pinned actions, permissions, secrets only in the deploy job, the production environment and concurrency, cache saves only from `main`) | `docker compose --profile release run --rm -T release python3 tests/release/check_workflow.py` |
| Browser suites (Phases 03 to 06) | see the README, "Screenshots" and "Accessibility, performance and deterministic captures" |

`scripts/release.sh check` runs the first two, plus:

- a fresh build;
- a dist/ inventory check: dist/ must equal the generator's manifest plus
  its ownership marker;
- publishable-path and leak checks.

It stops at the first failure.

## 5. Packaging

```sh
scripts/release.sh package
```

1. Runs `check`.
2. Asks the generator for its manifest:

   ```sh
   site manifest
   ```

   This prints every output file the site publishes, one per line, and
   nothing else.
3. Rebuilds `.release/public/` from scratch, copying **exactly** those
   files from `dist/` plus `release/_headers`.
   - It fails if dist/ has any extra or missing file.
   - It fails if a manifest path is hidden (such as
     `.personal-site-output`), provider-reserved, a source format (`.md`,
     `.json`, `.hs`, `.toml`, …) or in a source directory.
   - It fails if a text file contains a build-machine path or secret
     marker.
   - It fails if any copy differs from its source.
4. Writes `.release/evidence/`:

   | File | Contents |
   | --- | --- |
   | `SHA256SUMS` | per-file hashes, sorted; deterministic for the same tree |
   | `release.json` | see below |
   | `*.log` | logs of every step |

   `release.json` records:
   - the commit;
   - whether the tree was clean;
   - GHC, Stack and Wrangler versions, and the build image ID;
   - file count, total bytes, the inventory, and each file's size and hash;
   - the package digest (the SHA-256 of `SHA256SUMS`);
   - the validations that passed.

A build from a working tree with uncommitted or untracked changes is
labelled **`UNCOMMITTED`**, never with the HEAD commit, and cannot be
deployed.

`.release/` is ignored by Git, and none of its evidence is published.

`scripts/release.sh verify` re-hashes the package against `SHA256SUMS`. It
fails on any added, removed or changed file.

**The generator's own output step is not atomic.** `site build` renders
into a staging directory and then moves entries into `dist/`, restoring the
previous output if the move fails. It is a careful sequence of moves with
rollback, not one atomic filesystem swap. Packaging always reads a
completed `dist/` after a successful build.

### What gets published

What is published depends on the **publication mode**,
`settingsPublication` in `src/Site/Settings.hs`. Production uses
`ComingSoon`; the generator does not render Work, Writing, project or
article pages, their media, or the Work filter script at all (they are
absent, not hidden), so they are not in the manifest, the sitemap or the
package. Returning to the portfolio is a deliberate change of that one
setting to `Portfolio`, reviewed and merged like any other change.

In `ComingSoon` mode there are 31 files: the generator's 30 plus
`_headers`.

| Group | Files |
| --- | --- |
| Pages | 3 HTML pages: `index.html` (hero and "More to come."), `about/`, `404.html` |
| Generated | `sitemap.xml` (`/` and `/about/`), `robots.txt` |
| Assets | 24 files under `assets/`: brand, fonts and their OFL licences, images, `styles/site.css` |
| Résumé | `resume.pdf`, copied from `content/resume.pdf`; linked from the nav, the homepage and the footer, opening in a new tab; not listed in the sitemap |
| Provider | `_headers`, read by Cloudflare and not served |

In `Portfolio` mode the generator adds `work/`, every published project's
page and media, `writing/` and every published article, and
`assets/scripts/work-filter.js` (42 files with the current content).

These are never published:

- the ownership marker;
- `content/` sources, Markdown, JSON;
- Docker, Stack, Git and `.local/` files;
- evidence, logs and credentials.

## 6. Dry run

```sh
scripts/release.sh dry-run
```

1. Checks `wrangler.toml`:
   - the Worker name;
   - assets directory `./.release/public`;
   - `not_found_handling = "404-page"`;
   - no account, routes, domains, `workers_dev` or script.
2. Runs `package`.
3. Runs `wrangler deploy --dry-run --autoconfig=false` in the
   credential-free container. Wrangler validates the configuration and the
   asset directory, uploads nothing, and prints `--dry-run: exiting now.`
4. Starts `wrangler dev --local`, Cloudflare's own runtime (workerd), on
   the package, and runs the smoke tests (section 8) against it:
   - every page and file;
   - the 404 page and its status;
   - trailing-slash redirects;
   - the exact packaged headers;
   - leak probes;
   - browser checks at desktop and phone widths, including CSP-violation
     and console-error capture, and the no-JavaScript experience.
5. Re-verifies the package hashes.

It needs no credentials and changes nothing on Cloudflare. Evidence is in
`.release/evidence/` (`wrangler-dry-run.log`, `smoke-local.txt` and
`.json`, `emulation.log`).

## 7. Manual production release (fallback)

Production normally deploys itself from `main` (section 11). Everything in
this section describes what that automatic deployment runs, and how to run
it by hand if GitHub Actions is unavailable. A manual release publishes the
same commit as `main`'s own run would, so it cannot conflict with it; if a
run is in progress, wait for it instead.

Run all of this from a clean checkout of `main`:

```sh
git switch main
git pull                                      # bring main up to date
git status                                    # must be clean: no changes, no untracked files
scripts/release.sh dry-run                    # optional but recommended
export CLOUDFLARE_API_TOKEN=... CLOUDFLARE_ACCOUNT_ID=...
scripts/release.sh deploy --confirm "$(git rev-parse HEAD)"
```

`deploy --confirm SHA` does the following, in order, and refuses at the
first failure:

1. **Preconditions:**
   - `SHA` is a full 40-character commit that exists;
   - the current branch is `main` (a detached HEAD is refused, even at a
     commit that appears in `main`'s history), and `SHA` is its checked-out
     tip, so an older ancestor of `main` cannot be deployed;
   - local `main` equals the last-fetched `origin/main`.
     - The comparison uses local refs only. It makes no network request,
       so run `git fetch` first for an up-to-date comparison.
     - With no `origin/main` ref, the deploy prints a note and continues.
     - With `--verify-remote` (always used by CI), it also reads `main`
       from the remote with `git ls-remote` immediately before publishing,
       after packaging and confirmation. If `main` has moved on, it
       publishes nothing and exits 3 ("superseded"); if the remote cannot
       be read, it refuses (exit 2);
   - no tracked changes and no untracked files;
   - the configuration passes the checks above;
   - both credential variables are set.
2. **Full revalidation.** It runs `package`: tests, `site check`, a fresh
   build, the manifest inventory and staging. The package must record
   exactly `SHA` and a clean tree, and its hashes are verified.
3. **Account.** `wrangler whoami` must list `CLOUDFLARE_ACCOUNT_ID`. The
   current deployments are saved to `deployments-before.json`, which
   provides the known-good version for rollback.
4. **Confirmation.** You type the phrase it prints, such as
   `deploy-tylerbaum-0123456789ab`.
   - Without a terminal, `RELEASE_NONINTERACTIVE_CONFIRM` must hold that
     exact phrase.
5. **Deploy.** It runs:

   ```sh
   wrangler deploy --autoconfig=false --strict --tag <sha12> --message "release <sha> package <digest>"
   ```

   `--strict` refuses to overwrite conflicting remote changes, such as
   edits made in the dashboard.
6. **Record.** It appends a line to `.release/evidence/deployments.log`
   with the timestamp, commit, new version ID, previous version ID and
   package digest.
7. **Smoke tests.** It tests `https://tylerbaum.dev`, or
   `RELEASE_SMOKE_URL` if that is set.
   - For a first deploy before the custom domain is attached, set
     `RELEASE_SMOKE_URL=https://tylerbaum.<subdomain>.workers.dev`.
   - On failure it prints the exact rollback command and exits 1.

*Untested on Cloudflare:* steps 3, 5 and 7 against a real account. Their
control flow is covered by the guardrail tests with a fake Wrangler.

## 8. Post-release verification

```sh
scripts/release.sh smoke --url https://tylerbaum.dev/      # add --no-browser to skip Playwright
```

This works against any URL: the local emulation, workers.dev, or
production. If a package exists locally, the test also checks that every
packaged file is served and that the headers match `release/_headers`
exactly.

**HTTP checks:**

- every sitemap page and every packaged or referenced file returns 200;
- correct content types;
- an unknown URL returns 404 with the custom page;
- `/work`, `/about`, `/index.html` and similar redirect once to the
  canonical form, with no loops;
- security headers are present and CSP has no `unsafe-*`;
- no `immutable` caching;
- 20 leak probes all return 404: the marker, `_headers`, sources, `.git`,
  `.env`, evidence and others.

**HTML checks:**

- titles and meta descriptions;
- canonical and `og:url` are `https://tylerbaum.dev` plus the path;
- internal links and fragments resolve;
- the homepage has `#contact`;
- if Work is published, it links every published project;
- if Work or Writing is not published (the sitemap does not list it), its
  index, project pages, media and script all return 404.

**Browser checks** (Playwright, desktop and 390 px):

- no console errors or CSP violations;
- no horizontal overflow;
- the nav's Contact reaches the current page's `#contact`, without leaving
  the page;
- every résumé link has `target="_blank"` and `rel="noopener noreferrer"`,
  and clicking the nav's Resume opens `/resume.pdf` in a new tab while the
  page stays put;
- if Work is published: nav to Work works, search and every category chip
  narrow the list, and the compact project index opens; if not, no page
  links to Work or Writing;
- without JavaScript, every project card shows (when Work is published),
  no inert controls show, and every homepage section is present.

Also, by hand:

- a social preview, by pasting the URL into a link-preview tool;
- a quick look in Safari and Firefox (not automated; see the Phase 06
  browser matrix).

## 9. Rollback

**Preferred: revert on `main`.** Because `main` is production, the
normal way back is a revert commit (`git revert <bad commit>`, through a
pull request if branch protection requires one). Merging it runs the full
verification and deploys the reverted site automatically, and `main` once
again describes what is live.

**Emergency: restore the previous Worker version.** If the site is broken
and you cannot wait for a verified build (about 10–20 minutes with a warm
cache), restore the previous version directly with the steps below, from
your own machine, or in the Cloudflare dashboard (Workers & Pages →
`tylerbaum` → Deployments → the previous version → Rollback). Then revert
or fix `main` promptly: **the next push to `main` deploys `main` again**,
replacing the rolled-back version.

The previous version's ID is in the failed run's job summary ("Previous
version (rollback target)") and in its `deployment-<sha>` artifact
(`deployments.log`, column `previous=`).

Cloudflare keeps previous Worker versions. A rollback makes an earlier
version serve 100% of traffic again. According to Cloudflare's
documentation, static assets belong to the version they were uploaded
with, so a rollback restores that version's files too. This has not been
verified here; see the note at the end of this section.

1. **Identify what is live.** Run `scripts/release.sh versions`, which is
   read-only and runs `wrangler deployments list`. Match the version to its
   commit in `.release/evidence/deployments.log`, or in the version
   message, which starts `release <sha>`, or the tag, which is the first 12
   characters of the SHA.
2. **Identify the previous known-good version.** Use the `previous=`
   column of the last line of `deployments.log`, or the list above.
3. **Record it.** Note both version IDs and their commits in the incident
   notes.
4. **Roll back, deliberately:**

   ```sh
   scripts/release.sh rollback <VERSION_ID> --confirm
   ```

   It refuses without `--confirm`, credentials, a well-formed version ID, a
   matching account and the typed phrase `rollback-tylerbaum-<VERSION_ID>`.
   It then runs:

   ```sh
   wrangler rollback <VERSION_ID> --message ... --yes
   ```

   and appends to `deployments.log`.
5. **Confirm** the previous version is serving: run
   `scripts/release.sh versions` and check the 100% entry.
6. **Re-run the smoke tests.** The wrapper does this automatically, without
   the browser, and `scripts/release.sh smoke --url https://tylerbaum.dev/`
   gives the full set.
7. **Report:** what failed, which version was restored, the smoke result,
   and the fix plan.

Nothing rolls back automatically: a failed post-deploy smoke test only
prints the command.

*Untested on Cloudflare:* the rollback has been exercised only against the
fake Wrangler (guardrail tests). The command syntax was checked against
the pinned Wrangler's `rollback --help`. No disposable test Worker or
account was available, so **rollback has not been tested on Cloudflare**.
Before relying on it, test it on a throwaway Worker or a first workers.dev
deploy: deploy, deploy again, roll back, then smoke-test.

## 10. Recovery from partial failure

| Where it stopped | State | What to do |
| --- | --- | --- |
| Before "Deploy": tests, build, packaging, account check or confirmation | Production untouched | Fix the cause and run `deploy` again |
| During `wrangler deploy` (upload or network error) | Wrangler uploads assets, then creates and deploys a version. If it failed before deploying, the previous version is still live | Check with `scripts/release.sh versions`. If the old version is still at 100%, simply re-run `deploy`. If the new version is live, continue as below |
| After deploy, before the record was written (a crash) | New version live, `deployments.log` incomplete | `scripts/release.sh versions`: the newest version's message names the commit. Add the line to `deployments.log` by hand. Run `smoke` |
| Smoke tests failed after deploy | New version live, possibly broken | The script prints `rollback <previous> --confirm`. Roll back first, then investigate with the evidence in `.release/evidence/` |
| `--strict` refused (remote changes) | Production untouched | Someone changed the Worker outside this repository (the dashboard). Find out what, decide, and do not bypass with a force flag |
| Local `dist/` broken by an interrupted build | Production untouched | The generator refuses to continue after an interrupted promotion. Follow its message, or remove `dist/` and rebuild |
| CI: "superseded" (notice, job succeeded) | Production untouched by this run | Nothing to do: a newer commit is on `main` and its own run deploys it |
| CI: job cancelled or timed out during `wrangler deploy` | As for "During `wrangler deploy`" above | Check `scripts/release.sh versions` or the dashboard; then "Re-run failed jobs" (section 14) |

## 11. Automatic deployment from main

The workflow is [`.github/workflows/site.yml`](../../.github/workflows/site.yml).
It has two jobs and no path filters, so documentation-only changes are
verified and deployed too.

### Verification (`verify`): every pull request to main and every push to main

Runs with `contents: read` only, **no secrets and no environment**, and
never publishes:

1. checks out the commit without persisting the GitHub token;
2. restores the Stack cache (see below);
3. builds the pinned toolchain images (`site-build`, `release`, `wrangler`);
4. `scripts/release.sh dry-run`: Haskell tests, `site check` (content,
   routes, rendered pages, links), a fresh build, the `dist/` inventory
   against the generator's manifest, exact-allowlist packaging with hashes,
   `wrangler deploy --dry-run` without credentials, the smoke tests (HTTP,
   HTML, leak and withheld-section probes, browser at desktop and phone
   widths including keyboard-free Contact and résumé checks and the
   no-JavaScript view, CSP and console errors) against Cloudflare's local
   runtime, and re-verification of the package;
5. the release guardrail tests (`tests/release/run-tests.sh`, all fakes);
6. the workflow guardrails (`tests/release/check_workflow.py`);
7. uploads a filtered verification record (below);
8. on pushes to `main` only, saves the Stack cache.

A newer push to the same pull request cancels its older verification;
runs for `main` are never cancelled.

### Deployment (`deploy`): pushes to main only, after verification passes

- `if: github.event_name == 'push' && github.ref == 'refs/heads/main'`, and
  `needs: verify`: a pull request, another branch, or a failed verification
  never reaches it.
- **Environment `production`.** Its two secrets reach this job only, and
  only two of its steps: the check that they are configured (it fails the
  job, naming the missing secret, before any build) and the deployment.
- **Concurrency group `production-deploy`, `cancel-in-progress: false`.**
  One production deployment runs at a time and a started one is never
  cancelled. GitHub keeps at most one run waiting: when a third push
  arrives, the older waiting run is cancelled before it starts; it never
  published anything.
- Checks out **exactly `github.sha`**, then runs
  `scripts/ci-deploy.sh "$GITHUB_SHA"`, which:
  1. refuses (exit 2) unless the event is a push, the ref is
     `refs/heads/main`, the SHA is the triggering commit, and the checkout's
     `HEAD` is that commit;
  2. reads `main` from the remote: if it has moved on, the run is
     **superseded**: nothing is built or published, the job succeeds with a
     notice, and the newer commit's own run deploys it;
  3. turns CI's detached checkout into an attached `main` at exactly that
     commit, with `origin/main` set to the remote tip it just read, which
     is the checkout `release.sh deploy` requires;
  4. runs `scripts/release.sh deploy --confirm SHA --verify-remote` with
     the documented `RELEASE_NONINTERACTIVE_CONFIRM` phrase. Every safeguard
     of section 7 applies unchanged, plus a second remote check
     immediately before publishing (a superseded result again publishes
     nothing and succeeds);
  5. writes the job summary: commit, Worker version, previous version
     (the rollback target), package digest and smoke result; or, on
     failure, whether anything was published and where to look.
- There is no approval step and no wait timer: a verified push to `main`
  is live within the run.
- A failed post-deployment smoke test fails the job but never rolls back
  automatically (section 9).

Cloudflare's own Git integration (Workers Builds) must stay disconnected:
GitHub Actions is the only pipeline.

### First deployment: workers.dev, then tylerbaum.dev

Until the custom domain is attached, set the **environment variable**
(not a secret) `RELEASE_SMOKE_URL` on the `production` environment to the
Worker's workers.dev address, so the post-deployment smoke tests check the
address that exists. Once the domain is attached and verified, delete the
variable: the smoke tests then check `https://tylerbaum.dev`. See section 13.

### Artifacts and logs

| Artifact | From | Contents | Kept |
| --- | --- | --- | --- |
| `verification-<sha>` | `verify` | `release.json`, `SHA256SUMS`, `manifest.txt`, the local smoke report, the Wrangler dry-run log | 14 days |
| `deployment-<sha>` | `deploy` | `deployments.log` (commit, version, previous version, digest), `release.json`, `SHA256SUMS`, `manifest.txt`, the production smoke report | 90 days |

Never uploaded: the evidence directory as a whole, Wrangler's account
listings (`deployments-before.json`, which includes account member
e-mail addresses), build logs, sources or credentials. The job logs
contain build and test output; GitHub masks secret values in logs, and the
scripts never print them. Logs and artifacts follow the repository's
retention setting (90 days by default, public for a public repository).

### Build duration and caching

- **Cold run (measured).** With no cache, Stack builds GHC's package set,
  Brigid and the site from source. The first `verify` run on GitHub
  (ubuntu-24.04, pull request #3, 2026-12-19) took **25 minutes**: 1.5 for
  the toolchain images, 23.3 for the release dry run (almost all of it the
  cold Haskell build), and under 10 seconds for the guardrail and workflow
  checks. The job timeouts (90 minutes for `verify`, 75 for `deploy`)
  leave room for a slow runner.
- **First push to `main`.** Pull requests never save the cache, so the
  first `verify` on `main` is also cold (about 25 minutes). It saves the
  cache when it finishes, before `deploy` starts, so that run's `deploy`
  and every later run restore it.
- **Warm run.** The Stack root is bind-mounted from the runner
  (`.github/compose.ci.yaml`) and cached with `actions/cache` under
  `stack-v1-<Dockerfile hash>-<stack.yaml, stack.yaml.lock, package.yaml
  hash>`. With a hit, only the site itself compiles.
- **Isolation.** Pull requests only **restore** caches; only pushes to
  `main` save them. GitHub additionally scopes a pull request's own caches
  to that pull request, so nothing a pull request builds can be restored by
  a `main` or production run.
- A dependency change misses the exact key, restores the newest entry for
  the same toolchain, rebuilds what changed, and `main` saves a fresh
  entry. Old entries age out (7 days unused) or under the 10 GB repository
  limit; one entry is expected to be well under 1 GB, unmeasured.
- **Not cached:** Docker image layers. The images are rebuilt from pinned
  bases on every run (a few minutes); caching them would add a second,
  larger cache for little gain.

### Pinned actions

`actions/checkout`, `actions/cache/{restore,save}` and
`actions/upload-artifact` are pinned to full commit SHAs, with the tag in a
comment. `tests/release/check_workflow.py` fails verification if any step
uses an unpinned action, if secrets appear outside the deploy job, if path
filters or other triggers appear, or if the deploy condition, environment
or concurrency change.

## 12. Known provider-specific limitations

- **Trailing slashes.** `html_handling = "auto-trailing-slash"` answers
  `/work` with a **307** (temporary) redirect to `/work/`, as observed in
  the local runtime.
  - `/404.html`, `/index.html` and similar redirect to their extensionless
    forms.
  - The generator's links already use the canonical slash forms, so
    visitors do not normally hit these redirects.
- **404 handling.** `not_found_handling = "404-page"` serves the nearest
  `404.html` with status 404 for any unknown path. There is no
  single-page-app fallback.
- **`_headers`.** It applies to static asset responses, including the 404
  page. Cloudflare parses it and does not serve it (verified locally: 404).
  Header rules are limited in number and line length by the platform; this
  file uses one rule.
- **Local emulation differs from production:**
  - it runs over plain HTTP, so Chrome ignores
    `Cross-Origin-Opener-Policy` there and logs a warning, which the smoke
    test tolerates only for `http://` URLs;
  - there is no edge cache;
  - there is no compression negotiation identical to the edge.
- **Version skew.** Asset names are not fingerprinted (see
  [Caching](#caching)). During and just after a deploy, a visitor holding
  HTML from the previous version may fetch the new `site.css` or
  `work-filter.js`.
  - Pages revalidate on every load, so this window is one page view.
  - CSS and JS changes should be backwards-compatible with the previous
    HTML for one release, or accepted as a momentary cosmetic glitch.
  - A rollback restores assets with the version, so asset URLs stay valid
    in both directions.
- **workers.dev and preview URLs** remain reachable unless disabled in the
  dashboard (section 3).


## 13. Owner setup

Only the owner does these steps; the implementation did none of them, and
no credential has ever been in the repository.

1. **Cloudflare account (in Cloudflare).** Sign in, or create one.
   - **Account ID:** **Workers & Pages** → **Account Details** → the copy
     button next to **Account ID**; or press `Ctrl/Cmd + K`, type
     `Copy account ID` and select the result
     ([docs](https://developers.cloudflare.com/fundamentals/account/find-account-and-zone-ids/)).
   - **workers.dev subdomain:** shown on **Workers & Pages** as **Your
     subdomain** (with **Change** next to it). The Worker will be at
     `https://tylerbaum.<your-subdomain>.workers.dev`
     ([docs](https://developers.cloudflare.com/workers/configuration/routing/workers-dev/)).
2. **API token (in Cloudflare).** Follow section 2, steps 1–3; skip its
   step 4. Keep the token on screen and copy it straight into GitHub in
   step 4 below; do not store it anywhere else.
3. **GitHub environment (in GitHub)**
   ([docs](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments)):
   repository → **Settings** → **Environments** → **New environment** →
   name `production` → **Configure environment**.
   - **Deployment branches and tags:** choose **Selected branches and
     tags** → **Add deployment branch or tag rule** → Ref type **Branch**,
     name pattern `main` → **Add rule**.
   - Leave **Required reviewers** and **Wait timer** unselected: automatic
     deployment is intended.
4. **Secrets (in GitHub)**, on the `production` environment page, not the
   repository's Settings → Secrets:
   - **Environment secrets** → **Add environment secret** →
     `CLOUDFLARE_API_TOKEN` (the token) → **Add secret**; again for
     `CLOUDFLARE_ACCOUNT_ID` (the account ID).
   - **Environment variables** → **Add environment variable** →
     `RELEASE_SMOKE_URL` = `https://tylerbaum.<your-subdomain>.workers.dev`
     → **Add variable**. Only for the first deployment (step 9).
   - Or, from your own terminal (it prompts for each value):
     `gh secret set CLOUDFLARE_API_TOKEN --env production`,
     `gh secret set CLOUDFLARE_ACCOUNT_ID --env production`,
     `gh variable set RELEASE_SMOKE_URL --env production --body https://…`.
5. **Actions settings (in GitHub).** No change needed: the defaults allow
   GitHub's own actions, and the workflow sets its own read-only
   permissions.
6. **Branch protection (in GitHub)** for `main`, as a ruleset
   ([docs](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/creating-rulesets-for-a-repository)):
   **Settings** → **Rules** → **Rulesets** → **New ruleset** → **New branch
   ruleset**; name it `main`; set **Enforcement status** to **Active** (it
   starts as Disabled); under **Target branches**, **Add a target** → the
   default branch. Rules: **Restrict deletions** and **Block force pushes**
   (both on by default), **Require a pull request before merging** (with 0
   required approvals if you are the only maintainer: you cannot approve
   your own pull request), and **Require status checks to pass before
   merging** → add **Verify (tests, build, package, Cloudflare dry run,
   smoke)** → **Create**. This decides who can deploy, since every push to
   `main` publishes. Rulesets are documented for public repositories; if
   they are unavailable to you, classic branch protection (Settings →
   Branches) offers the same rules.
7. **Merge the implementation pull request.** The push to `main` runs
   verification, then the first deployment, which creates the `tylerbaum`
   Worker. Watch it under Actions → site.
8. **Verify workers.dev.** Open the workers.dev address: the homepage,
   About, the résumé, the 404 page. The job summary lists the version.
9. **Attach the domain (in Cloudflare)**
   ([docs](https://developers.cloudflare.com/workers/configuration/routing/custom-domains/)):
   **Workers & Pages** → **Overview** → `tylerbaum` → **Settings** →
   **Domains & Routes** → **Add** → **Custom Domain** → `tylerbaum.dev` →
   **Add Custom Domain**. `tylerbaum.dev` must be an active zone in your
   Cloudflare account, with no existing CNAME record for that hostname.
   Wait for the certificate, then check `https://tylerbaum.dev`.
   Then delete the `RELEASE_SMOKE_URL` variable, so later deployments
   smoke-test the real domain. Optionally disable workers.dev and preview
   URLs (section 3) and verify `scripts/release.sh smoke --url
   https://tylerbaum.dev/` from your machine.
10. **Afterwards:** see section 14 for failures, section 9 for rollback.

## 14. Inspecting a failed deployment

1. **Open the run** (Actions → site → the failed run). The job summary says
   which of these happened:
   - **refused**: wrong event, branch or commit (should not happen with
     the workflow as written);
   - **credentials missing**: the "Check the production credentials are
     configured" step names the missing secret; add it (section 13) and
     re-run;
   - **failed, nothing recorded**: tests, `site check`, packaging, the
     account check (`wrangler whoami` cannot see the account: wrong token
     or account ID) or `wrangler deploy` failed. A failure before
     `wrangler deploy` leaves production untouched; if `wrangler deploy`
     itself failed, check which version is live (section 10);
   - **deployed, smoke tests failed**: the new version is live; the summary
     names the previous version. Roll back (section 9) if the site is
     broken;
   - **superseded** (notice, success): a newer commit took over; nothing to
     do.
2. **Download the artifact** (`deployment-<sha>` or `verification-<sha>`)
   for hashes, the manifest and the smoke report.
3. **Reproduce locally** without credentials: `git switch --detach <sha>`
   then `scripts/release.sh dry-run`.
4. **Re-run.** For a transient failure (network, Cloudflare API), use **Re-run
   failed jobs** on the run. This is safe: the re-run deploys the same
   commit, and only if it is still the tip of `main`; otherwise it is
   superseded and publishes nothing. For a real fault, push a fix (or a
   revert) to `main` instead; that run deploys it.

---

## Security headers

`release/_headers` is copied into the package and applies to `/*`:

| Header | Value | Why |
| --- | --- | --- |
| `Content-Security-Policy` | `default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data:; font-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'; object-src 'none'` | Exactly what the site uses: same-origin CSS, fonts, images and one module script. `data:` images are allowed because the stylesheet's `--diamond` ornament is an inline SVG data URI; images cannot run script. There is no `unsafe-inline` or `unsafe-eval`. There are no inline scripts, styles or `style=` attributes in any page (checked) |
| `X-Content-Type-Options` | `nosniff` | Types must be declared |
| `Referrer-Policy` | `strict-origin-when-cross-origin` | Outbound links (GitHub) get the origin only |
| `X-Frame-Options` | `DENY` | Legacy companion to `frame-ancestors 'none'` |
| `Permissions-Policy` | camera, microphone, geolocation, payment, USB, sensors and topics all `()` | The site uses none of them |
| `Cross-Origin-Opener-Policy` | `same-origin` | Isolates the browsing context |

Verification:

- In the local Cloudflare runtime, every page, asset and 404 response
  carries exactly these values.
- Browsers at desktop and phone widths recorded no CSP violation and no
  console error.
- `upgrade-insecure-requests` was tried and removed. It does nothing on an
  HTTPS-only site whose URLs are all relative, and it broke the HTTP-only
  local emulation by upgrading every same-origin request.
- The first CSP (`img-src 'self'`) was caught blocking the diamond ornament
  by the smoke test's CSP listener, before anything shipped.

## Caching

The v1 policy is Cloudflare's default for static assets: an `ETag` on every
response, with browsers revalidating, observed locally as
`Cache-Control: public, max-age=0, must-revalidate`. `_headers` sets no
`Cache-Control`.

- **HTML** is never stale across releases.
- **CSS, JavaScript, fonts and images** keep stable names
  (`/assets/styles/site.css` and so on). A long `max-age` or `immutable`
  would let browsers keep an old stylesheet beside new HTML for up to a
  year, so **there is deliberately no immutable or long-lived caching on
  `/assets/*`**. The smoke test fails if `immutable` ever appears.
- **Cost:** one conditional request per asset per page view, answered by
  304 with no body. That is acceptable at this site's size: 42 files,
  about 672 KiB.
- **Later:** fingerprinted asset names (a content hash in the file name,
  with the generator rewriting references and the manifest and tests
  updated together) would make long immutable caching safe. That is a
  generator change for a later phase, not part of v1.

## HTTPS and HSTS

- **HTTPS** is Cloudflare-managed and automatic for the custom domain.
- **HSTS is not enabled yet**, deliberately.
  - `.dev` is already on the browser HSTS preload list as a TLD, so
    browsers will only ever use HTTPS for `tylerbaum.dev` regardless.
  - A site-level `Strict-Transport-Security` header adds little for the
    apex, and `includeSubDomains` would bind every future subdomain to
    HTTPS.
  - Decide after the domain is live and HTTPS is confirmed. If enabled, add
    `Strict-Transport-Security: max-age=31536000` (no `preload`, and
    `includeSubDomains` only after reviewing subdomains) to `_headers`,
    and run a dry run.
- **Do not submit to the HSTS preload list.**

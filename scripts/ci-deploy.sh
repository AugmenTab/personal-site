#!/bin/sh
# CI production deployment: the only way GitHub Actions publishes
# (.github/workflows/site.yml, job "deploy"). Guide:
# docs/operations/deployment.md, "Automatic deployment from main".
#
#   scripts/ci-deploy.sh SHA
#
# SHA is the commit whose push to main triggered the run. This script adds
# no publishing logic of its own: it checks that it is running for that
# push, prepares the checkout that `scripts/release.sh deploy` already
# requires, and hands over to it. Every safeguard of a manual release
# applies unchanged: the attached clean main checkout whose tip is SHA, the
# agreement with origin/main, full revalidation and repackaging, release
# hashing and verification, the Cloudflare account check, the typed
# confirmation phrase, the deploy record and the post-deployment smoke test.
#
# 1. Context. Refuses (exit 2) unless this is a push to refs/heads/main for
#    exactly SHA, and the checkout's HEAD is SHA. Pull requests and other
#    branches never get past this point.
# 2. Freshness. Reads main from the remote. If another commit has
#    superseded SHA, nothing is built or published (exit 0, "superseded"):
#    that commit's own run deploys it.
# 3. Checkout. CI checks out SHA as a detached HEAD; release.sh refuses
#    that. `main` is created at SHA and checked out (attached), and
#    origin/main is set to the tip the remote just reported (equal to SHA).
# 4. Release. Runs `release.sh deploy --confirm SHA --verify-remote`, with
#    the confirmation phrase release.sh documents for non-interactive use.
#    --verify-remote repeats the freshness check immediately before
#    publishing; a superseded result (release.sh exit 3) is reported and
#    exits 0. Any other failure exits non-zero and fails the job.
#
# Writes a summary to $GITHUB_STEP_SUMMARY when it is set. Never prints,
# logs or records credential values.
set -eu

RELEASE_BRANCH="main"
WORKER_NAME="tylerbaum"   # must match scripts/release.sh and wrangler.toml
EVIDENCE=".release/evidence"

say() { printf '%s\n' "$*"; }
refuse() {
  printf 'ci-deploy: refused: %s\n' "$*" >&2
  summary "### Production deployment refused" "" "$*"
  exit 2
}
summary() {
  [ -n "${GITHUB_STEP_SUMMARY:-}" ] || return 0
  printf '%s\n' "$@" >>"$GITHUB_STEP_SUMMARY"
}

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

[ $# -eq 1 ] || refuse "usage: scripts/ci-deploy.sh SHA"
sha=$1
printf '%s' "$sha" | grep -Eq '^[0-9a-f]{40}$' || refuse "\"$sha\" is not a full 40-character commit SHA"
short=$(printf '%s' "$sha" | cut -c 1-12)

# ---- 1. context ------------------------------------------------------------
[ "${GITHUB_EVENT_NAME:-}" = "push" ] ||
  refuse "only a push to $RELEASE_BRANCH deploys (event: ${GITHUB_EVENT_NAME:-none})"
[ "${GITHUB_REF:-}" = "refs/heads/$RELEASE_BRANCH" ] ||
  refuse "only a push to $RELEASE_BRANCH deploys (ref: ${GITHUB_REF:-none})"
[ "${GITHUB_SHA:-}" = "$sha" ] ||
  refuse "SHA $sha is not the commit that triggered this run (${GITHUB_SHA:-none})"
head=$(git rev-parse --verify HEAD) || refuse "not a Git checkout"
[ "$head" = "$sha" ] || refuse "the checkout is at $head, not the triggering commit $sha"

# ---- 2. freshness ------------------------------------------------------------
remote_tip() {
  listing=$(git ls-remote --exit-code origin "refs/heads/$RELEASE_BRANCH" 2>/dev/null) ||
    refuse "could not read $RELEASE_BRANCH from the remote (git ls-remote origin)"
  printf '%s\n' "$listing" | awk -v ref="refs/heads/$RELEASE_BRANCH" '$2 == ref { print $1 }'
}

superseded() {
  say "Superseded: $RELEASE_BRANCH is now at $1, not $sha. Nothing was published by this run."
  say "::notice title=Deployment superseded::$RELEASE_BRANCH moved on to $1; that commit's own run deploys it."
  summary "### Production deployment skipped: superseded" "" \
    "Commit \`$sha\` was superseded on \`$RELEASE_BRANCH\` by \`$1\`. Nothing was published by this run; the newer commit's run deploys it."
  exit 0
}

tip=$(remote_tip)
printf '%s' "$tip" | grep -Eq '^[0-9a-f]{40}$' || refuse "the remote reported no commit for $RELEASE_BRANCH"
[ "$tip" = "$sha" ] || superseded "$tip"
say "Remote $RELEASE_BRANCH is at $sha (the triggering commit)."

# ---- 3. checkout -------------------------------------------------------------
git checkout -q -B "$RELEASE_BRANCH" "$sha"
git update-ref "refs/remotes/origin/$RELEASE_BRANCH" "$tip"
say "Checked out $RELEASE_BRANCH at $sha (attached); origin/$RELEASE_BRANCH recorded at the remote tip."

# ---- 4. release ----------------------------------------------------------------
status=0
RELEASE_NONINTERACTIVE_CONFIRM="deploy-$WORKER_NAME-$short" \
  sh scripts/release.sh deploy --confirm "$sha" --verify-remote || status=$?

record=$(grep -F "commit=$sha" "$EVIDENCE/deployments.log" 2>/dev/null | tail -n 1 || true)
field() { printf '%s\n' "$record" | tr '\t' '\n' | sed -n "s/^$1=//p"; }

case $status in
  0)
    summary "### Deployed to production" "" \
      "| | |" "| --- | --- |" \
      "| Commit | \`$sha\` |" \
      "| Worker version | \`$(field version)\` |" \
      "| Previous version (rollback target) | \`$(field previous)\` |" \
      "| Package digest | \`$(field digest)\` |" \
      "| Smoke tests | passed against ${RELEASE_SMOKE_URL:-https://tylerbaum.dev} |"
    ;;
  3)
    # release.sh's own freshness check, immediately before publishing
    superseded "$(remote_tip)"
    ;;
  *)
    if [ -n "$record" ]; then
      summary "### Deployed, but the post-deployment smoke tests FAILED" "" \
        "Commit \`$sha\` is live as Worker version \`$(field version)\`." \
        "Previous version (rollback target): \`$(field previous)\`." \
        "See docs/operations/deployment.md, \"Rollback\"."
    else
      summary "### Production deployment failed" "" \
        "Commit \`$sha\` was not recorded as deployed (exit $status). A failure before \`wrangler deploy\` leaves the previous version live; if \`wrangler deploy\` itself failed, confirm which version is live before acting." \
        "See the job log and docs/operations/deployment.md, \"Inspecting a failed deployment\"."
    fi
    exit "$status"
    ;;
esac

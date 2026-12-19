"""Workflow guardrails: .github/workflows/site.yml keeps its safety properties.

Run in the tools container (PyYAML):

  docker compose --profile release run --rm -T release python3 tests/release/check_workflow.py

GitHub's own behaviour (environments, concurrency, secret scoping) cannot be
exercised without GitHub, so this checks the configuration that relies on
it. Each check names the property it protects; the run fails on the first
list of violations and prints them all.
"""

import pathlib
import re
import sys

import yaml

ROOT = pathlib.Path(__file__).resolve().parents[2]
WORKFLOWS = ROOT / ".github" / "workflows"
SITE = WORKFLOWS / "site.yml"
PINNED = re.compile(r"^[\w.-]+/[\w./-]+@[0-9a-f]{40}$")


def load(path):
    # PyYAML reads the key `on` as the boolean True (YAML 1.1).
    data = yaml.safe_load(path.read_text())
    if True in data:
        data["on"] = data.pop(True)
    return data


def steps(job):
    return job.get("steps", [])


def text_of(node):
    return yaml.safe_dump(node, default_flow_style=False, sort_keys=True)


def main():
    failures = []

    def check(ok, message):
        if not ok:
            failures.append(message)

    # Only this workflow exists, so nothing else can publish.
    files = sorted(p.name for p in WORKFLOWS.glob("*.y*ml"))
    check(files == ["site.yml"], f"exactly one workflow, site.yml (found {files})")

    wf = load(SITE)
    on = wf["on"]
    check(set(on) == {"pull_request", "push"}, f"triggers are pull_request and push only (found {sorted(on)})")
    check(on["pull_request"] == {"branches": ["main"]}, "pull_request targets main, with no path filters")
    check(on["push"] == {"branches": ["main"]}, "push runs for main, with no path or tag filters")
    check("pull_request_target" not in on and "workflow_dispatch" not in on,
          "no pull_request_target or manual trigger")
    check(wf.get("permissions") == {}, "workflow-level permissions are empty")

    jobs = wf["jobs"]
    check(set(jobs) == {"verify", "deploy"}, f"jobs are verify and deploy (found {sorted(jobs)})")
    verify, deploy = jobs["verify"], jobs["deploy"]

    for name, job in jobs.items():
        check(isinstance(job.get("timeout-minutes"), int), f"{name}: explicit timeout-minutes")
        check(job.get("permissions") == {"contents": "read"}, f"{name}: permissions are contents: read only")
        for step in steps(job):
            if "uses" in step:
                check(bool(PINNED.match(step["uses"])), f"{name}: action pinned to a full commit SHA: {step['uses']}")
                if step["uses"].startswith("actions/checkout@"):
                    check(step.get("with", {}).get("persist-credentials") is False,
                          f"{name}: checkout does not persist the token")

    # Verification: no credentials, no environment, never publishes.
    verify_text = text_of(verify)
    check("secrets." not in verify_text, "verify: references no secrets")
    check("environment" not in verify, "verify: has no environment")
    check("CLOUDFLARE" not in verify_text, "verify: has no Cloudflare credentials")
    for forbidden in ("ci-deploy", "release.sh deploy", "release.sh rollback", "wrangler deploy"):
        runs = " ".join(s.get("run", "") for s in steps(verify))
        check(forbidden not in runs.replace("--dry-run", ""), f"verify: never runs {forbidden!r}")
    runs = [s.get("run", "") for s in steps(verify)]
    check(any("scripts/release.sh dry-run" in r for r in runs), "verify: runs the release dry run")
    check(any("tests/release/run-tests.sh" in r for r in runs), "verify: runs the release guardrail tests")
    check(any("check_workflow.py" in r for r in runs), "verify: runs these workflow guardrails")
    saves = [s for s in steps(verify) if s.get("uses", "").startswith("actions/cache/save@")]
    check(len(saves) == 1, "verify: one cache save step")
    for s in saves:
        cond = s.get("if", "")
        check("github.event_name == 'push'" in cond and "github.ref == 'refs/heads/main'" in cond,
              "verify: caches are saved only by pushes to main")
    check(not any(s.get("uses", "").startswith("actions/cache@") for job in jobs.values() for s in steps(job)),
          "no combined restore-and-save cache action (it would save from pull requests)")

    # Deployment: only after verification, only for pushes to main.
    check(deploy.get("needs") == "verify", "deploy: needs verify")
    cond = deploy.get("if", "")
    check(cond == "github.event_name == 'push' && github.ref == 'refs/heads/main'",
          f"deploy: runs only for pushes to main (if: {cond!r})")
    env = deploy.get("environment", {})
    check(isinstance(env, dict) and env.get("name") == "production", "deploy: uses the production environment")
    conc = deploy.get("concurrency", {})
    check(conc.get("group") == "production-deploy" and conc.get("cancel-in-progress") is False,
          "deploy: one production concurrency group, never cancelling a started deployment")
    checkout = [s for s in steps(deploy) if s.get("uses", "").startswith("actions/checkout@")]
    check(len(checkout) == 1 and checkout[0].get("with", {}).get("ref") == "${{ github.sha }}",
          "deploy: checks out exactly the triggering commit")
    publish = [s for s in steps(deploy) if "ci-deploy.sh" in s.get("run", "")]
    check(len(publish) == 1 and publish[0]["run"].strip() == 'sh scripts/ci-deploy.sh "$GITHUB_SHA"',
          "deploy: publishes only through scripts/ci-deploy.sh for the triggering commit")
    for s in steps(deploy):
        uses_secrets = "secrets." in text_of(s)
        allowed = s is (publish[0] if publish else None) or s.get("name") == "Check the production credentials are configured"
        check(not uses_secrets or allowed, f"deploy: only the credential check and the deploy step see secrets ({s.get('name')})")
        if uses_secrets:
            names = set(re.findall(r"secrets\.([A-Z_]+)", text_of(s)))
            check(names <= {"CLOUDFLARE_API_TOKEN", "CLOUDFLARE_ACCOUNT_ID"}, f"deploy: unexpected secrets {names}")
        check("RELEASE_NONINTERACTIVE_CONFIRM" not in text_of(s), "deploy: the confirmation phrase is derived by ci-deploy.sh, not configured")
    check(not any("rollback" in s.get("run", "") for s in steps(deploy)), "deploy: never rolls back automatically")

    # Uploads never include the evidence directory wholesale.
    for name, job in jobs.items():
        for s in steps(job):
            if s.get("uses", "").startswith("actions/upload-artifact@"):
                path = s.get("with", {}).get("path", "")
                check(".release" not in path and "${{ runner.temp }}" in path,
                      f"{name}: uploads only a filtered copy of the evidence ({path})")

    if failures:
        print("Workflow guardrails FAILED:")
        for f in failures:
            print(f"  - {f}")
        return 1
    print("Workflow guardrails: every check passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())

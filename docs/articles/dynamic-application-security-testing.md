# Dynamic Application Security Testing

CI runs an [OWASP ZAP](https://www.zaproxy.org/) scan against the application generated from the template package
built in the same workflow run. The scan was authorized by
[AsiBackbone Organization Discussion #73](https://github.com/orgs/AsiBackbone/discussions/73) and is tracked by
[issue #767](https://github.com/AsiBackbone/NetCoreApplicationTemplate/issues/767).

The scan is in **rollout stage 5: enforcing**. Any Medium or High alert that is not covered by a reviewed suppression
fails CI. Low and Informational alerts are published for triage and never fail CI.

## What is scanned

The `template-smoke-test` job in `.github/workflows/ci.yml` packs the template, installs that `.nupkg`, scaffolds
`ContosoSecurityPortal`, builds and tests it, builds its Docker image, starts it with Docker Compose, and waits for
`http://localhost:8080/health/live`. On the Linux leg only, the ZAP step then scans that running instance before log
capture and Compose teardown.

Scanning the package-generated application exercises the distribution boundary and the externally observable ASP.NET
Core behavior that consumers receive: security headers, cookies, error handling, health endpoints, and the default
cookie authentication posture. It does not scan the repository source tree directly.

## Scope boundary

The scan is loopback-only and disposable by construction:

* The only target is `http://localhost:8080`. The generated `docker-compose.yml` publishes that port on `127.0.0.1`
  only, and ZAP reaches it through `--network host`.
* The ZAP context includes only `http://localhost:8080/.*`. The spider does not leave that context.
* Routes that can redirect to, or receive callbacks from, an external identity provider are excluded:
  `/External/*`, `/signin-*`, `/signout-*`, and `/Saml2*`. The default scaffold uses local cookie authentication, so no
  external provider is configured, but the exclusions remain in case that default changes.
* Excludes apply only to URLs the spider discovers. ZAP requests the context and spider seed URL directly and follows
  redirects for that first request, so the seeds are limited to anonymous pages that answer `200` without redirecting:
  `/Account/Login`, `/health/live`, and `/health/ready`. Never seed a route that can redirect.
* ZAP runs with `-silent`, which stops update checks and other unsolicited requests. Its own proxy listens on
  `127.0.0.1:8090`, because the application already holds port 8080 on the host network.
* After the scan, `scripts/Write-ZapDastSummary.ps1` checks every site and alert instance in the JSON report, and every
  URL in ZAP's session, exported as a plain URL list. **Any URL outside `http://localhost:8080` fails the job,** whatever
  the alerts say. The scope guard detects an out-of-scope request after the fact; the seed and exclusion rules above are
  what prevent one.
* Never point the plan at a shared, public, or production deployment. A scan of any other environment needs its own
  authorization.

## Scan configuration

The plan is checked in at `.zap/ncat-unauthenticated.yaml` and uses the ZAP Automation Framework. It runs these jobs:

| Job | Purpose | Bound |
|:---|:---|:---|
| `passiveScan-config` | Passive rules scan in-scope traffic only, with no per-rule alert cap, so the gate sees every instance | - |
| `requestor` | Requests the passive-scan canary (below), then seeds `/health/live` and `/health/ready`, which are not linked from rendered pages | - |
| `spider` | Starts at `/Account/Login` and discovers linked pages with GET requests. Forms are parsed but never submitted | 3 minutes, depth 5 |
| `activeScan-config` | Configures the active scanner with two threads per host and explicit duration limits | 2 minutes overall; 1 minute per rule |
| `activeScan` | Actively tests only URLs in the reviewed `ncat-loopback` context, using Low attack strength; repeats the scanner limits at job scope | 2 minutes overall; 1 minute per rule |
| `passiveScan-wait` | Waits for passive analysis to finish | 3 minutes |
| `export` | Writes every URL in the session to `ncat-zap-urls.txt` for the scope guard | - |
| `report` | Writes `ncat-zap-report.json` and `ncat-zap-report.html` | - |

### Passive-scan canary

A report with no alerts is only meaningful if the passive scanner actually analyzed the traffic. The requestor therefore
first requests `/Account/Login?password=zap-passive-canary`. The login page ignores the synthetic parameter, but ZAP
rule 10024 (*Information Disclosure - Sensitive Information in URL*) always flags it. The summary script is called with
that URL as `-CanaryUrl` and **fails the job if rule 10024 raised no alert on it**. The canary appears in the report as a
single Informational alert. Triage records it as an intentional fixture, not a finding.

### Alert gate

The summary step calls the script with `-FailOnRisk Medium -SuppressionsPath ./.zap/alert-suppressions.json`. The job
fails when any Medium or High alert has at least one instance that no suppression covers. The summary leads with the
target, overall verdict, threshold, and number of unsuppressed instances at or above the threshold. Scope and scanner
checks are separate prerequisites, so a missing canary or an out-of-scope request can never look like a clean scan. The
severity rollup always shows High, Medium, Low, and Informational rows and counts instances rather than alert types.
Rule detail includes detected, suppressed, and unsuppressed instance counts. An alert that reports a count but lists no
instances is never treated as suppressed. Low and Informational alerts are always reported and never fail the job.

`.zap/alert-suppressions.json` is the only place to accept an alert. It is reviewed like code. Each entry covers one
rule on one anchored URL pattern:

```json
{
  "suppressions": [
    {
      "pluginId": "6",
      "urlPattern": "^http://localhost:8080/Account/Login\\?ReturnUrl=.*$",
      "parameter": "ReturnUrl",
      "confidence": "Low",
      "evidenceCondition": "empty",
      "rationale": "Reviewed behavior for this exact rule, path, parameter, confidence and evidence state.",
      "owner": "NCAT maintainers",
      "reviewBy": "2027-06-11",
      "reviewCondition": "Revisit if the reviewed implementation or scanner evidence changes."
    }
  ]
}
```

The script rejects the file if any required field is missing, a present optional condition is empty or unsupported, or
`pluginId` is not numeric. It also rejects any `urlPattern` that:

* is not anchored with `^` and `$`;
* does not start with the literal origin `^http://localhost:8080/`;
* does not name one literal URL path. Before an optional escaped `\?` query part, only letters, digits, `/`, `_`, `~`,
  `%`, `-`, and escaped `\.` or `\-` are allowed. Regular-expression syntax is allowed only in the query part, for
  example `^http://localhost:8080/Account/Login\?ReturnUrl=.*$`;
* uses alternation (`|`) anywhere;
* is not a valid regular expression; or
* matches arbitrary probe paths under the origin.

This blocks catch-alls such as `^http://localhost:8080/.*$` and prefix patterns such as `^http://localhost:8080/a.*$`.
Every suppression covers exactly one path. There is no way to suppress a whole rule, a path prefix, or a whole risk
level. The job summary explains every applied suppression immediately after the rule table, including its safe scope,
matched count, rationale, owner, review date, review trigger, and enforced conditions. Query values, credentials,
cookies, payloads, and response evidence are never copied into the summary. Unused entries and expired entries are
reported separately; an expired entry suppresses nothing.

The file contains one reviewed scanner-limitation suppression: active rule 6 (*Path Traversal*) on the exact
`/Account/Login?ReturnUrl=...` query shape. `AccountController.Login` treats `ReturnUrl` only as a redirect target,
rejects non-local values with `Url.IsLocalUrl`, and never uses it as a file-system path. ZAP reported the local value
`/Login` with no evidence and Low confidence. The retained workflow artifact confirmed the traditional JSON fields:
alert-level `confidence` was `"1"`, which ZAP defines as Low, while the instance-level `param` was `"ReturnUrl"` and
`evidence` was a present empty string. The suppression requires all three conditions. A different parameter on the same
path, stronger or unknown confidence, new evidence, or a missing required field leaves the instance unsuppressed.
Traditional JSON confidence codes are `0` False Positive, `1` Low, `2` Medium, `3` High, and `4` Confirmed; suppression
configuration uses those friendly names. `evidenceCondition: "empty"` means the field must exist, be a string, and be
empty. NCAT maintainers own the suppression and must review it by the recorded date or sooner if the action's return-URL
validation changes or the value is ever used for file-backed input.

Only rule 10024 on the exact designated canary URL is labeled a scanner check. It remains an Informational instance in
both the severity rollup and rule table. The same rule on another URL, or another rule on the canary URL, is an ordinary
finding and does not satisfy the scanner prerequisite.

### Summary examples

A passing run with the reviewed rule 6 instance renders the decisive portion as:

```text
- Overall gate verdict: PASSED
- Configured threshold: Medium
- Unsuppressed instances at or above threshold: 0
- Scope guard: PASSED
- Scanner check: DETECTED

| Risk | Detected | Suppressed | Unsuppressed |
| High | 1 | 1 | 0 |
| Medium | 0 | 0 | 0 |
| Low | 0 | 0 | 0 |
| Informational | 4 | 0 | 4 |
```

If a second High instance uses another parameter on the same path, the reviewed suppression still covers only the
eligible instance and the gate fails:

```text
- Overall gate verdict: FAILED
- Configured threshold: Medium
- Unsuppressed instances at or above threshold: 1
- Scope guard: PASSED
- Scanner check: DETECTED

| Risk | Detected | Suppressed | Unsuppressed |
| High | 2 | 1 | 1 |
| Medium | 0 | 0 | 0 |
| Low | 0 | 0 | 0 |
| Informational | 4 | 0 | 4 |
```

The active scan is authorized only against the disposable loopback target. A preceding `activeScan-config` job bounds
the complete phase to 2 minutes and every rule to 1 minute, with two threads per host. The `activeScan` job repeats
those values at job scope and uses Low attack strength. ZAP documents the settings on both jobs; declaring them in both
places prevents a version-specific precedence change from reverting either limit to its unlimited default. The whole
container run is bounded by `timeout 12m`, and the step has a 15-minute `timeout-minutes` backstop. ZAP exit code `2`
(plan warnings) is reported as a workflow warning. Any other non-zero exit code, including a timeout, fails the job.

Active rule 10106 (*HTTP Only Site*) is disabled in the plan. That rule probes an HTTP site's HTTPS variant, which
creates `https://localhost:8080` outside the exact authorized origin. The generated CI target is intentionally HTTP on
loopback, while production TLS termination is outside this scan's assurance boundary. NCAT maintainers own this narrow
rule exclusion and must review it if the generated CI target gains TLS or the authorized origin changes. The scope guard
remains strict; it is not relaxed to accommodate the probe.

The image is the official ZAP stable image, `ghcr.io/zaproxy/zaproxy`, pinned by immutable digest in the `ZAP_IMAGE`
variable at the top of `ci.yml`. A trailing comment records the matching version. When updating it, resolve the new
`stable` digest and update the digest and the comment together.

## Results

The Linux smoke-test leg publishes:

* A **job summary** with the target and gate verdict first, the configured threshold and unsuppressed instance count,
  separate scope and scanner-check results, scan duration, all four severity rows, rule-level instance counts, and safe
  explanations of applied, unused, or expired suppressions.
* A **`dast-ncat-zap` artifact** with the JSON and HTML reports, the URL list, and the summary. It is kept for
  7 days and uploaded on both success and failure.

The workflow keeps `permissions: contents: read`. The scanner never creates or updates GitHub issues, and it never
uploads results to code scanning.

## Cleanup

The ZAP container runs with `--rm` and a fixed name, `ncat-zap`. A `Remove OWASP ZAP container` step runs with
`always()` and force-removes it. The existing `Stop scaffolded Docker Compose application` step also runs with
`always()` and removes the application containers and volumes. Both steps run after a successful, failed, timed-out,
or cancelled scan.

## Runner egress

CI defaults to Harden-Runner block mode. The pinned image is pulled from GitHub Container Registry, so
`ALLOWED_ENDPOINTS_SMOKE` includes `ghcr.io:443` and `pkg-containers.githubusercontent.com:443`. Those are the only
allow-list additions required by the scan. Validate any image change with the default block-mode CI run. If a required
connection is denied, preserve the failed run, dispatch the same commit once with `egress_policy=audit`, and compare
the Harden-Runner insights before adding only the exact justified `host:port`. Do not add wildcard registry or CDN
domains. The full diagnostic procedure is in
[Build Quality and Reproducibility](build-quality.md#runner-egress-policy).

## Local reproduction

Prerequisites: the .NET SDK from `global.json`, and Docker on Linux (or Docker Desktop with host networking enabled).
From the repository root:

```bash
dotnet pack ./eng/NetCoreApplicationTemplate.Template.csproj --configuration Release --output ./artifacts/template-package
dotnet new install ./artifacts/template-package/*.nupkg
dotnet new netcoreapp-template --name ContosoSecurityPortal --output ./artifacts/scaffold/ContosoSecurityPortal

(cd ./artifacts/scaffold/ContosoSecurityPortal && docker compose -p contososecurityportal-ci up --build --detach)
curl --fail http://localhost:8080/health/live

mkdir -p ./artifacts/dast/ncat && chmod 0777 ./artifacts/dast/ncat
ZAP_IMAGE="$(sed -n 's/^  ZAP_IMAGE: \([^ ]*\).*/\1/p' .github/workflows/ci.yml)"
docker run --rm --network host \
  --volume "$PWD/.zap:/zap/plans:ro" \
  --volume "$PWD/artifacts/dast/ncat:/zap/wrk:rw" \
  "$ZAP_IMAGE" zap.sh -cmd -silent -host 127.0.0.1 -port 8090 -autorun /zap/plans/ncat-unauthenticated.yaml

pwsh ./scripts/Write-ZapDastSummary.ps1 \
  -ReportPath ./artifacts/dast/ncat/ncat-zap-report.json \
  -UrlListPath ./artifacts/dast/ncat/ncat-zap-urls.txt \
  -CanaryUrl 'http://localhost:8080/Account/Login?password=zap-passive-canary' \
  -FailOnRisk Medium \
  -SuppressionsPath ./.zap/alert-suppressions.json

(cd ./artifacts/scaffold/ContosoSecurityPortal && docker compose -p contososecurityportal-ci down --volumes --remove-orphans)
dotnet new uninstall NetCoreApplicationTemplate
```

Run `./scripts/Write-ZapDastSummary.ps1 -SelfTest` after changing the summary, scope-guard, canary, gate, or suppression
logic. CI runs it in the `Build validation` job, so a regression in the gate fails CI even if no scan runs.

To reproduce the gate failure locally, create `./artifacts/scaffold/ContosoSecurityPortal/.env` containing
`ContosoSecurityPortal__SecurityHeaders__Enabled=false` before `docker compose up`, then delete it afterwards. The
configuration prefix is the generated project name: `dotnet new` replaces the template's `ProjectTemplate` prefix with it.

## Alert triage

Classify every alert in the report into exactly one category:

| Category | Meaning | Action |
|:---|:---|:---|
| Defect | The generated application behaves insecurely | Fix it in the template, with a test, through the normal issue and PR process. Report anything exploitable privately under `SECURITY.md` instead of in a public issue |
| Acceptable platform behavior | Intended ASP.NET Core or template behavior that the rule does not account for | Add a narrow suppression |
| Scanner limitation | A false positive or a rule that cannot judge this response correctly | Add a narrow suppression |
| Out of scope | The finding concerns something the scan does not assure, such as an excluded route | Document it. Do not widen the scan to chase it |

Suppressions go in `.zap/alert-suppressions.json`, in the format described under [Alert gate](#alert-gate). Never
suppress a Defect: fix it. A suppression needs the same review as any other security-control change.

## Rollout

All five stages are complete:

1. **Report-only scan (done, #768).** Bounded spider and passive analysis, reports, job summary, scope guard, and the
   passive-scan canary.
2. **Triage (done).** Across the stage-1 runs, the only alert was the deliberate canary (rule 10024, Informational).
3. **Suppressions (done).** Passive-rollout triage justified none. The later active-scan phase added one narrow
   scanner-limitation suppression for path-traversal rule 6 on `/Account/Login?ReturnUrl=...`; its rationale, owner,
   and review condition are recorded in `.zap/alert-suppressions.json` and under [Alert gate](#alert-gate).
4. **Regression fixture (done, #770).** A temporary branch disabled the generated application's security headers with
   `ContosoSecurityPortal__SecurityHeaders__Enabled=false`. ZAP raised Medium alerts 10038 (CSP header not set) and
   10020 (missing anti-clickjacking header), and the gate failed the job. Low alert 10021 was reported without failing.
   The branch was then deleted. The gate logic stays covered by `-SelfTest`, including High alerts and suppression
   breadth checks.
5. **Enforcement (current).** Unsuppressed Medium or High alerts fail CI. Low and Informational alerts stay in the
   reports and the job summary.

The same validation confirmed cleanup on every path. After a passing scan, a gate failure, a scan stopped by its time
bound, and a cancelled run, the ZAP container, the application container, its three volumes, and its network were all
removed.

After the five-stage rollout confirmed the scope and exclusions, CI added the strictly time-bounded active-scan phase
described above. It uses the same scope guard, alert gate, reports, and unconditional cleanup as the passive phase.

### A required control

The scan is a required control on `main`. It has no check context of its own; it runs inside
`Template smoke test (ubuntu-latest)`, which is one of the required status checks recorded in
[`main-branch-ruleset.json`](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/main/eng/repository-controls/main-branch-ruleset.json)
and verified by the [repository security-control audit](repository-security-profile.md). A scope-guard, canary,
time-bound, or alert-gate failure therefore fails that required check and blocks the pull request. Because the check
name did not change, adding the scan required no change to the ruleset baseline. Removing the scan from that job,
moving it to another job, or relaxing its gate removes or weakens a required control, so treat any such change as a
security-control change. If the scan ever moves to a job of its own, add that job's check context to the live ruleset,
`main-branch-ruleset.json`, and the
[required status check baseline](repository-security-profile.md#required-status-check-baseline) in the same change.

## Limits of the assurance

This scan supports a narrow claim: an unauthenticated ZAP spider, low-strength active scan, and passive analysis of the
default package-generated application, on loopback, found the reported alerts. It does not show that the application
is secure.

In particular, the scan does not cover:

* authenticated pages, or any authorization rule behind the login;
* non-default template options such as other authentication providers or database providers;
* authenticated attack paths or active testing beyond the bounded Low-strength rules and discovered in-scope URLs;
* production configuration, TLS, reverse proxies, or hosting infrastructure; or
* business logic, which needs threat modeling and manual review.

DAST complements rather than replaces threat modeling, authorization tests, code review, dependency and container
scanning, manual testing, and the repository [security process](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/main/SECURITY.md).

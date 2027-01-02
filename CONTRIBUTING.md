# Contributing

Thank you for helping improve the .NET Core Application Template.

This project is intended to remain a clean, reusable, production-oriented ASP.NET Core baseline. Contributions should preserve that goal by keeping changes focused, documented, and easy to review.

## Contribution and Pull Request Policy

AsiBackbone projects use a controlled-contribution model to preserve architectural consistency, security boundaries, and sustainable maintainer review capacity. Public source code remains available under each repository's applicable license; pull request permissions govern contributions to the official repository, not independent forks or use of the licensed work.

- **Start with a proposal.** Open an issue for a reproducible defect or a focused improvement. For larger features or architectural changes, use [organization Discussions](https://github.com/orgs/AsiBackbone/discussions) before undertaking substantial implementation. Follow the repository's security policy for vulnerabilities; do not disclose sensitive details publicly.
- **Explain the change.** Include the problem, intended outcome, affected components, relevant compatibility and security considerations, and a proposed validation approach. A concise proposal is sufficient for minor documentation defects.
- **Maintainer review comes first.** Maintainers evaluate scope, project direction, technical risk, compatibility, testing requirements, and available review capacity. Acknowledgment of an issue or proposal does not constitute approval to implement or a commitment to review within a specific timeframe.
- **Contribution is by agreement.** When a proposal is accepted, maintainers may invite implementation through an appropriate mechanism, such as a patch, a focused pull request where permitted, or time-limited collaborator access. Acceptance of a proposal does not automatically confer repository write access.
- **Integration remains controlled.** Contributions are subject to the affected repository's existing testing, review, licensing, and governance requirements. Maintainers retain final integration and release authority.

Some repositories restrict pull request creation to authorized collaborators. These restrictions do not prevent independent forks or modifications permitted by the applicable license. Unsolicited changes developed without prior agreement may not be reviewed or accepted. Public issues and discussions remain the preferred starting point for outside participation.

## Developer Certificate of Origin

Every non-trivial human-authored commit created after adoption of the repository's DCO policy must certify the contribution under the [Developer Certificate of Origin, Version 1.1](https://developercertificate.org/). Add a trailer matching the commit author by using:

```powershell
git commit --signoff
```

The commit message must contain:

```text
Signed-off-by: Contributor Name <contributor@example.com>
```

The sign-off certifies legal authorization to contribute; it is not the same as a cryptographic commit signature. If a commit is missing its sign-off, amend it with `git commit --amend --signoff` before review. For a series of unpublished commits, use an interactive rebase to amend each commit and coordinate any history rewrite with affected collaborators.

The complete policy, automation exemptions, and prospective enforcement boundary are documented in [DCO.md](DCO.md). The DCO validation check must pass before a human-authored contribution is accepted.

## Community Standards

Participation in this repository is governed by the [Code of Conduct](CODE_OF_CONDUCT.md), with project-specific expectations summarized in [Community Standards](COMMUNITY_STANDARDS.md). Decision authority and maintainer roles are defined in [Governance](GOVERNANCE.md).

Contributors should keep discussions respectful, focused on the project scope, and safe for public review.

## Contribution Principles

Contributions should favor:

- Secure-by-default behavior.
- Clear middleware and startup organization.
- Maintainable configuration patterns.
- Strong validation and test coverage for runtime behavior.
- Documentation for decisions that affect future template users.
- Small pull requests with a clear issue relationship.

Avoid mixing unrelated work in a single pull request. Documentation-only, dependency-only, test-only, and runtime behavior changes should usually be kept separate.

## Issue Workflow

The project backlog uses the following general flow:

| Status | Meaning |
|:---|:---|
| `Backlog` | Idea or task has been captured but is not ready for active work. |
| `Ready` | Issue is understood well enough to begin. |
| `In Progress` | Work has started on a branch. |
| `Blocked` | Work cannot continue until a decision, dependency, or fix is available. |
| `In Review` | Pull request has been opened and is waiting for validation or review. |
| `Done` | Pull request has been merged or the issue has otherwise been completed. |

Recommended flow:

1. Confirm the issue is still relevant.
2. Move or treat the issue as `Ready` before starting work.
3. Create a branch from the current `main` branch.
4. Keep commits focused on the issue.
5. After maintainer agreement and appropriate contribution access, open a pull request when the work is ready for review.
6. Include `Closes #<issue-number>` when the pull request fully completes the issue.
7. Merge only after validation passes and the scope is reviewed.

If work is exploratory or only partially addresses an issue, use `Related to #<issue-number>` instead of a closing keyword.

## Issue Triage Expectations

Issues are triaged on a best-effort basis by the maintainer.

Triage considers:

- Whether the issue is reproducible from the repository or generated template output.
- Whether the issue is a security, release, packaging, documentation, or runtime concern.
- Whether the behavior belongs in the reusable template rather than in a downstream application.
- Whether the report includes enough details to act on.
- Whether the proposed change can be validated by CI, tests, documentation review, or release checklist review.

Issues may be closed when they are duplicated, stale, unreproducible, out of scope, missing required information, or specific to a consuming application's custom deployment.

## Branch Naming

Use short branch names that include the issue number and the type of work.

Recommended patterns:

```text
feature/issue-<issue-number>-short-description
fix/issue-<issue-number>-short-description
docs/issue-<issue-number>-short-description
refactor/issue-<issue-number>-short-description
test/issue-<issue-number>-short-description
chore/issue-<issue-number>-short-description
```

## Commit Messages

Use concise imperative commit messages. Start with a verb such as `Add`, `Fix`, `Update`, `Document`, `Configure`, or `Refactor`, and include the issue number when practical.

## Pull Request Expectations

Pull requests should include:

- A short summary of the change.
- A validation or testing section.
- A closing issue reference when the work completes an issue.
- Notes about behavior changes, migration steps, or deployment impact when relevant.

Documentation-only changes may use a lighter validation note that states the change was documentation-only and links were reviewed.

## Pull Request Triage Expectations

Pull requests are reviewed for scope, CI health, maintainability, and release impact.

Before merge, the maintainer reviews whether:

- The pull request matches the linked issue or stated purpose.
- Required checks pass.
- Documentation is updated when behavior, packaging, governance, or workflow expectations change.
- Security-sensitive changes preserve safe defaults.
- Template packaging changes preserve expected scaffolded output.
- Release, workflow, security, and governance changes receive deliberate maintainer review.

Pull requests may be returned for revision when they are too broad, mix unrelated changes, lack validation, bypass documented release expectations, or create unclear downstream behavior.

Pull requests targeting `main` require Code Owner review when files match `.github/CODEOWNERS`.

If new reviewable commits are pushed after approval, GitHub dismisses the stale approval and the pull request must be reviewed again before merge.

General required approval counts are not currently enabled while the repository is maintained under the solo-maintainer model. Required approvals may be enabled later when additional maintainers are added.

## Validation Expectations

For runtime code changes, run:

```powershell
dotnet restore
dotnet build --configuration Release
dotnet test --configuration Release
```

For formatting-sensitive changes, run:

```powershell
dotnet format --verify-no-changes --verbosity minimal
```

For documentation changes, validate that new pages are included in navigation when needed, links work, examples are safe for public use, and runtime behavior is not changed unintentionally.

## Documentation Expectations

Update NCAT documentation when a change affects configuration behavior, middleware ordering, security defaults, authentication, authorization, data access, deployment, GitHub workflow, release process, template packaging, generated output, or another concrete runtime or repository contract.

Long-term architectural decisions should be captured in an Architecture Decision Record under `docs/adr`.

### Choose the Documentation Repository

`AsiBackbone/Learning` and NCAT have complementary documentation responsibilities. Before adding a new conceptual explanation, tutorial, comparison, or reference page, choose the repository based on what must remain authoritative.

| Put documentation in... | When the material primarily... |
|:---|:---|
| [AsiBackbone/Learning](https://asibackbone.github.io/Learning/) | Teaches general software architecture or ASP.NET Core concepts; defines educational terminology; presents tutorials or labs; compares alternatives and tradeoffs; or explains secure-by-default principles that are useful beyond NCAT. |
| **NCAT** | Documents template installation or options; generated structure; exact middleware order; concrete configuration keys; authentication or authorization defaults; EF Core implementation or migrations; deployment/runtime behavior; repository ADRs; package/public surface; release compatibility; or other behavior a consumer must be able to rely on for a specific NCAT version. |

> **Documentation ownership rule:** If a document primarily explains a general software-architecture principle, tradeoff, comparison, or teaching pattern, it belongs in Learning. If it documents what NetCoreApplicationTemplate generates, configures, guarantees, exposes, or records as a repository decision, it belongs in NCAT.

When both repositories are relevant:

1. Put the reusable architectural lesson, alternatives, and tradeoff discussion in Learning.
2. Keep the NCAT page focused on the repository's concrete choice, exact behavior, configuration, and operational consequences.
3. Link from NCAT to Learning for the broader lesson instead of growing a duplicate educational treatment.
4. Link from Learning to NCAT when a working implementation is useful as a reference specimen.

Learning does not define NCAT runtime behavior. Do not make an educational page the sole source for a template option, configuration key, generated contract, local ADR decision, or version-specific runtime behavior that NCAT consumers must rely on.

Direct references:

- [ASI Backbone Learning — published site](https://asibackbone.github.io/Learning/)
- [AsiBackbone/Learning — source repository](https://github.com/AsiBackbone/Learning)
- [NCAT Documentation Ownership](docs/articles/documentation-ownership.md)

### Preserve Public Documentation URLs

Treat an established NCAT documentation URL as a compatibility surface. When reusable educational content moves to Learning, preserve the existing NCAT path whenever practical as an implementation-focused page or concise transition page rather than deleting it.

For documentation moves or major refactors:

1. Verify the canonical Learning destination exists before changing the NCAT page.
2. Preserve the existing NCAT URL when it has been published, linked from a README or ADR, referenced by Learning, or may be indexed/bookmarked externally.
3. Keep enough NCAT-specific content at that URL to state the current implementation contract and link outward for broader education.
4. Update inbound links only after the continuity path is in place.
5. Do not create a circular canonical-link pattern where an NCAT transition page sends readers to Learning and the Learning page sends them back to NCAT as its sole destination. Learning may link back to NCAT as an implementation specimen, while NCAT remains authoritative for runtime/template/ADR truth.
6. Keep release, migration, ADR, and other historical evidence available at stable paths or through an explicit archive/transition strategy.

The [Documentation Link Validation workflow](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/main/.github/workflows/link-validation.yml) builds the NCAT DocFX site, checks important NCAT-to-Learning links and generated reference surfaces, and validates selected Learning-to-NCAT backlinks. Documentation pull requests should keep that workflow green.

## Dependency Update Expectations

Dependency update pull requests should be reviewed like other pull requests. Confirm CI passes, review release notes for major updates, treat security updates as higher priority, and be careful with authentication, EF Core, middleware, logging, telemetry, and GitHub Actions updates.

## Branch Cleanup

`main` is the only permanently retained branch. Topic, documentation, dependency,
and `release/*` branches are short-lived working branches and are not retained
after their pull requests merge. Immutable tags, GitHub Releases, release
artifacts, and the merge commit on `main` preserve release identity and evidence;
a merged release branch does not.

The repository setting **Automatically delete head branches** is enabled. GitHub
therefore deletes an unprotected head branch after its pull request merges. If a
branch is not eligible for automatic deletion, delete it manually after verifying:

- Its pull request is merged and the intended changes are present on `main`.
- It contains no unique unresolved work that needs a separate pull request.
- For a legacy merged release branch, the corresponding immutable version tag and
  published GitHub Release exist before cleanup.

An active branch may remain only while its pull request or explicitly documented
follow-up work is open. Delete it when that work is complete. Any proposal for a
permanent non-`main` branch must document its purpose and protection model before
the branch is retained.

For local cleanup:

```powershell
git fetch --prune
git branch --merged
```

## Security Notes

Do not commit private operational values or credentials. Use environment variables, user secrets, or approved secret stores for sensitive configuration.

## v2.x Maintainer Security Profile

The current `2.x` line operates under a solo-maintainer security profile with automated NuGet and container publication already treated as normal repository operations. The earlier v1.x publication triggers are no longer the governance boundary.

The profile requires protected pull-request flow for `main`, required status checks, Code Owner review for owned-path changes where GitHub can enforce it, stale-approval dismissal, secret scanning, secret-scanning push protection, Dependabot security updates, least-privilege workflow permissions, and protected publishing environments.

Because there is only one maintainer, the profile deliberately keeps the general required approval count at zero, keeps approval of the most recent reviewable push disabled, and defers required signed commits. Those controls require either an independent reviewer or a repository-wide signing policy and would otherwise block routine maintainer work. The `main` ruleset has no bypass actors: every change, including the maintainer's, reaches `main` through a pull request that satisfies the ruleset, and direct pushes to `main` are blocked for everyone.

Short-lived `release/*` branches are preparation branches rather than a separate trust boundary. Release changes must merge through protected `main`, and release tags that trigger package or container publication must point to the merged `main` commit.

The complete control matrix, secret-pattern policy, recovery and escalation path, publishing boundaries, and transition criteria are documented in [Repository Security Profile](docs/articles/repository-security-profile.md).

Move beyond the solo-maintainer profile when another maintainer receives write-or-higher repository access, independent review becomes routinely available, publication authority expands, organizational policy requires two-person controls, or a security or recovery incident shows that the current model is insufficient.

## GitHub Actions Supply-Chain Policy

GitHub Actions workflows should use explicit workflow or job-level permissions, default to read-only access unless more is required, use repository or environment secrets for publish credentials, pin actions to full commit SHAs when practical, and review action updates before merging.

## Related Documentation

- [Code of Conduct](CODE_OF_CONDUCT.md)
- [Community Standards](COMMUNITY_STANDARDS.md)
- [Developer Certificate of Origin](DCO.md)
- [Accessibility](ACCESSIBILITY.md)
- [Project Roadmap](ROADMAP.md)
- [Governance](GOVERNANCE.md)
- [Support Policy](SUPPORT.md)
- [Maintainers](MAINTAINERS.md)
- [Security Policy](SECURITY.md)
- [GitHub Workflow](docs/articles/github-workflow.md)
- [Repository Security Profile](docs/articles/repository-security-profile.md)
- [Configuration](docs/articles/configuration.md)
- [Deployment Notes](docs/articles/deployment.md)
- [Architecture Decision Records](docs/adr/index.md)

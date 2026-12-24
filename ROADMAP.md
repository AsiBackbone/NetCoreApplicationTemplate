# Project Roadmap

## December 2026 through December 2027

NetCoreApplicationTemplate provides a reusable, production-oriented ASP.NET Core baseline. This roadmap describes the project's intended direction for at least the next year. It is a planning statement rather than a guaranteed release schedule; security findings, platform changes, and maintainer capacity may change sequencing.

## Planned work

During this period, the project intends to:

- Complete the protected release and post-publication verification of the 3.0/.NET 11 baseline.
- Service supported .NET SDK, ASP.NET Core, NuGet, GitHub Actions, container, and operating-system dependencies.
- Remediate security vulnerabilities and maintain the repository's secure-development and supply-chain controls.
- Correct reproducible template, package, generated-application, documentation, accessibility, and localization defects.
- Preserve repeatable package generation, clean-consumer validation, signed release evidence, SBOMs, provenance, and generated-scaffold verification.
- Maintain automated build, test, coverage, static analysis, dependency review, DAST, documentation, accessibility, and release validation.
- Improve documentation accuracy and generated-application operational guidance where validation identifies a concrete gap.
- Preserve backward compatibility within each supported major release wherever practical.
- Continue security, dependency, and documentation servicing for the supported 2.x/.NET 10 line under `SUPPORT.md`.

## Consumer maintenance plan for release/3.0.0

Work through these nine items in order on `release/3.0.0`. Dependencies identify the specific outputs each item uses. This plan draws on the [RCDS baseline refresh procedure](https://github.com/cdcavell/RCDS/blob/fc5d2a6778c2f18921e3c423b55c8d35f4e32634/eng/repository-controls/refresh-ncat-baseline.md). It describes proposed work and does not change release gates or authorize automatic updates to consumer applications.

### 1. Document upgrades for generated applications

- **Scope** — Show maintainers how to separate template changes from local edits, review a version change, validate the result and recover from a failed upgrade.
- **Dependencies** — Existing packaging guide, supported SDKs and two identified package versions. Identify any framework migration separately.
- **Deliverables** — An upgrade guide linked from the README and packaging guide, with a worked cookie/SQLite example and rollback instructions.
- **Acceptance criteria** — A reviewer can reproduce the original scaffold, compare it with the candidate, retain a customized page, pass locked restore, build and tests, then restore the original working state. The guide explains when to stop if the original inputs cannot be verified.

### 2. Document optional baseline branches and protections

- **Scope** — Offer a lightweight two-directory comparison and a protected branch for teams keeping pristine generated output. Keep repository settings under consumer control.
- **Dependencies** — Item 1 supplies the generation inputs and validation steps.
- **Deliverables** — A branch and tag diagram, sample protection settings, and a procedure for reviewing the baseline separately from application integration.
- **Acceptance criteria** — In a disposable repository, reproduce the old tag, generate the candidate twice with identical normalized trees, and verify that the baseline diff excludes application edits. Demonstrate that a mismatched old tree stops the refresh and explain how to resolve integration conflicts.

### 3. Build a read-only template comparison utility

- **Scope** — Generate both versions in isolated directories using the same application name and provider options. Preserve the user's template registrations and working tree.
- **Dependencies** — Items 1 and 2 define inputs and comparison rules. Reuse the existing option matrix and scaffold manifest checks where applicable.
- **Deliverables** — A maintainer PowerShell script, usage examples, automated tests, a Markdown report and an optional Git patch for review.
- **Acceptance criteria** — Identical inputs produce an empty diff. Fixtures report additions, deletions, edits, dependency changes and configuration changes. Invalid options or failed generation return a nonzero exit code. Verify that success and failure leave the source tree and installed templates unchanged.

### 4. Test upgrades with consumer customizations

- **Scope** — Exercise a previous package and a locally packed candidate in a disposable cookie/SQLite application. Include a custom library, project reference, package dependency, application version and edited Razor page.
- **Dependencies** — Item 3 provides the delta. Pin both inputs and required SDKs. Label cross-major migration steps explicitly when no earlier 3.x package exists.
- **Deliverables** — A repeatable integration fixture, CI invocation and diagnostic report identifying the versions and any conflicts.
- **Acceptance criteria** — Apply the reviewed delta only to the fixture. Verify all five customizations, locked restore, Release build and passing tests. Demonstrate a failing case by dropping the custom reference and a conflict case that leaves the edited page intact.

### 5. Evaluate optional template generation metadata

- **Scope** — Assess whether recording package identity, version, application name and provider options improves reproducibility. Compare an opt-in file with an external maintenance record.
- **Dependencies** — Items 3 and 4 establish the inputs needed for comparison and the cost of missing information.
- **Deliverables** — A decision record with a sample schema, privacy review, compatibility assessment and recommendation to adopt, defer or decline.
- **Acceptance criteria** — Reproduce the fixture from sample inputs, document handling of missing or stale records, and exclude credentials, secrets and machine paths. Verify unchanged default output. Record any implementation as a separate decision.

### 6. Explain dependency and lock-file reconciliation

- **Scope** — Preserve application identity and internal references while adopting upstream package changes. Explain how to reconcile central versions before regenerating locks.
- **Dependencies** — Use the guide from item 1, the fixture from item 4 and the version distinction assessed in item 5.
- **Deliverables** — A worked conflict example, restore commands and a checklist for build properties, project references and lock-file diffs.
- **Acceptance criteria** — Use distinct template and application versions. Verify that regenerated locks retain the application's internal version ranges and custom dependencies. Confirm a subsequent locked restore leaves the files unchanged and demonstrate detection of a stale lock.

### 7. Evaluate DocFX publication regression coverage

- **Scope** — Compare existing checks with risks involving navigation, internal links, assets, escaping and unsafe URL schemes in published HTML.
- **Dependencies** — Existing strict DocFX workflows and documentation produced in items 1, 2 and 6.
- **Deliverables** — A coverage table identifying each existing check, uncovered cases and recommended tests. Add focused regression fixtures for confirmed gaps.
- **Acceptance criteria** — Map each risk to a reproducible check or documented limitation. Show each new test failing on a broken fixture and passing after correction. Build the documentation with warnings treated as errors.

### 8. Publish a public feature tutorial

- **Scope** — Add one explicitly anonymous, read-only feature to a disposable secured application using a custom library. Preserve the authorization fallback and existing protections.
- **Dependencies** — Reuse the cookie fixture pattern from item 4 and publication checks from item 7.
- **Deliverables** — A linked tutorial, sample code and executable access tests with expected responses.
- **Acceptance criteria** — An anonymous visitor can reach the example and receives the expected challenge on a protected route. An authorized user can reach that route. Verify applicable security headers and confirm the example does not ship in the default scaffold.

### 9. Publish an independent technical evaluation guide

- **Scope** — Help external reviewers assess template claims, reproduce evidence and identify remaining application-owner responsibilities.
- **Dependencies** — Use the procedures, decisions, tests and examples from items 1 through 8.
- **Deliverables** — A reviewer guide linked from the README, a claim-to-evidence table and a findings template covering versions, expected results, observed results and limitations.
- **Acceptance criteria** — A reviewer starting from a clean environment can identify the package and SDK, reproduce the comparison and access tests, and record deviations. Each claim links to evidence or explicitly identifies an unverified assumption. Distinguish automated results from independent review and deployment approval.

## Work not planned

During this period, the project does not intend to:

- Add application-specific business features or domain workflows.
- Add new application-layer subsystems without a separately approved and documented project decision.
- Expand template options or configuration surfaces solely for speculative flexibility.
- Automatically modify applications that were generated by an earlier template version.
- Replace consuming applications' deployment, identity-provider, secret-management, authorization, database, accessibility, localization, or operational review responsibilities.
- Migrate a supported release line to a non-LTS .NET release without a separately reviewed compatibility and support decision.
- Promise a fixed release calendar or release unfinished work to meet a date.

## Release-line direction

### 3.x / .NET 11

The 3.x line is the next major baseline. After 3.0.0 is published and verified, work will prioritize stability, security, dependency servicing, generated-output correctness, and documentation rather than broad feature expansion. Breaking generated-application or package changes require a future major-version decision.

### 2.x / .NET 10

The 2.x line is feature-complete. Its planned work is limited to security fixes, dependency servicing, reproducible defect corrections, and documentation-critical changes while it remains supported. New template options, configuration surfaces, and runtime capabilities are out of scope for that line.

## Review and change process

Maintainers review this roadmap at least annually and when the supported .NET baseline, project scope, or release strategy materially changes. Significant changes follow the decision process in [GOVERNANCE.md](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/main/GOVERNANCE.md), and concrete work is tracked through public issues, pull requests, and release records.

Last reviewed: 2026-12-05.

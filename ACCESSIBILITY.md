# Accessibility

NetCoreApplicationTemplate aims for its project documentation and generated web baseline to follow WCAG 2.2 Level AA practices where they apply. Accessibility is a continuing engineering responsibility rather than a one-time certification, and consuming applications remain responsible for validating their completed content, workflows, branding, and third-party integrations.

## Project scope

The project maintains accessibility expectations for:

- The generated landing, authentication, access-denied, and browser error pages.
- The published DocFX documentation site.
- Repository contribution templates and public project documentation under the capabilities provided by GitHub.

The generated baseline provides semantic landmarks and headings, document language and direction metadata, keyboard-visible focus, a skip link, responsive layouts, high-contrast-compatible controls, and user-facing text that can be localized. Application-specific pages added after generation are outside the project's direct control.

## Validation

Automated repository and integration tests check the generated document shell, language and direction metadata, skip-link target, semantic main landmark, non-positive tab order, focus styling, forced-colors behavior, and localization response metadata. The strict DocFX landing-page validator checks the published site's language metadata, labeled search, skip link, main target, and generated-page security and metadata contracts.

Before a stable release that changes user interface or documentation presentation, maintainers should also record:

- Keyboard-only navigation of the generated application and documentation site.
- A screen-reader review with NVDA, VoiceOver, Orca, TalkBack, or another screen reader appropriate to the target platform.
- Text and interactive-control contrast review.
- Zoom and responsive-layout review at 200% or greater.
- Any known limitations and their tracking issues.

Automated checks cannot establish full WCAG conformance or replace testing with people who use assistive technology.

## Reporting an accessibility problem

Report reproducible accessibility defects through the repository's [bug report form](https://github.com/AsiBackbone/NetCoreApplicationTemplate/issues/new?template=bug_report.yml). Include the affected URL or generated route, browser and assistive technology, expected behavior, actual behavior, and reproduction steps. Report security-sensitive details privately through [SECURITY.md](SECURITY.md).

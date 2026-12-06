# Accessibility

> **Scope:** This article documents the accessibility contract maintained by NCAT. A generated application must still validate its application-specific content, workflows, branding, and integrations.

NCAT targets applicable WCAG 2.2 Level AA practices for its generated browser pages and published DocFX site. The generated baseline includes semantic landmarks and headings, culture-aware language and text direction, keyboard-visible focus, a skip link, responsive presentation, forced-colors support, and localizable user-facing text.

The complete project policy, validation expectations, reporting route, and limitations are in [`ACCESSIBILITY.md`](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/main/ACCESSIBILITY.md).

## Generated-application responsibilities

Applications created from the template should preserve the document shell and then validate every added page and workflow for:

- Keyboard access and logical focus order.
- Programmatic names, roles, states, labels, and error associations.
- Heading, landmark, table, and list structure.
- Text, non-text, and interactive-control contrast.
- Zoom, reflow, motion, forced-colors, and touch-target behavior.
- Screen-reader output and reading order.
- Localized text expansion, right-to-left presentation, and culture-sensitive values.

Automated tests catch regressions in known contracts but cannot prove conformance. Record manual keyboard and screen-reader results for release-affecting UI changes.

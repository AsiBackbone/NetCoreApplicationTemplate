## Summary

- 
- 
- 

## Validation

- [ ] Documentation-only change.
- [ ] Ran `dotnet build --configuration Release`.
- [ ] Ran `dotnet test --configuration Release`.
- [ ] Ran `dotnet format NetCoreApplicationTemplate.slnx --verify-no-changes --verbosity minimal`.
- [ ] Ran `dotnet tool run docfx -- .\\docs\\docfx.json --warningsAsErrors`.
- [ ] Not applicable / explained below.

## Contribution certification

- [ ] Every non-trivial human-authored commit includes a `Signed-off-by` trailer matching its author, as required by [DCO.md](../DCO.md).
- [ ] Not applicable — this pull request contains only exempt repository-platform merge commits or identified automation commits.

## Documentation Guardrails

For documentation changes:

- [ ] Ownership reviewed: general architecture principles, tradeoffs, comparisons, and teaching belong in Learning; concrete NCAT template/runtime/ADR truth remains in NCAT.
- [ ] Existing published NCAT documentation URLs are preserved, or the continuity/transition strategy is explained below.
- [ ] NCAT/Learning cross-links were reviewed and do not create a circular canonical-link or redirect pattern.
- [ ] Not applicable — this pull request does not change documentation ownership, URLs, or cross-repository links.

## Issue Link

Closes #

## Notes

Add any deployment notes, migration notes, screenshots, continuity notes, or review context here.

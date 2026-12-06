# Developer Certificate of Origin

NetCoreApplicationTemplate uses the [Developer Certificate of Origin, Version 1.1](https://developercertificate.org/) as its contribution-authorization mechanism.

By adding a `Signed-off-by` trailer to a commit, a contributor certifies that contribution under the Developer Certificate of Origin. The sign-off is a legal certification, not a substitute for a cryptographic commit signature and not a statement that the project accepts the contribution.

Create a signed-off commit with:

```text
git commit --signoff
```

The resulting commit message must contain a trailer matching the commit author:

```text
Signed-off-by: Contributor Name <contributor@example.com>
```

Every non-trivial human-authored commit created after adoption of this policy must carry the trailer. Merge commits produced by the repository platform and commits authored by identified automation accounts are exempt because they do not represent a separate human contribution; the human-authored changes they integrate remain subject to this policy.

The prospective enforcement boundary is recorded in `.dco.json`. Repository automation validates every non-exempt commit after that boundary. Maintainers must not disable or bypass the check to accept an unsigned human contribution.

See [CONTRIBUTING.md](CONTRIBUTING.md) for the contribution process and instructions for correcting a missing sign-off.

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

The email address must match the commit author's. The name may be written differently, because GitHub merges can use a
different form of the author's name than local commits do. Keep the whole trailer on one line.

Every non-trivial human-authored commit created after adoption of this policy must carry the trailer. Merge commits produced by the repository platform and commits authored by identified automation accounts are exempt because they do not represent a separate human contribution; the human-authored changes they integrate remain subject to this policy.

The prospective enforcement boundary is recorded in `.dco.json`. On a long-lived branch, repository automation
validates every non-exempt commit on the first-parent path after that boundary. A merge does not retroactively apply
this branch's later adoption boundary to commits imported from another branch; those commits remain governed by the
source branch's contribution checks. The merge commit itself is exempt as described above, while every direct human
commit on the governed branch remains in scope. Maintainers must not disable or bypass the check to accept an unsigned
human contribution.

`enforcementBaseCommit` is the boundary for `release/3.0.0`. Because `main` accepts only squash merges, that commit does
not become part of `main`'s history. `additionalBaseCommits` therefore records the boundary for `main`: its last commit
before the 3.0.0 merge. Validation uses every recorded boundary that is an ancestor of the checked commit and fails if
there is none.

If an unsigned commit has already reached a protected branch whose history cannot be rewritten, its author may certify it
afterwards. Add the commit's full 40-character hash, the author's exact name and email, and the certification date to
`retroactiveSignOffs` in `.dco.json` through a reviewed pull request. Only the commit's author can make that
certification; nobody else may add it without the author's explicit direction. Each record covers one commit and does not
change the enforcement boundary. Correct unpublished commits with `git commit --amend --signoff` instead.

See [CONTRIBUTING.md](CONTRIBUTING.md) for the contribution process and instructions for correcting a missing sign-off.

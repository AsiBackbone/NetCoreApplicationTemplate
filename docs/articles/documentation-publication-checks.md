# Documentation Publication Checks

This page maps the risks of publishing broken or unsafe documentation to the check that catches each one. It covers navigation, internal links, assets, escaping, and unsafe URL schemes in the HTML that DocFX generates.

The results come from DocFX 2.81.0 and Lychee 0.24.2. Each risk was tested by adding a deliberately broken page or navigation entry to a small DocFX site that uses this repository's templates, then running the existing checks on it.

## The checks

| Check | What it reads | Where it runs |
|:---|:---|:---|
| **Strict DocFX build**: `docfx docs/docfx.json --warningsAsErrors` | Markdown, navigation, and API metadata | Link validation and publishing workflows |
| **Offline link check**: Lychee with `lychee.toml` | Local links in the built HTML and selected Markdown files | Link validation workflow, on pull requests and pushes |
| **Online link check**: Lychee | The same files, plus external URLs | Link validation workflow, weekly and on demand |
| **Landing-page validator**: `scripts/Validate-LandingPage.ps1` | Homepage content, and the Content Security Policy and scripts on every page | Link validation and publishing workflows |
| **API reference validator**: `scripts/Validate-ApiReference.ps1` | Namespaces in the generated API navigation | Link validation and publishing workflows |
| **Published-site validator**: `scripts/Validate-PublishedSite.ps1` | Every built page and `toc.json` navigation file | Link validation and publishing workflows |

The published-site validator was added to close the gaps below. The other checks already existed. `scripts/Validate-DocFxStrictBuild.ps1` fails CI if a workflow stops building with warnings as errors.

The link validation workflow runs on pull requests that change documentation or anything under `src/`, because DocFX builds the API reference from that source and its comments.

## Coverage

"New" marks a gap that the earlier checks missed and the published-site validator now reports.

### Navigation

| Risk | Caught by |
|:---|:---|
| Relative entry points to a missing file, folder, or anchor, or uses the wrong case | Strict DocFX build |
| Full published URL in navigation points to a missing page or anchor | **New**: published-site validator checks the target in the built site |
| API namespace is missing or unexpected | API reference validator |
| Page is published but nothing links to it | **New**: published-site validator |
| Entry uses an unsafe URL scheme | **New**: published-site validator |

### Internal links

| Risk | Caught by |
|:---|:---|
| Relative link to a missing file or anchor, in Markdown or raw HTML | Strict DocFX build |
| Unresolved `<xref:...>` reference | Strict DocFX build |
| Unresolved `cref`, or a broken relative link, in an API comment | Strict DocFX build |
| Full `https://asibackbone.github.io/NetCoreApplicationTemplate/...` URL to a missing page or anchor | **New**: published-site validator. Previously the online check found a missing page only after merge, and never checked the anchor |
| Root-relative link such as `/README.md`, which leaves the site's path once published | **New**: published-site validator. The offline check accepts it when the file exists in the repository |
| Link with an empty destination | **New**: published-site validator |

### Assets

| Risk | Caught by |
|:---|:---|
| Missing image, or a file that is not a DocFX resource | Strict DocFX build |
| Missing `srcset` image | Offline link check |
| Remote image in a `srcset` candidate, including a list without spaces after descriptors and commas | **New**: published-site validator |
| Script from another origin | Landing-page validator |
| Image, frame, media, or stylesheet from another origin, which the Content Security Policy blocks | **New**: published-site validator |

### Escaping

| Risk | Caught by |
|:---|:---|
| Inline script or event handler that the policy does not allow | Landing-page validator |
| Type name such as `List<string>` outside a code span, which a browser reads as a tag and hides | **New**: published-site validator |
| Page title or structured data that a template change leaves unescaped | **New**: published-site validator. The landing-page validator checks only the homepage's structured data |
| Empty or malformed JSON in a structured data block | **New**: published-site validator checks JSON syntax. It does not validate the JSON-LD vocabulary |

### URL schemes

| Risk | Caught by |
|:---|:---|
| `javascript:` in page markup | Landing-page validator |
| Any other scheme except `https:` and `mailto:`, including `data:`, `vbscript:`, `file:`, and `http:` | **New**: published-site validator |
| `<meta http-equiv="refresh">` inside page content | **New**: published-site validator |

## C# examples

DocFX publishes C# code without compiling it. CI builds and runs the examples in these articles in a generated application:

| Article | Source of the code | Script |
|:---|:---|:---|
| [Add a Public Feature](public-feature-tutorial.md) | `examples/public-notices` | `eng/Test-PublicFeatureExample.ps1` |
| [Audit Accountability Integration](audit-accountability-integration.md) | `examples/audit-articles` | `eng/Test-ArticleExamples.ps1` |
| [Durable Audit-Completion Outbox](audit-completion-outbox.md) | `examples/audit-articles` | `eng/Test-ArticleExamples.ps1` |
| [Audit Reconciliation, Integrity Health, and Recovery](audit-reconciliation.md) | `examples/audit-articles` | `eng/Test-ArticleExamples.ps1` |
| [DbContext Audit State Isolation](dbcontext-audit-state-isolation.md) | `examples/audit-articles` | `eng/Test-ArticleExamples.ps1` |

Both scripts fail when the code in an article differs from its source. Change both together. To run the article check from the repository root:

```powershell
./eng/Test-ArticleExamples.ps1
```

Examples in other articles are not compiled. Most are short fragments.

## Known limitations

These risks have no automated check. Review them by hand.

| Risk | Why it is not checked |
|:---|:---|
| Undefined Markdown reference such as `[text][missing]`, or a mistyped alert such as `[!NOPE]` | DocFX publishes them as ordinary text without a warning |
| Unresolved `@Uid` shorthand | DocFX leaves it as text, because it can also be an account name. Use `<xref:...>`, which DocFX does check |
| Type name that is also an HTML element, such as `Task<Data>` | It cannot be told apart from intended markup |
| Missing image in a CSS `url(...)` | No current page or stylesheet in this repository uses one |
| Navigation built by JavaScript, search, and visual layout | The checks read files and do not run a browser |
| External sites that change or go offline | Only the weekly online check requests them |

## Run the checks locally

From the repository root:

```powershell
dotnet tool restore
dotnet tool run docfx -- docs/docfx.json --warningsAsErrors
./scripts/Validate-LandingPage.ps1 -SiteDirectory ./docs/_site
./scripts/Validate-ApiReference.ps1 -SiteDirectory ./docs/_site
New-Item -ItemType Directory -Path ./docs/_site/coverage -Force
Set-Content ./docs/_site/coverage/index.html '<!doctype html><title>Coverage placeholder</title>'
./scripts/Validate-PublishedSite.ps1 -SiteDirectory ./docs/_site
```

The coverage page stands in for the report that the publishing workflow adds after the DocFX build. The navigation links to it, so the validator expects it.

To test the validator itself:

```powershell
./scripts/Validate-PublishedSite.ps1 -SelfTest
```

The self-test builds a small site for each defect. The broken version must report that defect and nothing else, and the corrected version must pass.

## When the published-site validator fails

- **No page links to it**: add the page to `docs/articles/toc.yml`, or link it from a related page.
- **Not an allowed HTML element**: put type names in a code span. In API comments, use `<c>` or `<see cref="..."/>`. If the element is intentional, add it to the list in the script.
- **The Content Security Policy blocks it**: add the file under `docs/images` and link to that copy.
- **Scheme is not allowed**: use an `https:` URL. Show an example URL, such as a local address, in a code span.

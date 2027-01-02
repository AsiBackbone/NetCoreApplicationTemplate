namespace ProjectTemplate.Web.Tests;

/// <summary>
/// Checks that apply to this repository's own sources rather than to generated application behavior.
/// </summary>
/// <remarks>
/// These read files from the repository working tree, including <c>.template.content</c>, which exists only here and
/// never in a generated project. They are excluded from the template for that reason: a consumer running them would
/// be asserting things about a layout they do not have, or about coding choices that are theirs to make.
/// </remarks>
public sealed class RepositoryLintTests
{
    private static readonly string[] _unsafeRawSqlPatterns =
    [
        "FromSqlRaw",
        "ExecuteSqlRaw",
        "SqlQueryRaw",
        "CommandText",
        "CreateCommand",
        "new SqlCommand"
    ];

    /// <summary>
    /// Verifies that repository sources avoid raw SQL and manual command construction patterns.
    /// </summary>
    /// <remarks>
    /// This is a convention for the template's own code. A generated application may have a legitimate reason to use
    /// ADO.NET directly, which is why this check does not ship.
    /// </remarks>
    [Fact]
    public void SourceFiles_DoNotUseUnsafeRawSqlOrManualCommandConstructionPatterns()
    {
        string solutionRoot = GetSolutionRoot();

        string[] searchRoots =
        [
            Path.Combine(solutionRoot, "src"),
            Path.Combine(solutionRoot, ".template.content", "src")
        ];

        List<string> violations = [];

        foreach (string searchRoot in searchRoots.Where(Directory.Exists))
        {
            foreach (string filePath in Directory.EnumerateFiles(searchRoot, "*.cs", SearchOption.AllDirectories))
            {
                string source = File.ReadAllText(filePath);

                foreach (string pattern in _unsafeRawSqlPatterns)
                {
                    if (source.Contains(pattern, StringComparison.Ordinal))
                    {
                        violations.Add($"{Path.GetRelativePath(solutionRoot, filePath)} contains '{pattern}'.");
                    }
                }
            }
        }

        Assert.True(
            violations.Count == 0,
            "Unsafe raw SQL or manual command construction patterns were found. " +
            "Prefer LINQ, FromSqlInterpolated, ExecuteSqlInterpolated, or explicit DbParameter usage for dynamic values." +
            Environment.NewLine +
            string.Join(Environment.NewLine, violations));
    }

    /// <summary>
    /// Verifies that no repository appsettings file carries a stale OpenTelemetry service version value.
    /// </summary>
    /// <remarks>
    /// Reads both <c>src</c> and the <c>.template.content</c> overlay, so it only makes sense in this repository.
    /// </remarks>
    [Fact]
    public void Appsettings_DoNotContainStaleOpenTelemetryServiceVersion()
    {
        string solutionRoot = GetSolutionRoot();

        List<string> appsettingsPaths = [];

        string srcDirectory = Path.Combine(solutionRoot, "src");

        if (Directory.Exists(srcDirectory))
        {
            appsettingsPaths.AddRange(
                Directory.EnumerateFiles(srcDirectory, "appsettings.json", SearchOption.AllDirectories));
        }

        string templateContentAppsettings = Path.Combine(
            solutionRoot,
            ".template.content",
            "src",
            "ProjectTemplate.Web",
            "appsettings.json");

        if (File.Exists(templateContentAppsettings))
        {
            appsettingsPaths.Add(templateContentAppsettings);
        }

        Assert.NotEmpty(appsettingsPaths);

        foreach (string appsettingsPath in appsettingsPaths.Distinct(StringComparer.OrdinalIgnoreCase))
        {
            string appsettings = File.ReadAllText(appsettingsPath);

            Assert.DoesNotContain(
                "\"ServiceVersion\": \"0.3.1\"",
                appsettings,
                StringComparison.Ordinal);
        }
    }

    /// <summary>
    /// Verifies that repository and generated-scaffold restores use only nuget.org, without credentials for a private
    /// package source, and that package source mapping routes every package ID to nuget.org.
    /// </summary>
    /// <param name="relativePath">The NuGet configuration path relative to the repository root.</param>
    [Theory]
    [InlineData("nuget.config")]
    [InlineData(".template.content/nuget.config")]
    public void NuGetConfig_UsesOnlyNuGetOrgWithSourceMapping(string relativePath)
    {
        string solutionRoot = GetSolutionRoot();
        string nugetConfigPath = Path.Combine(solutionRoot, relativePath);
        var configuration = System.Xml.Linq.XDocument.Load(nugetConfigPath);

        System.Xml.Linq.XElement packageSources = Assert.Single(configuration.Descendants("packageSources"));
        Assert.Single(packageSources.Elements("clear"));

        System.Xml.Linq.XElement source = Assert.Single(packageSources.Elements("add"));
        Assert.Equal("nuget.org", source.Attribute("key")?.Value);
        Assert.Equal("https://api.nuget.org/v3/index.json", source.Attribute("value")?.Value);

        System.Xml.Linq.XElement mapping = Assert.Single(configuration.Descendants("packageSourceMapping"));
        System.Xml.Linq.XElement mappedSource = Assert.Single(mapping.Elements("packageSource"));
        Assert.Equal("nuget.org", mappedSource.Attribute("key")?.Value);
        System.Xml.Linq.XElement pattern = Assert.Single(mappedSource.Elements("package"));
        Assert.Equal("*", pattern.Attribute("pattern")?.Value);
    }

    /// <summary>
    /// Verifies that argument-free dotnet commands resolve the repository solution.
    /// </summary>
    [Fact]
    public void RepositoryRoot_HasSingleBuildEntryPoint()
    {
        string solutionRoot = GetSolutionRoot();

        Assert.Single(Directory.EnumerateFiles(solutionRoot, "*.slnx", SearchOption.TopDirectoryOnly));
        Assert.Empty(Directory.EnumerateFiles(solutionRoot, "*.*proj", SearchOption.TopDirectoryOnly));
    }

    /// <summary>
    /// Verifies that CI enforces its reviewed egress allow-lists by default while retaining an explicit audit-mode
    /// diagnostic override.
    /// </summary>
    [Fact]
    public void CiWorkflow_DefaultsHardenRunnerToBlockAndRetainsAuditOverride()
    {
        string solutionRoot = GetSolutionRoot();
        string workflow = File.ReadAllText(Path.Combine(solutionRoot, ".github", "workflows", "ci.yml"));

        Assert.Contains("default: block", workflow, StringComparison.Ordinal);
        Assert.Contains("- audit", workflow, StringComparison.Ordinal);
        Assert.Contains(
            "EGRESS_POLICY: ${{ github.event.inputs.egress_policy || 'block' }}",
            workflow,
            StringComparison.Ordinal);
        Assert.DoesNotContain(
            "EGRESS_POLICY: ${{ github.event.inputs.egress_policy || 'audit' }}",
            workflow,
            StringComparison.Ordinal);
        Assert.Matches(@"(?m)^  ALLOWED_ENDPOINTS_DOTNET: >-$", workflow);
        Assert.Matches(@"(?m)^  ALLOWED_ENDPOINTS_SMOKE: >-$", workflow);
        Assert.Equal(2, workflow.Split("- name: Confirm unlisted egress is blocked").Length - 1);
    }

    /// <summary>
    /// Verifies that SQL Server provider validation, which runs pull-request code, blocks unlisted egress by default.
    /// </summary>
    [Fact]
    public void ProviderValidationWorkflow_DefaultsHardenRunnerToBlock()
    {
        string workflow = File.ReadAllText(Path.Combine(
            GetSolutionRoot(),
            ".github",
            "workflows",
            "provider-integration-validation.yml"));

        Assert.Contains("default: block", workflow, StringComparison.Ordinal);
        Assert.Contains(
            "egress-policy: ${{ github.event.inputs.egress_policy || 'block' }}",
            workflow,
            StringComparison.Ordinal);
        Assert.Matches(@"(?m)^          allowed-endpoints: >-\r?$", workflow);
    }

    /// <summary>
    /// Verifies that stable publication scans the exact retained container artifact before the protected NuGet job
    /// starts, and that container publication reuses that artifact instead of rebuilding it after approval.
    /// </summary>
    [Fact]
    public void StableRelease_ScansExactContainerBeforeNuGetPublication()
    {
        string solutionRoot = GetSolutionRoot();
        string stableWorkflow = File.ReadAllText(Path.Combine(
            solutionRoot,
            ".github",
            "workflows",
            "publish-stable-release.yml"));
        string containerWorkflow = File.ReadAllText(Path.Combine(
            solutionRoot,
            ".github",
            "workflows",
            "publish-container.yml"));

        int prepareContainerIndex = stableWorkflow.IndexOf("  prepare-container:", StringComparison.Ordinal);
        int publishPackageIndex = stableWorkflow.IndexOf("  publish-template-package:", StringComparison.Ordinal);
        int publishContainerIndex = stableWorkflow.IndexOf("  publish-container:", StringComparison.Ordinal);
        int updateReadmeIndex = stableWorkflow.IndexOf("  update-readme:", StringComparison.Ordinal);

        Assert.True(
            prepareContainerIndex >= 0 &&
            publishPackageIndex > prepareContainerIndex &&
            publishContainerIndex > publishPackageIndex &&
            updateReadmeIndex > publishContainerIndex);
        Assert.Contains("- prepare-container", stableWorkflow[publishPackageIndex..publishContainerIndex], StringComparison.Ordinal);
        Assert.Contains("- prepare-container", stableWorkflow[publishContainerIndex..], StringComparison.Ordinal);
        Assert.Contains("scan_only: true", stableWorkflow[prepareContainerIndex..publishPackageIndex], StringComparison.Ordinal);
        Assert.Contains("reuse_prepared_artifacts: true", stableWorkflow[publishContainerIndex..], StringComparison.Ordinal);

        string prepareContainerJob = stableWorkflow[prepareContainerIndex..publishPackageIndex];
        Assert.Contains("actions: read", prepareContainerJob, StringComparison.Ordinal);
        Assert.Contains("artifact-metadata: write", prepareContainerJob, StringComparison.Ordinal);
        Assert.Contains("attestations: write", prepareContainerJob, StringComparison.Ordinal);
        Assert.Contains("contents: write", prepareContainerJob, StringComparison.Ordinal);
        Assert.Contains("id-token: write", prepareContainerJob, StringComparison.Ordinal);
        Assert.Contains("packages: write", prepareContainerJob, StringComparison.Ordinal);
        Assert.Contains("security-events: write", prepareContainerJob, StringComparison.Ordinal);

        string publishContainerJob = stableWorkflow[publishContainerIndex..updateReadmeIndex];
        Assert.Contains("security-events: write", publishContainerJob, StringComparison.Ordinal);

        Assert.Contains("inputs.scan_only == false", containerWorkflow, StringComparison.Ordinal);
        Assert.Contains("inputs.reuse_prepared_artifacts == false", containerWorkflow, StringComparison.Ordinal);
        Assert.Contains("name: container-image", containerWorkflow, StringComparison.Ordinal);
        Assert.Contains("name: container-release-evidence", containerWorkflow, StringComparison.Ordinal);
        Assert.Matches(
            @"(?s)name: container-image.*?retention-days: 30",
            containerWorkflow);

        int thresholdIndex = containerWorkflow.IndexOf(
            "Enforce container vulnerability threshold from reusable result",
            StringComparison.Ordinal);
        int imageUploadIndex = containerWorkflow.IndexOf("name: container-image", thresholdIndex, StringComparison.Ordinal);
        int publishJobIndex = containerWorkflow.IndexOf("  publish:", StringComparison.Ordinal);

        Assert.True(thresholdIndex >= 0 && imageUploadIndex > thresholdIndex && publishJobIndex > imageUploadIndex);
        Assert.Contains("Download scanned image artifact", containerWorkflow[publishJobIndex..], StringComparison.Ordinal);
        Assert.Contains("docker load --input artifacts/container-image.tar", containerWorkflow[publishJobIndex..], StringComparison.Ordinal);
        Assert.DoesNotContain("- name: Build container image", containerWorkflow[publishJobIndex..], StringComparison.Ordinal);
    }

    /// <summary>
    /// Verifies that macOS runner capacity is reserved for release tags and remains a package-publication gate.
    /// </summary>
    [Fact]
    public void CiWorkflow_RunsMacOsSmokeOnlyForReleaseTags()
    {
        string solutionRoot = GetSolutionRoot();
        string ciWorkflow = File.ReadAllText(Path.Combine(solutionRoot, ".github", "workflows", "ci.yml"));
        string packageWorkflow = File.ReadAllText(Path.Combine(
            solutionRoot,
            ".github",
            "workflows",
            "publish-template-package.yml"));

        Assert.Contains("github.ref_type == 'tag'", ciWorkflow, StringComparison.Ordinal);
        Assert.Contains("[\"ubuntu-latest\",\"windows-latest\",\"macos-latest\"]", ciWorkflow, StringComparison.Ordinal);
        Assert.Contains("[\"ubuntu-latest\",\"windows-latest\"]", ciWorkflow, StringComparison.Ordinal);
        Assert.Contains("\"Template smoke test (macos-latest)\"", packageWorkflow, StringComparison.Ordinal);
        Assert.Contains("\"CodeQL analysis\"", packageWorkflow, StringComparison.Ordinal);
        Assert.Contains("\"Dependency review\"", packageWorkflow, StringComparison.Ordinal);
        Assert.Contains("SOURCE_PR_HEAD", packageWorkflow, StringComparison.Ordinal);
        Assert.Contains("Waiting for required release checks", packageWorkflow, StringComparison.Ordinal);
    }

    /// <summary>
    /// Verifies that the exact release package is exercised before publication and the NuGet-served package afterward,
    /// and that both checks run in jobs that hold no publication permissions and block unlisted egress.
    /// </summary>
    [Fact]
    public void TemplatePackageWorkflow_ValidatesPackagesWithoutPublicationCredentials()
    {
        string packageWorkflow = File.ReadAllText(Path.Combine(
            GetSolutionRoot(),
            ".github",
            "workflows",
            "publish-template-package.yml")).ReplaceLineEndings("\n");

        int packIndex = packageWorkflow.IndexOf("\n  pack-template:\n", StringComparison.Ordinal);
        int releaseIndex = packageWorkflow.IndexOf("\n  validate-release-package:\n", StringComparison.Ordinal);
        int publishIndex = packageWorkflow.IndexOf("\n  publish-template:\n", StringComparison.Ordinal);
        int publishedIndex = packageWorkflow.IndexOf("\n  validate-published-package:\n", StringComparison.Ordinal);
        Assert.True(packIndex >= 0 && releaseIndex > packIndex && publishIndex > releaseIndex && publishedIndex > publishIndex);

        string releaseJob = packageWorkflow[releaseIndex..publishIndex];
        string publishJob = packageWorkflow[publishIndex..publishedIndex];
        string publishedJob = packageWorkflow[publishedIndex..];

        foreach (string consumerJob in new[] { releaseJob, publishedJob })
        {
            Assert.Contains("    permissions:\n      contents: read\n\n", consumerJob, StringComparison.Ordinal);
            Assert.DoesNotContain(": write", consumerJob, StringComparison.Ordinal);
            Assert.DoesNotContain("environment:", consumerJob, StringComparison.Ordinal);
            Assert.Contains("egress-policy: block", consumerJob, StringComparison.Ordinal);
            Assert.Contains("- name: Confirm unlisted egress is blocked", consumerJob, StringComparison.Ordinal);
            Assert.Contains("./eng/Test-CleanTemplatePackageConsumer.ps1", consumerJob, StringComparison.Ordinal);
        }

        Assert.DoesNotContain("Test-CleanTemplatePackageConsumer.ps1", publishJob, StringComparison.Ordinal);
        Assert.Contains("needs.validate-release-package.result == 'success'", publishJob, StringComparison.Ordinal);

        // The tested and published packages are the same bytes only if both jobs check the pack job's checksums.
        Assert.Contains("sha256sum --check --strict", releaseJob, StringComparison.Ordinal);
        Assert.Contains("sha256sum --check --strict", publishJob, StringComparison.Ordinal);

        int pushIndex = publishJob.IndexOf("- name: Publish template package\n", StringComparison.Ordinal);
        int servedVerifyIndex = publishJob.IndexOf("dotnet nuget verify --all", StringComparison.Ordinal);
        Assert.True(pushIndex >= 0 && servedVerifyIndex > pushIndex);
        Assert.Contains("needs: publish-template\n", publishedJob, StringComparison.Ordinal);
        Assert.Contains("-VerificationPackagePath", publishedJob, StringComparison.Ordinal);
    }

    /// <summary>
    /// Verifies that automated publication accepts only a tag on the current protected main pull-request commit.
    /// </summary>
    [Fact]
    public void StableRelease_RequiresProtectedMainTipProvenance()
    {
        string solutionRoot = GetSolutionRoot();
        string stableWorkflow = File.ReadAllText(Path.Combine(
            solutionRoot,
            ".github",
            "workflows",
            "publish-stable-release.yml"));

        Assert.Contains("verify-release-source:", stableWorkflow, StringComparison.Ordinal);
        Assert.Contains("tag_commit", stableWorkflow, StringComparison.Ordinal);
        Assert.Contains("main_commit", stableWorkflow, StringComparison.Ordinal);
        Assert.Contains("merge_commit_sha", stableWorkflow, StringComparison.Ordinal);
        Assert.Contains("needs: verify-release-source", stableWorkflow, StringComparison.Ordinal);
        Assert.Contains("source_pr_head:", stableWorkflow, StringComparison.Ordinal);
    }

    /// <summary>
    /// Verifies that a manual package workflow run can build release artifacts but cannot publish them.
    /// </summary>
    [Fact]
    public void TemplatePackageWorkflow_ManualDispatchIsPackOnly()
    {
        string solutionRoot = GetSolutionRoot();
        string packageWorkflow = File.ReadAllText(Path.Combine(
            solutionRoot,
            ".github",
            "workflows",
            "publish-template-package.yml"));

        Assert.Contains("github.event_name == 'push'", packageWorkflow, StringComparison.Ordinal);
        Assert.Contains("github.ref_type == 'tag'", packageWorkflow, StringComparison.Ordinal);
        Assert.Contains("needs.verify-ci.result == 'success'", packageWorkflow, StringComparison.Ordinal);
        Assert.DoesNotContain("publish_source:", packageWorkflow, StringComparison.Ordinal);
        Assert.DoesNotContain("nuget.pkg.github.com", packageWorkflow, StringComparison.Ordinal);
        Assert.DoesNotContain("packages: write", packageWorkflow, StringComparison.Ordinal);
    }

    /// <summary>
    /// Verifies that the authorized ZAP active scan and each surrounding discovery/analysis phase have explicit time
    /// bounds, with a workflow-level backstop around the complete container run.
    /// </summary>
    [Fact]
    public void ZapAutomationPlan_BoundsSpiderActiveScanAndOverallRun()
    {
        string solutionRoot = GetSolutionRoot();
        string plan = File.ReadAllText(Path.Combine(solutionRoot, ".zap", "ncat-unauthenticated.yaml"));
        string workflow = File.ReadAllText(Path.Combine(solutionRoot, ".github", "workflows", "ci.yml"));

        int spiderIndex = plan.IndexOf("  - type: spider", StringComparison.Ordinal);
        int activeScanConfigIndex = plan.IndexOf("  - type: activeScan-config", StringComparison.Ordinal);
        int activeScanIndex = plan.IndexOf(
            "  - type: activeScan",
            activeScanConfigIndex + "  - type: activeScan-config".Length,
            StringComparison.Ordinal);
        int passiveWaitIndex = plan.IndexOf("  - type: passiveScan-wait", StringComparison.Ordinal);
        int exportIndex = plan.IndexOf("  - type: export", StringComparison.Ordinal);

        Assert.True(
            spiderIndex >= 0 &&
            activeScanConfigIndex > spiderIndex &&
            activeScanIndex > activeScanConfigIndex &&
            passiveWaitIndex > activeScanIndex &&
            exportIndex > passiveWaitIndex);
        Assert.Contains(
            "maxDuration: 3           # minutes",
            plan[spiderIndex..activeScanConfigIndex],
            StringComparison.Ordinal);
        Assert.Contains(
            "maxDuration: 3           # minutes",
            plan[passiveWaitIndex..exportIndex],
            StringComparison.Ordinal);
        Assert.Contains(
            "maxRuleDurationInMins: 1",
            plan[activeScanConfigIndex..activeScanIndex],
            StringComparison.Ordinal);
        Assert.Contains(
            "maxScanDurationInMins: 2",
            plan[activeScanConfigIndex..activeScanIndex],
            StringComparison.Ordinal);
        Assert.Contains("threadPerHost: 2", plan[activeScanConfigIndex..activeScanIndex], StringComparison.Ordinal);
        Assert.Contains("context: ncat-loopback", plan[activeScanIndex..passiveWaitIndex], StringComparison.Ordinal);
        Assert.Contains(
            "maxRuleDurationInMins: 1",
            plan[activeScanIndex..passiveWaitIndex],
            StringComparison.Ordinal);
        Assert.Contains(
            "maxScanDurationInMins: 2",
            plan[activeScanIndex..passiveWaitIndex],
            StringComparison.Ordinal);
        Assert.Contains("threadPerHost: 2", plan[activeScanIndex..passiveWaitIndex], StringComparison.Ordinal);
        Assert.Contains("defaultStrength: Low", plan[activeScanIndex..passiveWaitIndex], StringComparison.Ordinal);
        Assert.Matches(
            "(?ms)policyDefinition:\\s+defaultStrength: Low\\s+rules:\\s+#.*?\\s+- id: 10106\\s+" +
            "name: HTTP Only Site\\s+threshold: \"Off\"",
            plan[activeScanIndex..passiveWaitIndex]);
        Assert.Contains("timeout --kill-after=30s 12m docker run", workflow, StringComparison.Ordinal);
        Assert.Contains("timeout-minutes: 15", workflow, StringComparison.Ordinal);
    }

    /// <summary>
    /// Verifies that the active-scan path-traversal suppression stays limited to the login return URL and remains
    /// backed by the controller's local-URL validation.
    /// </summary>
    [Fact]
    public void ZapPathTraversalSuppression_RemainsNarrowAndBackedByLocalUrlValidation()
    {
        string solutionRoot = GetSolutionRoot();
        string suppressionsPath = Path.Combine(solutionRoot, ".zap", "alert-suppressions.json");
        using var suppressions = System.Text.Json.JsonDocument.Parse(
            File.ReadAllText(suppressionsPath));

        System.Text.Json.JsonElement suppression = Assert.Single(
            suppressions.RootElement.GetProperty("suppressions").EnumerateArray(),
            candidate => candidate.GetProperty("pluginId").GetString() == "6");

        Assert.Equal(
            @"^http://localhost:8080/Account/Login\?ReturnUrl=.*$",
            suppression.GetProperty("urlPattern").GetString());
        Assert.Equal("NCAT maintainers", suppression.GetProperty("owner").GetString());
        Assert.False(string.IsNullOrWhiteSpace(suppression.GetProperty("rationale").GetString()));
        Assert.False(string.IsNullOrWhiteSpace(suppression.GetProperty("reviewCondition").GetString()));

        string accountController = File.ReadAllText(Path.Combine(
            solutionRoot,
            "src",
            "ProjectTemplate.Web",
            "Controllers",
            "AccountController.cs"));
        Assert.Contains("Url.IsLocalUrl(safeReturnUrl)", accountController, StringComparison.Ordinal);
    }

    /// <summary>
    /// Verifies that recursive template package inputs exclude local SQLite database artifacts.
    /// </summary>
    /// <param name="contentRoot">The recursive content root declared by the template package project.</param>
    [Theory]
    [InlineData("src")]
    [InlineData("tests")]
    public void TemplatePackageContent_ExcludesSqliteDatabaseArtifacts(string contentRoot)
    {
        string solutionRoot = GetSolutionRoot();
        string projectPath = Path.Combine(solutionRoot, "eng", "NetCoreApplicationTemplate.Template.csproj");
        var project = System.Xml.Linq.XDocument.Load(projectPath);

        System.Xml.Linq.XElement content = Assert.Single(
            project.Descendants("Content"),
            item => string.Equals(
                item.Attribute("Include")?.Value,
                $"$(TemplateRepositoryRoot)/{contentRoot}/**/*",
                StringComparison.Ordinal));

        string[] excludedPaths = (content.Attribute("Exclude")?.Value ?? string.Empty)
            .Split(';', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);

        Assert.Contains($"$(TemplateRepositoryRoot)/{contentRoot}/**/*.db", excludedPaths);
        Assert.Contains($"$(TemplateRepositoryRoot)/{contentRoot}/**/*.db-shm", excludedPaths);
        Assert.Contains($"$(TemplateRepositoryRoot)/{contentRoot}/**/*.db-wal", excludedPaths);
    }

    /// <summary>
    /// Verifies that generated template source keeps audit reconciliation opt-in and does not report an empty audit category as healthy.
    /// </summary>
    [Fact]
    public void TemplateSource_AuditIntegrityEndpointRequiresRegisteredAuditCheck()
    {
        string solutionRoot = GetSolutionRoot();
        string healthCheckExtensionsPath = Path.Combine(
            solutionRoot,
            "src",
            "ProjectTemplate.Web",
            "Extensions",
            "HealthCheckExtensions.cs");
        string programPath = Path.Combine(
            solutionRoot,
            "src",
            "ProjectTemplate.Web",
            "Program.cs");

        string healthCheckExtensions = File.ReadAllText(healthCheckExtensionsPath);
        string program = File.ReadAllText(programPath);

        Assert.Contains(
            "HealthCheckServiceOptions",
            healthCheckExtensions,
            StringComparison.Ordinal);
        Assert.Contains(
            "NotConfigured",
            healthCheckExtensions,
            StringComparison.Ordinal);
        Assert.DoesNotContain(
            "AddApplicationAuditReconciliation(",
            program,
            StringComparison.Ordinal);
    }

    /// <summary>
    /// Verifies that the template package keeps the discovery tags reviewed in the Template Packaging documentation.
    /// </summary>
    /// <remarks>
    /// NuGet tag-filtered search only finds the package through these tags. Changing them is a deliberate metadata
    /// decision, so this test and the Discovery Metadata section of <c>docs/articles/template-packaging.md</c> change
    /// together.
    /// </remarks>
    [Fact]
    public void TemplatePackageTags_MatchReviewedDiscoveryVocabulary()
    {
        string[] reviewedTags =
        [
            "dotnet-new",
            "templates",
            "aspnetcore",
            "mvc",
            "web",
            "enterprise",
            "security",
            "authentication",
            "authorization",
            "ef-core",
            "security-headers",
            "structured-logging"
        ];

        string solutionRoot = GetSolutionRoot();
        string projectPath = Path.Combine(solutionRoot, "eng", "NetCoreApplicationTemplate.Template.csproj");
        var project = System.Xml.Linq.XDocument.Load(projectPath);

        System.Xml.Linq.XElement packageTags = Assert.Single(project.Descendants("PackageTags"));
        string[] actualTags = packageTags.Value
            .Split(';', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);

        Assert.Equal(reviewedTags, actualTags);
        Assert.True(
            packageTags.Value.Length <= 4000,
            "NuGet limits the combined tags value to 4000 characters.");

        string documentation = File.ReadAllText(Path.Combine(solutionRoot, "docs", "articles", "template-packaging.md"));
        Assert.Contains("## Discovery Metadata", documentation, StringComparison.Ordinal);
    }

    /// <summary>
    /// Verifies that the shared build properties leave <c>InformationalVersion</c> to the SDK default.
    /// </summary>
    /// <remarks>
    /// The template once set it to <c>$(Version)+$(RepositoryUrl)</c> before <c>RepositoryUrl</c> was defined, so the
    /// URL evaluated empty and every repository and generated assembly reported <c>&lt;version&gt;+.&lt;commit&gt;</c>.
    /// The repository root file is also the generated application's file, so this guards both.
    /// </remarks>
    [Fact]
    public void DirectoryBuildProps_LeavesInformationalVersionToSdkDefault()
    {
        string solutionRoot = GetSolutionRoot();
        var project = System.Xml.Linq.XDocument.Load(Path.Combine(solutionRoot, "Directory.Build.props"));

        Assert.Empty(project.Descendants("InformationalVersion"));
    }

    /// <summary>
    /// Verifies that dependency versions and shared build parameters have one repository-root authority.
    /// </summary>
    [Fact]
    public void Projects_InheritCentralDependencyVersionsAndBuildParameters()
    {
        string solutionRoot = GetSolutionRoot();
        string[] centrallyManagedProperties =
        [
            "TargetFramework",
            "Nullable",
            "ImplicitUsings",
            "LangVersion",
            "VersionPrefix",
            "VersionSuffix",
            "Version",
            "PackageVersion",
            "AssemblyVersion",
            "FileVersion",
            "RestorePackagesWithLockFile",
            "TreatWarningsAsErrors"
        ];

        Assert.True(File.Exists(Path.Combine(solutionRoot, "Directory.Build.props")));
        Assert.True(File.Exists(Path.Combine(solutionRoot, "Directory.Packages.props")));

        foreach (string projectPath in Directory.EnumerateFiles(solutionRoot, "*.csproj", SearchOption.AllDirectories)
                     .Where(path => !path.Split(Path.DirectorySeparatorChar).Contains("obj", StringComparer.OrdinalIgnoreCase)))
        {
            var project = System.Xml.Linq.XDocument.Load(projectPath);

            foreach (string propertyName in centrallyManagedProperties)
            {
                Assert.Empty(
                    project.Descendants(propertyName));
            }

            foreach (System.Xml.Linq.XElement packageReference in project.Descendants("PackageReference"))
            {
                Assert.Null(packageReference.Attribute("Version"));
                Assert.Empty(packageReference.Elements("Version"));
            }
        }
    }

    /// <summary>
    /// Verifies that the built application reports a well-formed informational version.
    /// </summary>
    /// <remarks>
    /// The value is <c>&lt;version&gt;</c>, or <c>&lt;version&gt;+&lt;commit&gt;</c> when the build can read the
    /// source revision. OpenTelemetry reports it as <c>service.version</c>.
    /// </remarks>
    [Fact]
    public void ApplicationAssembly_ReportsWellFormedInformationalVersion()
    {
        System.Reflection.Assembly assembly = typeof(Program).Assembly;
        string? informationalVersion = System.Reflection.CustomAttributeExtensions
            .GetCustomAttribute<System.Reflection.AssemblyInformationalVersionAttribute>(assembly)
            ?.InformationalVersion;
        string assemblyVersion = assembly.GetName().Version!.ToString(3);

        Assert.NotNull(informationalVersion);
        Assert.StartsWith(assemblyVersion, informationalVersion, StringComparison.Ordinal);
        Assert.False(informationalVersion.EndsWith('+'), $"Informational version '{informationalVersion}' ends with '+'.");
        Assert.DoesNotContain("+.", informationalVersion, StringComparison.Ordinal);
        Assert.DoesNotContain("://", informationalVersion, StringComparison.Ordinal);
    }

    private static string GetSolutionRoot()
    {
        DirectoryInfo? directory = new(AppContext.BaseDirectory);

        while (directory is not null)
        {
            if (Directory.EnumerateFiles(directory.FullName, "*.slnx").Any())
            {
                return directory.FullName;
            }

            directory = directory.Parent;
        }

        throw new DirectoryNotFoundException(
            $"Could not locate solution root from '{AppContext.BaseDirectory}'.");
    }
}

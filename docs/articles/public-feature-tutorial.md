# Add a Public Feature

A new application requires sign-in for its home page and for every page you add. This tutorial adds one page that anyone can read, without weakening the rest. You will:

- put the content in a small library of its own;
- make a single read-only action public; and
- test who can reach what, and which security headers they receive.

The finished files are in [`examples/public-notices`](https://github.com/AsiBackbone/NetCoreApplicationTemplate/tree/release/3.0.0/examples/public-notices) on the 3.0.0 release branch. They are not part of the template, so a new application does not contain them.

## How access is decided

The template sets a [fallback authorization policy](authorization.md#default-authorization-posture): an endpoint with no access attribute requires a signed-in user. You make a page public by marking that page. Leave `RequireAuthenticatedUserByDefault` on, because turning it off opens every unmarked endpoint, including ones added later.

## Before you start

You need PowerShell 7 and the .NET SDK selected by the template's `global.json`: 11.0.101 or a later 11.0.1xx patch. The example uses template 3.0.0. If that version is not on NuGet.org yet, [pack and install it from a checkout](template-packaging.md#pack-the-template-package).

Start in a directory outside any repository, and use this application only for practice:

```powershell
dotnet new netcoreapp-template --name ContosoPortal --authProvider cookie --dbProvider sqlite --skipRestore true
Set-Location ContosoPortal
```

Run every later command from this `ContosoPortal` directory.

## 1. Create the library

The library holds the content and knows nothing about HTTP or authorization. Create these two files.

`src/ContosoPortal.Notices/ContosoPortal.Notices.csproj`. The target framework and other settings come from `Directory.Build.props`:

```xml
<Project Sdk="Microsoft.NET.Sdk">

</Project>
```

`src/ContosoPortal.Notices/PublicNotices.cs`:

```csharp
namespace ContosoPortal.Notices;

/// <summary>
/// A notice that anyone may read.
/// </summary>
public sealed record PublicNotice(DateOnly PublishedOn, string Title, string Summary);

/// <summary>
/// The notices shown to visitors who have not signed in.
/// </summary>
public static class PublicNotices
{
    /// <summary>
    /// Gets the published notices, newest first.
    /// </summary>
    public static IReadOnlyList<PublicNotice> All { get; } =
    [
        new(new DateOnly(2026, 2, 2), "Planned maintenance", "The portal is unavailable on 14 February from 06:00 to 08:00 UTC."),
        new(new DateOnly(2026, 1, 15), "New support hours", "Support is open from 08:00 to 18:00 UTC on working days.")
    ];
}
```

Everything in this library is published to anonymous visitors, so keep internal data out of it.

Add the library to the solution, reference it from the web project, and update the lock files:

```powershell
dotnet sln ContosoPortal.slnx add src/ContosoPortal.Notices
dotnet add src/ContosoPortal.Web reference src/ContosoPortal.Notices
dotnet restore ContosoPortal.slnx --force-evaluate
```

Commit the changed `packages.lock.json` files with the code. Later restores can then use `--locked-mode`.

## 2. Add the public page

`src/ContosoPortal.Web/Controllers/NoticesController.cs`:

```csharp
using ContosoPortal.Notices;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace ContosoPortal.Web.Controllers;

/// <summary>
/// Shows public notices.
/// </summary>
public class NoticesController : Controller
{
    /// <summary>
    /// Lists the published notices. This action is public on purpose. Any action added to this controller still
    /// requires a signed-in user, because the attribute is on the action and not on the class.
    /// </summary>
    /// <returns>The notices page.</returns>
    [AllowAnonymous]
    [HttpGet("/notices")]
    public IActionResult Index()
    {
        return View(PublicNotices.All);
    }
}
```

Two attributes define the exception:

- **`[AllowAnonymous]`** is on the action, not the controller. On the controller it would also open every action added later, and it would override any `[Authorize]` on them.
- **`[HttpGet]`** limits the action to reading. Other methods do not match it, so they stay behind the fallback policy.

`src/ContosoPortal.Web/Views/Notices/Index.cshtml`:

```cshtml
@model IReadOnlyList<ContosoPortal.Notices.PublicNotice>
@{
    ViewData["Title"] = "Public notices";
}

<h1>Public notices</h1>

@foreach (var notice in Model)
{
    <h2>@notice.Title</h2>
    <p><time datetime="@notice.PublishedOn.ToString("O")">@notice.PublishedOn.ToString("D")</time></p>
    <p>@notice.Summary</p>
}
```

The view uses the shared layout and stylesheet. It needs no inline script or style, which the default Content Security Policy would block.

## 3. Test the access rules

`tests/ContosoPortal.Web.Tests/PublicNoticesTests.cs`:

```csharp
using System.Net;
using ContosoPortal.Notices;
using ContosoPortal.Web.Tests.Extensions;
using ContosoPortal.Web.Tests.Infrastructure;

namespace ContosoPortal.Web.Tests;

/// <summary>
/// Checks who can reach the public notices page and the protected home page. The tests use the access settings in the
/// application's own appsettings.json.
/// </summary>
public sealed class PublicNoticesTests
{
    private const string _noticesPath = "/notices";
    private const string _protectedPath = "/";

    [Fact]
    public async Task Notices_AreShown_ToAnonymousVisitor()
    {
        using ApplicationWebApplicationFactory factory = CreateFactory();
        using HttpClient client = factory.CreateHttpsClient();

        using HttpResponseMessage response = await client.GetAsync(_noticesPath, TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Equal("text/html", response.Content.Headers.ContentType?.MediaType);

        string body = await response.Content.ReadAsStringAsync(TestContext.Current.CancellationToken);

        Assert.All(PublicNotices.All, notice => Assert.Contains(notice.Title, body, StringComparison.Ordinal));
        AssertSecurityHeaders(response);
    }

    [Fact]
    public async Task Notices_ArePublic_OnlyForGet()
    {
        using ApplicationWebApplicationFactory factory = CreateFactory();
        using HttpClient client = factory.CreateHttpsClient();

        using HttpResponseMessage response = await client.PostAsync(
            _noticesPath,
            content: null,
            TestContext.Current.CancellationToken);

        AssertRedirectsToLogin(response, _noticesPath);
    }

    [Fact]
    public async Task ProtectedPage_RedirectsAnonymousVisitorToLogin()
    {
        using ApplicationWebApplicationFactory factory = CreateFactory();
        using HttpClient client = factory.CreateHttpsClient();

        using HttpResponseMessage response = await client.GetAsync(_protectedPath, TestContext.Current.CancellationToken);

        AssertRedirectsToLogin(response, _protectedPath);
        AssertSecurityHeaders(response);
    }

    [Fact]
    public async Task ProtectedPage_IsShown_AfterSignIn()
    {
        using ApplicationWebApplicationFactory factory = CreateFactory();
        using HttpClient client = factory.CreateHttpsClient();
        await SignInAsync(client);

        using HttpResponseMessage response = await client.GetAsync(_protectedPath, TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        AssertSecurityHeaders(response);
    }

    private static ApplicationWebApplicationFactory CreateFactory()
    {
        return new ApplicationWebApplicationFactory(new Dictionary<string, string?>());
    }

    /// <summary>
    /// Signs in through a controller that exists only in the test project. It issues the application's real cookie.
    /// </summary>
    private static async Task SignInAsync(HttpClient client)
    {
        string token = await client.GetStringAsync(
            "/test/authentication/antiforgery-token",
            TestContext.Current.CancellationToken);

        using FormUrlEncodedContent form = new(new Dictionary<string, string>
        {
            ["__RequestVerificationToken"] = token,
            ["userName"] = "portal-user"
        });

        using HttpResponseMessage response = await client.PostAsync(
            "/test/authentication/cookie-sign-in",
            form,
            TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
    }

    private static void AssertRedirectsToLogin(HttpResponseMessage response, string returnUrl)
    {
        Assert.Equal(HttpStatusCode.Found, response.StatusCode);
        Assert.Equal(
            $"/Account/Login?ReturnUrl={Uri.EscapeDataString(returnUrl)}",
            response.Headers.Location?.PathAndQuery);
    }

    private static void AssertSecurityHeaders(HttpResponseMessage response)
    {
        AssertHeader(response, "X-Content-Type-Options", "nosniff");
        AssertHeader(response, "X-Frame-Options", "DENY");
        AssertHeader(response, "Referrer-Policy", "strict-origin-when-cross-origin");
        AssertHeader(response, "X-Permitted-Cross-Domain-Policies", "none");
        AssertHeader(response, "Cross-Origin-Opener-Policy", "same-origin");
        AssertHeader(response, "Cross-Origin-Resource-Policy", "same-origin");
        AssertHeader(
            response,
            "Permissions-Policy",
            "camera=(), microphone=(), geolocation=(), payment=(), usb=(), fullscreen=(self)");
        AssertHeader(
            response,
            "Content-Security-Policy",
            "default-src 'self'; base-uri 'self'; object-src 'none'; frame-ancestors 'none'; form-action 'self'; img-src 'self' data:; script-src 'self'; style-src 'self';");
    }

    private static void AssertHeader(HttpResponseMessage response, string name, string expected)
    {
        Assert.True(response.Headers.TryGetValues(name, out IEnumerable<string>? values), $"Missing header '{name}'.");
        Assert.Equal(expected, string.Join(", ", values));
    }
}
```

The template has no local accounts, so the signed-in test uses `AuthenticationTestController` from the generated test project. That controller is not part of the web application.

Build, then run these tests:

```powershell
dotnet build ContosoPortal.slnx --configuration Release --no-restore
dotnet test --project tests/ContosoPortal.Web.Tests --configuration Release --no-build -- --filter-class "*.PublicNoticesTests"
```

The build warns that it cannot find a Git repository, because this practice application is not in one. You can ignore that here.

All four tests should pass. They check these responses:

| Request | Visitor | Expected response |
|:---|:---|:---|
| `GET /notices` | Anonymous | `200 OK` with the notices |
| `POST /notices` | Anonymous | `302 Found` to `/Account/Login?ReturnUrl=%2Fnotices` |
| `GET /` | Anonymous | `302 Found` to `/Account/Login?ReturnUrl=%2F` |
| `GET /` | Signed in | `200 OK` |

The redirect to the login page is the **challenge** that cookie authentication sends to a browser.

The public page, the challenge, and the signed-in page must all carry the template's [default security headers](security-headers.md#v10-security-header-contract). A public page is not exempt from them. If you changed those settings, change the expected values too. `Strict-Transport-Security` is not in the list because the template does not send it for `localhost`.

Then run the rest of the application's tests. They include the template's own authorization tests:

```powershell
dotnet test --solution ContosoPortal.slnx --configuration Release --no-build
```

## 4. Try it in a browser

```powershell
dotnet run --project src/ContosoPortal.Web --launch-profile http
```

Open `http://localhost:5195/notices` in a private window. The notices appear without signing in. Then open `http://localhost:5195/`, which sends you to the login page. That page says no sign-in provider is configured, because a new application does not have one. See [Authentication](authentication.md) to add one.

## Check that the tests catch mistakes

Try each change, build and run the tests from step 3 again, and then undo it:

| Change | Tests that fail |
|:---|:---|
| Set `RequireAuthenticatedUserByDefault` to `false` in `src/ContosoPortal.Web/appsettings.json` | `Notices_ArePublic_OnlyForGet` and `ProtectedPage_RedirectsAnonymousVisitorToLogin` |
| Replace `[AllowAnonymous]` with `[Authorize]` on the action | `Notices_AreShown_ToAnonymousVisitor` |

## Before you publish a real feature

- Review every field that the page shows. Removing a page later does not remove copies that visitors or search engines kept.
- Add the endpoint to your own list of public endpoints, as the [endpoint access classification](authorization.md#endpoint-access-classification) does for the template.
- If the data comes from a database, select only the published fields and rows in the query. Do not load everything and filter in the view.
- Anonymous pages can receive heavy traffic. Review the [rate limits](rate-limiting.md) that apply to them.
- Keep changes such as contact forms separate. They accept input, so they need their own review.

## How this tutorial is tested

`eng/Test-PublicFeatureExample.ps1` follows these steps in a temporary application, and CI runs it on Linux and Windows. It checks that:

- the code on this page matches `examples/public-notices`;
- neither the template package nor a default scaffold contains the example;
- the access tests and the rest of the application's tests pass; and
- both mistakes above are caught.

To run it from a checkout of this repository:

```powershell
./eng/Test-PublicFeatureExample.ps1
```

## Learn the pattern

For the reasoning behind closed-by-default access, see [Secure-by-Default ASP.NET Core Configuration](https://asibackbone.github.io/Learning/aspnetcore/secure-by-default-configuration.html).

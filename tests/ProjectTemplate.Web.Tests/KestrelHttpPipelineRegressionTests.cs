using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.ResponseCompression;
using Microsoft.Extensions.Configuration;
using ProjectTemplate.Web.ErrorHandling;
using ProjectTemplate.Web.Extensions;

namespace ProjectTemplate.Web.Tests;

/// <summary>
/// Exercises the template middleware on a real HTTP/1.1 listener, independently of TestServer.
/// </summary>
public sealed class KestrelHttpPipelineRegressionTests
{
    private const string _probePath = "/api/__ncat_kestrel_probe";
    private const string _exceptionCanary = "ncat-private-exception-745";
    private const string _forwardedAddress = "192.0.2.42";

    [Theory]
    [InlineData("GET /api/__ncat_kestrel_probe HTTP/1.1\r\nConnection: close\r\n\r\n")]
    [InlineData("GET /api/__ncat_kestrel_probe HTTP/1.1\r\nHost: localhost\r\nHost: other.example.test\r\nConnection: close\r\n\r\n")]
    [InlineData("GET /api/__ncat_kestrel_probe HTTP/1.1\r\nHost: localhost\r\nBad Header: invalid\r\nConnection: close\r\n\r\n")]
    public async Task Kestrel_MalformedRequest_IsRejectedBeforeApplicationMiddleware(string request)
    {
        using CancellationTokenSource timeout = CreateTimeout();
        await using WebApplication app = await StartHostAsync(true, false, timeout.Token);
        Uri address = new(app.Urls.Single());
        using TcpClient client = new(AddressFamily.InterNetwork);
        await client.ConnectAsync(IPAddress.Loopback, address.Port, timeout.Token);
        using NetworkStream stream = client.GetStream();
        await stream.WriteAsync(Encoding.ASCII.GetBytes(request), timeout.Token);
        using StreamReader reader = new(stream, Encoding.ASCII);
        string response = await reader.ReadToEndAsync(timeout.Token);

        Assert.StartsWith("HTTP/1.1 400 ", response, StringComparison.Ordinal);
        Assert.DoesNotContain("X-Ncat-Probe:", response, StringComparison.OrdinalIgnoreCase);
        // Protocol rejections occur before application middleware. Do not require Problem Details
        // or the application security headers on these responses.
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task Kestrel_ForwardedHeaders_RespectExplicitProxyTrust(bool trustLoopback)
    {
        using CancellationTokenSource timeout = CreateTimeout();
        await using WebApplication app = await StartHostAsync(trustLoopback, false, timeout.Token);
        using HttpClient client = CreateClient(app);
        using HttpRequestMessage request = new(HttpMethod.Get, _probePath);
        request.Headers.Add("X-Forwarded-For", _forwardedAddress);
        request.Headers.Add("X-Forwarded-Proto", "https");
        using HttpResponseMessage response = await client.SendAsync(request, timeout.Token);
        string body = await response.Content.ReadAsStringAsync(timeout.Token);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Equal(trustLoopback ? $"https|{_forwardedAddress}" : "http|127.0.0.1", body);
        AssertSecurityHeaders(response);
    }

    [Theory]
    [InlineData("/api/__ncat_kestrel_missing", HttpStatusCode.NotFound)]
    [InlineData("/api/__ncat_kestrel_failure", HttpStatusCode.InternalServerError)]
    public async Task Kestrel_ApplicationErrors_ReturnSafeProblemDetails(string path, HttpStatusCode expected)
    {
        using CancellationTokenSource timeout = CreateTimeout();
        await using WebApplication app = await StartHostAsync(true, false, timeout.Token);
        using HttpClient client = CreateClient(app);
        using HttpRequestMessage request = new(HttpMethod.Get, path);
        request.Headers.Accept.ParseAdd("application/problem+json");
        using HttpResponseMessage response = await client.SendAsync(request, timeout.Token);
        string body = await response.Content.ReadAsStringAsync(timeout.Token);

        Assert.Equal(expected, response.StatusCode);
        Assert.Equal("application/problem+json", response.Content.Headers.ContentType?.MediaType);
        Assert.DoesNotContain(_exceptionCanary, body, StringComparison.Ordinal);
        using var document = JsonDocument.Parse(body);
        Assert.Equal((int)expected, document.RootElement.GetProperty("status").GetInt32());
        Assert.False(string.IsNullOrWhiteSpace(document.RootElement.GetProperty("requestId").GetString()));
        Assert.False(string.IsNullOrWhiteSpace(document.RootElement.GetProperty("traceId").GetString()));
        AssertSecurityHeaders(response);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Kestrel_CompressionVary_PreservesExistingDimensionWithoutDuplicates(bool compressionEnabled)
    {
        using CancellationTokenSource timeout = CreateTimeout();
        await using WebApplication app = await StartHostAsync(true, compressionEnabled, timeout.Token);
        using HttpClient client = CreateClient(app);
        using HttpRequestMessage request = new(HttpMethod.Get, "/api/__ncat_kestrel_compression");
        request.Headers.AcceptEncoding.ParseAdd("gzip");
        using HttpResponseMessage response = await client.SendAsync(request, timeout.Token);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Single(response.Headers.Vary, value => value.Equals("Origin", StringComparison.OrdinalIgnoreCase));
        if (compressionEnabled)
        {
            Assert.Single(response.Headers.Vary, value => value.Equals("Accept-Encoding", StringComparison.OrdinalIgnoreCase));
            Assert.Contains("gzip", response.Content.Headers.ContentEncoding);
        }
        else
        {
            Assert.DoesNotContain("Accept-Encoding", response.Headers.Vary, StringComparer.OrdinalIgnoreCase);
            Assert.Empty(response.Content.Headers.ContentEncoding);
        }

        AssertSecurityHeaders(response);
    }

    private static CancellationTokenSource CreateTimeout()
    {
        var timeout = CancellationTokenSource.CreateLinkedTokenSource(TestContext.Current.CancellationToken);
        timeout.CancelAfter(TimeSpan.FromSeconds(30));
        return timeout;
    }

    private static HttpClient CreateClient(WebApplication app)
    {
        return new HttpClient(new SocketsHttpHandler { UseProxy = false, AllowAutoRedirect = false })
        {
            BaseAddress = new Uri(app.Urls.Single()),
            Timeout = TimeSpan.FromSeconds(15)
        };
    }

    private static void AssertSecurityHeaders(HttpResponseMessage response)
    {
        Assert.Equal("nosniff", Assert.Single(response.Headers.GetValues("X-Content-Type-Options")));
        Assert.Equal("DENY", Assert.Single(response.Headers.GetValues("X-Frame-Options")));
        Assert.Single(response.Headers.GetValues("Content-Security-Policy"));
    }

    private static async Task<WebApplication> StartHostAsync(
        bool trustLoopback,
        bool compressionEnabled,
        CancellationToken cancellationToken)
    {
        WebApplicationBuilder builder = WebApplication.CreateBuilder(new WebApplicationOptions
        {
            EnvironmentName = "Testing",
            Args = []
        });
        _ = builder.WebHost.ConfigureKestrel(options => options.Listen(IPAddress.Loopback, 0));
        builder.Configuration.AddInMemoryCollection(new Dictionary<string, string?>
        {
            ["ProjectTemplate:ForwardedHeaders:Enabled"] = "true",
            ["ProjectTemplate:ForwardedHeaders:ClearKnownNetworksAndProxies"] = "true",
            ["ProjectTemplate:ForwardedHeaders:KnownProxies:0"] = trustLoopback ? "127.0.0.1" : "192.0.2.1",
            ["ProjectTemplate:ForwardedHeaders:ForwardLimit"] = "1",
            ["ProjectTemplate:SecurityHeaders:Enabled"] = "true"
        });
        _ = builder.Services.AddApplicationForwardedHeaders(builder.Configuration);
        _ = builder.Services.AddApplicationProblemDetails(builder.Environment);
        _ = builder.Services.AddApplicationSecurityHeaders(builder.Configuration);
        if (compressionEnabled)
        {
            _ = builder.Services.AddResponseCompression(options => options.Providers.Add<GzipCompressionProvider>());
        }

        WebApplication app = builder.Build();
        try
        {
            // A marker distinguishes requests accepted by Kestrel from protocol-level rejections.
            _ = app.Use(async (context, next) =>
            {
                context.Response.Headers["X-Ncat-Probe"] = "accepted";
                await next(context);
            });
            _ = app.UseApplicationForwardedHeaders();
            _ = app.UseProblemDetails();
            _ = app.UseApplicationSecurityHeaders();
            if (compressionEnabled)
            {
                _ = app.UseResponseCompression();
            }

            _ = app.UseRouting();
            _ = app.MapGet(_probePath, (HttpContext context) =>
                Results.Text($"{context.Request.Scheme}|{context.Connection.RemoteIpAddress}"));
            _ = app.MapGet("/api/__ncat_kestrel_failure", (HttpContext _) => ThrowProbeException());
            _ = app.MapGet("/api/__ncat_kestrel_compression", (HttpContext context) =>
            {
                context.Response.Headers.Vary = "Origin";
                return Results.Text(new string('a', 4096));
            });
            await app.StartAsync(cancellationToken);
            return app;
        }
        catch
        {
            await app.DisposeAsync();
            throw;
        }
    }

    private static IResult ThrowProbeException()
    {
        throw new InvalidOperationException(_exceptionCanary);
    }
}

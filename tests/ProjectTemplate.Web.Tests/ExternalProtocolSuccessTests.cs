using System.Globalization;
using System.IdentityModel.Tokens.Jwt;
using System.Net;
using System.Security.Claims;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Security.Cryptography.Xml;
using System.Text;
using System.Xml;
using Microsoft.AspNetCore.Authentication.OpenIdConnect;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.AspNetCore.WebUtilities;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Primitives;
using Microsoft.IdentityModel.Protocols.OpenIdConnect;
using Microsoft.IdentityModel.Tokens;
using ProjectTemplate.Web.Authentication.Options;
using ProjectTemplate.Web.Authentication.Providers.GitHub;
using ProjectTemplate.Web.Authentication.Providers.OpenIdConnect;
using ProjectTemplate.Web.Authentication.Providers.Saml2;
using ProjectTemplate.Web.Tests.Extensions;
using ProjectTemplate.Web.Tests.Infrastructure;
using TemplateOpenIdConnectOptions = ProjectTemplate.Web.Authentication.Providers.OpenIdConnect.OpenIdConnectAuthenticationOptions;
using TemplateSaml2Options = ProjectTemplate.Web.Authentication.Providers.Saml2.Saml2AuthenticationOptions;

namespace ProjectTemplate.Web.Tests;

/// <summary>Exercises successful remote-authentication protocol transactions against local test endpoints.</summary>
public sealed class ExternalProtocolSuccessTests
{
    private const string _issuer = "https://identity.example.test";
    private const string _clientId = "ncat-protocol-success-test";
    private const string _oidcScheme = "SuccessfulOidc";
    private const string _oauthScheme = "SuccessfulGitHub";
    private const string _samlScheme = "SuccessfulSaml2";

    [Fact]
    public async Task OAuthAuthorizationCodeCallback_RedeemsCodeAndSignsIn()
    {
        var backchannel = new ProtocolBackchannelHandler(request =>
        {
            if (request.RequestUri?.AbsolutePath == "/oauth/token")
            {
                return JsonResponse(/*lang=json,strict*/ """{"access_token":"local-access-token","token_type":"Bearer","scope":"read:user"}""");
            }

            if (request.RequestUri?.AbsolutePath == "/user")
            {
                Assert.Equal("Bearer", request.Headers.Authorization?.Scheme);
                Assert.Equal("local-access-token", request.Headers.Authorization?.Parameter);
                return JsonResponse(/*lang=json,strict*/ """{"id":740,"login":"phase-four-user","name":"Phase Four User"}""");
            }

            return new HttpResponseMessage(HttpStatusCode.NotFound);
        });

        using ApplicationWebApplicationFactory baseline = CreateFactory();
        using WebApplicationFactory<Program> factory = baseline.WithWebHostBuilder(builder =>
            builder.ConfigureServices(services =>
            {
                services.AddAuthentication().AddGitHubAuthentication(new ApplicationExternalAuthenticationProviderOptions
                {
                    Enabled = true,
                    Scheme = _oauthScheme,
                    DisplayName = "Successful GitHub",
                    ClientId = _clientId,
                    ClientSecret = "test-only-placeholder",
                    CallbackPath = "/signin-successful-github"
                });
                services.Configure<AspNet.Security.OAuth.GitHub.GitHubAuthenticationOptions>(_oauthScheme, options =>
                {
                    options.AuthorizationEndpoint = _issuer + "/oauth/authorize";
                    options.TokenEndpoint = _issuer + "/oauth/token";
                    options.UserInformationEndpoint = _issuer + "/user";
                    options.BackchannelHttpHandler = backchannel;
                });
            }));
        using HttpClient client = factory.CreateHttpsClient();

        using HttpResponseMessage challenge = await client.GetAsync(
            "/External/Challenge?provider=" + _oauthScheme + "&returnUrl=%2Ftest%2Fauthentication%2Fprotected",
            TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.Found, challenge.StatusCode);
        Assert.NotNull(challenge.Headers.Location);
        string state = QueryHelpers.ParseQuery(challenge.Headers.Location.Query)["state"].ToString();
        Assert.NotEmpty(state);

        using HttpRequestMessage callback = new(
            HttpMethod.Get,
            "/signin-successful-github?code=local-code&state=" + Uri.EscapeDataString(state));
        callback.Headers.Add("Origin", _issuer);
        callback.Headers.Add("Sec-Fetch-Site", "cross-site");
        using HttpResponseMessage response = await client.SendAsync(callback, TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.Found, response.StatusCode);
        Assert.Equal("/test/authentication/protected", response.Headers.Location?.OriginalString);
        Assert.Equal(2, backchannel.Requests.Count);
        using HttpResponseMessage protectedResponse = await client.GetAsync(
            "/test/authentication/protected", TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.OK, protectedResponse.StatusCode);
    }

    [Fact]
    public async Task OidcAuthorizationCodeFormPost_RedeemsCodeValidatesTokenAndSignsIn()
    {
        using var rsa = RSA.Create(2048);
        RsaSecurityKey signingKey = new(rsa) { KeyId = "ncat-success-key" };
        string? nonce = null;
        var backchannel = new ProtocolBackchannelHandler(request =>
        {
            Assert.Equal("/token", request.RequestUri?.AbsolutePath);
            Assert.NotNull(nonce);
            DateTimeOffset now = DateTimeOffset.UtcNow;
            List<Claim> claims =
            [
                new Claim("sub", "successful-oidc-user"),
                new Claim("nonce", nonce),
                new Claim("auth_time", (now.ToUnixTimeSeconds() - 10).ToString(CultureInfo.InvariantCulture), ClaimValueTypes.Integer64),
                new Claim("iat", now.ToUnixTimeSeconds().ToString(CultureInfo.InvariantCulture), ClaimValueTypes.Integer64)
            ];
            JwtSecurityToken token = new(
                _issuer,
                _clientId,
                claims,
                now.AddMinutes(-1).UtcDateTime,
                now.AddMinutes(5).UtcDateTime,
                new SigningCredentials(signingKey, SecurityAlgorithms.RsaSha256));
            string encodedToken = new JwtSecurityTokenHandler().WriteToken(token);
            return JsonResponse($$"""{"access_token":"local-access-token","token_type":"Bearer","expires_in":300,"id_token":"{{encodedToken}}"}""");
        });

        using ApplicationWebApplicationFactory baseline = CreateFactory();
        using WebApplicationFactory<Program> factory = baseline.WithWebHostBuilder(builder =>
            builder.ConfigureServices(services =>
            {
                services.AddAuthentication().AddOpenIdConnectAuthentication(CreateOidcOptions());
                services.Configure<OpenIdConnectOptions>(_oidcScheme, options =>
                {
                    OpenIdConnectConfiguration configuration = CreateOidcConfiguration(signingKey);
                    configuration.TokenEndpoint = _issuer + "/token";
                    options.Configuration = configuration;
                    options.ResponseMode = OpenIdConnectResponseMode.FormPost;
                    options.BackchannelHttpHandler = backchannel;
                });
            }));
        using HttpClient client = factory.CreateHttpsClient();

        using HttpResponseMessage challenge = await client.GetAsync(
            "/External/Challenge?provider=" + _oidcScheme + "&returnUrl=%2Ftest%2Fauthentication%2Fprotected",
            TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.Found, challenge.StatusCode);
        Assert.NotNull(challenge.Headers.Location);
        Dictionary<string, StringValues> query = QueryHelpers.ParseQuery(challenge.Headers.Location.Query);
        Assert.Equal("code", query["response_type"].ToString());
        Assert.Equal("form_post", query["response_mode"].ToString());
        Assert.Equal("120", query["max_age"].ToString());
        string state = query["state"].ToString();
        nonce = query["nonce"].ToString();
        Assert.NotEmpty(state);
        Assert.NotEmpty(nonce);

        using HttpRequestMessage callback = new(HttpMethod.Post, "/signin-successful-oidc");
        callback.Headers.Add("Origin", _issuer);
        callback.Headers.Add("Sec-Fetch-Site", "cross-site");
        callback.Content = new FormUrlEncodedContent(new Dictionary<string, string>
        {
            ["code"] = "local-code",
            ["state"] = state
        });
        using HttpResponseMessage response = await client.SendAsync(callback, TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.Found, response.StatusCode);
        Assert.Equal("/test/authentication/protected", response.Headers.Location?.OriginalString);
        Assert.Single(backchannel.Requests);
        using HttpResponseMessage protectedResponse = await client.GetAsync(
            "/test/authentication/protected", TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.OK, protectedResponse.StatusCode);
    }

    [Fact]
    public async Task OidcChallenge_WhenProviderAdvertisesPar_ProtectsTheSameTransactionThroughPar()
    {
        using var rsa = RSA.Create(2048);
        RsaSecurityKey signingKey = new(rsa) { KeyId = "ncat-par-key" };
        string? pushedBody = null;
        var backchannel = new ProtocolBackchannelHandler(request =>
        {
            Assert.Equal("/par", request.RequestUri?.AbsolutePath);
            pushedBody = request.Content?.ReadAsStringAsync(TestContext.Current.CancellationToken).GetAwaiter().GetResult();
            return JsonResponse(/*lang=json,strict*/ """{"request_uri":"urn:ietf:params:oauth:request_uri:ncat-phase-four","expires_in":90}""");
        });

        using ApplicationWebApplicationFactory baseline = CreateFactory();
        using WebApplicationFactory<Program> factory = baseline.WithWebHostBuilder(builder =>
            builder.ConfigureServices(services =>
            {
                services.AddAuthentication().AddOpenIdConnectAuthentication(CreateOidcOptions());
                services.Configure<OpenIdConnectOptions>(_oidcScheme, options =>
                {
                    OpenIdConnectConfiguration configuration = CreateOidcConfiguration(signingKey);
                    configuration.PushedAuthorizationRequestEndpoint = _issuer + "/par";
                    options.Configuration = configuration;
                    options.BackchannelHttpHandler = backchannel;
                });
            }));
        using HttpClient client = factory.CreateHttpsClient();

        using HttpResponseMessage challenge = await client.GetAsync(
            "/External/Challenge?provider=" + _oidcScheme + "&returnUrl=%2F",
            TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.Found, challenge.StatusCode);
        Assert.NotNull(challenge.Headers.Location);
        Dictionary<string, StringValues> query = QueryHelpers.ParseQuery(challenge.Headers.Location.Query);
        Assert.Equal("urn:ietf:params:oauth:request_uri:ncat-phase-four", query["request_uri"].ToString());
        Assert.Equal(_clientId, query["client_id"].ToString());
        Assert.NotNull(pushedBody);
        Dictionary<string, StringValues> pushed = QueryHelpers.ParseQuery("?" + pushedBody);
        Assert.Equal("120", pushed["max_age"].ToString());
        Assert.NotEmpty(pushed["state"].ToString());
        Assert.NotEmpty(pushed["nonce"].ToString());
        Assert.Single(backchannel.Requests);
    }

    [Fact]
    public async Task SamlCrossSiteAcs_WithSignedStateBoundResponse_SignsInWithoutMvcAntiforgeryExemption()
    {
        using var rsa = RSA.Create(2048);
        CertificateRequest certificateRequest = new(
            "CN=NCAT Phase 4 Test Identity Provider",
            rsa,
            HashAlgorithmName.SHA256,
            RSASignaturePadding.Pkcs1);
        using X509Certificate2 certificate = certificateRequest.CreateSelfSigned(
            DateTimeOffset.UtcNow.AddMinutes(-5),
            DateTimeOffset.UtcNow.AddHours(1));
        const string serviceProviderEntityId = "https://localhost/Saml2";
        string metadataPath = Path.Combine(
            Path.GetTempPath(),
            "ncat-phase-four-" + Guid.NewGuid().ToString("N", CultureInfo.InvariantCulture) + ".xml");
        string samlIssuer = new Uri(metadataPath).AbsoluteUri;
        await File.WriteAllTextAsync(
            metadataPath,
            CreateSamlMetadata(certificate, samlIssuer),
            TestContext.Current.CancellationToken);

        try
        {
            using ApplicationWebApplicationFactory baseline = CreateFactory();
            using WebApplicationFactory<Program> factory = baseline.WithWebHostBuilder(builder =>
                builder.ConfigureServices(services => services.AddAuthentication().AddSaml2Authentication(
                    new TemplateSaml2Options
                    {
                        Enabled = true,
                        Scheme = _samlScheme,
                        DisplayName = "Successful SAML2",
                        EntityId = serviceProviderEntityId,
                        MetadataUrl = samlIssuer,
                        ModulePath = "/Saml2",
                        LoadMetadata = true,
                        RequireSignedAssertions = true,
                        ValidateCertificates = false
                    })));
            using HttpClient client = factory.CreateHttpsClient();

            using HttpResponseMessage challenge = await client.GetAsync(
                "/External/Challenge?provider=" + _samlScheme + "&returnUrl=%2Ftest%2Fauthentication%2Fprotected",
                TestContext.Current.CancellationToken);
            Assert.Equal(HttpStatusCode.SeeOther, challenge.StatusCode);
            Assert.NotNull(challenge.Headers.Location);
            Dictionary<string, StringValues> query = QueryHelpers.ParseQuery(challenge.Headers.Location.Query);
            string relayState = query["RelayState"].ToString();
            string requestId = ReadSamlRequestId(query["SAMLRequest"].ToString());
            Assert.NotEmpty(relayState);
            Assert.NotEmpty(requestId);

            string responseXml = CreateSignedSamlResponse(
                certificate,
                requestId,
                samlIssuer,
                serviceProviderEntityId,
                "https://localhost/Saml2/Acs");
            using HttpRequestMessage callback = new(HttpMethod.Post, "/Saml2/Acs");
            callback.Headers.Add("Origin", samlIssuer);
            callback.Headers.Add("Sec-Fetch-Site", "cross-site");
            callback.Content = new FormUrlEncodedContent(new Dictionary<string, string>
            {
                ["SAMLResponse"] = Convert.ToBase64String(Encoding.UTF8.GetBytes(responseXml)),
                ["RelayState"] = relayState
            });
            using HttpResponseMessage response = await client.SendAsync(callback, TestContext.Current.CancellationToken);

            Assert.Equal(HttpStatusCode.SeeOther, response.StatusCode);
            Assert.Equal("/test/authentication/protected", response.Headers.Location?.OriginalString);
            using HttpResponseMessage protectedResponse = await client.GetAsync(
                "/test/authentication/protected", TestContext.Current.CancellationToken);
            Assert.Equal(HttpStatusCode.OK, protectedResponse.StatusCode);
        }
        finally
        {
            File.Delete(metadataPath);
        }
    }

    private static TemplateOpenIdConnectOptions CreateOidcOptions()
    {
        return new TemplateOpenIdConnectOptions
        {
            Enabled = true,
            Scheme = _oidcScheme,
            DisplayName = "Successful OIDC",
            Authority = _issuer,
            ClientId = _clientId,
            ClientSecret = "test-only-placeholder",
            CallbackPath = "/signin-successful-oidc",
            MaxAgeSeconds = 120
        };
    }

    private static OpenIdConnectConfiguration CreateOidcConfiguration(SecurityKey signingKey)
    {
        OpenIdConnectConfiguration configuration = new()
        {
            Issuer = _issuer,
            AuthorizationEndpoint = _issuer + "/authorize"
        };
        configuration.SigningKeys.Add(signingKey);
        return configuration;
    }

    private static string ReadSamlRequestId(string encodedRequest)
    {
        byte[] compressed = Convert.FromBase64String(encodedRequest);
        using MemoryStream input = new(compressed);
        using System.IO.Compression.DeflateStream deflate = new(
            input,
            System.IO.Compression.CompressionMode.Decompress);
        var document = new XmlDocument { PreserveWhitespace = true };
        document.Load(deflate);
        return document.DocumentElement?.GetAttribute("ID") ?? string.Empty;
    }

    private static string CreateSamlMetadata(
        X509Certificate2 certificate,
        string issuer)
    {
        return $$"""
            <EntityDescriptor xmlns="urn:oasis:names:tc:SAML:2.0:metadata" entityID="{{issuer}}">
              <IDPSSODescriptor protocolSupportEnumeration="urn:oasis:names:tc:SAML:2.0:protocol">
                <KeyDescriptor use="signing">
                  <KeyInfo xmlns="http://www.w3.org/2000/09/xmldsig#">
                    <X509Data><X509Certificate>{{Convert.ToBase64String(certificate.RawData)}}</X509Certificate></X509Data>
                  </KeyInfo>
                </KeyDescriptor>
                <SingleSignOnService Binding="urn:oasis:names:tc:SAML:2.0:bindings:HTTP-Redirect" Location="https://identity.example.test/saml/sign-in" />
              </IDPSSODescriptor>
            </EntityDescriptor>
            """;
    }

    private static string CreateSignedSamlResponse(
        X509Certificate2 certificate,
        string requestId,
        string issuer,
        string audience,
        string destination)
    {
        DateTimeOffset now = DateTimeOffset.UtcNow;
        string responseId = "_" + Guid.NewGuid().ToString("N", CultureInfo.InvariantCulture);
        string assertionId = "_" + Guid.NewGuid().ToString("N", CultureInfo.InvariantCulture);
        string issueInstant = now.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ss.fffZ", CultureInfo.InvariantCulture);
        string notBefore = now.AddMinutes(-1).UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ss.fffZ", CultureInfo.InvariantCulture);
        string notOnOrAfter = now.AddMinutes(5).UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ss.fffZ", CultureInfo.InvariantCulture);
        string xml = $$"""
            <samlp:Response xmlns:samlp="urn:oasis:names:tc:SAML:2.0:protocol"
                            xmlns:saml="urn:oasis:names:tc:SAML:2.0:assertion"
                            ID="{{responseId}}" Version="2.0" IssueInstant="{{issueInstant}}"
                            Destination="{{destination}}" InResponseTo="{{requestId}}">
              <saml:Issuer>{{issuer}}</saml:Issuer>
              <samlp:Status>
                <samlp:StatusCode Value="urn:oasis:names:tc:SAML:2.0:status:Success" />
              </samlp:Status>
              <saml:Assertion ID="{{assertionId}}" Version="2.0" IssueInstant="{{issueInstant}}">
                <saml:Issuer>{{issuer}}</saml:Issuer>
                <saml:Subject>
                  <saml:NameID>phase-four-saml-user</saml:NameID>
                  <saml:SubjectConfirmation Method="urn:oasis:names:tc:SAML:2.0:cm:bearer">
                    <saml:SubjectConfirmationData InResponseTo="{{requestId}}" Recipient="{{destination}}" NotOnOrAfter="{{notOnOrAfter}}" />
                  </saml:SubjectConfirmation>
                </saml:Subject>
                <saml:Conditions NotBefore="{{notBefore}}" NotOnOrAfter="{{notOnOrAfter}}">
                  <saml:AudienceRestriction><saml:Audience>{{audience}}</saml:Audience></saml:AudienceRestriction>
                </saml:Conditions>
                <saml:AuthnStatement AuthnInstant="{{issueInstant}}">
                  <saml:AuthnContext>
                    <saml:AuthnContextClassRef>urn:oasis:names:tc:SAML:2.0:ac:classes:PasswordProtectedTransport</saml:AuthnContextClassRef>
                  </saml:AuthnContext>
                </saml:AuthnStatement>
              </saml:Assertion>
            </samlp:Response>
            """;

        var document = new XmlDocument { PreserveWhitespace = true };
        document.LoadXml(xml);
        using RSA signingKey = certificate.GetRSAPrivateKey()
            ?? throw new InvalidOperationException("The SAML test certificate has no RSA private key.");
        SignedXml signedXml = new(document) { SigningKey = signingKey };
        SignedInfo signedInfo = signedXml.SignedInfo
            ?? throw new InvalidOperationException("The SAML signature has no SignedInfo element.");
        signedInfo.CanonicalizationMethod = SignedXml.XmlDsigExcC14NTransformUrl;
        signedInfo.SignatureMethod = SignedXml.XmlDsigRSASHA256Url;
        Reference reference = new("#" + responseId)
        {
            DigestMethod = SignedXml.XmlDsigSHA256Url
        };
        reference.AddTransform(new XmlDsigEnvelopedSignatureTransform());
        reference.AddTransform(new XmlDsigExcC14NTransform());
        signedXml.AddReference(reference);
        KeyInfo keyInfo = new();
        keyInfo.AddClause(new KeyInfoX509Data(certificate));
        signedXml.KeyInfo = keyInfo;
        signedXml.ComputeSignature();
        XmlElement signature = signedXml.GetXml();
        XmlElement root = document.DocumentElement
            ?? throw new InvalidOperationException("The SAML response has no document element.");
        XmlNode issuerNode = root.FirstChild
            ?? throw new InvalidOperationException("The SAML response has no issuer element.");
        root.InsertAfter(document.ImportNode(signature, true), issuerNode);
        return document.OuterXml;
    }

    private static ApplicationWebApplicationFactory CreateFactory()
    {
        return ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess(new Dictionary<string, string?>
        {
            ["ProjectTemplate:Authentication:Enabled"] = "true",
            ["ProjectTemplate:Authentication:Cookie:Enabled"] = "true"
        });
    }

    private static HttpResponseMessage JsonResponse(string content)
    {
        return new HttpResponseMessage(HttpStatusCode.OK)
        {
            Content = new StringContent(content, Encoding.UTF8, "application/json")
        };
    }

    private sealed class ProtocolBackchannelHandler(
        Func<HttpRequestMessage, HttpResponseMessage> responseFactory) : HttpMessageHandler
    {
        public List<Uri> Requests { get; } = [];

        protected override Task<HttpResponseMessage> SendAsync(
            HttpRequestMessage request,
            CancellationToken cancellationToken)
        {
            Assert.NotNull(request.RequestUri);
            Requests.Add(request.RequestUri);
            return Task.FromResult(responseFactory(request));
        }
    }
}

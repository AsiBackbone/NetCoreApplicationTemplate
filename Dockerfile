# syntax=docker/dockerfile:1

FROM mcr.microsoft.com/dotnet/sdk:11.0.101@sha256:6a14ece77c00a311b43289dd63ba7ae5aec70242374648fb9c32e629a1434f7d AS build
ARG BUILD_CONFIGURATION=Release
WORKDIR /src

COPY ["global.json", "./"]
COPY ["Directory.Build.props", "./"]
COPY ["Directory.Packages.props", "./"]
COPY ["src/ProjectTemplate.Infrastructure/ProjectTemplate.Infrastructure.csproj", "src/ProjectTemplate.Infrastructure/"]
COPY ["src/ProjectTemplate.Infrastructure/packages.lock.json", "src/ProjectTemplate.Infrastructure/"]
COPY ["src/ProjectTemplate.Web/ProjectTemplate.Web.csproj", "src/ProjectTemplate.Web/"]
COPY ["src/ProjectTemplate.Web/packages.lock.json", "src/ProjectTemplate.Web/"]

RUN dotnet restore "src/ProjectTemplate.Web/ProjectTemplate.Web.csproj" --locked-mode

COPY . .

RUN dotnet publish "src/ProjectTemplate.Web/ProjectTemplate.Web.csproj" \
    --configuration $BUILD_CONFIGURATION \
    --output /app/publish \
    --no-restore \
    /p:UseAppHost=false \
    /p:ContinuousIntegrationBuild=true

FROM mcr.microsoft.com/dotnet/aspnet:10.0-azurelinux3.0@sha256:1d1cc18e4952d44d45a89efb21b4f70bc8a1a9b64eccea575dcf5c1b2c99b2ea AS final

# The pinned Microsoft image predates these Azure Linux security builds. Keep the versions exact so x64 and ARM64
# builds receive the reviewed fixes without an unbounded distribution upgrade; remove this layer after a pinned base
# image refresh includes the same or newer packages.
RUN tdnf --refresh install -y \
        expat-2.10.0-3.azl3 \
        expat-libs-2.10.0-3.azl3 \
        libpcre2-16-0-10.49-1.azl3 \
        libpcre2-32-0-10.49-1.azl3 \
        libpcre2-8-0-10.49-1.azl3 \
        libpcre2-posix2-10.49-1.azl3 \
        pcre2-10.49-1.azl3 \
        pcre2-tools-10.49-1.azl3 \
        zstd-libs-1.5.5-3.azl3 \
    && tdnf clean all

FROM mcr.microsoft.com/dotnet/aspnet:11.0.1@sha256:ec42ae2b180bd5ac1bb71d9aa746edacde13428a75ebc4d859917742a63edc30 AS final
WORKDIR /app

ENV ASPNETCORE_URLS=http://+:8080 \
    DOTNET_RUNNING_IN_CONTAINER=true

EXPOSE 8080

COPY --from=build /app/publish .

RUN mkdir -p /app/Logs /app/data /app/data-protection-keys && chown -R $APP_UID:$APP_UID /app

USER $APP_UID

# Health probing is delegated to Docker Compose, Kubernetes, load balancers,
# or hosting infrastructure. Use /health/live and /health/ready.
HEALTHCHECK NONE

ENTRYPOINT ["dotnet", "ProjectTemplate.Web.dll"]

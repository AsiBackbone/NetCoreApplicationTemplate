# Verifies the generated development Compose container's observable runtime boundaries.
# This is a CI smoke gate, not a production read-only filesystem or host-CPU certification.
[CmdletBinding()]
param(
    [ValidateNotNullOrEmpty()]
    [string]$ProjectName = 'projecttemplate',

    [ValidateNotNullOrEmpty()]
    [string]$ServiceName = 'projecttemplate.web'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ids = @(& docker compose -p $ProjectName ps -q $ServiceName)
if ($LASTEXITCODE -ne 0 -or $ids.Count -ne 1 -or [string]::IsNullOrWhiteSpace($ids[0])) {
    throw "Expected exactly one running Compose container for project '$ProjectName', service '$ServiceName'."
}

$raw = & docker inspect $ids[0]
if ($LASTEXITCODE -ne 0) { throw 'docker inspect failed.' }
$container = @(($raw -join [Environment]::NewLine) | ConvertFrom-Json)[0]
if ($container.State.Running -ne $true) { throw 'The Compose container is not running.' }

$user = [string]$container.Config.User
if ([string]::IsNullOrWhiteSpace($user) -or $user -eq '0' -or $user -match '^0:') {
    throw "Expected a non-root container user; found '$user'."
}

$binding = @($container.HostConfig.PortBindings.'8080/tcp')
if ($binding.Count -ne 1 -or $binding[0].HostIp -ne '127.0.0.1') {
    throw 'Port 8080 must be published to host loopback only.'
}

$destinations = @($container.Mounts | ForEach-Object { $_.Destination })
foreach ($required in @('/app/data', '/app/data-protection-keys', '/app/Logs')) {
    if ($destinations -cnotcontains $required) { throw "Missing persistent mount: $required" }
}

if ($container.HostConfig.SecurityOpt -notcontains 'no-new-privileges:true') {
    throw 'No-new-privileges must be set.'
}
if ($container.HostConfig.CapDrop -notcontains 'ALL') {
    throw 'All Linux capabilities must be dropped.'
}

Write-Host 'Compose runtime check passed: running non-root, loopback port, persistent mounts and reduced privileges.'

#!/usr/bin/env bash
# CI-only infrastructure: never run against a shared or persistent SQL Server.
set -euo pipefail
umask 077

if [[ "${GITHUB_ACTIONS:-}" != true || "${RUNNER_ENVIRONMENT:-}" != github-hosted || "${RUNNER_OS:-}" != Linux ]]; then
    echo 'This provisioner requires a disposable GitHub-hosted Linux runner.' >&2
    exit 1
fi

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$repo"
evidence="$repo/artifacts/efcore11-provider-validation"
mkdir -p "$evidence/engine"
work=$(mktemp -d "${RUNNER_TEMP:?}/ncat742.XXXXXXXX")
container="ncat742-${GITHUB_RUN_ID:?}-${GITHUB_RUN_ATTEMPT:?}"
ca_name="${container}.crt"
ca_target="/usr/local/share/ca-certificates/$ca_name"
container_created=false
ca_installed=false
cleanup() {
    local result=$?
    trap - EXIT
    if [[ "$container_created" == true ]]; then
        docker rm -f -v "$container" >/dev/null || result=1
    fi
    if [[ "$ca_installed" == true ]]; then
        sudo rm -f -- "$ca_target" || result=1
        sudo update-ca-certificates >/dev/null || result=1
    fi
    sudo rm -rf -- "$work" || result=1
    exit "$result"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Resolve the official maintained 2019 image once and run the immutable result.
# The tag is intentionally refreshed each run; retain its digest for evidence.
image=mcr.microsoft.com/mssql/server:2019-latest
docker pull --platform linux/amd64 "$image"
resolved=$(docker image inspect --format '{{index .RepoDigests 0}}' "$image")
if [[ "$resolved" != mcr.microsoft.com/mssql/server@sha256:* ]]; then
    echo 'Could not establish the SQL Server image digest.' >&2
    exit 1
fi
printf '%s\n' "$resolved" > "$evidence/engine/image-digest.txt"

# Generate a short-lived CA and a server certificate with the actual DNS SAN.
# Only the public CA is installed in trust stores; private keys stay in work.
openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 2 \
    -subj '/CN=NCAT742 ephemeral CI CA' \
    -addext 'basicConstraints=critical,CA:TRUE' \
    -addext 'keyUsage=critical,keyCertSign,cRLSign' \
    -keyout "$work/ca.key" -out "$work/ca.crt" 2>/dev/null
openssl req -new -newkey rsa:2048 -nodes -sha256 \
    -subj '/CN=localhost' -keyout "$work/server.key" -out "$work/server.csr" 2>/dev/null
cat > "$work/server.ext" <<'CERT'
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
subjectAltName=DNS:localhost,IP:127.0.0.1
CERT
openssl x509 -req -in "$work/server.csr" -CA "$work/ca.crt" -CAkey "$work/ca.key" \
    -CAcreateserial -days 2 -sha256 -extfile "$work/server.ext" -out "$work/server.pem"
openssl verify -CAfile "$work/ca.crt" -verify_hostname localhost "$work/server.pem"
sudo install -m 0644 "$work/ca.crt" "$ca_target"
ca_installed=true
sudo update-ca-certificates >/dev/null

cat > "$work/mssql.conf" <<'CONF'
[network]
forceencryption = 1
tlscert = /var/opt/mssql/ncat742-server.pem
tlskey = /var/opt/mssql/ncat742-server.key
tlsprotocols = 1.2
CONF
# Official SQL Server 2019 containers use the non-root mssql UID 10001.
chmod 0644 "$work/mssql.conf" "$work/server.pem"
sudo chown 10001:0 "$work/server.key"
sudo chmod 0400 "$work/server.key"

# All passwords are random, run-local, shell/SQL/connection-string-safe values.
# Never persist credentials in GITHUB_ENV or put them in uploaded evidence.
export MSSQL_SA_PASSWORD="Aa9!$(openssl rand -hex 24)"
probe_password="Aa9!$(openssl rand -hex 24)"
printf '::add-mask::%s\n' "$MSSQL_SA_PASSWORD" "$probe_password"
docker create --name "$container" --hostname localhost \
    --platform linux/amd64 \
    --publish 127.0.0.1::1433 \
    --env ACCEPT_EULA=Y --env MSSQL_PID=Developer --env MSSQL_SA_PASSWORD \
    --mount "type=bind,src=$work/mssql.conf,dst=/var/opt/mssql/mssql.conf,readonly" \
    --mount "type=bind,src=$work/server.pem,dst=/var/opt/mssql/ncat742-server.pem,readonly" \
    --mount "type=bind,src=$work/server.key,dst=/var/opt/mssql/ncat742-server.key,readonly" \
    "$resolved" >/dev/null
container_created=true
docker start "$container" >/dev/null
# Trust the same public CA for encrypted bootstrap sqlcmd connections.
docker cp "$work/ca.crt" "$container:/tmp/ncat742-ca.crt"
docker exec --user 0 "$container" sh -c \
    'install -m 0644 /tmp/ncat742-ca.crt /usr/local/share/ca-certificates/ncat742-ca.crt && update-ca-certificates >/dev/null'

sqlcmd=$(docker exec "$container" sh -c '
    if [ -x /opt/mssql-tools18/bin/sqlcmd ]; then
        printf %s /opt/mssql-tools18/bin/sqlcmd
    elif [ -x /opt/mssql-tools/bin/sqlcmd ]; then
        printf %s /opt/mssql-tools/bin/sqlcmd
    else
        exit 1
    fi')
export SQLCMDPASSWORD="$MSSQL_SA_PASSWORD"
run_sql() {
    docker exec -i --env SQLCMDPASSWORD "$container" "$sqlcmd" \
        -S localhost -U sa -N -b -l 5 "$@"
}
ready=false
for ((attempt=1; attempt<=60; attempt++)); do
    if run_sql -Q 'SET NOCOUNT ON; SELECT 1;' >/dev/null 2>&1; then
        ready=true
        break
    fi
    if [[ $(docker inspect --format '{{.State.Running}}' "$container") != true ]]; then
        echo 'SQL Server container stopped during startup.' >&2
        exit 1
    fi
    sleep 3
done
if [[ "$ready" != true ]]; then
    echo 'SQL Server did not become ready with certificate validation enabled.' >&2
    # No connection credentials are supplied in arguments or printed here.
    run_sql -Q 'SELECT 1;' || true
    exit 1
fi

# A batch delimiter is required between CREATE DATABASE and ALTER DATABASE.
# The probe login has database-local ownership, not server administrator rights.
run_sql <<SQL
SET NOCOUNT ON;
IF CONVERT(int, SERVERPROPERTY('ProductMajorVersion')) <> 15
    THROW 51000, 'Expected SQL Server 2019 engine (major 15).', 1;
GO
CREATE DATABASE [NCAT742_Validation];
GO
ALTER DATABASE [NCAT742_Validation] SET COMPATIBILITY_LEVEL = 150;
CREATE LOGIN [ncat742_probe] WITH PASSWORD = '$probe_password';
GO
USE [NCAT742_Validation];
CREATE USER [ncat742_probe] FOR LOGIN [ncat742_probe];
ALTER ROLE [db_owner] ADD MEMBER [ncat742_probe];
GO
SQL
run_sql -d NCAT742_Validation -h -1 -W -Q "SET NOCOUNT ON;
IF NOT EXISTS (SELECT 1 FROM sys.databases WHERE database_id = DB_ID() AND compatibility_level = 150)
    THROW 51002, 'Unexpected database compatibility level.', 1;
IF NOT EXISTS (SELECT 1 FROM sys.dm_exec_connections WHERE session_id = @@SPID AND encrypt_option = 'TRUE')
    THROW 51003, 'Bootstrap connection was not encrypted.', 1;
SELECT CONCAT('Engine version: ', CONVERT(nvarchar(128), SERVERPROPERTY('ProductVersion')));
SELECT CONCAT('Engine edition: ', CONVERT(nvarchar(128), SERVERPROPERTY('Edition')));
SELECT CONCAT('Compatibility level: ', compatibility_level) FROM sys.databases WHERE database_id = DB_ID();
SELECT CONCAT('Bootstrap encryption: ', encrypt_option) FROM sys.dm_exec_connections WHERE session_id = @@SPID;" \
    2>&1 | tee "$evidence/engine/server-version.txt"

# Assert that the scoped principal can connect with certificate validation and
# cannot act as sysadmin. Keep SA out of all subsequent validation processes.
export SQLCMDPASSWORD="$probe_password"
docker exec --env SQLCMDPASSWORD "$container" "$sqlcmd" \
    -S localhost -U ncat742_probe -N -b -l 5 -d NCAT742_Validation \
    -Q "IF ISNULL(IS_SRVROLEMEMBER('sysadmin'), 1) <> 0 OR ISNULL(IS_ROLEMEMBER('db_owner'), 0) <> 1 THROW 51001, 'Unexpected probe role.', 1;"
unset SQLCMDPASSWORD MSSQL_SA_PASSWORD
port_mapping=$(docker port "$container" 1433/tcp)
if [[ ! "$port_mapping" =~ ^127\.0\.0\.1:([0-9]+)$ ]]; then
    echo 'Unexpected SQL Server port mapping.' >&2
    exit 1
fi
port=${BASH_REMATCH[1]}
export NCAT742_SQLSERVER_CONNECTION_STRING="Server=localhost,$port;Database=NCAT742_Validation;User ID=ncat742_probe;Password=$probe_password;Encrypt=True;TrustServerCertificate=False;Connect Timeout=15"
printf '::add-mask::%s\n' "$NCAT742_SQLSERVER_CONNECTION_STRING"
unset probe_password

# Do not change the existing application defaults or the committed audit vectors.
pwsh -NoProfile -NonInteractive -File ./eng/Test-EfCore11ProviderCompatibility.ps1 \
    -WorkspaceRoot "$work" -IncludeLiveSqlServer
unset NCAT742_SQLSERVER_CONNECTION_STRING

# Fail closed if the runner ever returns success without live evidence. Copy
# only generated migration source, not generated settings, keys or build trees.
python3 - "$evidence" "$work" <<'PY'
import json
import pathlib
import shutil
import subprocess
import sys

root, workspace = map(pathlib.Path, sys.argv[1:])
files = list(root.glob('*/summary.json'))
if len(files) != 1:
    raise SystemExit('Expected exactly one provider validation summary.')
summary = json.loads(files[0].read_text(encoding='utf-8-sig'))
expected = {f'{auth}/{db}' for auth in ('cookie', 'none') for db in ('sqlite', 'sqlserver', 'none')}
commit = subprocess.check_output(['git', 'rev-parse', 'HEAD'], text=True).strip()
if (summary.get('status') != 'ValidationPassed' or summary.get('liveSqlServer') is not True
        or set(summary.get('scaffolds', [])) != expected or summary.get('commit') != commit):
    raise SystemExit('Live SQL Server evidence is missing or inconsistent.')
scaffold = pathlib.Path(summary['workspace']).resolve()
if not scaffold.is_relative_to(workspace.resolve()):
    raise SystemExit('Unexpected generated workspace.')
migrations = scaffold / 'cookie-sqlserver/ContosoSecurityPortal/src/ContosoSecurityPortal.Infrastructure/Data/Migrations'
sources = list(migrations.glob('*.cs'))
if not any(p.name.endswith('_InitialSqlServer.cs') for p in sources):
    raise SystemExit('Initial SQL Server migration source was not generated.')
destination = files[0].parent / 'initial-sqlserver-migration'
destination.mkdir()
for source in sources:
    shutil.copyfile(source, destination / source.name)
PY

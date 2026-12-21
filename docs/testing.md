# Safe local testing and CI

SQL Server integration tests use **one disposable Linux SQL Server container per run** and a unique database per test. The 28 existing test methods and their business assertions are retained. Application configuration, development databases, production databases, `.env`, and user secrets are never read by this test harness.

## Prerequisites and downloads

Use an existing .NET 10 SDK, the repository's restored NuGet packages, and Docker with Linux containers enabled. PowerShell is required (Windows PowerShell locally, `pwsh` on Linux/macOS and CI). Allow at least 3 GiB of container memory plus resources for the host and .NET tests.

**Ask for approval before installing missing dependencies, restoring packages that require downloads, or downloading a container image.** The integration runner never installs dependencies, restores packages, or pulls an uncached image by default. `-AllowImagePull` explicitly permits downloading `mcr.microsoft.com/mssql/server:2022-latest` if absent. Using the image accepts Microsoft's SQL Server container EULA; Developer edition is for testing and development.

## Local procedure

Run from the repository root. Stop if Docker is unavailable; start Docker Desktop with Linux containers. Do not supply any real database connection string. If `FINCORE_TEST_SQLSERVER` is present, remove it from this shell without printing its value; the runner rejects this legacy setting.

```powershell
# This affects only the current shell.
Remove-Item Env:FINCORE_TEST_SQLSERVER -ErrorAction SilentlyContinue

# Use already-restored packages. If they are missing, obtain approval before dotnet restore.
dotnet build FinCore.slnx --no-restore --configuration Release
# Stop if the build fails.

dotnet test FinCore.Tests/FinCore.Tests.csproj --no-build --no-restore --configuration Release --filter 'FullyQualifiedName!~FinCore.Tests.Integration.' --logger 'trx;LogFileName=unit.trx' --results-directory artifacts/TestResults/unit
# Stop if unit tests fail.

./scripts/Test-IntegrationResultsGuard.ps1
./scripts/Test-IntegrationCleanup.ps1
./scripts/Test-Integration.ps1
```

If and only if downloading the image has been approved, replace the last command with:

```powershell
./scripts/Test-Integration.ps1 -AllowImagePull
```

Linux/macOS users can invoke scripts with `pwsh -File`. Do not change global execution policies. If Windows blocks scripts, obtain approval to use `powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/Test-Integration.ps1` for that process only (append `-AllowImagePull` only with download approval). The integration runner intentionally uses `--no-build --no-restore`: rebuild after changing tests, using the same configuration (`-Configuration Debug` is also supported).

Do not manually configure `FINCORE_TEST_SQLSERVER_RUN_ID`, `FINCORE_TEST_SQLSERVER_PORT`, or `FINCORE_TEST_SQLSERVER_PASSWORD`. The runner creates them for the child test process and restores prior process values in `finally`. Direct integration test execution without disposable configuration fails; tests no longer silently skip.

## Isolation and cleanup

The runner generates a new container name, run ID, and strong random SA password for each invocation. It rejects remote Docker endpoints, requiring a local Unix socket or Windows named pipe. Docker selects an available host port, bound only to `127.0.0.1`. Tests construct their own fixed loopback connection strings; there is no configurable server address, Windows authentication, attached database file, or fallback to application configuration. Each database name contains the run ID and another GUID. Existing test setup applies migrations only to that new database, and existing cleanup drops it.

SQL readiness is checked inside the new container with `SELECT 1` against `master`. Test connections use SQL authentication, encryption with a trusted self-signed container certificate, a short connection timeout, and no connection pooling. The generated password is forwarded to Docker by environment-variable name, rather than passed as a command argument; CI masks it. No application secrets or persistent volumes are used. The random password belongs only to this disposable instance; SA privileges are needed to create, migrate, and drop independent test databases.

The runner removes its exact container in `finally` and fails if cleanup fails. Docker also uses `--rm`. CI has an additional always-run cleanup step on its ephemeral hosted runner. If the process or machine is forcibly terminated, `finally` cannot guarantee cleanup. Inspect only this harness's containers:

```powershell
docker ps -a --filter 'label=fincore.test-run'
# After verifying the exact name belongs to an abandoned test run:
docker rm --force fincore-tests-<run-id>
```

Never use broad Docker prune commands or delete unrelated containers/volumes. Docker administrators can inspect a running container's environment and therefore its temporary password. Run this harness only against a trusted local Docker engine. No setup can protect against a privileged actor deliberately replacing Docker or forging the harness environment.

## CI gates and results

CI restores and builds once, runs unit tests without SQL Server, then starts one disposable SQL Server for integration tests. It checks both the `dotnet test` exit code and the resulting TRX against `scripts/integration-tests.txt`, which names all 28 existing SQL tests. Missing reports, zero tests, missing test names, duplicate/replaced tests, failures, and skipped tests all fail the gate. The manifest must remain at least 28 entries; when intentionally adding tests, extend it with their fully qualified names.

`scripts/Test-IntegrationResultsGuard.ps1` exercises the gate without Docker, including a successful report and missing, empty, skipped, failed, replaced, duplicate, and malformed reports. CI also runs these checks.

`scripts/Test-IntegrationCleanup.ps1` runs 16 scenarios against the runner's actual cleanup block with Docker mocked. It verifies environment restoration, exact-container diagnostics, and failure propagation. CI runs this suite before starting SQL Server.

TRX files are under ignored `artifacts/TestResults/`; integration results use a fresh run directory so old reports cannot satisfy the gate. CI uploads reports even after failures. Do not add secrets or real customer data to tests or diagnostic output.

## Remaining operational limits

The SQL Server image uses the mutable `2022-latest` tag. For reproducible infrastructure, approve and verify an image digest before pinning it. Docker availability, image availability, resource limits, and the container's `sqlcmd` path can prevent startup; those conditions fail the job rather than skip SQL tests. Readiness allows 90 attempts with a two-second pause and a two-second SQL login timeout. CI also has a 20-minute job timeout.

The SQL tests exercise real persistence behavior, but a successful unit or harness-gate run alone does not establish that the financial integration assertions pass. A Docker-backed integration run is required for that result. CI execution itself must also be verified after these uncommitted changes are reviewed.

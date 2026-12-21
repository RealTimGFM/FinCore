param(
    [ValidateSet('Debug', 'Release')][string] $Configuration = 'Release',
    [switch] $AllowImagePull
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$image = 'mcr.microsoft.com/mssql/server:2022-latest'
$runId = [guid]::NewGuid().ToString('N')
$container = "fincore-tests-$runId"
$results = Join-Path $repo "artifacts/TestResults/integration/$runId"
$keys = @('MSSQL_SA_PASSWORD', 'SQLCMDPASSWORD', 'FINCORE_TEST_SQLSERVER_RUN_ID',
    'FINCORE_TEST_SQLSERVER_PORT', 'FINCORE_TEST_SQLSERVER_PASSWORD')
$saved = @{}
foreach ($key in $keys) { $saved[$key] = [Environment]::GetEnvironmentVariable($key, 'Process') }
$created = $false

try {
    if (![string]::IsNullOrEmpty($env:FINCORE_TEST_SQLSERVER)) {
        throw 'Remove FINCORE_TEST_SQLSERVER. Arbitrary SQL Server connections are prohibited.'
    }
    # A remote engine would publish its loopback port on another machine, while
    # dotnet connects locally. Reject it before creating or connecting to anything.
    if ($env:DOCKER_HOST -and !$env:DOCKER_CONTEXT) {
        $dockerEndpoint = $env:DOCKER_HOST
    }
    else {
        $dockerEndpoint = & docker context inspect --format '{{.Endpoints.docker.Host}}'
        if ($LASTEXITCODE -ne 0) { throw 'Cannot inspect the active Docker endpoint.' }
    }
    if ("$dockerEndpoint" -notmatch '^(unix:///|npipe:////\./pipe/)') {
        throw 'Only a trusted local Docker engine using a Unix socket or Windows named pipe is supported.'
    }
    & docker info --format '{{.ServerVersion}}' | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Docker engine unavailable. Start Docker Desktop (Linux containers).' }
    $cachedImage = & docker image ls --quiet $image
    if ($LASTEXITCODE -ne 0) { throw 'Cannot inspect the local Docker image cache.' }
    if (!$cachedImage) {
        if (!$AllowImagePull) { throw 'SQL Server image is not cached. Obtain approval before rerunning with -AllowImagePull.' }
        & docker pull $image
        if ($LASTEXITCODE -ne 0) { throw 'SQL Server image download failed.' }
    }

    # Forward the secret by environment-variable name; never put its value in command arguments.
    $env:MSSQL_SA_PASSWORD = 'Fc!' + [guid]::NewGuid().ToString('N') + [guid]::NewGuid().ToString('N')
    $env:SQLCMDPASSWORD = $env:MSSQL_SA_PASSWORD
    if ($env:GITHUB_ACTIONS -eq 'true') { Write-Host "::add-mask::$env:MSSQL_SA_PASSWORD" }
    & docker run --detach --rm --pull never --name $container `
        --label "fincore.test-run=$runId" --memory 3g `
        --publish '127.0.0.1::1433' --env ACCEPT_EULA=Y --env MSSQL_PID=Developer `
        --env MSSQL_SA_PASSWORD $image | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Disposable SQL Server could not start.' }
    $created = $true
    $binding = & docker port $container 1433/tcp
    if ($LASTEXITCODE -ne 0 -or "$binding".Trim() -notmatch '^127\.0\.0\.1:(\d+)$') { throw 'Cannot determine disposable SQL Server loopback port.' }
    $env:FINCORE_TEST_SQLSERVER_RUN_ID = $runId
    $env:FINCORE_TEST_SQLSERVER_PORT = $Matches[1]
    $env:FINCORE_TEST_SQLSERVER_PASSWORD = $env:MSSQL_SA_PASSWORD

    $ready = $false
    for ($attempt = 0; $attempt -lt 90; $attempt++) {
        # The readiness probe runs inside the new container, against master only.
        # Windows PowerShell turns native stderr into errors. A refused login during
        # startup is expected: inspect the exit code and retry, without hiding later failures.
        $probePreference = $ErrorActionPreference
        try {
            $ErrorActionPreference = 'Continue'
            & docker exec --env SQLCMDPASSWORD $container /opt/mssql-tools18/bin/sqlcmd `
                -S localhost -U sa -C -b -l 2 -Q 'SELECT 1' *> $null
            $probeExitCode = $LASTEXITCODE
        }
        finally { $ErrorActionPreference = $probePreference }
        if ($probeExitCode -eq 0) { $ready = $true; break }
        Start-Sleep -Seconds 2
    }
    if (!$ready) { throw 'Disposable SQL Server did not become ready within the startup window.' }

    & dotnet test (Join-Path $repo 'FinCore.Tests/FinCore.Tests.csproj') `
        --no-build --no-restore --configuration $Configuration `
        --filter 'FullyQualifiedName~FinCore.Tests.Integration.' `
        --logger 'trx;LogFileName=integration.trx' --results-directory $results
    $testExitCode = $LASTEXITCODE
    & (Join-Path $PSScriptRoot 'Assert-IntegrationResults.ps1') -ResultsFile (Join-Path $results 'integration.trx')
    if ($testExitCode -ne 0) { throw "Integration test process failed (exit $testExitCode)." }
}
finally {
    $cleanupFailed = $false
    try {
        if ($created) {
            & docker rm --force $container | Out-Null
            $cleanupFailed = $LASTEXITCODE -ne 0
        }
    }
    catch { $cleanupFailed = $true }
    finally {
        foreach ($key in $keys) {
            # Preserve absence: newer .NET versions distinguish an empty value from null.
            $previousValue = $saved[$key]
            if ($null -eq $previousValue) { $previousValue = [NullString]::Value }
            [Environment]::SetEnvironmentVariable($key, $previousValue, 'Process')
        }
    }
    if ($cleanupFailed) { throw "Could not remove disposable container $container. Remove this specific container manually." }
}

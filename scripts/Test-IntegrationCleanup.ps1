# Executes only the runner's cleanup block. Docker is always mocked; no SQL Server is started.
$ErrorActionPreference = 'Stop'
$tokens = $null
$parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile(
    (Join-Path $PSScriptRoot 'Test-Integration.ps1'), [ref]$tokens, [ref]$parseErrors)
if ($parseErrors) { throw $parseErrors }
$runnerTry = @($ast.EndBlock.Statements | Where-Object {
    $_ -is [System.Management.Automation.Language.TryStatementAst]
})
if ($runnerTry.Count -ne 1 -or !$runnerTry[0].Finally) { throw 'Cannot identify runner cleanup block.' }
$cleanupText = $runnerTry[0].Finally.Extent.Text
$cleanup = [scriptblock]::Create($cleanupText.Substring(1, $cleanupText.Length - 2))

$keys = @('MSSQL_SA_PASSWORD', 'SQLCMDPASSWORD', 'FINCORE_TEST_SQLSERVER_RUN_ID',
    'FINCORE_TEST_SQLSERVER_PORT', 'FINCORE_TEST_SQLSERVER_PASSWORD')
$original = @{}
foreach ($key in $keys) { $original[$key] = [Environment]::GetEnvironmentVariable($key, 'Process') }
$container = 'fincore-tests-mocked-cleanup'
$checks = 0

function docker {
    if ($args.Count -ne 3 -or $args[0] -ne 'rm' -or
        $args[1] -ne '--force' -or $args[2] -ne $container) {
        throw 'Unexpected Docker invocation in cleanup regression.'
    }
    $script:removalCalls++
    if ($script:mode -eq 'throws') { throw 'Mocked Docker removal exception.' }
    $global:LASTEXITCODE = 0
    if ($script:mode -eq 'nonzero') { $global:LASTEXITCODE = 17 }
}

try {
    foreach ($mode in @('throws', 'nonzero', 'success', 'not-created')) {
        foreach ($pendingFailure in @($false, $true)) {
            foreach ($previouslySet in @($false, $true)) {
                $saved = @{}
                foreach ($key in $keys) {
                    $saved[$key] = $null
                    if ($previouslySet) { $saved[$key] = "original-$key" }
                    [Environment]::SetEnvironmentVariable($key, "temporary-$key", 'Process')
                }
                $created = $mode -ne 'not-created'
                $removalCalls = 0
                $failure = & {
                    try {
                        try {
                            if ($pendingFailure) { throw 'Original integration failure.' }
                        }
                        finally { . $cleanup }
                    }
                    catch { $_ }
                }

                foreach ($key in $keys) {
                    if ([Environment]::GetEnvironmentVariable($key, 'Process') -cne $saved[$key]) {
                        throw "Environment restoration failed for $key (mode=$mode)."
                    }
                }
                $expectedCalls = 0
                if ($created) { $expectedCalls = 1 }
                if ($removalCalls -ne $expectedCalls) { throw 'Unexpected removal call count.' }
                if ($mode -in @('throws', 'nonzero')) {
                    if (!$failure -or $failure.Exception.Message -cne
                        "Could not remove disposable container $container. Remove this specific container manually.") {
                        throw 'Cleanup failure must fail and identify the exact container.'
                    }
                }
                elseif ($pendingFailure) {
                    if (!$failure -or $failure.Exception.Message -cne 'Original integration failure.') {
                        throw 'Cleanup changed the original integration failure.'
                    }
                }
                elseif ($failure) { throw $failure }
                $checks++
            }
        }
    }
}
finally {
    foreach ($key in $keys) {
        $previousValue = $original[$key]
        if ($null -eq $previousValue) { $previousValue = [NullString]::Value }
        [Environment]::SetEnvironmentVariable($key, $previousValue, 'Process')
    }
}
Write-Host "Passed $checks mocked cleanup scenarios; no real Docker commands executed."

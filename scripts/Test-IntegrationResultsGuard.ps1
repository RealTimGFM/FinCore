# Dependency-free regression tests for the CI result gate. No SQL Server or Docker access.
$ErrorActionPreference = 'Stop'
$validator = Join-Path $PSScriptRoot 'Assert-IntegrationResults.ps1'
$names = @(Get-Content (Join-Path $PSScriptRoot 'integration-tests.txt'))
$directory = Join-Path (Split-Path -Parent $PSScriptRoot) "artifacts/TestResults/guard/$([guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Path $directory -Force | Out-Null
$file = Join-Path $directory 'fixture.trx'
$script:checks = 0

function Write-Fixture($TestNames, $Outcome = 'Passed', $Count = $TestNames.Count) {
    $results = ($TestNames | ForEach-Object { '<UnitTestResult testName="' + $_ + '" outcome="' + $Outcome + '" />' }) -join ''
    $xml = '<TestRun xmlns="http://microsoft.com/schemas/VisualStudio/TeamTest/2010"><Results>' + $results +
        '</Results><ResultSummary outcome="Completed"><Counters total="' + $Count + '" executed="' + $Count +
        '" passed="' + $Count + '" /></ResultSummary></TestRun>'
    [IO.File]::WriteAllText($file, $xml)
}

function Assert-Rejected([scriptblock] $Action) {
    $rejected = $false
    try { & $Action } catch { $rejected = $true }
    if (!$rejected) { throw 'Result gate accepted an invalid integration run.' }
    $script:checks++
}

Assert-Rejected { & $validator -ResultsFile (Join-Path $directory 'missing.trx') }
Write-Fixture $names
& $validator -ResultsFile $file
$script:checks++
Write-Fixture @($names | Select-Object -Skip 1)
Assert-Rejected { & $validator -ResultsFile $file }
Write-Fixture $names -Outcome 'NotExecuted'
Assert-Rejected { & $validator -ResultsFile $file }
Write-Fixture $names -Outcome 'Failed'
Assert-Rejected { & $validator -ResultsFile $file }
Write-Fixture @($names[0..26] + 'FinCore.Tests.Integration.Replacement.Unexpected')
Assert-Rejected { & $validator -ResultsFile $file }
Write-Fixture @($names[0..26] + $names[0])
Assert-Rejected { & $validator -ResultsFile $file }
Write-Fixture @()
Assert-Rejected { & $validator -ResultsFile $file }
[IO.File]::WriteAllText($file, '<malformed')
Assert-Rejected { & $validator -ResultsFile $file }
Write-Host "Passed $script:checks integration result gate checks."

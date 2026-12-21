param(
    [Parameter(Mandatory = $true)][string] $ResultsFile,
    [string] $Manifest = (Join-Path $PSScriptRoot 'integration-tests.txt')
)

$ErrorActionPreference = 'Stop'
if (!(Test-Path -LiteralPath $ResultsFile -PathType Leaf)) { throw 'Integration TRX is missing.' }
$expected = @(Get-Content -LiteralPath $Manifest | Where-Object { $_.Trim() })
if ($expected.Count -lt 28 -or @($expected | Select-Object -Unique).Count -ne $expected.Count) {
    throw 'Integration manifest must contain at least the 28 existing tests, without duplicates.'
}
[xml] $trx = Get-Content -LiteralPath $ResultsFile -Raw
$ns = New-Object System.Xml.XmlNamespaceManager($trx.NameTable)
$ns.AddNamespace('t', 'http://microsoft.com/schemas/VisualStudio/TeamTest/2010')
$counters = $trx.SelectSingleNode('/t:TestRun/t:ResultSummary/t:Counters', $ns)
$summary = $trx.SelectSingleNode('/t:TestRun/t:ResultSummary', $ns)
$results = @($trx.SelectNodes('/t:TestRun/t:Results/t:UnitTestResult', $ns))
if (!$counters -or !$summary -or $summary.outcome -ne 'Completed' -or
    [int]$counters.total -ne $expected.Count -or
    [int]$counters.executed -ne $expected.Count -or
    [int]$counters.passed -ne $expected.Count -or
    $results.Count -ne $expected.Count) {
    throw 'Integration run is incomplete, failed, skipped, or has an unexpected test count.'
}
foreach ($name in $expected) {
    $matches = @($results | Where-Object { $_.testName -ceq $name })
    if ($matches.Count -ne 1 -or $matches[0].outcome -ne 'Passed') {
        throw "Required integration test did not pass exactly once: $name"
    }
}
Write-Host "Verified all $($expected.Count) required integration tests passed; none missing or skipped."

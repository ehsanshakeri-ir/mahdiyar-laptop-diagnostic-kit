[CmdletBinding()]
param(
    [string]$InitialReportFolder = "",
    [string]$ReturnReportFolder = ""
)

$ErrorActionPreference = "Stop"

function Select-ReportFolder {
    param([string]$Description)
    try {
        Add-Type -AssemblyName System.Windows.Forms
        $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
        $dialog.Description = $Description
        $dialog.ShowNewFolderButton = $false
        if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            return $dialog.SelectedPath
        }
    }
    catch {
    }
    return Read-Host $Description
}

function HtmlSafe {
    param([object]$Value)
    if ($null -eq $Value) {
        return ""
    }
    return [System.Net.WebUtility]::HtmlEncode([string]$Value)
}

if ([string]::IsNullOrWhiteSpace($InitialReportFolder)) {
    $InitialReportFolder = Select-ReportFolder "Select the INITIAL acceptance report folder"
}
if ([string]::IsNullOrWhiteSpace($ReturnReportFolder)) {
    $ReturnReportFolder = Select-ReportFolder "Select the RETURN report folder"
}

$initialCsv = Join-Path $InitialReportFolder "Checklist-AutoResults.csv"
$returnCsv = Join-Path $ReturnReportFolder "Checklist-AutoResults.csv"

if (-not (Test-Path $initialCsv)) {
    throw "Initial Checklist-AutoResults.csv was not found."
}
if (-not (Test-Path $returnCsv)) {
    throw "Return Checklist-AutoResults.csv was not found."
}

$initialRows = @(Import-Csv $initialCsv)
$returnRows = @(Import-Csv $returnCsv)
$initialMap = @{}
$returnMap = @{}

foreach ($row in $initialRows) {
    if (-not [string]::IsNullOrWhiteSpace($row.TestCode)) {
        $initialMap[$row.TestCode] = $row
    }
}
foreach ($row in $returnRows) {
    if (-not [string]::IsNullOrWhiteSpace($row.TestCode)) {
        $returnMap[$row.TestCode] = $row
    }
}

$allCodes = @($initialMap.Keys + $returnMap.Keys | Sort-Object -Unique)
$comparison = New-Object System.Collections.ArrayList

foreach ($code in $allCodes) {
    $before = $initialMap[$code]
    $after = $returnMap[$code]
    $beforeResult = ""
    $beforeObservation = ""
    $beforeEvidence = ""
    $afterResult = ""
    $afterObservation = ""
    $afterEvidence = ""

    if ($null -ne $before) {
        $beforeResult = $before.Result
        $beforeObservation = $before.Observation
        $beforeEvidence = $before.Evidence
    }
    if ($null -ne $after) {
        $afterResult = $after.Result
        $afterObservation = $after.Observation
        $afterEvidence = $after.Evidence
    }

    $change = "UNCHANGED"
    if ($null -eq $before) {
        $change = "NEW CHECK"
    }
    elseif ($null -eq $after) {
        $change = "MISSING IN RETURN"
    }
    elseif ($beforeResult -ne $afterResult) {
        if ($beforeResult -eq "PASS" -and $afterResult -eq "FAIL") {
            $change = "NEW FAILURE"
        }
        elseif ($beforeResult -eq "PASS" -and $afterResult -eq "REVIEW") {
            $change = "NEW REVIEW"
        }
        elseif ($afterResult -eq "PASS") {
            $change = "IMPROVED"
        }
        else {
            $change = "CHANGED"
        }
    }
    elseif ($beforeObservation -ne $afterObservation) {
        $change = "VALUE CHANGED"
    }

    [void]$comparison.Add([pscustomobject]@{
        TestCode = $code
        InitialResult = $beforeResult
        ReturnResult = $afterResult
        Change = $change
        InitialObservation = $beforeObservation
        ReturnObservation = $afterObservation
        InitialEvidence = $beforeEvidence
        ReturnEvidence = $afterEvidence
    })
}

$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$csvPath = Join-Path $ReturnReportFolder ("Initial-vs-Return-Comparison-{0}.csv" -f $timestamp)
$htmlPath = Join-Path $ReturnReportFolder ("Initial-vs-Return-Comparison-{0}.html" -f $timestamp)
$comparison | Export-Csv -Path $csvPath -NoTypeInformation -Encoding UTF8

$newFailureCount = @($comparison | Where-Object { $_.Change -eq "NEW FAILURE" }).Count
$newReviewCount = @($comparison | Where-Object { $_.Change -eq "NEW REVIEW" }).Count
$changedCount = @($comparison | Where-Object { $_.Change -ne "UNCHANGED" }).Count

$rows = foreach ($item in $comparison) {
    $className = ""
    if ($item.Change -eq "NEW FAILURE") {
        $className = "fail"
    }
    elseif ($item.Change -eq "NEW REVIEW") {
        $className = "review"
    }
    elseif ($item.Change -eq "IMPROVED") {
        $className = "pass"
    }
    "<tr class='$className'><td>$(HtmlSafe $item.TestCode)</td><td>$(HtmlSafe $item.InitialResult)</td><td>$(HtmlSafe $item.ReturnResult)</td><td>$(HtmlSafe $item.Change)</td><td>$(HtmlSafe $item.InitialObservation)</td><td>$(HtmlSafe $item.ReturnObservation)</td></tr>"
}

$html = @"
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Mahdiyar Initial vs Return Comparison</title>
<style>
body{font-family:Segoe UI,Tahoma,Arial;background:#f1f5f9;color:#0f172a;margin:0}
.wrap{max-width:1500px;margin:auto;padding:24px}
header{background:#17324d;color:white;padding:24px;border-radius:14px}
.cards{display:flex;gap:12px;margin:18px 0;flex-wrap:wrap}.card{background:white;padding:16px 22px;border-radius:10px;min-width:160px}
.card strong{display:block;font-size:26px}.bad{border-top:4px solid #ef4444}.warn{border-top:4px solid #f59e0b}.info{border-top:4px solid #3b82f6}
section{background:white;padding:16px;border-radius:14px;overflow:auto}
table{border-collapse:collapse;width:100%;font-size:13px}th{background:#0f766e;color:white;text-align:left;padding:9px}
td{padding:8px;border-bottom:1px solid #e2e8f0;vertical-align:top}.fail{background:#fee2e2}.review{background:#fef3c7}.pass{background:#dcfce7}
</style>
</head>
<body><div class="wrap">
<header><h1>Mahdiyar Initial vs Return Comparison</h1>
<p>Initial: $(HtmlSafe $InitialReportFolder)</p><p>Return: $(HtmlSafe $ReturnReportFolder)</p></header>
<div class="cards">
<div class="card bad"><span>NEW FAILURE</span><strong>$newFailureCount</strong></div>
<div class="card warn"><span>NEW REVIEW</span><strong>$newReviewCount</strong></div>
<div class="card info"><span>ALL CHANGES</span><strong>$changedCount</strong></div>
</div>
<section><table><thead><tr><th>Test code</th><th>Initial</th><th>Return</th><th>Change</th><th>Initial observation</th><th>Return observation</th></tr></thead>
<tbody>$($rows -join [Environment]::NewLine)</tbody></table></section>
</div></body></html>
"@

$html | Out-File -FilePath $htmlPath -Encoding UTF8 -Force
Start-Process $htmlPath
Write-Host "Comparison created:" -ForegroundColor Green
Write-Host $htmlPath

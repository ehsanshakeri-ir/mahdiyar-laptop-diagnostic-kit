[CmdletBinding()]
param(
    [ValidateSet("Quick", "Standard", "Deep")]
    [string]$Profile = "",

    [string]$AssetTag = "",

    [switch]$RunDefenderQuickScan,

    [switch]$NoOpenReport
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = "Continue"
$ProgressPreference = "SilentlyContinue"

$ScriptVersion = "1.0.0"
$CompanyName = "Mahdiyar Holding"

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Convert-ToSafeName {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) {
        return "UNASSIGNED"
    }
    $safe = $Text -replace '[\\/:*?"<>|]', "-"
    $safe = $safe -replace '\s+', "_"
    return $safe.Trim(" ._")
}

function Convert-HtmlSafe {
    param([object]$Value)
    if ($null -eq $Value) {
        return ""
    }
    return [System.Net.WebUtility]::HtmlEncode([string]$Value)
}

function Write-Stage {
    param([string]$Message)
    Write-Host ""
    Write-Host ("== {0}" -f $Message) -ForegroundColor Cyan
}

function Add-Check {
    param(
        [string]$Id,
        [string]$ChecklistCode,
        [string]$Category,
        [string]$Title,
        [ValidateSet("PASS", "FAIL", "REVIEW", "NA", "INFO")]
        [string]$Result,
        [string]$Observation,
        [string]$Evidence
    )
    $item = [pscustomobject]@{
        CheckId       = $Id
        ChecklistCode = $ChecklistCode
        Category      = $Category
        Title         = $Title
        Result        = $Result
        Observation   = $Observation
        Evidence      = $Evidence
    }
    [void]$script:Checks.Add($item)

    if (-not [string]::IsNullOrWhiteSpace($ChecklistCode)) {
        $auto = [pscustomobject]@{
            TestCode    = $ChecklistCode
            Result      = $Result
            Observation = $Observation
            Evidence    = $Evidence
        }
        [void]$script:AutoResults.Add($auto)
    }
}

function Save-Json {
    param(
        [object]$Object,
        [string]$Path,
        [int]$Depth = 8
    )
    try {
        $Object | ConvertTo-Json -Depth $Depth | Out-File -FilePath $Path -Encoding UTF8 -Force
    }
    catch {
        ("JSON export failed: {0}" -f $_.Exception.Message) | Out-File -FilePath ($Path + ".error.txt") -Encoding UTF8
    }
}

function Invoke-CapturedCommand {
    param(
        [string]$FilePath,
        [string[]]$Arguments,
        [string]$OutputPath
    )
    $result = [ordered]@{
        FilePath = $FilePath
        Arguments = ($Arguments -join " ")
        ExitCode = $null
        OutputPath = $OutputPath
        Succeeded = $false
        Error = ""
    }
    try {
        $output = & $FilePath @Arguments 2>&1 | Out-String
        $result.ExitCode = $LASTEXITCODE
        $output | Out-File -FilePath $OutputPath -Encoding UTF8 -Force
        $result.Succeeded = $true
    }
    catch {
        $result.Error = $_.Exception.Message
        ("Command failed: {0}" -f $_.Exception.Message) | Out-File -FilePath $OutputPath -Encoding UTF8 -Force
    }
    return [pscustomobject]$result
}

function New-HtmlTable {
    param(
        [string]$Title,
        [object[]]$Rows,
        [string[]]$Properties
    )
    $titleSafe = Convert-HtmlSafe $Title
    if ($null -eq $Rows -or @($Rows).Count -eq 0) {
        return "<section><h2>$titleSafe</h2><p class='muted'>No data was returned by this device.</p></section>"
    }
    try {
        $fragment = @($Rows) | Select-Object -Property $Properties | ConvertTo-Html -Fragment
        return "<section><h2>$titleSafe</h2>$($fragment -join [Environment]::NewLine)</section>"
    }
    catch {
        return "<section><h2>$titleSafe</h2><p class='review'>Table rendering failed: $(Convert-HtmlSafe $_.Exception.Message)</p></section>"
    }
}

if (-not (Test-IsAdministrator)) {
    Write-Host "Administrator rights are required. Use Start-Diagnostics.cmd." -ForegroundColor Red
    exit 740
}

if ([string]::IsNullOrWhiteSpace($Profile)) {
    Write-Host "Select test profile:" -ForegroundColor Yellow
    Write-Host "  1) Quick     - inventory and safe health checks"
    Write-Host "  2) Standard  - Quick + CHKDSK Scan + SFC VerifyOnly + DISM ScanHealth"
    Write-Host "  3) Deep      - Standard + power energy/sleep diagnostics"
    $choice = Read-Host "Enter 1, 2 or 3"
    switch ($choice) {
        "1" { $Profile = "Quick" }
        "3" { $Profile = "Deep" }
        default { $Profile = "Standard" }
    }
}

if ([string]::IsNullOrWhiteSpace($AssetTag)) {
    $AssetTag = Read-Host "Enter asset tag (press Enter if not assigned)"
}

$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$computerName = $env:COMPUTERNAME
$safeAsset = Convert-ToSafeName $AssetTag
$safeComputer = Convert-ToSafeName $computerName
$reportRoot = Join-Path $PSScriptRoot "Reports"
$reportFolder = Join-Path $reportRoot ("{0}_{1}_{2}" -f $safeAsset, $safeComputer, $timestamp)
$evidenceFolder = Join-Path $reportFolder "Evidence"
$rawFolder = Join-Path $reportFolder "Raw"

New-Item -ItemType Directory -Path $reportFolder -Force | Out-Null
New-Item -ItemType Directory -Path $evidenceFolder -Force | Out-Null
New-Item -ItemType Directory -Path $rawFolder -Force | Out-Null

$transcriptPath = Join-Path $reportFolder "Execution-Transcript.txt"
try {
    Start-Transcript -Path $transcriptPath -Force | Out-Null
}
catch {
    Write-Warning "Transcript could not be started."
}

$script:Checks = New-Object System.Collections.ArrayList
$script:AutoResults = New-Object System.Collections.ArrayList
$Collected = [ordered]@{}
$Warnings = New-Object System.Collections.ArrayList

Write-Host ""
Write-Host "Mahdiyar Laptop Diagnostic Kit" -ForegroundColor Green
Write-Host ("Version: {0} | Profile: {1} | Asset: {2}" -f $ScriptVersion, $Profile, $safeAsset)
Write-Host "This tool does not collect browser history, personal files, passwords, or BitLocker recovery keys."

Write-Stage "Collecting device identity and hardware inventory"

try {
    $Collected.ComputerSystem = @(Get-CimInstance Win32_ComputerSystem | Select-Object Manufacturer, Model, Name, TotalPhysicalMemory, SystemType, Domain, Workgroup)
}
catch {
    $Collected.ComputerSystem = @()
    [void]$Warnings.Add("ComputerSystem: " + $_.Exception.Message)
}

try {
    $Collected.ComputerSystemProduct = @(Get-CimInstance Win32_ComputerSystemProduct | Select-Object Vendor, Name, Version, IdentifyingNumber, UUID, SKUNumber)
}
catch {
    $Collected.ComputerSystemProduct = @()
    [void]$Warnings.Add("ComputerSystemProduct: " + $_.Exception.Message)
}

try {
    $Collected.BIOS = @(Get-CimInstance Win32_BIOS | Select-Object Manufacturer, SMBIOSBIOSVersion, ReleaseDate, SerialNumber, Version)
}
catch {
    $Collected.BIOS = @()
    [void]$Warnings.Add("BIOS: " + $_.Exception.Message)
}

try {
    $Collected.BaseBoard = @(Get-CimInstance Win32_BaseBoard | Select-Object Manufacturer, Product, Version, SerialNumber)
}
catch {
    $Collected.BaseBoard = @()
    [void]$Warnings.Add("BaseBoard: " + $_.Exception.Message)
}

try {
    $Collected.Processors = @(Get-CimInstance Win32_Processor | Select-Object Name, Manufacturer, NumberOfCores, NumberOfLogicalProcessors, MaxClockSpeed, CurrentClockSpeed, ProcessorId)
}
catch {
    $Collected.Processors = @()
    [void]$Warnings.Add("Processors: " + $_.Exception.Message)
}

try {
    $Collected.MemoryModules = @(Get-CimInstance Win32_PhysicalMemory | Select-Object BankLabel, DeviceLocator, Manufacturer, PartNumber, SerialNumber, Capacity, Speed, ConfiguredClockSpeed, SMBIOSMemoryType)
}
catch {
    $Collected.MemoryModules = @()
    [void]$Warnings.Add("MemoryModules: " + $_.Exception.Message)
}

try {
    $Collected.DiskDrives = @(Get-CimInstance Win32_DiskDrive | Select-Object Model, Manufacturer, SerialNumber, FirmwareRevision, InterfaceType, MediaType, Size, Status, PNPDeviceID)
}
catch {
    $Collected.DiskDrives = @()
    [void]$Warnings.Add("DiskDrives: " + $_.Exception.Message)
}

try {
    $Collected.LogicalDisks = @(Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" | Select-Object DeviceID, VolumeName, FileSystem, Size, FreeSpace, Status)
}
catch {
    $Collected.LogicalDisks = @()
    [void]$Warnings.Add("LogicalDisks: " + $_.Exception.Message)
}

try {
    $Collected.VideoControllers = @(Get-CimInstance Win32_VideoController | Select-Object Name, VideoProcessor, AdapterRAM, DriverVersion, DriverDate, CurrentHorizontalResolution, CurrentVerticalResolution, CurrentRefreshRate, Status)
}
catch {
    $Collected.VideoControllers = @()
    [void]$Warnings.Add("VideoControllers: " + $_.Exception.Message)
}

try {
    $Collected.NetworkAdapters = @(Get-CimInstance Win32_NetworkAdapter | Where-Object { $_.PhysicalAdapter } | Select-Object Name, Manufacturer, MACAddress, AdapterType, NetEnabled, Speed, PNPDeviceID)
}
catch {
    $Collected.NetworkAdapters = @()
    [void]$Warnings.Add("NetworkAdapters: " + $_.Exception.Message)
}

try {
    $Collected.SoundDevices = @(Get-CimInstance Win32_SoundDevice | Select-Object Name, Manufacturer, Status, PNPDeviceID)
}
catch {
    $Collected.SoundDevices = @()
}

try {
    $Collected.Batteries = @(Get-CimInstance Win32_Battery | Select-Object Name, DeviceID, Status, BatteryStatus, EstimatedChargeRemaining, EstimatedRunTime, DesignVoltage, Chemistry)
}
catch {
    $Collected.Batteries = @()
}

try {
    $Collected.OperatingSystem = @(Get-CimInstance Win32_OperatingSystem | Select-Object Caption, Version, BuildNumber, OSArchitecture, InstallDate, LastBootUpTime, LocalDateTime)
}
catch {
    $Collected.OperatingSystem = @()
    [void]$Warnings.Add("OperatingSystem: " + $_.Exception.Message)
}

try {
    $serial = ""
    if (@($Collected.BIOS).Count -gt 0) {
        $serial = [string]$Collected.BIOS[0].SerialNumber
    }
    $badSerialValues = @("", "Default string", "To be filled by O.E.M.", "System Serial Number", "None", "0")
    if ($badSerialValues -contains $serial.Trim()) {
        Add-Check "AUTO-001" "MH-LT-002" "Identity" "BIOS serial number" "FAIL" ("Invalid or missing serial: {0}" -f $serial) "Raw\Inventory.json"
    }
    else {
        Add-Check "AUTO-001" "MH-LT-002" "Identity" "BIOS serial number" "PASS" $serial "Raw\Inventory.json"
    }
}
catch {
    Add-Check "AUTO-001" "MH-LT-002" "Identity" "BIOS serial number" "REVIEW" $_.Exception.Message "Raw\Inventory.json"
}

if (@($Collected.ComputerSystem).Count -gt 0) {
    $modelText = ("{0} {1}" -f $Collected.ComputerSystem[0].Manufacturer, $Collected.ComputerSystem[0].Model).Trim()
    Add-Check "AUTO-002" "MH-LT-003" "Identity" "Manufacturer and model detected" "PASS" $modelText "Raw\Inventory.json"
}
else {
    Add-Check "AUTO-002" "MH-LT-003" "Identity" "Manufacturer and model detected" "REVIEW" "No data returned." "Raw\Inventory.json"
}

if (@($Collected.Processors).Count -gt 0) {
    $cpuText = ($Collected.Processors | ForEach-Object { "{0}; {1}C/{2}T" -f $_.Name, $_.NumberOfCores, $_.NumberOfLogicalProcessors }) -join " | "
    Add-Check "AUTO-003" "MH-LT-061" "CPU" "Processor inventory" "PASS" $cpuText "Raw\Inventory.json"
}
else {
    Add-Check "AUTO-003" "MH-LT-061" "CPU" "Processor inventory" "FAIL" "No processor was returned by WMI." "Raw\Inventory.json"
}

$totalMemoryBytes = 0
foreach ($module in @($Collected.MemoryModules)) {
    if ($null -ne $module.Capacity) {
        $totalMemoryBytes += [int64]$module.Capacity
    }
}
$totalMemoryGB = [math]::Round($totalMemoryBytes / 1GB, 2)
if ($totalMemoryGB -gt 0) {
    Add-Check "AUTO-004" "MH-LT-071" "Memory" "Installed memory detected" "PASS" ("{0} GB in {1} module(s)" -f $totalMemoryGB, @($Collected.MemoryModules).Count) "Raw\Inventory.json"
    Add-Check "AUTO-005" "MH-LT-072" "Memory" "Memory module inventory" "INFO" ("{0} module(s) captured with part and serial fields when exposed by firmware." -f @($Collected.MemoryModules).Count) "Raw\Inventory.json"
}
else {
    Add-Check "AUTO-004" "MH-LT-071" "Memory" "Installed memory detected" "FAIL" "Memory capacity could not be detected." "Raw\Inventory.json"
}

if (@($Collected.VideoControllers).Count -gt 0) {
    $gpuText = ($Collected.VideoControllers | ForEach-Object { $_.Name }) -join " | "
    Add-Check "AUTO-006" "MH-LT-090" "Graphics" "Graphics adapter inventory" "PASS" $gpuText "Raw\Inventory.json"
}
else {
    Add-Check "AUTO-006" "MH-LT-090" "Graphics" "Graphics adapter inventory" "REVIEW" "No graphics controller was returned." "Raw\Inventory.json"
}

Write-Stage "Collecting firmware and security state"

$secureBoot = $null
try {
    $secureBoot = Confirm-SecureBootUEFI -ErrorAction Stop
    $Collected.SecureBoot = [pscustomobject]@{ Supported = $true; Enabled = [bool]$secureBoot }
    if ($secureBoot) {
        Add-Check "AUTO-007" "MH-LT-022" "Firmware" "Secure Boot" "PASS" "Secure Boot is enabled." "Raw\Security.json"
    }
    else {
        Add-Check "AUTO-007" "MH-LT-022" "Firmware" "Secure Boot" "REVIEW" "Secure Boot is supported but disabled." "Raw\Security.json"
    }
}
catch {
    $Collected.SecureBoot = [pscustomobject]@{ Supported = $false; Enabled = $null; Error = $_.Exception.Message }
    Add-Check "AUTO-007" "MH-LT-022" "Firmware" "Secure Boot" "NA" "Secure Boot status was not available. The device may use legacy BIOS." "Raw\Security.json"
}

try {
    $tpm = Get-Tpm -ErrorAction Stop
    $Collected.TPM = @($tpm | Select-Object TpmPresent, TpmReady, TpmEnabled, TpmActivated, TpmOwned, ManufacturerIdTxt, ManufacturerVersion)
    if ($tpm.TpmPresent -and $tpm.TpmReady) {
        Add-Check "AUTO-008" "MH-LT-023" "Security" "TPM present and ready" "PASS" ("TPM present; ready; manufacturer {0}" -f $tpm.ManufacturerIdTxt) "Raw\Security.json"
    }
    elseif ($tpm.TpmPresent) {
        Add-Check "AUTO-008" "MH-LT-023" "Security" "TPM present and ready" "REVIEW" "TPM is present but not ready." "Raw\Security.json"
    }
    else {
        Add-Check "AUTO-008" "MH-LT-023" "Security" "TPM present and ready" "FAIL" "TPM was not detected." "Raw\Security.json"
    }
}
catch {
    $Collected.TPM = @()
    Add-Check "AUTO-008" "MH-LT-023" "Security" "TPM present and ready" "REVIEW" $_.Exception.Message "Raw\Security.json"
}

try {
    $licenseProducts = @(Get-CimInstance SoftwareLicensingProduct | Where-Object { $_.PartialProductKey -and $_.Name -like "Windows*" } | Select-Object Name, Description, LicenseStatus, PartialProductKey)
    $Collected.WindowsLicensing = $licenseProducts
    $licensed = @($licenseProducts | Where-Object { $_.LicenseStatus -eq 1 })
    if ($licensed.Count -gt 0) {
        Add-Check "AUTO-009" "MH-LT-128" "Windows" "Windows activation" "PASS" ("Licensed Windows product found: {0}" -f $licensed[0].Name) "Raw\Security.json"
    }
    else {
        Add-Check "AUTO-009" "MH-LT-128" "Windows" "Windows activation" "FAIL" "No licensed Windows product was found." "Raw\Security.json"
    }
}
catch {
    $Collected.WindowsLicensing = @()
    Add-Check "AUTO-009" "MH-LT-128" "Windows" "Windows activation" "REVIEW" $_.Exception.Message "Raw\Security.json"
}

try {
    if (Get-Command Get-BitLockerVolume -ErrorAction SilentlyContinue) {
        $bitLocker = @(Get-BitLockerVolume | Select-Object MountPoint, VolumeType, VolumeStatus, EncryptionPercentage, ProtectionStatus, EncryptionMethod, LockStatus)
        $Collected.BitLocker = $bitLocker
        $osBitLocker = @($bitLocker | Where-Object { $_.MountPoint -eq $env:SystemDrive })
        if ($osBitLocker.Count -gt 0 -and [string]$osBitLocker[0].ProtectionStatus -eq "On") {
            Add-Check "AUTO-010" "MH-LT-136" "Security" "Operating system drive encryption" "PASS" ("BitLocker protection is On; {0}" -f $osBitLocker[0].EncryptionMethod) "Raw\Security.json"
        }
        elseif ($osBitLocker.Count -gt 0) {
            Add-Check "AUTO-010" "MH-LT-136" "Security" "Operating system drive encryption" "REVIEW" ("Protection status: {0}" -f $osBitLocker[0].ProtectionStatus) "Raw\Security.json"
        }
        else {
            Add-Check "AUTO-010" "MH-LT-136" "Security" "Operating system drive encryption" "REVIEW" "The OS volume was not returned by Get-BitLockerVolume." "Raw\Security.json"
        }
    }
    else {
        $Collected.BitLocker = @()
        Add-Check "AUTO-010" "MH-LT-136" "Security" "Operating system drive encryption" "NA" "BitLocker cmdlet is not available on this edition." "Raw\Security.json"
    }
}
catch {
    $Collected.BitLocker = @()
    Add-Check "AUTO-010" "MH-LT-136" "Security" "Operating system drive encryption" "REVIEW" $_.Exception.Message "Raw\Security.json"
}

try {
    if (Get-Command Get-MpComputerStatus -ErrorAction SilentlyContinue) {
        $defender = Get-MpComputerStatus
        $Collected.Defender = @($defender | Select-Object AMServiceEnabled, AntivirusEnabled, AntispywareEnabled, RealTimeProtectionEnabled, BehaviorMonitorEnabled, AntivirusSignatureAge, AntivirusSignatureLastUpdated, QuickScanAge, FullScanAge)
        if ($defender.AntivirusEnabled -and $defender.RealTimeProtectionEnabled -and $defender.AntivirusSignatureAge -le 7) {
            Add-Check "AUTO-011" "MH-LT-133" "Security" "Microsoft Defender status" "PASS" ("Enabled; signature age {0} day(s)." -f $defender.AntivirusSignatureAge) "Raw\Security.json"
        }
        else {
            Add-Check "AUTO-011" "MH-LT-133" "Security" "Microsoft Defender status" "REVIEW" ("AV enabled={0}; real-time={1}; signature age={2}" -f $defender.AntivirusEnabled, $defender.RealTimeProtectionEnabled, $defender.AntivirusSignatureAge) "Raw\Security.json"
        }
    }
    else {
        $Collected.Defender = @()
        Add-Check "AUTO-011" "MH-LT-133" "Security" "Microsoft Defender status" "NA" "Defender cmdlets are not available or another security product is managing protection." "Raw\Security.json"
    }
}
catch {
    $Collected.Defender = @()
    Add-Check "AUTO-011" "MH-LT-133" "Security" "Microsoft Defender status" "REVIEW" $_.Exception.Message "Raw\Security.json"
}

Write-Stage "Collecting battery and power data"

$batteryHtml = Join-Path $evidenceFolder "Battery-Report.html"
$batteryXml = Join-Path $rawFolder "Battery-Report.xml"
$batteryReportCreated = $false
try {
    & powercfg.exe /batteryreport /output $batteryHtml | Out-Null
    if (Test-Path $batteryHtml) {
        $batteryReportCreated = $true
    }
    & powercfg.exe /batteryreport /xml /output $batteryXml | Out-Null
}
catch {
    [void]$Warnings.Add("BatteryReport: " + $_.Exception.Message)
}

if ($batteryReportCreated) {
    Add-Check "AUTO-012" "MH-LT-009" "Battery" "Battery report generated" "PASS" "Windows battery report was created." "Evidence\Battery-Report.html"
}
elseif (@($Collected.Batteries).Count -eq 0) {
    Add-Check "AUTO-012" "MH-LT-009" "Battery" "Battery report generated" "NA" "No battery was detected. This may be a desktop device." "Evidence\Battery-Report.html"
}
else {
    Add-Check "AUTO-012" "MH-LT-009" "Battery" "Battery report generated" "REVIEW" "Battery exists but the report was not created." "Execution-Transcript.txt"
}

try {
    $batteryStatic = @(Get-CimInstance -Namespace root/WMI -ClassName BatteryStaticData -ErrorAction Stop | Select-Object InstanceName, DesignedCapacity, SerialNumber, DeviceName, ManufactureName, ManufactureDate)
    $batteryFull = @(Get-CimInstance -Namespace root/WMI -ClassName BatteryFullChargedCapacity -ErrorAction Stop | Select-Object InstanceName, FullChargedCapacity)
    $batteryCycle = @(Get-CimInstance -Namespace root/WMI -ClassName BatteryCycleCount -ErrorAction SilentlyContinue | Select-Object InstanceName, CycleCount)
    $Collected.BatteryStaticData = $batteryStatic
    $Collected.BatteryFullChargedCapacity = $batteryFull
    $Collected.BatteryCycleCount = $batteryCycle

    $batterySummary = New-Object System.Collections.ArrayList
    foreach ($static in $batteryStatic) {
        $fullItem = @($batteryFull | Where-Object { $_.InstanceName -eq $static.InstanceName } | Select-Object -First 1)
        $cycleItem = @($batteryCycle | Where-Object { $_.InstanceName -eq $static.InstanceName } | Select-Object -First 1)
        $fullCapacity = $null
        $healthPercent = $null
        $cycleCount = $null
        if ($fullItem.Count -gt 0) {
            $fullCapacity = $fullItem[0].FullChargedCapacity
        }
        if ($cycleItem.Count -gt 0) {
            $cycleCount = $cycleItem[0].CycleCount
        }
        if ($static.DesignedCapacity -gt 0 -and $null -ne $fullCapacity) {
            $healthPercent = [math]::Round((100.0 * [double]$fullCapacity / [double]$static.DesignedCapacity), 1)
        }
        [void]$batterySummary.Add([pscustomobject]@{
            DeviceName = $static.DeviceName
            SerialNumber = $static.SerialNumber
            DesignedCapacity = $static.DesignedCapacity
            FullChargedCapacity = $fullCapacity
            HealthPercent = $healthPercent
            CycleCount = $cycleCount
        })
    }
    $Collected.BatterySummary = @($batterySummary)

    if (@($batterySummary).Count -gt 0) {
        $healthValues = @($batterySummary | Where-Object { $null -ne $_.HealthPercent } | Select-Object -ExpandProperty HealthPercent)
        if ($healthValues.Count -gt 0) {
            $minHealth = ($healthValues | Measure-Object -Minimum).Minimum
            if ($minHealth -ge 90) {
                Add-Check "AUTO-013" "MH-LT-034" "Battery" "Battery full-charge health" "PASS" ("Minimum calculated health: {0}%" -f $minHealth) "Raw\Battery.json"
            }
            else {
                Add-Check "AUTO-013" "MH-LT-034" "Battery" "Battery full-charge health" "REVIEW" ("Minimum calculated health: {0}%. Compare with purchase/return policy." -f $minHealth) "Raw\Battery.json"
            }
        }
        else {
            Add-Check "AUTO-013" "MH-LT-034" "Battery" "Battery full-charge health" "REVIEW" "Firmware did not expose both design and full-charge capacity." "Evidence\Battery-Report.html"
        }

        $cycleText = ($batterySummary | ForEach-Object { if ($null -eq $_.CycleCount) { "not reported" } else { [string]$_.CycleCount } }) -join " | "
        Add-Check "AUTO-014" "MH-LT-035" "Battery" "Battery cycle count" "INFO" ("Cycle count(s): {0}" -f $cycleText) "Raw\Battery.json"
    }
}
catch {
    $Collected.BatteryStaticData = @()
    $Collected.BatteryFullChargedCapacity = @()
    $Collected.BatteryCycleCount = @()
    $Collected.BatterySummary = @()
    if (@($Collected.Batteries).Count -gt 0) {
        Add-Check "AUTO-013" "MH-LT-034" "Battery" "Battery full-charge health" "REVIEW" "Detailed battery capacity was not exposed by WMI. Use the HTML battery report." "Evidence\Battery-Report.html"
    }
}

Write-Stage "Collecting storage health"

try {
    if (Get-Command Get-PhysicalDisk -ErrorAction SilentlyContinue) {
        $physicalDisks = @(Get-PhysicalDisk)
        $physicalSummary = New-Object System.Collections.ArrayList
        $reliabilitySummary = New-Object System.Collections.ArrayList
        foreach ($disk in $physicalDisks) {
            [void]$physicalSummary.Add([pscustomobject]@{
                FriendlyName = $disk.FriendlyName
                SerialNumber = $disk.SerialNumber
                MediaType = $disk.MediaType
                BusType = $disk.BusType
                Size = $disk.Size
                HealthStatus = $disk.HealthStatus
                OperationalStatus = ($disk.OperationalStatus -join ", ")
                FirmwareVersion = $disk.FirmwareVersion
            })
            try {
                $counter = Get-StorageReliabilityCounter -PhysicalDisk $disk -ErrorAction Stop
                [void]$reliabilitySummary.Add([pscustomobject]@{
                    FriendlyName = $disk.FriendlyName
                    Temperature = $counter.Temperature
                    TemperatureMax = $counter.TemperatureMax
                    Wear = $counter.Wear
                    PowerOnHours = $counter.PowerOnHours
                    ReadErrorsTotal = $counter.ReadErrorsTotal
                    WriteErrorsTotal = $counter.WriteErrorsTotal
                    ReadLatencyMax = $counter.ReadLatencyMax
                    WriteLatencyMax = $counter.WriteLatencyMax
                })
            }
            catch {
                [void]$reliabilitySummary.Add([pscustomobject]@{
                    FriendlyName = $disk.FriendlyName
                    Error = $_.Exception.Message
                })
            }
        }
        $Collected.PhysicalDisks = @($physicalSummary)
        $Collected.StorageReliability = @($reliabilitySummary)

        if ($physicalDisks.Count -gt 0) {
            $unhealthy = @($physicalDisks | Where-Object { [string]$_.HealthStatus -ne "Healthy" })
            if ($unhealthy.Count -eq 0) {
                Add-Check "AUTO-015" "MH-LT-079" "Storage" "Windows physical disk health" "PASS" ("{0} physical disk(s) report Healthy." -f $physicalDisks.Count) "Raw\Storage.json"
            }
            else {
                Add-Check "AUTO-015" "MH-LT-079" "Storage" "Windows physical disk health" "FAIL" ("{0} physical disk(s) are not Healthy." -f $unhealthy.Count) "Raw\Storage.json"
            }
            Add-Check "AUTO-016" "MH-LT-078" "Storage" "Disk identity inventory" "PASS" ("{0} physical disk(s) captured." -f $physicalDisks.Count) "Raw\Storage.json"
        }
        else {
            Add-Check "AUTO-015" "MH-LT-079" "Storage" "Windows physical disk health" "REVIEW" "Get-PhysicalDisk returned no device." "Raw\Storage.json"
        }
    }
    else {
        $Collected.PhysicalDisks = @()
        $Collected.StorageReliability = @()
        Add-Check "AUTO-015" "MH-LT-079" "Storage" "Windows physical disk health" "NA" "Storage cmdlets are not available." "Raw\Storage.json"
    }
}
catch {
    $Collected.PhysicalDisks = @()
    $Collected.StorageReliability = @()
    Add-Check "AUTO-015" "MH-LT-079" "Storage" "Windows physical disk health" "REVIEW" $_.Exception.Message "Raw\Storage.json"
}

foreach ($volume in @($Collected.LogicalDisks)) {
    if ($volume.Size -gt 0) {
        $freePercent = [math]::Round((100.0 * [double]$volume.FreeSpace / [double]$volume.Size), 1)
        if ($freePercent -lt 10) {
            Add-Check ("AUTO-VOL-{0}" -f $volume.DeviceID.TrimEnd(":")) "" "Storage" ("Free space on {0}" -f $volume.DeviceID) "REVIEW" ("Only {0}% free." -f $freePercent) "Raw\Storage.json"
        }
        else {
            Add-Check ("AUTO-VOL-{0}" -f $volume.DeviceID.TrimEnd(":")) "" "Storage" ("Free space on {0}" -f $volume.DeviceID) "INFO" ("{0}% free." -f $freePercent) "Raw\Storage.json"
        }
    }
}

Write-Stage "Checking drivers and hardware error records"

try {
    $pnpProblems = @(Get-CimInstance Win32_PnPEntity | Where-Object { $_.ConfigManagerErrorCode -ne 0 } | Select-Object Name, Manufacturer, PNPClass, DeviceID, ConfigManagerErrorCode, Status)
    $Collected.PnPProblems = $pnpProblems
    if ($pnpProblems.Count -eq 0) {
        Add-Check "AUTO-017" "MH-LT-129" "Drivers" "Plug and Play device problems" "PASS" "No ConfigManager error code was found." "Raw\PnP-Problems.csv"
    }
    else {
        Add-Check "AUTO-017" "MH-LT-129" "Drivers" "Plug and Play device problems" "FAIL" ("{0} device(s) report an error code." -f $pnpProblems.Count) "Raw\PnP-Problems.csv"
    }
}
catch {
    $Collected.PnPProblems = @()
    Add-Check "AUTO-017" "MH-LT-129" "Drivers" "Plug and Play device problems" "REVIEW" $_.Exception.Message "Execution-Transcript.txt"
}

try {
    $driverList = @(Get-CimInstance Win32_PnPSignedDriver | Select-Object DeviceName, DeviceClass, Manufacturer, DriverProviderName, DriverVersion, DriverDate, IsSigned, InfName)
    $Collected.SignedDrivers = $driverList
}
catch {
    $Collected.SignedDrivers = @()
}

$eventDays = 7
if ($Profile -eq "Deep") {
    $eventDays = 30
}
$eventStart = (Get-Date).AddDays(-1 * $eventDays)
$hardwareProviders = @(
    "Microsoft-Windows-WHEA-Logger",
    "Disk",
    "Ntfs",
    "stornvme",
    "storahci",
    "Display",
    "Microsoft-Windows-Kernel-Power"
)

try {
    $systemErrors = @(Get-WinEvent -FilterHashtable @{ LogName = "System"; StartTime = $eventStart; Level = 1, 2 } -ErrorAction Stop |
        Where-Object { $hardwareProviders -contains $_.ProviderName } |
        Select-Object -First 300 TimeCreated, Id, LevelDisplayName, ProviderName, Message)
    $Collected.HardwareEvents = $systemErrors
    $highRiskEvents = @($systemErrors | Where-Object {
        $_.ProviderName -eq "Microsoft-Windows-WHEA-Logger" -or
        $_.ProviderName -eq "Disk" -or
        $_.ProviderName -eq "Ntfs" -or
        $_.ProviderName -eq "stornvme" -or
        $_.ProviderName -eq "storahci"
    })
    if ($highRiskEvents.Count -eq 0) {
        Add-Check "AUTO-018" "MH-LT-134" "Stability" "Recent hardware-related event errors" "PASS" ("No WHEA/storage error event found in the last {0} day(s)." -f $eventDays) "Raw\Hardware-Events.csv"
    }
    else {
        Add-Check "AUTO-018" "MH-LT-134" "Stability" "Recent hardware-related event errors" "REVIEW" ("{0} WHEA/storage event(s) found. Correlate time and repeat count." -f $highRiskEvents.Count) "Raw\Hardware-Events.csv"
    }
}
catch {
    $Collected.HardwareEvents = @()
    Add-Check "AUTO-018" "MH-LT-134" "Stability" "Recent hardware-related event errors" "REVIEW" $_.Exception.Message "Execution-Transcript.txt"
}

try {
    $reliabilityRecords = @(Get-CimInstance -Namespace root/cimv2 -ClassName Win32_ReliabilityRecords -ErrorAction Stop |
        Where-Object { $_.TimeGenerated -ge $eventStart } |
        Select-Object -First 300 TimeGenerated, SourceName, ProductName, EventIdentifier, Message)
    $Collected.ReliabilityRecords = $reliabilityRecords
    if ($reliabilityRecords.Count -eq 0) {
        Add-Check "AUTO-019" "MH-LT-135" "Stability" "Reliability records" "INFO" "No reliability record was returned for the selected period." "Raw\Reliability-Records.csv"
    }
    else {
        Add-Check "AUTO-019" "MH-LT-135" "Stability" "Reliability records" "INFO" ("{0} reliability record(s) captured for review." -f $reliabilityRecords.Count) "Raw\Reliability-Records.csv"
    }
}
catch {
    $Collected.ReliabilityRecords = @()
    Add-Check "AUTO-019" "MH-LT-135" "Stability" "Reliability records" "NA" "Reliability WMI data was not available." "Execution-Transcript.txt"
}

try {
    $timeInfo = [pscustomobject]@{
        TimeZone = (Get-TimeZone).Id
        CurrentTime = Get-Date
        WindowsTimeService = (Get-Service W32Time -ErrorAction SilentlyContinue).Status
    }
    $Collected.TimeConfiguration = @($timeInfo)
    Add-Check "AUTO-020" "MH-LT-140" "Windows" "Time zone and time service" "INFO" ("Time zone: {0}; W32Time: {1}" -f $timeInfo.TimeZone, $timeInfo.WindowsTimeService) "Raw\System.json"
}
catch {
    $Collected.TimeConfiguration = @()
}

Write-Stage "Running profile-specific safe scans"

$Collected.CommandResults = New-Object System.Collections.ArrayList
if ($Profile -eq "Standard" -or $Profile -eq "Deep") {
    $chkdskPath = Join-Path $evidenceFolder "CHKDSK-SystemDrive.txt"
    $chkdskResult = Invoke-CapturedCommand "chkdsk.exe" @($env:SystemDrive, "/scan") $chkdskPath
    [void]$Collected.CommandResults.Add($chkdskResult)
    if ($chkdskResult.Succeeded -and $chkdskResult.ExitCode -eq 0) {
        Add-Check "AUTO-021" "MH-LT-084" "Storage" "CHKDSK online scan" "PASS" "CHKDSK /scan completed with exit code 0." "Evidence\CHKDSK-SystemDrive.txt"
    }
    else {
        Add-Check "AUTO-021" "MH-LT-084" "Storage" "CHKDSK online scan" "REVIEW" ("Exit code: {0}; {1}" -f $chkdskResult.ExitCode, $chkdskResult.Error) "Evidence\CHKDSK-SystemDrive.txt"
    }

    $sfcPath = Join-Path $evidenceFolder "SFC-VerifyOnly.txt"
    $sfcResult = Invoke-CapturedCommand "sfc.exe" @("/verifyonly") $sfcPath
    [void]$Collected.CommandResults.Add($sfcResult)

    $dismPath = Join-Path $evidenceFolder "DISM-ScanHealth.txt"
    $dismResult = Invoke-CapturedCommand "dism.exe" @("/Online", "/Cleanup-Image", "/ScanHealth", "/English") $dismPath
    [void]$Collected.CommandResults.Add($dismResult)

    if ($sfcResult.Succeeded -and $sfcResult.ExitCode -eq 0 -and $dismResult.Succeeded -and $dismResult.ExitCode -eq 0) {
        Add-Check "AUTO-022" "MH-LT-132" "Windows" "Windows component and protected-file verification" "PASS" "SFC VerifyOnly and DISM ScanHealth completed with exit code 0." "Evidence\SFC-VerifyOnly.txt | Evidence\DISM-ScanHealth.txt"
    }
    else {
        Add-Check "AUTO-022" "MH-LT-132" "Windows" "Windows component and protected-file verification" "REVIEW" ("SFC={0}; DISM={1}. Read evidence files." -f $sfcResult.ExitCode, $dismResult.ExitCode) "Evidence\SFC-VerifyOnly.txt | Evidence\DISM-ScanHealth.txt"
    }
}
else {
    Add-Check "AUTO-021" "MH-LT-084" "Storage" "CHKDSK online scan" "NA" "Skipped by Quick profile." ""
    Add-Check "AUTO-022" "MH-LT-132" "Windows" "Windows component and protected-file verification" "NA" "Skipped by Quick profile." ""
}

if ($Profile -eq "Deep") {
    $energyPath = Join-Path $evidenceFolder "Power-Energy-Report.html"
    try {
        & powercfg.exe /energy /duration 60 /output $energyPath | Out-Null
        if (Test-Path $energyPath) {
            Add-Check "AUTO-023" "" "Power" "Power energy diagnostic" "INFO" "A 60-second power energy report was created." "Evidence\Power-Energy-Report.html"
        }
    }
    catch {
        Add-Check "AUTO-023" "" "Power" "Power energy diagnostic" "REVIEW" $_.Exception.Message "Execution-Transcript.txt"
    }

    $sleepStudyPath = Join-Path $evidenceFolder "SleepStudy.html"
    try {
        & powercfg.exe /sleepstudy /output $sleepStudyPath | Out-Null
        if (Test-Path $sleepStudyPath) {
            Add-Check "AUTO-024" "MH-LT-039" "Power" "Sleep study report" "INFO" "SleepStudy report was created." "Evidence\SleepStudy.html"
        }
        else {
            Add-Check "AUTO-024" "MH-LT-039" "Power" "Sleep study report" "NA" "This device may not support Modern Standby SleepStudy." ""
        }
    }
    catch {
        Add-Check "AUTO-024" "MH-LT-039" "Power" "Sleep study report" "NA" "SleepStudy is not supported by this device." ""
    }
}

if ($RunDefenderQuickScan) {
    Write-Stage "Running requested Microsoft Defender Quick Scan"
    try {
        if (Get-Command Start-MpScan -ErrorAction SilentlyContinue) {
            Start-MpScan -ScanType QuickScan
            Add-Check "AUTO-025" "MH-LT-133" "Security" "Requested Defender Quick Scan" "INFO" "Quick Scan command completed. Review Protection History for actions." "Execution-Transcript.txt"
        }
        else {
            Add-Check "AUTO-025" "MH-LT-133" "Security" "Requested Defender Quick Scan" "NA" "Defender scan cmdlet is not available." "Execution-Transcript.txt"
        }
    }
    catch {
        Add-Check "AUTO-025" "MH-LT-133" "Security" "Requested Defender Quick Scan" "REVIEW" $_.Exception.Message "Execution-Transcript.txt"
    }
}

Write-Stage "Detecting optional third-party tools"

$toolCandidates = @(
    [pscustomobject]@{ Name = "HWiNFO"; Pattern = "HWiNFO*.exe"; Purpose = "Sensors, temperatures and hardware report" },
    [pscustomobject]@{ Name = "CrystalDiskInfo"; Pattern = "DiskInfo*.exe"; Purpose = "SMART and storage health" },
    [pscustomobject]@{ Name = "CrystalDiskMark"; Pattern = "DiskMark*.exe"; Purpose = "Storage benchmark" },
    [pscustomobject]@{ Name = "OCCT"; Pattern = "OCCT*.exe"; Purpose = "CPU/RAM/GPU/VRAM stability tests" }
)
$detectedTools = New-Object System.Collections.ArrayList
$toolsPath = Join-Path $PSScriptRoot "Tools"
foreach ($candidate in $toolCandidates) {
    $matches = @(Get-ChildItem -Path $toolsPath -Filter $candidate.Pattern -File -Recurse -ErrorAction SilentlyContinue)
    [void]$detectedTools.Add([pscustomobject]@{
        Name = $candidate.Name
        Purpose = $candidate.Purpose
        Detected = ($matches.Count -gt 0)
        Path = if ($matches.Count -gt 0) { $matches[0].FullName } else { "" }
    })
}
$Collected.OptionalTools = @($detectedTools)

$manualPending = @"
MAHDIYAR MANUAL / EXTERNAL TESTS STILL REQUIRED
================================================

The automated report does not replace physical inspection or controlled stress testing.

1. OEM UEFI diagnostics
   - Run the manufacturer's Fast test for every device.
   - Run Extensive/Full test for Deep acceptance.

2. MemTest86
   - Standard: at least one complete pass.
   - Deep: four complete passes.
   - Any error requires investigation; do not ignore a single error.

3. HWiNFO
   - Save a full hardware report.
   - Start sensor logging before stress tests.

4. CrystalDiskInfo
   - Capture screenshots for every physical drive.
   - Inspect NVMe Critical Warning, media/data integrity errors, wear, power-on hours and host writes.

5. OCCT
   - CPU: 30 minutes
   - Memory: 30 minutes
   - GPU 3D Adaptive: 20-30 minutes
   - VRAM: 20 minutes
   - Power: only 10-15 minutes, with correct adapter, hard surface, open vents and direct supervision.
   - Stop on errors, artifacts, shutdown, burning smell or manufacturer temperature limit.

6. Physical/manual checks
   - Battery swelling, chassis, hinges, liquid indicators, display pixels/uniformity, keyboard, touchpad,
     speakers, microphone, webcam, every port, Wi-Fi/Bluetooth, charger and accessories.

7. Return privacy
   - Do not inspect personal files without authorization.
   - Confirm data handover and organizational BitLocker recovery access before wipe/reset.
"@
$manualPending | Out-File -FilePath (Join-Path $reportFolder "Manual-Tests-Pending.txt") -Encoding UTF8 -Force

Write-Stage "Exporting evidence and reports"

Save-Json $Collected (Join-Path $rawFolder "All-Collected-Data.json") 10
Save-Json ([ordered]@{
    ComputerSystem = $Collected.ComputerSystem
    ComputerSystemProduct = $Collected.ComputerSystemProduct
    BIOS = $Collected.BIOS
    BaseBoard = $Collected.BaseBoard
    Processors = $Collected.Processors
    MemoryModules = $Collected.MemoryModules
    DiskDrives = $Collected.DiskDrives
    VideoControllers = $Collected.VideoControllers
}) (Join-Path $rawFolder "Inventory.json") 8
Save-Json ([ordered]@{
    SecureBoot = $Collected.SecureBoot
    TPM = $Collected.TPM
    WindowsLicensing = $Collected.WindowsLicensing
    BitLocker = $Collected.BitLocker
    Defender = $Collected.Defender
}) (Join-Path $rawFolder "Security.json") 8
Save-Json ([ordered]@{
    Batteries = $Collected.Batteries
    BatteryStaticData = $Collected.BatteryStaticData
    BatteryFullChargedCapacity = $Collected.BatteryFullChargedCapacity
    BatteryCycleCount = $Collected.BatteryCycleCount
    BatterySummary = $Collected.BatterySummary
}) (Join-Path $rawFolder "Battery.json") 8
Save-Json ([ordered]@{
    DiskDrives = $Collected.DiskDrives
    PhysicalDisks = $Collected.PhysicalDisks
    StorageReliability = $Collected.StorageReliability
    LogicalDisks = $Collected.LogicalDisks
}) (Join-Path $rawFolder "Storage.json") 8
Save-Json ([ordered]@{
    OperatingSystem = $Collected.OperatingSystem
    TimeConfiguration = $Collected.TimeConfiguration
}) (Join-Path $rawFolder "System.json") 6

@($Collected.PnPProblems) | Export-Csv -Path (Join-Path $rawFolder "PnP-Problems.csv") -NoTypeInformation -Encoding UTF8
@($Collected.SignedDrivers) | Export-Csv -Path (Join-Path $rawFolder "Signed-Drivers.csv") -NoTypeInformation -Encoding UTF8
@($Collected.HardwareEvents) | Export-Csv -Path (Join-Path $rawFolder "Hardware-Events.csv") -NoTypeInformation -Encoding UTF8
@($Collected.ReliabilityRecords) | Export-Csv -Path (Join-Path $rawFolder "Reliability-Records.csv") -NoTypeInformation -Encoding UTF8
@($script:Checks) | Export-Csv -Path (Join-Path $reportFolder "Automated-Checks.csv") -NoTypeInformation -Encoding UTF8
@($script:AutoResults) | Export-Csv -Path (Join-Path $reportFolder "Checklist-AutoResults.csv") -NoTypeInformation -Encoding UTF8
@($Warnings) | Out-File -FilePath (Join-Path $reportFolder "Collection-Warnings.txt") -Encoding UTF8

$counts = [ordered]@{
    PASS = @($script:Checks | Where-Object { $_.Result -eq "PASS" }).Count
    FAIL = @($script:Checks | Where-Object { $_.Result -eq "FAIL" }).Count
    REVIEW = @($script:Checks | Where-Object { $_.Result -eq "REVIEW" }).Count
    NA = @($script:Checks | Where-Object { $_.Result -eq "NA" }).Count
    INFO = @($script:Checks | Where-Object { $_.Result -eq "INFO" }).Count
}

$overall = "PASS WITH MANUAL TESTS PENDING"
if ($counts.FAIL -gt 0) {
    $overall = "FAIL / STOP ACCEPTANCE"
}
elseif ($counts.REVIEW -gt 0) {
    $overall = "CONDITIONAL / REVIEW REQUIRED"
}

$checksForHtml = @($script:Checks | ForEach-Object {
    [pscustomobject]@{
        ID = $_.CheckId
        Checklist = $_.ChecklistCode
        Category = $_.Category
        Check = $_.Title
        Result = $_.Result
        Observation = $_.Observation
        Evidence = $_.Evidence
    }
})

$summaryCards = @"
<div class="cards">
  <div class="card pass"><span>PASS</span><strong>$($counts.PASS)</strong></div>
  <div class="card fail"><span>FAIL</span><strong>$($counts.FAIL)</strong></div>
  <div class="card review"><span>REVIEW</span><strong>$($counts.REVIEW)</strong></div>
  <div class="card neutral"><span>N/A</span><strong>$($counts.NA)</strong></div>
  <div class="card info"><span>INFO</span><strong>$($counts.INFO)</strong></div>
</div>
"@

$htmlSections = New-Object System.Collections.ArrayList
[void]$htmlSections.Add((New-HtmlTable "Automated checks" $checksForHtml @("ID", "Checklist", "Category", "Check", "Result", "Observation", "Evidence")))
[void]$htmlSections.Add((New-HtmlTable "Device identity" @($Collected.ComputerSystem) @("Manufacturer", "Model", "Name", "TotalPhysicalMemory", "SystemType", "Domain", "Workgroup")))
[void]$htmlSections.Add((New-HtmlTable "System product" @($Collected.ComputerSystemProduct) @("Vendor", "Name", "Version", "IdentifyingNumber", "UUID", "SKUNumber")))
[void]$htmlSections.Add((New-HtmlTable "BIOS" @($Collected.BIOS) @("Manufacturer", "SMBIOSBIOSVersion", "ReleaseDate", "SerialNumber", "Version")))
[void]$htmlSections.Add((New-HtmlTable "Baseboard" @($Collected.BaseBoard) @("Manufacturer", "Product", "Version", "SerialNumber")))
[void]$htmlSections.Add((New-HtmlTable "Processors" @($Collected.Processors) @("Name", "NumberOfCores", "NumberOfLogicalProcessors", "MaxClockSpeed", "CurrentClockSpeed", "ProcessorId")))
[void]$htmlSections.Add((New-HtmlTable "Memory modules" @($Collected.MemoryModules) @("BankLabel", "DeviceLocator", "Manufacturer", "PartNumber", "SerialNumber", "Capacity", "Speed", "ConfiguredClockSpeed")))
[void]$htmlSections.Add((New-HtmlTable "Physical disks" @($Collected.PhysicalDisks) @("FriendlyName", "SerialNumber", "MediaType", "BusType", "Size", "HealthStatus", "OperationalStatus", "FirmwareVersion")))
[void]$htmlSections.Add((New-HtmlTable "Storage reliability counters" @($Collected.StorageReliability) @("FriendlyName", "Temperature", "TemperatureMax", "Wear", "PowerOnHours", "ReadErrorsTotal", "WriteErrorsTotal", "Error")))
[void]$htmlSections.Add((New-HtmlTable "Battery summary" @($Collected.BatterySummary) @("DeviceName", "SerialNumber", "DesignedCapacity", "FullChargedCapacity", "HealthPercent", "CycleCount")))
[void]$htmlSections.Add((New-HtmlTable "Graphics" @($Collected.VideoControllers) @("Name", "VideoProcessor", "AdapterRAM", "DriverVersion", "DriverDate", "CurrentHorizontalResolution", "CurrentVerticalResolution", "CurrentRefreshRate", "Status")))
[void]$htmlSections.Add((New-HtmlTable "Network adapters" @($Collected.NetworkAdapters) @("Name", "Manufacturer", "MACAddress", "AdapterType", "NetEnabled", "Speed")))
[void]$htmlSections.Add((New-HtmlTable "BitLocker status (recovery keys are never collected)" @($Collected.BitLocker) @("MountPoint", "VolumeType", "VolumeStatus", "EncryptionPercentage", "ProtectionStatus", "EncryptionMethod", "LockStatus")))
[void]$htmlSections.Add((New-HtmlTable "Problem devices" @($Collected.PnPProblems) @("Name", "Manufacturer", "PNPClass", "ConfigManagerErrorCode", "Status")))
[void]$htmlSections.Add((New-HtmlTable "Optional tools detected" @($Collected.OptionalTools) @("Name", "Purpose", "Detected", "Path")))

$assetSafeHtml = Convert-HtmlSafe $safeAsset
$computerSafeHtml = Convert-HtmlSafe $computerName
$profileSafeHtml = Convert-HtmlSafe $Profile
$overallClass = "pass"
if ($counts.FAIL -gt 0) {
    $overallClass = "fail"
}
elseif ($counts.REVIEW -gt 0) {
    $overallClass = "review"
}

$html = @"
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Mahdiyar Laptop Diagnostic Report</title>
<style>
body{margin:0;background:#f1f5f9;color:#0f172a;font-family:Segoe UI,Tahoma,Arial,sans-serif}
.wrap{max-width:1500px;margin:0 auto;padding:24px}
header{background:#17324d;color:#fff;padding:28px;border-radius:16px;box-shadow:0 8px 30px #0f172a18}
h1{margin:0 0 10px;font-size:28px}.meta{color:#dbeafe}.overall{margin-top:18px;padding:14px 18px;border-radius:10px;font-weight:700}
.overall.pass{background:#dcfce7;color:#166534}.overall.fail{background:#fee2e2;color:#991b1b}.overall.review{background:#fef3c7;color:#92400e}
.cards{display:grid;grid-template-columns:repeat(5,1fr);gap:12px;margin:20px 0}
.card{background:#fff;padding:16px;border-radius:12px;border-top:4px solid #94a3b8;display:flex;justify-content:space-between;align-items:center}
.card strong{font-size:28px}.card.pass{border-color:#22c55e}.card.fail{border-color:#ef4444}.card.review{border-color:#f59e0b}.card.info{border-color:#3b82f6}
section{background:#fff;margin:16px 0;padding:18px;border-radius:14px;box-shadow:0 3px 16px #0f172a0d;overflow:auto}
h2{color:#0f766e;margin:0 0 12px}table{border-collapse:collapse;width:100%;font-size:13px}
th{background:#0f766e;color:#fff;text-align:left;padding:9px;position:sticky;top:0}
td{border-bottom:1px solid #e2e8f0;padding:8px;vertical-align:top;word-break:break-word}
tr:nth-child(even){background:#f8fafc}.muted{color:#64748b}.review{color:#92400e}
.links{background:#dbeafe;padding:14px;border-radius:10px;margin:16px 0}.links a{margin-right:18px;color:#1e40af}
footer{color:#64748b;text-align:center;padding:20px}
@media(max-width:800px){.cards{grid-template-columns:1fr 1fr}.wrap{padding:10px}}
@media print{body{background:#fff}.wrap{max-width:none}section{box-shadow:none;break-inside:avoid}.links{display:none}}
</style>
</head>
<body>
<div class="wrap">
<header>
  <h1>Mahdiyar Laptop Diagnostic Report</h1>
  <div class="meta">Asset: $assetSafeHtml | Computer: $computerSafeHtml | Profile: $profileSafeHtml | Generated: $(Get-Date -Format "yyyy-MM-dd HH:mm:ss") | Kit: $ScriptVersion</div>
  <div class="overall $overallClass">Automated result: $(Convert-HtmlSafe $overall)</div>
</header>
$summaryCards
<div class="links">
  <strong>Evidence:</strong>
  <a href="Automated-Checks.csv">Automated checks CSV</a>
  <a href="Checklist-AutoResults.csv">Checklist mapping CSV</a>
  <a href="Manual-Tests-Pending.txt">Manual tests pending</a>
  <a href="Evidence/Battery-Report.html">Battery report</a>
  <a href="Raw/All-Collected-Data.json">Raw JSON</a>
</div>
$($htmlSections -join [Environment]::NewLine)
<section>
  <h2>Privacy and interpretation</h2>
  <p>This report does not collect browser history, personal file lists, passwords, biometric templates, or BitLocker recovery keys.</p>
  <p>A PASS here is not final acceptance. Physical inspection, OEM UEFI diagnostics, MemTest86, SMART review and controlled stress tests remain required.</p>
  <p>Battery capacity loss and SSD wear are consumable aging indicators. Do not automatically classify normal wear as employee damage.</p>
</section>
<footer>$CompanyName IT Asset Diagnostics</footer>
</div>
</body>
</html>
"@

$reportPath = Join-Path $reportFolder "Mahdiyar-Diagnostic-Report.html"
$html | Out-File -FilePath $reportPath -Encoding UTF8 -Force

$summaryText = @"
MAHDIYAR LAPTOP DIAGNOSTIC SUMMARY
==================================
Asset Tag : $safeAsset
Computer  : $computerName
Profile   : $Profile
Generated : $(Get-Date -Format "yyyy-MM-dd HH:mm:ss")
Kit       : $ScriptVersion

Automated result: $overall
PASS   : $($counts.PASS)
FAIL   : $($counts.FAIL)
REVIEW : $($counts.REVIEW)
N/A    : $($counts.NA)
INFO   : $($counts.INFO)

IMPORTANT:
- Physical/manual tests are still required.
- Read Manual-Tests-Pending.txt.
- This tool does not collect personal files or BitLocker recovery keys.
- Normal battery and SSD aging is not automatically employee damage.
"@
$summaryText | Out-File -FilePath (Join-Path $reportFolder "Summary.txt") -Encoding UTF8 -Force

try {
    Stop-Transcript | Out-Null
}
catch {
}

Write-Host ""
Write-Host "Report completed." -ForegroundColor Green
Write-Host ("Folder: {0}" -f $reportFolder)
Write-Host ("Automated result: {0}" -f $overall) -ForegroundColor Yellow
Write-Host "Manual hardware tests are still required. Read Manual-Tests-Pending.txt."

if (-not $NoOpenReport) {
    try {
        Start-Process $reportPath
    }
    catch {
        Write-Warning "The HTML report could not be opened automatically."
    }
}

exit 0

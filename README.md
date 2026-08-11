# Mahdiyar Laptop Diagnostic Kit

[![Windows](https://img.shields.io/badge/Windows-10%20%7C%2011-0078D4?logo=windows)](https://www.microsoft.com/windows/)
[![PowerShell](https://img.shields.io/badge/PowerShell-5.1%2B-5391FE?logo=powershell&logoColor=white)](https://learn.microsoft.com/powershell/)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
[![Version](https://img.shields.io/badge/version-1.0.0-0F766E)](CHANGELOG.md)

A Windows-based IT asset acceptance and return-diagnostics toolkit for laptops. It combines automated PowerShell inventory and health checks with a **151-point bilingual Excel checklist**, evidence collection, privacy safeguards, and initial-vs-return comparison reports.

> Designed and developed by **Ehsan Shakeri**, IT Manager at Mahdiyar Holding.

[راهنمای فارسی](docs/USAGE-FA.md) · [Optional tools](TOOLS.md) · [Security & privacy](SECURITY.md) · [Download v1.0 kit](Mahdiyar-Laptop-Diagnostic-Kit-v1.0.zip)

## Why this project exists

Organizations need an evidence-based way to answer two questions:

1. Was a newly purchased laptop actually delivered with the promised, healthy hardware?
2. When an employee returns it, what changed compared with the documented baseline?

This project creates a repeatable technical record instead of relying on memory, verbal claims, or a basic visual inspection.

## Highlights

- Automated collection of manufacturer, model, serial, BIOS, motherboard, CPU, RAM, storage, GPU, battery and network information
- TPM, Secure Boot, Windows activation, BitLocker and Microsoft Defender status
- Windows PnP/driver error detection
- WHEA, disk, NTFS, display and Kernel-Power event review
- Battery report plus capacity, health and cycle data when exposed by firmware
- Storage health and reliability counters
- Safe `CHKDSK /scan`, `SFC /verifyonly` and `DISM /ScanHealth` profiles
- HTML, CSV and JSON evidence output
- Automated mapping to checklist IDs such as `MH-LT-079`
- Initial-vs-return comparison with `NEW FAILURE` and `NEW REVIEW` flags
- No collection of passwords, browser history, personal-file lists, biometric templates or BitLocker recovery keys
- Clear separation between normal battery/SSD wear and potential physical damage

## Checklist dashboard

<p align="center">
  <img src="docs/assets/checklist-dashboard.png" alt="Mahdiyar laptop diagnostic checklist dashboard" width="950">
</p>

The included workbook contains **151 individual tests** covering:

`identity` · `chassis` · `BIOS/UEFI` · `battery` · `display` · `keyboard/touchpad` · `CPU` · `RAM` · `storage` · `GPU` · `audio/camera` · `network` · `ports` · `Windows/security` · `stability` · `accessories`

<details>
<summary>View the detailed checklist preview</summary>

![Detailed checklist preview](docs/assets/checklist-preview.png)

</details>

## Test profiles

| Profile | Best for | Automated scope |
|---|---|---|
| `Quick` | Seller-side screening | Inventory and safe health/status checks |
| `Standard` | Formal issuance and return | Quick + CHKDSK scan + SFC verification + DISM ScanHealth |
| `Deep` | Expensive, bulk or suspicious devices | Standard + power energy and SleepStudy reports where supported |

External stress and offline tests are intentionally guided rather than silently started. MemTest86, OEM UEFI diagnostics, HWiNFO, CrystalDiskInfo and OCCT still require a technician and the correct commercial license.

## Quick start

1. Download or clone the repository.
2. If downloaded as ZIP, extract it first.
3. Double-click `Start-Diagnostics.cmd`.
4. Approve the Administrator prompt.
5. Select `Standard` for normal issuance/return testing.
6. Enter the asset tag.
7. Review the generated report under `Reports/<asset>_<computer>_<timestamp>/`.
8. Complete the remaining manual tests listed in `Manual-Tests-Pending.txt`.

Command-line example:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File .\Run-MahdiyarDiagnostics.ps1 `
  -Profile Standard `
  -AssetTag MH-LT-001
```

## Compare issuance and return

Run:

```text
Compare-Reports.cmd
```

Select the initial report folder, then the return report folder. The tool creates an HTML and CSV comparison highlighting changed values, new reviews and new failures.

## Report structure

```text
Reports/<asset>_<computer>_<timestamp>/
├── Mahdiyar-Diagnostic-Report.html
├── Automated-Checks.csv
├── Checklist-AutoResults.csv
├── Manual-Tests-Pending.txt
├── Summary.txt
├── Evidence/
│   ├── Battery-Report.html
│   ├── CHKDSK-SystemDrive.txt
│   ├── SFC-VerifyOnly.txt
│   └── DISM-ScanHealth.txt
└── Raw/
    ├── All-Collected-Data.json
    ├── Inventory.json
    ├── Security.json
    ├── Storage.json
    └── Hardware-Events.csv
```

## Safety and privacy

- Do not stress-test a swollen battery, damaged charger, blocked vent or unattended laptop.
- Stop on errors, artifacts, shutdown, burning smell, smoke, sparks or the manufacturer's temperature limit.
- Do not inspect employee personal files without authorization.
- Confirm organizational access and data handover before reset or wipe.
- Treat battery capacity loss and SSD wear as aging indicators, not automatic proof of employee damage.
- Real diagnostic reports may contain serial numbers, MAC addresses and organization names. Do not upload them to public issues.

See [SECURITY.md](SECURITY.md) for disclosure guidance.

## Third-party tools

Third-party executables are **not bundled**. Download them only from official sources and review current business-use licensing:

- [HWiNFO](https://www.hwinfo.com/)
- [CrystalDiskInfo / CrystalDiskMark](https://crystalmark.info/en/)
- [OCCT](https://www.ocbase.com/download)
- [MemTest86](https://www.memtest86.com/)
- Dell, HP or Lenovo OEM pre-boot diagnostics

Full guidance: [TOOLS.md](TOOLS.md).

## Validation

The repository includes a Windows GitHub Actions workflow that parses both PowerShell files with the native PowerShell AST parser and validates required package files. No real hardware stress tests run in CI.

## Roadmap

- Import automated results directly into the Excel workbook
- Digitally sign scripts and generated reports
- Add vendor-specific warranty lookup adapters
- Export a normalized payload for ERP asset-management integration
- Add a central fleet/asset diagnostics dashboard

## License

Released under the [MIT License](LICENSE). Third-party product names and trademarks belong to their respective owners; their executables are not included.


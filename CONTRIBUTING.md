# Contributing

Contributions are welcome for safe, non-destructive diagnostics, report quality, vendor compatibility and documentation.

## Ground rules

- Never add credentials, private reports, serial numbers or organization data.
- Keep the default profile non-destructive.
- Do not silently start stress tests, firmware updates, disk repairs, wipes or malware-remediation actions.
- Preserve Windows PowerShell 5.1 compatibility unless a major-version change is proposed.
- Document any external tool and its business-use licensing requirements.

## Before opening a pull request

1. Parse both `.ps1` files with the PowerShell AST parser.
2. Test on a non-production Windows 10 or 11 device.
3. Confirm generated reports contain no passwords or BitLocker recovery keys.
4. Update `CHANGELOG.md` for user-visible changes.


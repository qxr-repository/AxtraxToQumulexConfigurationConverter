# AxTrax to Qumulex Configuration Converter

Moves an AxTraxNG or AxTraxPro site to Qumulex. It produces a people import file for the Qumulex importer, plus a rebuild sheet listing groups, doors, schedules and panels.

**Open the converter:** https://qxr-repository.github.io/AxtraxToQumulexConfigurationConverter/

## How it works

1. **Export** the AxTrax data with `Get-AxTraxCoreData.ps1`. The script only reads from the AxTrax database and never changes it. It can export from:
   - the live AxTrax SQL database on the customer's server, or
   - a customer's AxTrax backup (`.bak`), restored temporarily on a support lab machine and deleted afterwards.
2. **Convert** by dropping the resulting `AxTraxCoreData.zip` onto the converter page. Everything runs in the browser, and no data is uploaded anywhere.
3. **Download** what you need:
   - Qumulex import CSV (`CardValue, FirstName, LastName, Suffix, Salutation, JobTitle, Department, EmployeeID, LicensePlate, GroupID`)
   - Review list (inactive cards, people with no card, expired users, duplicate names)
   - Permissions sheet (group, door, schedule windows)
   - Panels and doors (IP, port, firmware, door names)

## Running the export

Copy `Get-AxTraxCoreData.ps1` to `C:\AxTraxDiscovery\`, open PowerShell as Administrator, and run:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
Unblock-File "C:\AxTraxDiscovery\Get-AxTraxCoreData.ps1"

# Live database on this server
& "C:\AxTraxDiscovery\Get-AxTraxCoreData.ps1"

# From a customer's backup file (run on a machine with SQL Server the same version as the backup's or newer)
& "C:\AxTraxDiscovery\Get-AxTraxCoreData.ps1" -BackupFile "C:\AxTraxDiscovery\Backup_AxTrax1.bak"

# Only some categories (e.g. no people or cards)
& "C:\AxTraxDiscovery\Get-AxTraxCoreData.ps1" -Include Groups,Schedules,Hardware
```

The output is `C:\AxTraxCoreData.zip`.

| Option | Purpose |
| --- | --- |
| `-Include` | `People`, `Groups`, `Schedules`, `Hardware` (default: all). Categories you leave out are never exported. |
| `-BackupFile` | Restore an AxTrax `.bak` into a temporary database, export it, then delete the temporary database. Needs a SQL login with restore rights. |
| `-SqlServer` / `-Database` | Pick a specific instance or database. |
| `-SqlUser` / `-SqlPassword` | Use SQL authentication if Windows login is refused. |
| `-IncludePins` | Export real PINs. By default only each PIN's length is kept. |

The export never includes photos, fingerprint or face templates, or any password, hash or key columns.

## Conversion rules

- Only **Active** cards are imported (`eCardStatus` 1), as `SiteCode-CardCode`. Several cards go in one field, separated by spaces. Inactive cards are listed in the review file.
- A blank first or last name becomes `xx`.
- People in the AxTrax **Unauthorized** system group are skipped by default.
- Qumulex can't import PINs or expiry dates yet. The review list flags PIN holders and anyone whose AxTrax valid-until date has passed.
- AxTrax access groups are mapped to Qumulex GroupIDs on the page. Several groups go in one field, separated by spaces.

## Tested against

- AxTraxPro 28.1.2.12 (SQL Server 2025 Express)
- AxTraxNG `AxTrax1` backup (SQL Server 2019). Its output matched the AxTraxPro export of the same site row for row.

# AxTrax to Qumulex Configuration Converter

Moves an AxTraxNG or AxTraxPro site to Qumulex. It produces a people import file for the Qumulex importer, plus a rebuild sheet listing groups, doors, schedules and panels.

**Open the converter:** https://qxr-repository.github.io/AxtraxToQumulexConfigurationConverter/

## How it works

1. **Get the AxTrax data**, in either of two ways:
   - **Easiest:** the customer's normal AxTrax database backup (`.bak`). Drop it straight onto the page; no SQL Server or script is needed.
   - **Or:** run `Get-AxTraxCoreData.ps1` against the live AxTrax database. It produces `AxTraxCoreData.zip`, which you drop onto the page.
2. **Choose what to bring over:** people and cards, access groups and permissions, schedules and holidays, panels and doors. All four are on by default.
3. **Download** what you need:
   - Qumulex import CSV (`CardValue, FirstName, LastName, Suffix, Salutation, JobTitle, Department, EmployeeID, LicensePlate, GroupID`)
   - Review list (inactive cards, people with no card, expired users, duplicate names)
   - Permissions sheet (group, door, schedule windows)
   - Panels and doors (IP, port, firmware, door names)
   - Places and door From/To (see below)

Everything runs in the browser tab. No customer data is uploaded anywhere.

## Places (From and To for each door)

Every Qumulex door needs a From place and a To place. AxTrax has no places, so the page proposes them, using the best source available for each door:

1. **AxTrax access areas** (anti-passback), when the site has set them up. A reader that enters area A means the door leads into A, and the area hierarchy becomes the place hierarchy.
2. **Room words** in the door or reader name (for example Mech, Server, Office, Weight Room): Inside → that room. The word list can be edited on the page.
3. **Default:** Outside → Inside.

Doors used by no access group (other than an all-doors group such as Master) are parked on a "Not in use" place.

Edit any door's From and To on the page, and set each place's parent. Then download `Places.csv` and `DoorPlaces.csv`.

To work through the hard cases with Claude, use **Copy for Claude**. It copies only door, panel, reader and group names, with no people or card data, as a ready-made request. Paste it into Claude and talk it through, then paste Claude's final answer back and click **Apply answer**.

Note that the prefix in AxTrax door names (e.g. `MS_`) is usually the panel, not the building, so the page doesn't treat it as a place.

## Reading a `.bak` directly

The page reads the database pages inside a standard SQL Server full backup and decodes the AxTrax tables itself, using SQL Server's own catalog to find each table and column.

**It handles:**
- AxTraxNG and AxTraxPro databases
- backups from SQL Server 2017, 2019, 2022 and 2025
- backups made with checksums
- several backups appended to one file (the newest is used)
- tables with and without primary keys
- deleted and edited rows
- columns that were altered, dropped, or added later with a default value
- multi-GB files, which are read in chunks

**It refuses, with a clear message:**
- **Compressed backups:** restore them with `Get-AxTraxCoreData.ps1 -BackupFile` instead. SQL Server Express can't make compressed backups, so AxTrax backups normally aren't compressed.
- **Differential and transaction-log backups:** these don't hold the whole database. Use a full backup.

**Not decoded:** long-text fields (`text`/`ntext`, such as the AxTrax address and notes fields) and binary data (photos, templates). None of these are used for Qumulex.

## Running the export script (alternative to the `.bak`)

Copy `Get-AxTraxCoreData.ps1` to `C:\AxTraxDiscovery\`, open PowerShell as Administrator, and run:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
Unblock-File "C:\AxTraxDiscovery\Get-AxTraxCoreData.ps1"

# Live database on this server
& "C:\AxTraxDiscovery\Get-AxTraxCoreData.ps1"

# A backup the page can't read (e.g. compressed): restore it temporarily on a machine with SQL Server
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

## How the `.bak` reader was tested

Each test compares every row and column the reader decodes against what SQL Server itself returns for the same database.

| Backup | SQL Server | Tables | Rows | Differences |
| --- | --- | --- | --- | --- |
| Real AxTraxNG site backup | 2019 | 189 | 13,830 | 0 |
| Same database, re-backed-up | 2022 | 189 | 13,830 | 0 |
| Stress test: deletes, +60k rows, page splits, altered/dropped/added columns, heap with forwarded rows, 300k-row log table (88 MB) | 2022 | 190 | 378,109 | 0 |
| Columns added with defaults of 12 data types; backup with checksums | 2022 | 189 | 13,831 | 0 |
| AxTrax tables rebuilt from scratch, with deletes and added defaults | 2017 | 18 | 2,679 | 0 |
| Same, on SQL Server 2019 | 2019 | 18 | 2,679 | 0 |
| Full AxTraxPro schema, people table without a primary key | 2025 | 204 | 2,883 | 0 |
| Two full backups appended to one file | 2025 | 204 | 2,575 | 0 |

End to end, dropping the real AxTraxNG backup on the page produces the same import file (896 rows), permissions sheet and review list as the AxTraxPro export zip of the same site. Compressed, differential and full-plus-differential files are all refused with the messages above.

Not yet tested: backups made by SQL Server 2008–2016, which older AxTraxNG installs may use. The catalog layout the reader relies on is believed to be unchanged since SQL Server 2005, but treat the first few backups from older sites with care and check the counts on the page.

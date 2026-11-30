# AxTrax to Qumulex Configuration Converter

Moves an AxTraxNG or AxTraxPro site to Qumulex. It produces a people import file for the Qumulex importer, plus a rebuild sheet listing groups, doors, schedules and panels.

**Open the converter:** https://qxr-repository.github.io/AxtraxToQumulexConfigurationConverter/

## How it works

1. **Get the AxTrax data**, in either of two ways:
   - **Easiest:** the customer's normal AxTrax database backup (`.bak`). Drop it straight onto the page; no SQL Server or script is needed.
   - **Or:** run `Get-AxTraxCoreData.ps1` against the live AxTrax database. It produces `AxTraxCoreData.zip`, which you drop onto the page.
2. **Choose what to bring over:** people and cards, access groups and permissions, schedules and holidays, panels and doors. All four are on by default.
3. **Download** everything in one go with **Download full package (.zip)**: a PDF conversion report plus every spreadsheet for what you chose to bring over. Or download what you need one at a time:
   - Qumulex import CSV (`CardValue, FirstName, LastName, Suffix, Salutation, JobTitle, Department, EmployeeID, LicensePlate, GroupID`)
   - Review list (inactive cards, people with no card, expired users, duplicate names)
   - Permissions sheet (group, door, schedule windows)
   - Panels and doors (IP, port, firmware, door names)
   - Places tree, door From/To, and permissions by place (see below)

The **PDF conversion report** covers the summary counts, the access group mapping, the Qumulex permissions to create (Group + Place + Schedule), the place tree, each door's Goes From / To, schedules and holidays, panels, and the review items. People's names aren't in the PDF; they're in the spreadsheets. The PDF library (jsPDF, MIT licence) is bundled in the page, so it works offline too.

Everything runs in the browser tab. No customer data is uploaded anywhere.

## Places

In Qumulex a permission is granted on a **place**, and it opens every door whose **To** place is that place or anything nested under it. So the place tree decides what each permission can open. The page builds the tree the way Qumulex shows it (Customer → Site → Areas) and checks it against AxTrax.

**Proposal.** One Qumulex site is made per AxTrax site. For each door, the page uses the best source available:
1. **AxTrax access areas** (anti-passback): the area hierarchy becomes nested areas, and an entry reader means the door leads into that area.
2. **Room words** in the door or reader name (Mech, Server, Office, Weight Room…): Inside → that room.
3. **Default:** Outside → Inside.

Doors used by no group (other than an all-doors group such as Master) go to "Not in use".

**Permission check.** Each AxTrax access group, and each schedule it uses, is translated into the fewest Qumulex places to grant. The page flags any group whose permission would open doors it couldn't open in AxTrax. A person with several groups gets several permissions, and since each one is exact, their combined access is exact too.

**When a new place is needed.** Doors that go To the same place can't be told apart by a permission (a place plus a schedule), and a person gets the combined access of all their permissions. So a new place is only needed when one group must be treated differently on doors that share a To place, or on a door whose place is nested under a place the group holds on another schedule. In every other case, separate permissions on the existing places are enough, and that's what the check uses.

**Split places by access.** This adds child places so that every group can be given exactly its doors. Doors only the common groups use stay where they are. Places for larger group sets nest inside smaller ones, so each group needs as few grants as possible. If a place holds doors of its own while a place nested inside it needs different access, its own doors move into an "Other … doors" child, so a grant can skip the nested place. Rename the new places to something the customer recognizes.

**Editing** works like Qumulex:
- Search, Expand All / Collapse All, and Create Place.
- Selecting a place shades everything under it and lists the doors a permission there would open.
- Rename, change type, move, or delete a place. Deleting moves its doors and children up a level.
- Each door has Goes From / To dropdowns with the place tree, search and "+ Add place".

**Downloads:** `Places.csv` (path, type, parent, door counts), `DoorPlaces.csv` (From/To paths for every door) and `PermissionsByPlace.csv` (group, schedule, places to grant, exact or not).

**Copy for Claude** copies the tree, the doors, and which groups use each door, with the Qumulex inheritance rule and no people or card data. Paste it into Claude, talk it through, then paste the final `Place,Type,Parent` and `Panel,DoorNumber,Door,From,To` lists back and click **Apply answer**. The permission check re-runs on the result.

The prefix in AxTrax door names (e.g. `MS_`) is usually the panel, not the building, so the page doesn't treat it as a place.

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

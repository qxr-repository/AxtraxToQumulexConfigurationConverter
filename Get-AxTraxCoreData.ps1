<#
.SYNOPSIS
  Exports the AxTraxPro / AxTraxNG data needed for a Qumulex conversion, from a live
  AxTrax database or from an AxTrax backup (.bak) file.

.DESCRIPTION
  - Reads with SELECT statements only. The customer's AxTrax database is never changed.
  - -Include picks what is exported (default: all four). Anything left out never leaves the server.
      People     people, cards, departments, user fields
      Groups     access groups and which readers/time zones they use
      Schedules  time zones and holidays
      Hardware   networks, panels, doors, readers, inputs/outputs
  - -BackupFile restores an AxTrax .bak into a TEMPORARY database on this computer's SQL Server,
    exports from it, then deletes the temporary database and the copied backup.
    Needs a SQL login allowed to restore databases (sysadmin or dbcreator) and a SQL Server
    version the same as or newer than the one that made the backup.
  - Skips photos, fingerprint/face templates and any Password/Hash/Key column.
  - PINs are masked (length only) unless -IncludePins.

  Output: C:\AxTraxCoreData\  zipped to C:\AxTraxCoreData.zip

.EXAMPLE
  # Live database on this server, everything
  & "C:\AxTraxDiscovery\Get-AxTraxCoreData.ps1"

.EXAMPLE
  # A customer's AxTraxNG backup, restored on the lab box
  & "C:\AxTraxDiscovery\Get-AxTraxCoreData.ps1" -BackupFile "C:\AxTraxDiscovery\Backup20260908121503_AxTrax1_v21.bak"

.EXAMPLE
  # Doors, schedules and groups only - no people or cards
  & "C:\AxTraxDiscovery\Get-AxTraxCoreData.ps1" -Include Groups,Schedules,Hardware
#>
param(
    [string]$OutDir = "C:\AxTraxCoreData",
    [ValidateSet('People','Groups','Schedules','Hardware')]
    [string[]]$Include = @('People','Groups','Schedules','Hardware'),
    [string]$BackupFile,
    [string[]]$SqlServer,
    [string]$Database,
    [string]$SqlUser,
    [string]$SqlPassword,
    [switch]$IncludePins
)

$ErrorActionPreference = 'Stop'
if (Test-Path $OutDir) { Remove-Item $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$LogFile = Join-Path $OutDir "coredata-log.txt"

function Write-Log([string]$Message) {
    $line = "[{0}] {1}" -f (Get-Date -Format s), $Message
    Write-Host $line
    Add-Content -Path $LogFile -Value $line
}
function Get-SafeName([string]$s) { ($s -replace '[\\/:*?"<>|]', '_').Trim('_. ') }

function Invoke-ReadQuery([string]$ConnString, [string]$Sql, [int]$Timeout = 120) {
    $conn = New-Object System.Data.SqlClient.SqlConnection $ConnString
    try {
        $conn.Open()
        $cmd = $conn.CreateCommand(); $cmd.CommandText = $Sql; $cmd.CommandTimeout = $Timeout
        $dt = New-Object System.Data.DataTable
        $dt.Load($cmd.ExecuteReader())
        return ,$dt
    } finally { $conn.Close() }
}
function Invoke-NonQuery([string]$ConnString, [string]$Sql, [int]$Timeout = 1800) {
    $conn = New-Object System.Data.SqlClient.SqlConnection $ConnString
    try {
        $conn.Open()
        $cmd = $conn.CreateCommand(); $cmd.CommandText = $Sql; $cmd.CommandTimeout = $Timeout
        [void]$cmd.ExecuteNonQuery()
    } finally { $conn.Close() }
}
function Export-Table($DataTable, [string]$Path) {
    if ($DataTable.Rows.Count -eq 0) {
        ($DataTable.Columns | ForEach-Object { '"' + $_.ColumnName + '"' }) -join ',' | Set-Content -Path $Path -Encoding UTF8
        return
    }
    $DataTable.Rows |
        Select-Object * -ExcludeProperty RowError, RowState, Table, ItemArray, HasErrors |
        Export-Csv -Path $Path -NoTypeInformation -Encoding UTF8
}

# ---------- What each -Include choice exports ----------
$TableSets = @{
    People    = @('tblEmployees','tblCard','tblCredentialType','tblDepartment','tblEmployeeAdditionalAccessGroups',
                  'tblEmployeeAdditionalReaders','tblEmployeeUserField','tblUserField','tblUserFieldList','tblAccessLevel')
    # Groups also needs reader/door/panel names and time zone windows to describe each rule
    Groups    = @('tblAccessGroup','tblAccessTimeReader','tblReader','tblDoor','tblPanel','tblTimezone','tblTZPeriod','tblTZPeriodFull')
    Schedules = @('tblTimezone','tblTZPeriod','tblTZPeriodFull','tblHolidays')
    Hardware  = @('tblSite','tblNetworks','tblPanel','tblDoor','tblDoorType','tblReader','tblReaderType','tblReaderFormat',
                  'tblInput','tblOutput','tblReaderGroup','tblReaderPanel','tblSiteCodeNew','tblInputGroup','tblInputPanel',
                  'tblOutputGroup','tblOutputPanel','tblAccessArea','tblAreaReaders')
}
$CoreTables = $Include | ForEach-Object { $TableSets[$_] } | Select-Object -Unique
$SkipTypes  = @('image','varbinary','binary','timestamp','geography','geometry','hierarchyid','sql_variant','xml')
$SkipNameRx = 'Password|Hash|Key|Secret|Token'
$PinColumns = @('tCodePIN','tCodePINDuress')
$DateTypes  = @('datetime','smalldatetime','datetime2','date','time','datetimeoffset')

Write-Log "Export started on $env:COMPUTERNAME as $env:USERDOMAIN\$env:USERNAME"
Write-Log ("Include: " + ($Include -join ', ') + "   IncludePins=$IncludePins" + $(if ($BackupFile) { "   BackupFile=$BackupFile" } else { '' }))
Set-Content -Path (Join-Path $OutDir "export-manifest.txt") -Value ("Include=" + ($Include -join ','))

# ---------- Find SQL instances ----------
if (-not $SqlServer) {
    $names = @()
    foreach ($key in 'HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\Instance Names\SQL',
                     'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Microsoft SQL Server\Instance Names\SQL') {
        if (Test-Path $key) {
            (Get-ItemProperty $key).PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object { $names += $_.Name }
        }
    }
    $SqlServer = $names | Sort-Object -Unique | ForEach-Object { if ($_ -eq 'MSSQLSERVER') { '.' } else { ".\$_" } }
}
if (-not $SqlServer) { Write-Log "No SQL instances found. Use -SqlServer 'HOST\INSTANCE'."; return }
if ($BackupFile) { $SqlServer = @($SqlServer)[0] }   # restore into one instance only

foreach ($server in $SqlServer) {
    $auth = if ($SqlUser) { "User ID=$SqlUser;Password=$SqlPassword" } else { "Integrated Security=SSPI" }
    $base = "Server=$server;$auth;Connect Timeout=8;TrustServerCertificate=True;Application Name=AxTraxCoreDataExport"
    $tempDb = $null; $copiedBak = $null

    try {
        # ---------- Optional: restore a backup into a temporary database ----------
        if ($BackupFile) {
            if (-not (Test-Path $BackupFile)) { throw "Backup file not found: $BackupFile" }
            $paths = Invoke-ReadQuery "$base;Database=master" "SELECT CAST(SERVERPROPERTY('InstanceDefaultDataPath') AS nvarchar(400)) AS DataPath, CAST(SERVERPROPERTY('InstanceDefaultBackupPath') AS nvarchar(400)) AS BackupPath"
            $dataPath = $paths.Rows[0].DataPath; $bakPath = $paths.Rows[0].BackupPath
            if (-not $dataPath -or $dataPath -is [DBNull]) { throw "Could not read the SQL data folder from [$server]." }
            # Copy the .bak where the SQL service account can read it
            $copiedBak = Join-Path $bakPath ("AxTraxImport_" + [IO.Path]::GetFileName($BackupFile))
            Copy-Item -Path $BackupFile -Destination $copiedBak -Force
            Write-Log "[$server] copied backup to $copiedBak"

            $files = Invoke-ReadQuery "$base;Database=master" ("RESTORE FILELISTONLY FROM DISK = N'" + $copiedBak.Replace("'", "''") + "'") 600
            $tempDb = "AxTraxImport_" + (Get-Date -Format 'yyyyMMdd_HHmmss')
            $moves = @(); $i = 0
            foreach ($f in $files.Rows) {
                $ext = if ($f.Type -eq 'L') { '.ldf' } else { '.mdf' }
                if ($i -gt 0 -and $f.Type -ne 'L') { $ext = "_$i.ndf" }
                $moves += "MOVE N'" + $f.LogicalName.Replace("'", "''") + "' TO N'" + (Join-Path $dataPath "$tempDb$ext").Replace("'", "''") + "'"
                $i++
            }
            Write-Log "[$server] restoring to temporary database $tempDb ..."
            Invoke-NonQuery "$base;Database=master" ("RESTORE DATABASE [$tempDb] FROM DISK = N'" + $copiedBak.Replace("'", "''") + "' WITH " + ($moves -join ', ') + ", RECOVERY")
            Write-Log "[$server] restore complete"
            $dbList = @($tempDb)
        }
        elseif ($Database) { $dbList = @($Database) }
        else {
            $dbs = Invoke-ReadQuery "$base;Database=master" "SELECT name FROM sys.databases WHERE database_id > 4 AND state_desc='ONLINE'"
            $dbList = @()
            foreach ($r in $dbs.Rows) {
                $chk = Invoke-ReadQuery "$base;Database=$($r.name)" "SELECT COUNT(*) AS n FROM sys.tables WHERE name IN ('tblEmployees','tblPanel')"
                if ($chk.Rows[0].n -gt 0) { $dbList += $r.name }
            }
        }
        if (-not $dbList) { Write-Log "[$server] no AxTrax-looking database found"; continue }

        foreach ($db in $dbList) {
            $cs = "$base;Database=$db"
            $srvName = if ($server -eq '.') { 'DEFAULT_INSTANCE' } else { Get-SafeName $server }
            $dbLabel = if ($BackupFile) { Get-SafeName ([IO.Path]::GetFileNameWithoutExtension($BackupFile)) } else { Get-SafeName $db }
            $dbDir  = Join-Path (Join-Path $OutDir $srvName) $dbLabel
            $tblDir = Join-Path $dbDir "tables"; $vwDir = Join-Path $dbDir "views"
            New-Item -ItemType Directory -Path $tblDir, $vwDir -Force | Out-Null
            Write-Log "[$server/$db] exporting"

            $cols = Invoke-ReadQuery $cs @"
SELECT t.name AS TableName, c.name AS ColumnName, ty.name AS DataType, c.column_id
FROM sys.tables t JOIN sys.columns c ON c.object_id = t.object_id JOIN sys.types ty ON ty.user_type_id = c.user_type_id
ORDER BY t.name, c.column_id
"@
            $skipped = New-Object System.Collections.Generic.List[string]
            foreach ($tbl in $CoreTables) {
                $tcols = @($cols.Rows | Where-Object { $_.TableName -eq $tbl })
                if (-not $tcols) { Write-Log "  $tbl : not in this database"; continue }
                $exprs = @()
                foreach ($c in $tcols) {
                    $n = $c.ColumnName; $t = $c.DataType
                    if ($SkipTypes -contains $t -or $n -match $SkipNameRx) { $skipped.Add("$tbl.$n ($t)"); continue }
                    if ($PinColumns -contains $n -and -not $IncludePins) {
                        $exprs += "CASE WHEN [$n] IS NULL OR [$n] = '' THEN NULL ELSE 'masked_len_' + CAST(LEN([$n]) AS varchar(5)) END AS [$n]"
                    } elseif ($DateTypes -contains $t) { $exprs += "CONVERT(varchar(40), [$n], 126) AS [$n]" }
                    elseif ($t -in @('text','ntext')) { $exprs += "CAST([$n] AS nvarchar(max)) AS [$n]" }
                    else { $exprs += "[$n]" }
                }
                try {
                    $dt = Invoke-ReadQuery $cs ("SELECT " + ($exprs -join ', ') + " FROM [dbo].[$tbl]")
                    Export-Table $dt (Join-Path $tblDir "$tbl.csv")
                    Write-Log ("  {0} : {1} row(s)" -f $tbl, $dt.Rows.Count)
                } catch { Write-Log "  $tbl : FAILED $($_.Exception.Message)" }
            }
            $skipped | Set-Content -Path (Join-Path $dbDir "skipped-columns.txt")

            try {
                $views = Invoke-ReadQuery $cs "SELECT v.name AS ViewName, m.definition AS Definition FROM sys.views v LEFT JOIN sys.sql_modules m ON m.object_id = v.object_id"
                foreach ($v in $views.Rows) {
                    if ($v.Definition -is [DBNull] -or -not $v.Definition) { continue }
                    Set-Content -Path (Join-Path $vwDir ((Get-SafeName $v.ViewName) + ".sql")) -Value $v.Definition -Encoding UTF8
                }
                Write-Log "  views: $($views.Rows.Count) definitions saved"
            } catch { Write-Log "  views: FAILED $($_.Exception.Message)" }
        }
    }
    catch { Write-Log "[$server] FAILED: $($_.Exception.Message)" }
    finally {
        # ---------- Clean up the temporary restore ----------
        if ($tempDb) {
            try {
                Invoke-NonQuery "$base;Database=master" "IF DB_ID(N'$tempDb') IS NOT NULL BEGIN ALTER DATABASE [$tempDb] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE [$tempDb]; END" 300
                Write-Log "[$server] temporary database $tempDb deleted"
            } catch { Write-Log "[$server] could NOT delete $tempDb - remove it manually: $($_.Exception.Message)" }
        }
        if ($copiedBak -and (Test-Path $copiedBak)) {
            try { Remove-Item $copiedBak -Force; Write-Log "[$server] copied backup deleted" }
            catch { Write-Log "[$server] could NOT delete $copiedBak - remove it manually" }
        }
    }
}

$zip = "$OutDir.zip"
if (Test-Path $zip) { Remove-Item $zip -Force }
Compress-Archive -Path (Join-Path $OutDir '*') -DestinationPath $zip
Write-Log "Done. Drop this file into the converter: $zip"

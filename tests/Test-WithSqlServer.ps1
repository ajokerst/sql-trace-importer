# Records traces on a real SQL Server and compares this tool with SQL Server's own reading of the files.
# Creates and drops the database TraceImportTest and leaves small trace files in the server's data folder, so use a throwaway server.
# Needs PowerShell 7, SQL Server 2019 or later in a Docker container named "sql", and the password in MSSQL_SA_PASSWORD.
# Run:  pwsh -NoProfile -File ./tests/Test-WithSqlServer.ps1
param([string]$Server = 'localhost', [string]$Container = 'sql')
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'New-SampleTrace.ps1'); . (Join-Path $PSScriptRoot 'New-RpcTrace.ps1')
$ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path (Split-Path $PSScriptRoot -Parent) 'Import-SqlTrace.ps1'), [ref]$null, [ref]$null)
$all = $ast.EndBlock.Statements
. ([scriptblock]::Create((@($all | Select-Object -First ($all.Count - 1)) | ForEach-Object { $_.Extent.Text }) -join "`n"))
function Write-Log { param($Message, $Color) }
$script:pass = 0; $script:fail = 0
function Check($What, $Condition) { if ($Condition) { $script:pass++; Write-Output "PASS $What" } else { $script:fail++; Write-Output "FAIL $What" } }
$dir = Join-Path ([IO.Path]::GetTempPath()) ('trclive_' + [guid]::NewGuid().ToString('N')); [void](New-Item -ItemType Directory $dir)
$c = Open-Sql
try {
    $run = 't' + [guid]::NewGuid().ToString('N').Substring(0, 8)
    foreach ($t in @{ Name = "${run}_mixed"; Make = 'New-SampleTrace'; What = 'mixed work over several rollover files' }, @{ Name = "${run}_rpc"; Make = 'New-RpcTrace'; What = 'RPC calls' }) {
        $remote = & $t.Make $t.Name
        foreach ($f in docker exec $Container bash -c "ls /var/opt/mssql/data/$($t.Name)*.trc") { docker cp "${Container}:$f" $dir/ | Out-Null; $local = Join-Path $dir (Split-Path $f -Leaf); if ($IsLinux) { sudo chown (whoami) $local } }
        $want = @((Invoke-Sql $c "SELECT * FROM sys.fn_trace_gettable(N'$remote', default)").Rows | Where-Object { $_.EventClass -lt 1000 })
        $files = @(Resolve-TraceFiles (Join-Path $dir "$($t.Name).trc"))
        $rows = New-Object System.Collections.Generic.List[object]; foreach ($f in $files) { $rows.AddRange((Read-TraceFile $f)) }
        $data = ConvertTo-TraceDataTable $rows
        $n = 0; $bad = @()
        for ($i = 0; $i -lt [Math]::Min($want.Count, $data.Rows.Count); $i++) {
            foreach ($col in $want[$i].Table.Columns) {
                $w = $want[$i][$col]; $g = if ($data.Columns.Contains($col.ColumnName)) { $data.Rows[$i][$col.ColumnName] } else { [DBNull]::Value }
                if ($w -is [DBNull] -and $g -is [DBNull]) { continue }
                $same = if ($w -is [byte[]] -and $g -is [byte[]]) { [Convert]::ToBase64String($w) -ceq [Convert]::ToBase64String($g) } elseif ($w -is [datetime] -and $g -is [datetime]) { [Math]::Abs(($w - $g).TotalMilliseconds) -lt 2 } else { "$w" -ceq "$g" }
                if (-not $same -and $col.ColumnName -eq 'TextData' -and "$w" -match '@p=0\.1000000|insert into @p3') { $same = $true }   # documented differences
                $n++; if (-not $same) { $bad += "event $i $($col.ColumnName): got '$g' want '$w'" }
            }
        }
        Check "$($t.What): $($want.Count) events in $($files.Count) file(s), $n values the same" ($want.Count -eq $data.Rows.Count -and $want.Count -gt 100 -and -not $bad)
        $bad | Select-Object -First 5 | ForEach-Object { '  ' + $_.Substring(0, [Math]::Min(300, $_.Length)) }
        if ($t.Make -eq 'New-SampleTrace') { Check 'the trace did roll over' ($files.Count -gt 2) }
    }

    [void](Invoke-Sql $c "IF DB_ID('TraceImportTest') IS NOT NULL DROP DATABASE TraceImportTest; CREATE DATABASE TraceImportTest")
    $cs = "Server=$Server;User ID=sa;Password=$($env:MSSQL_SA_PASSWORD);TrustServerCertificate=True;Pooling=False;Database=TraceImportTest"
    $db = Open-Sql 'TraceImportTest'
    $count = { (Invoke-Sql $db 'SELECT COUNT(*) AS n FROM dbo.[My Trace]').Rows[0].n }
    $file = Join-Path $dir "${run}_rpc.trc"
    Invoke-TraceImport -Path $file -ConnectionString $cs -Table 'dbo.My Trace'
    $one = & $count
    $diff = (Invoke-Sql $db "SELECT COUNT(*) AS n FROM dbo.[My Trace] a FULL JOIN (SELECT EventSequence, LoginName, HostName, StartTime, BinaryData FROM sys.fn_trace_gettable(N'$remote', default) WHERE EventClass < 1000) b ON b.EventSequence = a.EventSequence
        WHERE a.EventSequence IS NULL OR b.EventSequence IS NULL OR ISNULL(a.LoginName, '') <> ISNULL(b.LoginName, '') OR ISNULL(a.HostName, '') <> ISNULL(b.HostName, '') OR ABS(DATEDIFF(ms, a.StartTime, b.StartTime)) > 3 OR ISNULL(a.BinaryData, 0x) <> ISNULL(CAST(b.BinaryData AS varbinary(max)), 0x)").Rows[0].n
    Check "$one events are loaded into a new table and match" ($one -eq $rows.Count -and $diff -eq 0)
    Invoke-TraceImport -Path $file -ConnectionString $cs -Table 'dbo.My Trace'
    Check 'a second load adds to the table' ((& $count) -eq 2 * $one)
    Invoke-TraceImport -Path $file -ConnectionString $cs -Table 'dbo.My Trace' -Recreate
    Check 'Recreate replaces the table' ((& $count) -eq $one)
    # Break the load after the old table was dropped.
    $broken = ConvertTo-TraceDataTable $rows; $broken.Columns['SPID'].ColumnName = 'spid2'; [void]$broken.Columns.Add('SPID2 ', [string])
    $msg = ''; $x = [System.Data.SqlClient.SqlConnection]::new($cs); $x.Open(); try { Import-TraceDataTable $x $broken 'dbo.My Trace' -Recreate } catch { $msg = $_.Exception.Message } finally { $x.Dispose() }
    Check "a failed Recreate keeps the old table ($msg)" ($msg -and (& $count) -eq $one)
    [void](Invoke-Sql $db 'CREATE TABLE dbo.Other (a int); EXEC(''CREATE VIEW dbo.V AS SELECT 1 AS a'')')
    foreach ($q in @('dbo.Other', 'has no column for'), @('dbo.V', 'not a table')) { $msg = ''; try { Invoke-TraceImport -Path $file -ConnectionString $cs -Table $q[0] } catch { $msg = $_.Exception.Message }; Check "loading into $($q[0]) is refused" ($msg -match $q[1]) }
    $db.Dispose(); [void](Invoke-Sql $c 'DROP DATABASE TraceImportTest')
}
finally { $c.Dispose(); Remove-Item -Recurse -Force $dir }
"$script:pass passed, $script:fail failed"
exit [int]($script:fail -gt 0)

# Offline tests. They read a real trace file recorded on SQL Server 2022 and compare it with SQL Server's own reading of it.
# Run:  powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-ImportSqlTrace.ps1   (PowerShell 7 works too)
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$path = Join-Path (Split-Path $PSScriptRoot -Parent) 'Import-SqlTrace.ps1'
$ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$null)
$all = $ast.EndBlock.Statements   # everything except the last statement, which starts the tool
. ([scriptblock]::Create((@($all | Select-Object -First ($all.Count - 1)) | ForEach-Object { $_.Extent.Text }) -join "`n"))
$script:pass = 0; $script:fail = 0
function Check($What, $Condition) { if ($Condition) { $script:pass++; Write-Output "PASS $What" } else { $script:fail++; Write-Output "FAIL $What" } }
function Get-Message($Block) { try { [void](& $Block); '' } catch { $_.Exception.Message } }
$script:messages = @()
function Write-Log { param($Message, $Color) $script:messages += $Message }

$dir = Join-Path ([IO.Path]::GetTempPath()) ('trctest_' + [guid]::NewGuid().ToString('N')); [void](New-Item -ItemType Directory $dir)
try {
    $gz = New-Object IO.Compression.GZipStream ([IO.File]::OpenRead((Join-Path $PSScriptRoot 'rpc.trc.gz'))), ([IO.Compression.CompressionMode]::Decompress)
    $m = New-Object IO.MemoryStream; $gz.CopyTo($m); $gz.Dispose(); $bytes = $m.ToArray()
    function Save($Name, [byte[]] $B = $bytes) { $f = Join-Path $dir $Name; [IO.File]::WriteAllBytes($f, $B); $f }
    $file = Save 'app.trc'
    $expected = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'rpc.expected.json')) | ConvertFrom-Json

    $rows = Read-TraceFile $file
    Check "all $($expected.Count) events are read" ($rows.Count -eq $expected.Count)
    $bad = @{}; $text = 0
    for ($i = 0; $i -lt $expected.Count; $i++) {
        foreach ($c in @{ HostName = 8; ApplicationName = 10; LoginName = 11; ServerName = 26; SPID = 12 }.GetEnumerator()) { if ("$($rows[$i][$c.Value])" -cne "$($expected[$i].($c.Key))") { $bad[$c.Key] = $i } }
        $start = $expected[$i].StartTime; if ($start -isnot [datetime]) { $start = [datetime]::Parse($start, [Globalization.CultureInfo]::InvariantCulture) }
        if ($rows[$i][14] -ne $start) { $bad.StartTime = $i }
        $want = "$($expected[$i].TextData)"; $got = "$($rows[$i][1])"
        if ($want -like 'LENGTH *') { $got = "LENGTH $($got.Length)" }
        # Known differences: shorter decimals for float and real, and table-valued parameters.
        if ($want -match '@p=0\.1000000|IntList\b.*insert into|insert into @p3') { continue }
        $text++; if ($got -cne $want) { $bad.TextData = "$i`n  got  $got`n  want $want" }
    }
    Check "login, host, application, server and time match on every event $($bad.Keys)" (-not @($bad.Keys | Where-Object { $_ -ne 'TextData' }))
    Check "the text of $text calls matches $($bad['TextData'])" (-not $bad['TextData'])
    $table = @($rows | Where-Object { "$($_[1])" -match 'dbo.IntList value' })
    Check 'a table-valued parameter is shown as a comment' ($table.Count -eq 2)

    # Which files belong together: a rollover file starts with another record class than a new trace.
    $roll = [byte[]]$bytes.Clone(); $at = [BitConverter]::ToUInt16($roll, 2) + 3; [BitConverter]::GetBytes([uint16]65527).CopyTo($roll, $at)
    foreach ($n in 1, 2, 10) { [void](Save "app_$n.trc" $roll) }
    [void](Save 'app_old.trc'); [void](Save 'day_20261223.trc'); [void](Save 'day_20261224.trc')
    $names = { param($p) (Resolve-TraceFiles $p | ForEach-Object { Split-Path $_ -Leaf }) -join ' ' }
    Check 'a file brings in its own rollover files, up to the first gap' ((& $names $file) -eq 'app.trc app_1.trc app_2.trc')
    Check 'a rollover file continues from there' ((& $names (Join-Path $dir 'app_1.trc')) -eq 'app_1.trc app_2.trc')
    Check 'traces with a date in the name are not mixed up' ((& $names (Join-Path $dir 'day_20261223.trc')) -eq 'day_20261223.trc')
    Check 'a folder is read in number order' ((& $names $dir) -eq 'app.trc app_1.trc app_2.trc app_10.trc app_old.trc day_20261223.trc day_20261224.trc')
    Check 'a missing path is reported' ((Get-Message { Resolve-TraceFiles (Join-Path $dir 'none.trc') }) -like 'Path not found*')

    # Broken input
    $cut = New-Object byte[] ($bytes.Length - 400); [Array]::Copy($bytes, $cut, $cut.Length)
    $script:messages = @(); $part = Read-TraceFile (Save 'cut.trc' $cut)
    Check 'a cut-off file gives its whole events and a warning' ($part.Count -gt 100 -and $part.Count -lt $rows.Count -and "$script:messages" -match 'ends in the middle')
    # Damage inside the 100th event: a column length that is far too large, one that is slightly too large, and an impossible date.
    $at = [int][BitConverter]::ToUInt16($bytes, 2); $seen = 0
    while ($true) { if ([BitConverter]::ToUInt16($bytes, $at + 3) -lt 1000) { $seen++; if ($seen -eq 100) { break } }; $at += 9 + [BitConverter]::ToUInt32($bytes, $at + 5) }
    foreach ($length in ([byte[]](255, 255, 255, 255, 255)), ([byte[]](255, 232, 3, 0, 0))) {
        $broken = [byte[]]$bytes.Clone(); $length.CopyTo($broken, $at + 11)
        $script:messages = @(); $part = Read-TraceFile (Save 'broken.trc' $broken)
        Check "an event with column length $length is kept and reported" ($part.Count -eq $rows.Count -and "$script:messages" -match 'event 100 is damaged' -and $script:messages.Count -eq 1)
    }
    $j = $at + 9; while ([BitConverter]::ToUInt16($bytes, $j) -ne 14) { $j += 3 + $bytes[$j + 2] }
    $broken = [byte[]]$bytes.Clone(); $broken[$j + 5] = 13
    $script:messages = @(); $part = Read-TraceFile (Save 'broken.trc' $broken)
    Check 'an impossible date is left empty and reported' ($part.Count -eq $rows.Count -and -not $part[99].ContainsKey(14) -and "$script:messages" -match 'event 100 is damaged')
    Check 'another kind of file is refused' ((Get-Message { Read-TraceFile (Save 'text.trc' ([Text.Encoding]::ASCII.GetBytes('hello ' * 200))) }) -match 'not a SQL Server trace')
    Check 'an empty file is refused' ((Get-Message { Read-TraceFile (Save 'empty.trc' ([byte[]]@())) }) -match 'not a SQL Server trace')

    # CSV
    $data = ConvertTo-TraceDataTable $rows; $csv = Join-Path $dir 'out.csv'; Export-TraceCsv $data $csv
    $back = @(Import-Csv $csv)
    $i = [Array]::FindIndex([object[]]$rows.ToArray(), [Predicate[object]] { param($r) "$($r[1])" -match "it''s" })
    Check 'the CSV has every event, readable binary and milliseconds' ($back.Count -eq $rows.Count -and $back[$i].TextData -ceq $rows[$i][1] -and $back[$i].BinaryData -match '^0x[0-9A-F]+$' -and $back[$i].StartTime -match '\.\d{3}$')
    Check 'event names are right' ($back[$i].EventClassName -eq 'RPC:Starting' -and $script:EventNames[40] -eq 'SQL:StmtStarting' -and $script:EventNames.Count -gt 170)
    [IO.File]::WriteAllText((Join-Path $dir 'app.csv'), 'mine')
    Check 'an existing CSV is never replaced' ((Split-Path (Get-DefaultCsvPath $file) -Leaf) -eq 'app (2).csv')

    # Table names
    Check 'table names are quoted' ((ConvertTo-QuotedTableName 'Trace') -eq '[dbo].[Trace]' -and (ConvertTo-QuotedTableName 'a.My Trace') -eq '[a].[My Trace]' -and (ConvertTo-QuotedTableName '[a.b].[c]]d]') -eq '[a.b].[c]]d]')
    Check 'unsafe table names are refused' (-not @("x]; DROP TABLE y--", 'a.b.c', '', '[a', 'a..b' | Where-Object { -not (Get-Message { ConvertTo-QuotedTableName $_ }) -and (ConvertTo-QuotedTableName $_) -notmatch '^\[dbo\]\.\[[^\]]*\]$' }))

    if ($env:OS -eq 'Windows_NT') {
        $env:SQLTRACE_TEST_WINDOW = '1'; $form = Show-TraceWindow -Path $file; Remove-Item Env:SQLTRACE_TEST_WINDOW
        $form.Show(); [Windows.Forms.Application]::DoEvents()
        $outside = @($form.Controls | Where-Object { $_.Right -gt $form.ClientSize.Width -or $_.Bottom -gt $form.ClientSize.Height })
        $clipped = @($form.Controls | Where-Object { $_ -is [Windows.Forms.ButtonBase] -and $_.GetPreferredSize([Drawing.Size]::Empty).Width -gt $_.Width })
        Check "the window opens and nothing is cut off $(@($clipped + $outside | ForEach-Object { $_.Text }) -join ', ')" ($form.Visible -and -not $outside -and -not $clipped)
        $form.Dispose()
    }
}
finally { Remove-Item -Recurse -Force $dir }
"$script:pass passed, $script:fail failed"
exit [int]($script:fail -gt 0)

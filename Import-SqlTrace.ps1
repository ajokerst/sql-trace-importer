<#
.SYNOPSIS
    Loads SQL Server Profiler / SQL Trace files (.trc) into a SQL Server or Azure SQL table, or a CSV file.

.DESCRIPTION
    Reads the .trc file format directly, so it needs no SQL Server, no Profiler and no admin rights.
    Run it without parameters to open a window. Pass -Path to use it from the command line.
    See README.md for how it works and its limits.

.PARAMETER Path
    A .trc file or a folder. A file also brings in the rollover files that follow it (name_1.trc, name_2.trc ...).
    A folder brings in every .trc file in it.

.PARAMETER ConnectionString
    ADO.NET connection string of the target database.

.PARAMETER Server
    Target server for Microsoft Entra sign-in, for example myserver.database.windows.net. Use with -Database.

.PARAMETER Database
    Target database for Microsoft Entra sign-in.

.PARAMETER TenantId
    Optional Microsoft Entra tenant to sign in to. Without it, your default tenant is used.

.PARAMETER Table
    Target table. Default dbo.TraceImport. It is created when it does not exist.

.PARAMETER Recreate
    Replace the table if it exists. The old table is only removed if the whole load succeeds.

.PARAMETER CsvPath
    CSV file to write when no target database is given. Default: a new file next to the trace.

.PARAMETER Gui
    Open the window, with -Path filled in if you pass it.

.EXAMPLE
    .\Import-SqlTrace.ps1
    Opens the window.
.EXAMPLE
    .\Import-SqlTrace.ps1 -Path C:\Traces\app.trc
    Writes C:\Traces\app.csv.
.EXAMPLE
    .\Import-SqlTrace.ps1 -Path C:\Traces\app.trc -Server myserver.database.windows.net -Database mydb -Table dbo.AppTrace
    Signs in with Microsoft Entra and loads the table.
#>
[CmdletBinding()]
param(
    [string] $Path,
    [string] $ConnectionString,
    [string] $Server,
    [string] $Database,
    [string] $TenantId,
    [string] $Table = 'dbo.TraceImport',
    [switch] $Recreate,
    [string] $CsvPath,
    [switch] $Gui
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

# ===== Reference data (from sys.trace_columns and sys.trace_events) =====
$script:TraceColumns = @{}
foreach ($line in @"
1|TextData|str
2|BinaryData|bin
3|DatabaseID|int
4|TransactionID|int
5|LineNumber|int
6|NTUserName|str
7|NTDomainName|str
8|HostName|str
9|ClientProcessID|int
10|ApplicationName|str
11|LoginName|str
12|SPID|int
13|Duration|int
14|StartTime|dt
15|EndTime|dt
16|Reads|int
17|Writes|int
18|CPU|int
19|Permissions|int
20|Severity|int
21|EventSubClass|int
22|ObjectID|int
23|Success|int
24|IndexID|int
25|IntegerData|int
26|ServerName|str
27|EventClass|int
28|ObjectType|int
29|NestLevel|int
30|State|int
31|Error|int
32|Mode|int
33|Handle|int
34|ObjectName|str
35|DatabaseName|str
36|FileName|str
37|OwnerName|str
38|RoleName|str
39|TargetUserName|str
40|DBUserName|str
41|LoginSid|bin
42|TargetLoginName|str
43|TargetLoginSid|bin
44|ColumnPermissions|int
45|LinkedServerName|str
46|ProviderName|str
47|MethodName|str
48|RowCounts|int
49|RequestID|int
50|XactSequence|int
51|EventSequence|int
52|BigintData1|int
53|BigintData2|int
54|GUID|guid
55|IntegerData2|int
56|ObjectID2|int
57|Type|int
58|OwnerID|int
59|ParentName|str
60|IsSystem|int
61|Offset|int
62|SourceDatabaseID|int
63|SqlHandle|bin
64|SessionLoginName|str
65|PlanHandle|bin
66|GroupID|int
"@ -split '\r?\n') { $id, $name, $kind = $line.Split('|'); $script:TraceColumns[[int]$id] = @{ Name = $name; Kind = $kind } }

$script:EventNames = @{}
foreach ($line in @"
10|RPC:Completed
11|RPC:Starting
12|SQL:BatchCompleted
13|SQL:BatchStarting
14|Audit Login
15|Audit Logout
16|Attention
17|ExistingConnection
18|Audit Server Starts And Stops
19|DTCTransaction
20|Audit Login Failed
21|EventLog
22|ErrorLog
23|Lock:Released
24|Lock:Acquired
25|Lock:Deadlock
26|Lock:Cancel
27|Lock:Timeout
28|Degree of Parallelism
33|Exception
34|SP:CacheMiss
35|SP:CacheInsert
36|SP:CacheRemove
37|SP:Recompile
38|SP:CacheHit
40|SQL:StmtStarting
41|SQL:StmtCompleted
42|SP:Starting
43|SP:Completed
44|SP:StmtStarting
45|SP:StmtCompleted
46|Object:Created
47|Object:Deleted
50|SQLTransaction
51|Scan:Started
52|Scan:Stopped
53|CursorOpen
54|TransactionLog
55|Hash Warning
58|Auto Stats
59|Lock:Deadlock Chain
60|Lock:Escalation
61|OLEDB Errors
67|Execution Warnings
68|Showplan Text (Unencoded)
69|Sort Warnings
70|CursorPrepare
71|Prepare SQL
72|Exec Prepared SQL
73|Unprepare SQL
74|CursorExecute
75|CursorRecompile
76|CursorImplicitConversion
77|CursorUnprepare
78|CursorClose
79|Missing Column Statistics
80|Missing Join Predicate
81|Server Memory Change
82|UserConfigurable:0
83|UserConfigurable:1
84|UserConfigurable:2
85|UserConfigurable:3
86|UserConfigurable:4
87|UserConfigurable:5
88|UserConfigurable:6
89|UserConfigurable:7
90|UserConfigurable:8
91|UserConfigurable:9
92|Data File Auto Grow
93|Log File Auto Grow
94|Data File Auto Shrink
95|Log File Auto Shrink
96|Showplan Text
97|Showplan All
98|Showplan Statistics Profile
100|RPC Output Parameter
102|Audit Database Scope GDR Event
103|Audit Schema Object GDR Event
104|Audit Addlogin Event
105|Audit Login GDR Event
106|Audit Login Change Property Event
107|Audit Login Change Password Event
108|Audit Add Login to Server Role Event
109|Audit Add DB User Event
110|Audit Add Member to DB Role Event
111|Audit Add Role Event
112|Audit App Role Change Password Event
113|Audit Statement Permission Event
114|Audit Schema Object Access Event
115|Audit Backup/Restore Event
116|Audit DBCC Event
117|Audit Change Audit Event
118|Audit Object Derived Permission Event
119|OLEDB Call Event
120|OLEDB QueryInterface Event
121|OLEDB DataRead Event
122|Showplan XML
123|SQL:FullTextQuery
124|Broker:Conversation
125|Deprecation Announcement
126|Deprecation Final Support
127|Exchange Spill Event
128|Audit Database Management Event
129|Audit Database Object Management Event
130|Audit Database Principal Management Event
131|Audit Schema Object Management Event
132|Audit Server Principal Impersonation Event
133|Audit Database Principal Impersonation Event
134|Audit Server Object Take Ownership Event
135|Audit Database Object Take Ownership Event
136|Broker:Conversation Group
137|Blocked process report
138|Broker:Connection
139|Broker:Forwarded Message Sent
140|Broker:Forwarded Message Dropped
141|Broker:Message Classify
142|Broker:Transmission
143|Broker:Queue Disabled
144|Broker:Mirrored Route State Changed
146|Showplan XML Statistics Profile
148|Deadlock graph
149|Broker:Remote Message Acknowledgement
150|Trace File Close
151|Database Mirroring Connection
152|Audit Change Database Owner
153|Audit Schema Object Take Ownership Event
154|Audit Database Mirroring Login
155|FT:Crawl Started
156|FT:Crawl Stopped
157|FT:Crawl Aborted
158|Audit Broker Conversation
159|Audit Broker Login
160|Broker:Message Undeliverable
161|Broker:Corrupted Message
162|User Error Message
163|Broker:Activation
164|Object:Altered
165|Performance statistics
166|SQL:StmtRecompile
167|Database Mirroring State Change
168|Showplan XML For Query Compile
169|Showplan All For Query Compile
170|Audit Server Scope GDR Event
171|Audit Server Object GDR Event
172|Audit Database Object GDR Event
173|Audit Server Operation Event
175|Audit Server Alter Trace Event
176|Audit Server Object Management Event
177|Audit Server Principal Management Event
178|Audit Database Operation Event
180|Audit Database Object Access Event
181|TM: Begin Tran starting
182|TM: Begin Tran completed
183|TM: Promote Tran starting
184|TM: Promote Tran completed
185|TM: Commit Tran starting
186|TM: Commit Tran completed
187|TM: Rollback Tran starting
188|TM: Rollback Tran completed
189|Lock:Timeout (timeout > 0)
190|Progress Report: Online Index Operation
191|TM: Save Tran starting
192|TM: Save Tran completed
193|Background Job Error
194|OLEDB Provider Information
195|Mount Tape
196|Assembly Load
198|XQuery Static Type
199|QN: Subscription
200|QN: Parameter table
201|QN: Template
202|QN: Dynamics
212|Bitmap Warning
213|Database Suspect Data Page
214|CPU threshold exceeded
215|PreConnect:Starting
216|PreConnect:Completed
217|Plan Guide Successful
218|Plan Guide Unsuccessful
235|Audit Fulltext
"@ -split '\r?\n') { $id, $name = $line.Split('|'); $script:EventNames[[int]$id] = $name }

# Record numbers of 1000 and up are not events. These two start a file.
$script:TraceStart = 65534
$script:TraceRollover = 65527
# This "column" lists the columns whose value is the same as in the session's previous event.
$script:RepeatedColumns = 65523

# ===== Log: the window's log box if there is one, else the console =====
$script:LogBox = $null
function Write-Log {
    param([string] $Message, [string] $Color = 'Gray')
    if ($script:LogBox) {
        $script:LogBox.AppendText($Message + "`r`n")
        [System.Windows.Forms.Application]::DoEvents()
    }
    else { Write-Host $Message -ForegroundColor $Color }
}

# ===== RPC text =====
# RPC events hold the call in binary form. SQL Server builds the text when it opens the file; this does the same.
function ConvertTo-RpcLiteral {
    param([byte[]] $B, [int] $Pos, [int] $Length, [int] $Type, [string] $TypeName)
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $date = { param($f) ([datetime]::new([BitConverter]::ToUInt16($B, $Pos), $B[$Pos + 2], $B[$Pos + 4], $B[$Pos + 6], $B[$Pos + 8], $B[$Pos + 10])).ToString($f, $inv) }
    $digits = if ($TypeName -match '\((\d)\)') { [int]$Matches[1] } else { 7 }
    $fraction = { param($at) if ($digits) { '.' + ([BitConverter]::ToUInt32($B, $at)).ToString('000000000', $inv).Substring(0, $digits) } else { '' } }
    switch ($Type) {
        0x7F { return [BitConverter]::ToInt64($B, $Pos).ToString($inv) }
        0x38 { return [BitConverter]::ToInt32($B, $Pos).ToString($inv) }
        0x34 { return [BitConverter]::ToInt16($B, $Pos).ToString($inv) }
        0x30 { return ([int]$B[$Pos]).ToString($inv) }
        0x68 { return $(if ($B[$Pos]) { '1' } else { '0' }) }
        { $_ -in 0x3C, 0x7A } { return ([decimal][BitConverter]::ToInt64($B, $Pos) / 10000).ToString('0.0000', $inv) }
        0x3E { return [BitConverter]::ToDouble($B, $Pos).ToString('R', $inv) }
        0x3B { return [BitConverter]::ToSingle($B, $Pos).ToString('R', $inv) }
        { $_ -in 0x6C, 0x6A } {   # precision, scale, sign (1 = positive), 16-byte number
            $scale = [int]$B[$Pos + 1]; $raw = New-Object byte[] 17
            [Array]::Copy($B, $Pos + 3, $raw, 0, 16)
            $text = (New-Object System.Numerics.BigInteger (, $raw)).ToString($inv).PadLeft($scale + 1, '0')
            if ($scale) { $text = $text.Insert($text.Length - $scale, '.') }
            return $(if ($B[$Pos + 2]) { $text } else { "-$text" })
        }
        0x28 { return "'" + ([datetime]::new([BitConverter]::ToUInt16($B, $Pos), $B[$Pos + 2], $B[$Pos + 4])).ToString('yyyy-MM-dd', $inv) + "'" }
        0x3D { $digits = 3; return "'" + (& $date 'yyyy-MM-dd HH:mm:ss') + (& $fraction ($Pos + 12)) + "'" }
        0x3A { return "'" + (& $date 'yyyy-MM-dd HH:mm:ss') + "'" }
        0x2A { return "'" + (& $date 'yyyy-MM-dd HH:mm:ss') + (& $fraction ($Pos + 12)) + "'" }
        0x29 { return "'" + ('{0:00}:{1:00}:{2:00}' -f $B[$Pos], $B[$Pos + 2], $B[$Pos + 4]) + (& $fraction ($Pos + 8)) + "'" }
        0x2B {
            $h = [BitConverter]::ToInt16($B, $Pos + 16); $m = [BitConverter]::ToInt16($B, $Pos + 18)
            return "'" + (& $date 'yyyy-MM-dd HH:mm:ss') + (& $fraction ($Pos + 12)) + (' {0}{1:00}:{2:00}' -f $(if ($h -lt 0 -or $m -lt 0) { '-' } else { '+' }), [Math]::Abs($h), [Math]::Abs($m)) + "'"
        }
        # Plain char/varchar bytes are read as Windows-1252; the file does not say which code page they use.
        { $_ -in 0xA7, 0xAF, 0x23 } { return "'" + [Text.Encoding]::GetEncoding(1252).GetString($B, $Pos, $Length).Replace("'", "''") + "'" }
        { $_ -in 0xE7, 0xEF, 0x63, 0xF1 } { return "N'" + [Text.Encoding]::Unicode.GetString($B, $Pos, $Length).Replace("'", "''") + "'" }
        { $_ -in 0xA5, 0xAD, 0x22 } { return '0x' + $(if ($Length) { [BitConverter]::ToString($B, $Pos, $Length).Replace('-', '') }) }
        0x24 { $raw = New-Object byte[] 16; [Array]::Copy($B, $Pos, $raw, 0, 16); return "'" + ([guid]$raw).ToString().ToUpperInvariant() + "'" }
        0x62 {   # sql_variant: the type name says what it holds
            $inner = @{ int = 0x38; bigint = 0x7F; smallint = 0x34; tinyint = 0x30; bit = 0x68; float = 0x3E; real = 0x3B; money = 0x3C; smallmoney = 0x7A; numeric = 0x6C; decimal = 0x6A
                nvarchar = 0xE7; nchar = 0xEF; varchar = 0xA7; char = 0xAF; varbinary = 0xA5; binary = 0xAD; uniqueidentifier = 0x24; date = 0x28; datetime = 0x3D; datetime2 = 0x2A; smalldatetime = 0x3A; time = 0x29; datetimeoffset = 0x2B }[($TypeName -replace '\(.*$', '')]
            if ($inner) { return ConvertTo-RpcLiteral $B $Pos $Length $inner $TypeName }
        }
    }
    return "/* $($TypeName.Replace('*/', '* /')) value */"
}

function ConvertTo-RpcText {
    param([byte[]] $B)
    $u = [Text.Encoding]::Unicode
    $p = 8; $n = [BitConverter]::ToUInt16($B, $p); $name = $u.GetString($B, $p + 2, $n); $p += 2 + $n
    $before = ''; $values = @(); $outputs = @(); $index = 0
    while ($p + 10 -le $B.Length) {
        $end = $p + [int][BitConverter]::ToUInt32($B, $p); $index++
        if ($end -le $p -or $end -gt $B.Length) { break }
        $typeLength = [BitConverter]::ToUInt16($B, $p + 6); $type = [int]$B[$p + 8]; $flags = [int]$B[$p + 9]
        $typeName = $u.GetString($B, $p + 10, $typeLength); $q = $p + 10 + $typeLength
        $p = $end
        # Flags: 01 output, 04 return value, 10 has a name, 20 the value starts with its length, 40 null.
        $paramName = ''
        if ($flags -band 0x10) { $nameLength = [BitConverter]::ToUInt16($B, $q); $paramName = $u.GetString($B, $q + 2, $nameLength); $q += 2 + $nameLength }
        if (($flags -band 0x20) -and $type -ne 0xF3) { $q += 4 }
        if ($flags -band 0x04) { continue }   # the return value
        $value = if ($flags -band 0x40) { 'NULL' } else { ConvertTo-RpcLiteral $B $q ($end - $q) $type $typeName }
        if ($type -eq 0xF1 -and $value -ne 'NULL') { $before += "declare @p$index xml`r`nset @p$index=convert(xml,$value)`r`n"; $value = "@p$index" }
        elseif ($flags -band 0x01) { $before += "declare @p$index $typeName`r`nset @p$index=$value`r`n"; $value = "@p$index output"; $outputs += "@p$index" }
        $values += $(if ($paramName) { "$paramName=$value" } else { $value })
        if ($type -eq 0xF3) {   # table values follow their record in a format this tool does not read
            if ($index -lt [BitConverter]::ToUInt32($B, 4)) { $values += '/* more parameters */' }
            break
        }
    }
    $text = "${before}exec $name $($values -join ',')"
    if ($outputs) { $text += "`r`nselect $($outputs -join ', ')" }
    return $text
}

# ===== Reading a .trc file =====
<#
File: a 656-byte header (UTF-16; the server name is at byte 398), then records.
Record: F6 FF | 1 byte | record class (2 bytes) | body length (4 bytes) | body.
Body: column id (2 bytes) | length (1 byte; FF = the next 4 bytes hold the length) | value.
Numbers are little-endian, text is UTF-16, a date is a 16-byte SYSTEMTIME.
#>
function Get-TraceFileStart {
    # The class of the first record: a new trace, or a rollover file that continues one.
    param([string] $File)
    $b = New-Object byte[] 4096
    $s = New-Object System.IO.FileStream $File, 'Open', 'Read', 'ReadWrite'
    try { $n = $s.Read($b, 0, $b.Length) } finally { $s.Dispose() }
    if ($n -lt 665 -or $b[0] -ne 0xFF -or $b[1] -ne 0xFE) { return 0 }
    $at = [int][BitConverter]::ToUInt16($b, 2)
    if ($at + 5 -gt $n -or $b[$at] -ne 0xF6 -or $b[$at + 1] -ne 0xFF) { return 0 }
    return [int][BitConverter]::ToUInt16($b, $at + 3)
}

function Read-TraceFile {
    param([string] $File)
    $rows = New-Object System.Collections.Generic.List[object]
    $fileName = [System.IO.Path]::GetFileName($File)
    if (-not (Get-TraceFileStart $File)) { throw "$fileName is not a SQL Server trace file, or its format is not supported." }

    # Read-write sharing, so a trace that is still running can be read.
    $s = New-Object System.IO.FileStream $File, 'Open', 'Read', 'ReadWrite'
    try {
        if ($s.Length -gt 2147483591) { throw "$fileName is larger than 2 GB, which this tool cannot read." }
        $b = New-Object byte[] $s.Length
        $n = 0; while ($n -lt $b.Length) { $got = $s.Read($b, $n, $b.Length - $n); if (-not $got) { break }; $n += $got }
    }
    finally { $s.Dispose() }

    $unicode = [System.Text.Encoding]::Unicode
    $serverName = $unicode.GetString($b, 398, 256).Split([char]0)[0]
    $columns = $script:TraceColumns
    $sessions = @{}   # last known values per SPID, for the repeated columns
    $i = [int][BitConverter]::ToUInt16($b, 2)

    while ($i + 9 -le $n) {
        if ($b[$i] -ne 0xF6 -or $b[$i + 1] -ne 0xFF) {
            for ($k = $i; $k -lt $n; $k++) { if ($b[$k]) { break } }   # unused space at the end is zeros
            if ($k -lt $n) { Write-Log "  $fileName is damaged after event $($rows.Count). The rest of this file was skipped." 'Yellow' }
            break
        }
        $class = [int][BitConverter]::ToUInt16($b, $i + 3)
        $j = $i + 9
        $length = [BitConverter]::ToUInt32($b, $i + 5)
        if ($length -gt $n - $j) { Write-Log "  $fileName ends in the middle of event $($rows.Count + 1). That event was skipped." 'Yellow'; break }
        $end = $j + [int]$length
        $i = $end
        if ($class -ge 1000) { continue }

        $row = @{ '__EventClass' = $class; '__SourceFile' = $fileName }
        $repeated = @()
        $damaged = $false
        while ($j + 3 -le $end) {
            $id = [int][BitConverter]::ToUInt16($b, $j)
            $len = [int]$b[$j + 2]; $j += 3
            if ($len -eq 0xFF) {
                if ($j + 4 -gt $end) { $damaged = $true; break }
                $long = [BitConverter]::ToUInt32($b, $j); $j += 4
                if ($long -gt $end - $j) { $damaged = $true; break }
                $len = [int]$long
            }
            if ($j + $len -gt $end) { $damaged = $true; break }
            if ($id -eq $script:RepeatedColumns) { $repeated = for ($k = $j; $k -lt $j + $len; $k += 2) { [int][BitConverter]::ToUInt16($b, $k) } }
            elseif ($columns.ContainsKey($id)) {
                switch ($columns[$id].Kind) {
                    'str' { $row[$id] = $unicode.GetString($b, $j, $len); break }
                    'int' {
                        if ($len -eq 4) { $row[$id] = [long][BitConverter]::ToInt32($b, $j) }
                        elseif ($len -eq 8) { $row[$id] = [BitConverter]::ToInt64($b, $j) }
                        elseif ($len -eq 2) { $row[$id] = [long][BitConverter]::ToInt16($b, $j) }
                        elseif ($len -eq 1) { $row[$id] = [long]$b[$j] }
                        break
                    }
                    'dt' {
                        if ($len -eq 16 -and $b[$j + 2]) {
                            try { $row[$id] = [datetime]::new([BitConverter]::ToUInt16($b, $j), $b[$j + 2], $b[$j + 6], $b[$j + 8], $b[$j + 10], $b[$j + 12], [BitConverter]::ToUInt16($b, $j + 14)) }
                            catch { $damaged = $true }
                        }
                        break
                    }
                    default {
                        $value = New-Object byte[] $len
                        [Array]::Copy($b, $j, $value, 0, $len)
                        if ($columns[$id].Kind -eq 'guid' -and $len -eq 16) { $row[$id] = [guid]$value } else { $row[$id] = $value }
                    }
                }
            }
            $j += $len
        }

        if ($damaged) { Write-Log "  $fileName, event $($rows.Count + 1) is damaged. Some of its columns are empty." 'Yellow' }

        if ($row.ContainsKey(12)) {
            $last = $sessions[$row[12]]
            if (-not $last) { $last = $sessions[$row[12]] = @{} }
            foreach ($id in $row.Keys) { if ($id -is [int]) { $last[$id] = $row[$id] } }
            foreach ($id in $repeated) { if ($last.ContainsKey($id)) { $row[$id] = $last[$id] } }
        }
        if ($serverName -and -not $row.ContainsKey(26)) { $row[26] = $serverName }
        if (($class -eq 10 -or $class -eq 11) -and -not $row.ContainsKey(1) -and $row.ContainsKey(2)) {
            try { $row[1] = ConvertTo-RpcText $row[2] }
            catch { Write-Log "  $fileName, event $($rows.Count + 1): the text of an RPC call could not be read. BinaryData still holds it." 'Yellow' }
        }
        $rows.Add($row)
    }
    return , $rows
}

# ===== Which files to read =====
function Resolve-TraceFiles {
    param([string] $Path)
    if (Test-Path -LiteralPath $Path -PathType Container) {
        # Rollover numbers sort as numbers: app, app_1, app_2, app_10.
        return @(Get-ChildItem -LiteralPath $Path -File | Where-Object { $_.Extension -eq '.trc' } |
            Sort-Object { $_.BaseName -replace '_\d+$', '' }, { if ($_.BaseName -match '_(\d{1,9})$') { [int]$Matches[1] } else { -1 } } | ForEach-Object { $_.FullName })
    }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Path not found: $Path" }

    $first = Get-Item -LiteralPath $Path
    $files = @($first.FullName)
    # A picked rollover file continues with its own number. Any other file continues with _1.
    $stem = $first.BaseName; $number = 0
    if ($stem -match '^(.*)_([1-9]\d{0,8})$' -and (Get-TraceFileStart $first.FullName) -eq $script:TraceRollover) { $stem = $Matches[1]; $number = [int]$Matches[2] }
    while ($true) {
        $number++
        $next = Join-Path $first.DirectoryName "${stem}_$number.trc"
        # Only a rollover file belongs to this trace. app_1.trc may also be a separate trace with a similar name.
        if (-not (Test-Path -LiteralPath $next) -or (Get-TraceFileStart $next) -ne $script:TraceRollover) { break }
        $files += $next
    }
    return $files
}

# ===== Rows -> DataTable =====
function ConvertTo-TraceDataTable {
    param([System.Collections.Generic.List[object]] $Rows)
    $seen = @{}
    foreach ($row in $Rows) { foreach ($k in $row.Keys) { if ($k -is [int]) { $seen[$k] = $true } } }
    $ids = @($seen.Keys | Where-Object { $_ -ne 27 } | Sort-Object)   # 27 is EventClass, which every row has

    $dt = New-Object System.Data.DataTable
    [void]$dt.Columns.Add('EventClass', [int])
    [void]$dt.Columns.Add('EventClassName', [string])
    [void]$dt.Columns.Add('SourceFile', [string])
    $types = @{ str = [string]; bin = [byte[]]; int = [long]; dt = [datetime]; guid = [guid] }
    foreach ($id in $ids) { [void]$dt.Columns.Add($script:TraceColumns[$id].Name, $types[$script:TraceColumns[$id].Kind]) }

    $values = New-Object object[] $dt.Columns.Count
    foreach ($row in $Rows) {
        $class = $row['__EventClass']
        $values[0] = $class
        $values[1] = if ($script:EventNames.ContainsKey($class)) { $script:EventNames[$class] } else { "EventClass_$class" }
        $values[2] = $row['__SourceFile']
        for ($k = 0; $k -lt $ids.Count; $k++) {
            $v = $row[$ids[$k]]
            if ($null -eq $v) { $values[$k + 3] = [DBNull]::Value } else { $values[$k + 3] = $v.psobject.BaseObject }
        }
        [void]$dt.Rows.Add($values)
    }
    return , $dt
}

# ===== CSV =====
function Export-TraceCsv {
    param([System.Data.DataTable] $Data, [string] $File)
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $quote = { param($t) '"' + $t.Replace('"', '""') + '"' }
    $w = New-Object System.IO.StreamWriter $File, $false, (New-Object System.Text.UTF8Encoding $true)
    try {
        $w.WriteLine((@($Data.Columns | ForEach-Object { & $quote $_.ColumnName }) -join ','))
        foreach ($row in $Data.Rows) {
            $cells = foreach ($v in $row.ItemArray) {
                if ($v -is [DBNull]) { '' }
                elseif ($v -is [string]) { '"' + $v.Replace('"', '""') + '"' }
                elseif ($v -is [byte[]]) { '0x' + [BitConverter]::ToString($v).Replace('-', '') }
                elseif ($v -is [datetime]) { $v.ToString('yyyy-MM-dd HH:mm:ss.fff', $inv) }
                else { [Convert]::ToString($v, $inv) }
            }
            $w.WriteLine(($cells -join ','))
        }
    }
    finally { $w.Dispose() }
}

function Get-DefaultCsvPath {
    param([string] $Path)
    if (Test-Path -LiteralPath $Path -PathType Container) { $folder = (Get-Item -LiteralPath $Path).FullName; $name = 'trace_import' }
    else { $item = Get-Item -LiteralPath $Path; $folder = $item.DirectoryName; $name = $item.BaseName }
    $file = Join-Path $folder "$name.csv"; $i = 1
    while (Test-Path -LiteralPath $file) { $i++; $file = Join-Path $folder "$name ($i).csv" }   # never replace a file
    return $file
}

# ===== Database =====
function Get-EntraSqlToken {
    param([string] $TenantId)
    if (-not (Get-Module -ListAvailable Az.Accounts)) { throw 'Microsoft Entra sign-in needs the Az.Accounts module. Install it with: Install-Module Az.Accounts -Scope CurrentUser' }
    Import-Module Az.Accounts
    $context = Get-AzContext
    if (-not $context -or ($TenantId -and $context.Tenant.Id -ne $TenantId)) {
        Write-Log 'Signing in to Azure...'
        $p = @{}; if ($TenantId) { $p.Tenant = $TenantId }
        Connect-AzAccount @p | Out-Null
    }
    $token = (Get-AzAccessToken -ResourceUrl 'https://database.windows.net/').Token
    if ($token -is [securestring]) { $token = (New-Object System.Net.NetworkCredential '', $token).Password }   # newer Az versions
    return $token
}

function Open-TargetConnection {
    # An open connection, or $null when no target was given (then a CSV file is written).
    param([string] $ConnectionString, [string] $Server, [string] $Database, [string] $TenantId)
    if ($ConnectionString) { $c = New-Object System.Data.SqlClient.SqlConnection $ConnectionString }
    elseif ($Server -or $Database) {
        if (-not $Server -or -not $Database) { throw 'Enter both the server and the database.' }
        $b = New-Object System.Data.SqlClient.SqlConnectionStringBuilder
        $b['Data Source'] = $Server; $b['Initial Catalog'] = $Database; $b['Encrypt'] = $true; $b['Connect Timeout'] = 60
        $c = New-Object System.Data.SqlClient.SqlConnection $b.ConnectionString
        $c.AccessToken = Get-EntraSqlToken -TenantId $TenantId
    }
    else { return $null }
    $c.Open()
    return $c
}

function ConvertTo-QuotedTableName {
    # "Trace", "dbo.Trace" or "[my schema].[my.table]" -> quoted, with dbo as the default schema.
    param([string] $Table)
    $part = '\[(?:[^\]]|\]\])+\]|[^\[\]\.\s](?:[^\[\]\.]*[^\[\]\.\s])?'
    if ($Table.Trim() -notmatch "^(?:($part)\.)?($part)`$") { throw "'$Table' is not a valid table name. Use schema.table, with [ ] around names that contain dots or brackets." }
    $schema = $Matches[1]; $name = $Matches[2]
    if (-not $schema) { $schema = 'dbo' }
    $quoted = foreach ($n in $schema, $name) { if ($n[0] -eq '[') { $n } else { "[$n]" } }
    return $quoted -join '.'
}

function Import-TraceDataTable {
    param([System.Data.SqlClient.SqlConnection] $Connection, [System.Data.DataTable] $Data, [string] $Table, [switch] $Recreate)
    $target = ConvertTo-QuotedTableName $Table
    $sqlTypes = @{ String = 'nvarchar(max)'; 'Byte[]' = 'varbinary(max)'; Int64 = 'bigint'; Int32 = 'int'; DateTime = 'datetime2(3)'; Guid = 'uniqueidentifier' }
    $tran = $Connection.BeginTransaction()   # all or nothing, so a failed load leaves the old table as it was
    try {
        $cmd = $Connection.CreateCommand(); $cmd.Transaction = $tran; $cmd.CommandTimeout = 1200
        [void]$cmd.Parameters.AddWithValue('@t', $target)
        $cmd.CommandText = "SELECT CASE WHEN OBJECT_ID(@t) IS NULL THEN '' WHEN OBJECT_ID(@t, 'U') IS NULL THEN 'other' ELSE 'table' END"
        $exists = $cmd.ExecuteScalar()
        if ($exists -eq 'other') { throw "$target exists but is not a table." }
        if ($exists -eq 'table' -and -not $Recreate) {
            $cmd.CommandText = 'SELECT name FROM sys.columns WHERE object_id = OBJECT_ID(@t)'
            $have = @{}; $r = $cmd.ExecuteReader(); try { while ($r.Read()) { $have[$r.GetString(0)] = $true } } finally { $r.Close() }
            $missing = @($Data.Columns | Where-Object { -not $have.ContainsKey($_.ColumnName) } | ForEach-Object { $_.ColumnName })
            if ($missing) { throw "$target exists but has no column for: $($missing -join ', '). Use another table name, or replace the table." }
        }
        else {
            if ($exists) { $cmd.CommandText = "DROP TABLE $target"; [void]$cmd.ExecuteNonQuery() }
            $defs = foreach ($c in $Data.Columns) { "[$($c.ColumnName)] $($sqlTypes[$c.DataType.Name]) NULL" }
            $cmd.CommandText = "CREATE TABLE $target (`n  $($defs -join ",`n  ")`n)"; [void]$cmd.ExecuteNonQuery()
            Write-Log "$(if ($exists) { 'Replacing' } else { 'Creating' }) $target."
        }
        $bulk = New-Object System.Data.SqlClient.SqlBulkCopy $Connection, 'Default', $tran
        try {
            $bulk.DestinationTableName = $target; $bulk.BatchSize = 5000; $bulk.BulkCopyTimeout = 1200
            foreach ($c in $Data.Columns) { [void]$bulk.ColumnMappings.Add($c.ColumnName, $c.ColumnName) }
            $bulk.WriteToServer($Data)
        }
        finally { $bulk.Close() }
        $tran.Commit()
    }
    catch { try { $tran.Rollback() } catch { }; throw }
    Write-Log "Loaded $($Data.Rows.Count) events into $target." 'Green'
}

# ===== The whole import =====
function Invoke-TraceImport {
    param([string] $Path, [string] $ConnectionString, [string] $Server, [string] $Database, [string] $TenantId,
        [string] $Table = 'dbo.TraceImport', [switch] $Recreate, [string] $CsvPath)

    $files = @(Resolve-TraceFiles -Path $Path)
    if (-not $files) { throw "No .trc files found in $Path" }
    Write-Log "Found $($files.Count) trace file(s)." 'Cyan'
    # Connect first, so a wrong server or password shows up before a long read.
    $conn = Open-TargetConnection -ConnectionString $ConnectionString -Server $Server -Database $Database -TenantId $TenantId
    try {
        if ($conn) { [void](ConvertTo-QuotedTableName $Table) }
        $all = New-Object System.Collections.Generic.List[object]
        $i = 0
        foreach ($f in $files) {
            $i++
            $rows = Read-TraceFile -File $f
            $all.AddRange($rows)
            Write-Log "  [$i/$($files.Count)] $([System.IO.Path]::GetFileName($f)): $($rows.Count) events"
        }
        if (-not $all.Count) { Write-Log 'The trace holds no events. Nothing was written.' 'Yellow'; return }
        $data = ConvertTo-TraceDataTable -Rows $all
        if ($conn) { Import-TraceDataTable -Connection $conn -Data $data -Table $Table -Recreate:$Recreate }
        else {
            if (-not $CsvPath) { $CsvPath = Get-DefaultCsvPath $Path }
            $CsvPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($CsvPath)
            Export-TraceCsv -Data $data -File $CsvPath
            Write-Log "Wrote $($data.Rows.Count) events to $CsvPath" 'Green'
        }
    }
    finally { if ($conn) { $conn.Dispose() } }
}

# ===== Window =====
function Show-TraceWindow {
    param([string] $Path)
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()

    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'SQL Trace Importer'
    $form.ClientSize = New-Object System.Drawing.Size 760, 600
    $form.MinimumSize = New-Object System.Drawing.Size 640, 520
    $form.StartPosition = 'CenterScreen'
    $form.Font = New-Object System.Drawing.Font 'Segoe UI', 9
    $form.AutoScaleMode = 'Dpi'

    function Add-Control($Type, $Text, $X, $Y, $W, $H, $Anchor = 'Top,Left') {
        $c = New-Object "System.Windows.Forms.$Type"
        $c.Text = $Text; $c.SetBounds($X, $Y, $W, $H); $c.Anchor = $Anchor
        $form.Controls.Add($c); $c
    }
    $wide = 'Top,Left,Right'
    [void](Add-Control Label 'Trace file or folder' 15 19 135 20)
    $txtPath = Add-Control TextBox $Path 155 16 425 24 $wide
    $btnFile = Add-Control Button 'File...' 588 14 75 27 'Top,Right'
    $btnFolder = Add-Control Button 'Folder...' 670 14 75 27 'Top,Right'

    [void](Add-Control Label 'Send events to' 15 54 135 20)
    $optCsv = Add-Control RadioButton 'CSV file next to the trace' 155 52 190 22
    $optEntra = Add-Control RadioButton 'Database, Entra sign-in' 350 52 175 22
    $optConn = Add-Control RadioButton 'Database, connection string' 530 52 210 22
    $optCsv.Checked = $true

    $lblServer = Add-Control Label 'Server' 15 88 135 20
    $txtServer = Add-Control TextBox '' 155 85 590 24 $wide
    $lblDatabase = Add-Control Label 'Database' 15 119 135 20
    $txtDatabase = Add-Control TextBox '' 155 116 590 24 $wide
    $lblConn = Add-Control Label 'Connection string' 15 150 135 20
    $txtConn = Add-Control TextBox '' 155 147 590 24 $wide
    $txtConn.UseSystemPasswordChar = $true
    $lblTable = Add-Control Label 'Table' 15 181 135 20
    $txtTable = Add-Control TextBox 'dbo.TraceImport' 155 178 250 24
    $chkRecreate = Add-Control CheckBox 'Replace the table if it exists' 420 179 250 22

    $btnRun = Add-Control Button 'Import' 155 214 120 30
    $log = Add-Control TextBox '' 15 256 730 330 'Top,Bottom,Left,Right'
    $log.Multiline = $true; $log.ScrollBars = 'Both'; $log.WordWrap = $false; $log.ReadOnly = $true
    $log.Font = New-Object System.Drawing.Font 'Consolas', 9
    $log.BackColor = [System.Drawing.Color]::White

    $sync = {
        foreach ($c in $lblServer, $txtServer, $lblDatabase, $txtDatabase) { $c.Enabled = $optEntra.Checked }
        foreach ($c in $lblConn, $txtConn) { $c.Enabled = $optConn.Checked }
        foreach ($c in $lblTable, $txtTable, $chkRecreate) { $c.Enabled = -not $optCsv.Checked }
    }
    foreach ($o in $optCsv, $optEntra, $optConn) { $o.Add_CheckedChanged($sync) }
    & $sync

    $btnFile.Add_Click({
            $d = New-Object System.Windows.Forms.OpenFileDialog
            $d.Filter = 'Trace files (*.trc)|*.trc|All files (*.*)|*.*'
            if ($d.ShowDialog($form) -eq 'OK') { $txtPath.Text = $d.FileName }
        })
    $btnFolder.Add_Click({
            $d = New-Object System.Windows.Forms.FolderBrowserDialog
            if ($d.ShowDialog($form) -eq 'OK') { $txtPath.Text = $d.SelectedPath }
        })
    $btnRun.Add_Click({
            $log.Clear(); $script:LogBox = $log; $btnRun.Enabled = $false; $form.Cursor = 'WaitCursor'
            try {
                if (-not $txtPath.Text.Trim()) { throw 'Choose a trace file or folder first.' }
                $p = @{ Path = $txtPath.Text.Trim().Trim('"') }
                if ($optEntra.Checked) {
                    if (-not $txtServer.Text.Trim() -or -not $txtDatabase.Text.Trim()) { throw 'Enter the server and the database.' }
                    $p.Server = $txtServer.Text.Trim(); $p.Database = $txtDatabase.Text.Trim(); $p.TenantId = $TenantId
                }
                if ($optConn.Checked) { if (-not $txtConn.Text.Trim()) { throw 'Enter a connection string.' }; $p.ConnectionString = $txtConn.Text }
                if (-not $optCsv.Checked) {
                    $p.Table = $txtTable.Text; $p.Recreate = $chkRecreate.Checked
                    if ($chkRecreate.Checked -and [System.Windows.Forms.MessageBox]::Show($form, "If $($txtTable.Text) exists, it is deleted and replaced. Continue?", 'Replace the table', 'YesNo', 'Warning', 'Button2') -ne 'Yes') { throw 'Canceled. Nothing was changed.' }
                }
                Invoke-TraceImport @p
            }
            catch { Write-Log "Error: $($_.Exception.Message)" }
            finally { $script:LogBox = $null; $btnRun.Enabled = $true; $form.Cursor = 'Default' }
        })
    $form.AcceptButton = $btnRun
    if ($env:SQLTRACE_TEST_WINDOW) { return $form }   # lets the tests look at the window
    [void]$form.ShowDialog()
}

if ($Gui -or -not $Path) { Show-TraceWindow -Path $Path }
else {
    Invoke-TraceImport -Path $Path -ConnectionString $ConnectionString -Server $Server -Database $Database -TenantId $TenantId `
        -Table $Table -Recreate:$Recreate -CsvPath $CsvPath
}

# Makes real .trc files on a throwaway SQL Server and records a mixed workload in them.
# Dot-source it, then call New-SampleTrace. Returns the trace file path as the server sees it.
function Open-Sql($Database = 'master', $App = 'trace-test', $User = 'sa', $Password = $env:MSSQL_SA_PASSWORD) {
    $c = [System.Data.SqlClient.SqlConnection]::new("Server=$Server;User ID=$User;Password=$Password;TrustServerCertificate=True;Pooling=False;Database=$Database;Application Name=$App")
    $c.Open(); $c
}
function Invoke-Sql($Connection, $Query) {
    $k = $Connection.CreateCommand(); $k.CommandText = $Query; $k.CommandTimeout = 300
    $t = [System.Data.DataTable]::new(); $r = $k.ExecuteReader()
    try { do { if ($r.FieldCount) { $t = [System.Data.DataTable]::new(); for ($i = 0; $i -lt $r.FieldCount; $i++) { [void]$t.Columns.Add($r.GetName($i), $r.GetFieldType($i)) }; while ($r.Read()) { $v = [object[]]::new($r.FieldCount); [void]$r.GetValues($v); [void]$t.Rows.Add($v) } } } while ($r.NextResult()) } finally { $r.Close() }
    , $t
}
function New-SampleTrace($Name, [int]$MaxMb = 1) {
    $file = "/var/opt/mssql/data/$Name"
    $c = Open-Sql
    # Every event and column SQL Server offers, except lock, scan and plan events, which are very noisy.
    $id = (Invoke-Sql $c @"
DECLARE @id int, @size bigint = $MaxMb, @on bit = 1, @e int, @k int;
EXEC sp_trace_create @id OUTPUT, 2, N'$file', @size;
DECLARE x CURSOR LOCAL FAST_FORWARD FOR SELECT b.trace_event_id, b.trace_column_id FROM sys.trace_event_bindings b JOIN sys.trace_events e ON e.trace_event_id = b.trace_event_id
    WHERE e.category_id NOT IN (4, 5) AND e.trace_event_id NOT IN (28, 65, 66, 92, 93, 94, 95, 165, 196);
OPEN x; FETCH x INTO @e, @k; WHILE @@FETCH_STATUS = 0 BEGIN EXEC sp_trace_setevent @id, @e, @k, @on; FETCH x INTO @e, @k; END
EXEC sp_trace_setstatus @id, 1; SELECT @id AS id;
"@).Rows[0].id
    $w = Open-Sql 'tempdb' "Bj$([char]0xF6)rk $([char]0x6771)"
    [void](Invoke-Sql $w "CREATE TABLE #t (a int, b nvarchar(max)); INSERT #t VALUES (1, N'na$([char]0xEF)ve $([char]0x6771)$([char]0x4EAC)'); SELECT * FROM #t;")
    [void](Invoke-Sql $w 'CREATE OR ALTER PROCEDURE dbo.p_test @a int AS BEGIN DECLARE @x int = @a; WAITFOR DELAY ''00:00:00.050''; SELECT @x AS x; END')
    $k = $w.CreateCommand(); $k.CommandType = 'StoredProcedure'; $k.CommandText = 'dbo.p_test'; [void]$k.Parameters.AddWithValue('@a', 42); [void]$k.ExecuteScalar()
    $k = $w.CreateCommand(); $k.CommandText = 'SELECT @s AS s, @b AS b'; [void]$k.Parameters.AddWithValue('@s', "it's"); [void]$k.Parameters.AddWithValue('@b', [byte[]](1, 2, 0xF6, 0xFF, 0xFC, 0xFF)); [void]$k.ExecuteScalar()
    foreach ($n in 100, 126, 127, 128, 300, 40000, 200000) { [void](Invoke-Sql $w ("SELECT 1 AS n /* " + ('x' * $n) + " */")) }
    # The characters U+FFF6 and U+FFFC are stored as the bytes that also mark records in the file.
    [void](Invoke-Sql $w "SELECT N'$([char]0xFFF6)$([char]0xFFFC)$([char]0xFFF6)' AS marker")
    try { [void](Invoke-Sql $w 'SELECT 1/0') } catch { }
    try { [void](Open-Sql 'master' 'x' 'nobody' 'wrong') } catch { }
    1..1500 | ForEach-Object { [void](Invoke-Sql $w "SELECT $_ AS n, '$('y' * 200)' AS pad") }
    $w.Dispose()
    [void](Invoke-Sql $c "EXEC sp_trace_setstatus $id, 0; EXEC sp_trace_setstatus $id, 2;")
    $c.Dispose()
    "$file.trc"
}

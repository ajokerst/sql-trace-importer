# Records RPC calls with many parameter types. Dot-source after New-SampleTrace.ps1.
function New-RpcTrace($Name) {
    $file = "/var/opt/mssql/data/$Name"; $c = Open-Sql
    $id = (Invoke-Sql $c @"
DECLARE @id int, @size bigint = 50, @on bit = 1;
EXEC sp_trace_create @id OUTPUT, 0, N'$file', @size;
$((10, 11 | ForEach-Object { $e = $_; 1, 2, 3, 8, 10, 11, 12, 14, 26, 34, 35, 51 | ForEach-Object { "EXEC sp_trace_setevent @id, $e, $_, @on;" } }) -join "`n")
EXEC sp_trace_setstatus @id, 1; SELECT @id AS id;
"@).Rows[0].id
    $w = Open-Sql 'tempdb' 'rpc-test'
    [void](Invoke-Sql $w "IF TYPE_ID('dbo.IntList') IS NULL EXEC('CREATE TYPE dbo.IntList AS TABLE (n int, s nvarchar(20))')")
    [void](Invoke-Sql $w "CREATE OR ALTER PROCEDURE dbo.[p o] @i int, @o int OUTPUT, @t varchar(20) = 'd' OUTPUT AS BEGIN SELECT @o = @i, @t = 'done'; RETURN 3; END")
    $date = [datetime]'2026-01-02T03:04:05.678'
    $values = @(
        @('BigInt', 9007199254740993), @('BigInt', -5), @('Int', -42), @('SmallInt', -3), @('TinyInt', 200), @('Bit', $true), @('Bit', $false),
        @('Decimal', 12345.6789d), @('Decimal', -0.5d), @('Decimal', 7d), @('Money', 1234.5678d), @('Money', -1d), @('SmallMoney', 12.5d),
        @('Float', 0.1), @('Float', -1.5e300), @('Float', 3.0), @('Real', [single]1.25), @('Real', [single]0.1),
        @('Date', $date), @('DateTime', $date), @('DateTime2', $date.AddTicks(1234)), @('SmallDateTime', $date), @('Time', [timespan]'03:04:05.1234567'),
        @('DateTimeOffset', [datetimeoffset]'2026-01-02T03:04:05.678-05:00'),
        @('Char', 'ab '), @('VarChar', "it's"), @('VarChar', ''), @('NChar', "$([char]0x6771)a"), @('NVarChar', "$([char]0x6771)'x"), @('NVarChar', ''), @('Text', 'old'), @('NText', 'old n'),
        @('Binary', [byte[]](1, 2, 3)), @('VarBinary', [byte[]](0, 255)), @('VarBinary', [byte[]]@()), @('Image', [byte[]](9)),
        @('UniqueIdentifier', [guid]'01234567-89ab-cdef-0123-456789abcdef'), @('Xml', '<a b="1">t</a>'), @('Variant', 5), @('Variant', 'txt'),
        @('NVarChar', ('n' * 5000)), @('VarChar', ('v' * 9000)), @('NVarChar', ('m' * 9000)), @('VarBinary', [byte[]]::new(9000)))
    foreach ($v in $values) { $k = $w.CreateCommand(); $k.CommandText = 'SELECT 1 WHERE @p IS NOT NULL'; $p = $k.Parameters.Add('@p', [System.Data.SqlDbType]$v[0]); $p.Value = $v[1]
        if ($v[0] -in 'Text', 'NText', 'Image') { $k.CommandText = 'SELECT DATALENGTH(@p)' }; [void]$k.ExecuteScalar() }
    foreach ($t in 'BigInt', 'Int', 'Bit', 'Decimal', 'Money', 'Float', 'Date', 'DateTime', 'DateTime2', 'Time', 'DateTimeOffset', 'VarChar', 'NVarChar', 'Char', 'VarBinary', 'UniqueIdentifier', 'Xml', 'Variant') {
        $k = $w.CreateCommand(); $k.CommandText = 'SELECT 1 WHERE @p IS NULL'; $k.Parameters.Add('@p', [System.Data.SqlDbType]$t).Value = [DBNull]::Value; [void]$k.ExecuteScalar() }
    $k = $w.CreateCommand(); $k.CommandText = 'SELECT @a + @b'; [void]$k.Parameters.AddWithValue('@a', 1); [void]$k.Parameters.AddWithValue('@b', 2); [void]$k.ExecuteScalar()
    foreach ($t in $null, 'x''y') { $k = $w.CreateCommand(); $k.CommandType = 'StoredProcedure'; $k.CommandText = 'dbo.[p o]'; [void]$k.Parameters.AddWithValue('@i', 5)
        $o = $k.Parameters.Add('@o', 'Int'); $o.Direction = 'Output'; if ($t) { $q = $k.Parameters.Add('@t', 'VarChar', 20); $q.Direction = 'InputOutput'; $q.Value = $t }
        $z = $k.Parameters.Add('@r', 'Int'); $z.Direction = 'ReturnValue'; [void]$k.ExecuteNonQuery() }
    $k = $w.CreateCommand(); $k.CommandType = 'StoredProcedure'; $k.CommandText = 'sys.sp_who'; [void]$k.ExecuteNonQuery()
    $k = $w.CreateCommand(); $k.CommandText = 'SELECT * FROM sys.objects WHERE object_id = @id'; [void]$k.Parameters.Add('@id', 'Int'); $k.Prepare(); foreach ($n in 1, 2) { $k.Parameters[0].Value = $n; [void]$k.ExecuteScalar() }; $k.Dispose()
    $list = [System.Data.DataTable]::new(); [void]$list.Columns.Add('n', [int]); [void]$list.Columns.Add('s', [string]); [void]$list.Rows.Add(1, 'one'); [void]$list.Rows.Add(2, [DBNull]::Value)
    $k = $w.CreateCommand(); $k.CommandText = 'SELECT COUNT(*) FROM @l'; $p = $k.Parameters.AddWithValue('@l', $list); $p.SqlDbType = 'Structured'; $p.TypeName = 'dbo.IntList'; [void]$k.ExecuteScalar()
    $w.Dispose(); [void](Invoke-Sql $c "EXEC sp_trace_setstatus $id, 0; EXEC sp_trace_setstatus $id, 2;"); $c.Dispose()
    "$file.trc"
}

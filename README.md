# SQL Trace Importer

Loads SQL Server Profiler and SQL Trace files (`.trc`) into a SQL Server or Azure SQL table, or into a CSV file. It reads the file format itself, so the computer needs no SQL Server, no Profiler and no admin rights. That helps when all you have is a trace file, or when the target is Azure SQL Database, which cannot open `.trc` files.

![The window after importing a trace into a CSV file](docs/screenshots/window.png)

*The trace is the one from the tests.*

## Requirements

- Windows with Windows PowerShell 5.1 (part of Windows). The command line also works in PowerShell 7 on Windows and Linux; the window needs Windows.
- For Microsoft Entra sign-in: the Az.Accounts module (`Install-Module Az.Accounts -Scope CurrentUser`).
- For a database target: permission to create a table and insert rows. To replace a table: permission to drop it.

## Use the window

1. Download `Import-SqlTrace.ps1`.
2. Open PowerShell in its folder and run:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\Import-SqlTrace.ps1
   ```
3. Click **File...** and pick the first `.trc` file, or click **Folder...** to read every `.trc` file in a folder.
4. Choose where the events go:
   - **CSV file next to the trace**
   - **Database, Entra sign-in**: fill in **Server** (for example `myserver.database.windows.net`) and **Database**.
   - **Database, connection string**: paste an ADO.NET connection string, for example `Server=myserver;Database=mydb;Integrated Security=True;`
5. For a database, check the **Table** name. Tick **Replace the table if it exists** to start fresh. Otherwise the events are added to the table.
6. Click **Import** and wait for the last line in the log. The window does not respond while it works.

## Use the command line

```powershell
# CSV
.\Import-SqlTrace.ps1 -Path C:\Traces\app.trc

# Azure SQL with Entra sign-in
.\Import-SqlTrace.ps1 -Path C:\Traces\app.trc -Server myserver.database.windows.net -Database mydb -Table dbo.AppTrace

# Any SQL Server, replacing the table
.\Import-SqlTrace.ps1 -Path C:\Traces -ConnectionString 'Server=myserver;Database=mydb;Integrated Security=True;' -Table dbo.AppTrace -Recreate
```

| Parameter | Meaning |
|---|---|
| `-Path` | A `.trc` file or a folder |
| `-Server`, `-Database` | Target for Microsoft Entra sign-in |
| `-TenantId` | Entra tenant, if it is not your default one |
| `-ConnectionString` | Target for any other sign-in. A password typed here stays in your PowerShell history. |
| `-Table` | Target table. Default `dbo.TraceImport`. Put `[ ]` around names that contain dots. |
| `-Recreate` | Replace the table if it exists |
| `-CsvPath` | CSV file to write. Default: named after the trace, next to it, never replacing a file. A file given here is replaced. |
| `-Gui` | Open the window even though `-Path` is given |

## Which files are read

- **A file** brings in its rollover files (`app_1.trc`, `app_2.trc` ...) up to the first gap. The files say whether they continue a trace, so `app_old.trc` or a trace from another day is not mixed in.
- **A rollover file** (`app_3.trc`) starts there and continues with `app_4.trc`.
- **A folder** brings in every `.trc` file in it. The `SourceFile` column shows where each event came from.

## What you get

One row per event: `EventClass` (number), `EventClassName`, `SourceFile`, and every column the trace holds, with SQL Server's own names. `Duration` is in microseconds and `CPU` in milliseconds. Times are the server's local time.

Trace files can contain query text with personal data and passwords. Treat the table and the CSV the same way.

## Known limitations

- Checked with files from SQL Server 2022. Other versions use the same format as far as known, but have not been tested.
- All events are held in memory. As a rough guide, count on several times the size of the trace files, and split very large sets into folders. One file can be at most 2 GB.
- In RPC text, `float` and `real` values are written short (`0.1` instead of `0.1000000000000000055511151231257827021181583`), table-valued parameters appear as a comment, and plain `varchar` values are read as Windows-1252.
- Trace events from SQL Server's control records (start, stop, rollover) are left out.
- Signing in to Azure and loading into Azure SQL have not been tested.
- `.trc` files only. Extended Events files (`.xel`) are a different format.

## Tests

- `tests/Test-ImportSqlTrace.ps1` runs offline with a recorded trace.
- `tests/Test-WithSqlServer.ps1` records new traces on a real SQL Server, compares every value with `sys.fn_trace_gettable`, and tests loading. Use a throwaway server.

Both run on GitHub after every push.

## License

MIT. See `LICENSE`.

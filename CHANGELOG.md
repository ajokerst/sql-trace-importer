# Changelog

## 1.0.1 - 2026-12-24

- A damaged event no longer stops the import with an error. It is kept, its unreadable columns stay empty, and a warning names the event.

## 1.0.0 - 2026-12-23 - First public version

Checked against SQL Server's own reading of the same files. That turned up these problems, all fixed:

- Login, host, application, process ID and server name were empty on almost every event. SQL Server stores them once and then only marks them as repeated.
- RPC events, which is how most applications call SQL Server, had no `TextData`. The text is now built from the binary call, as SQL Server does.
- `PlanHandle` and `GroupID` were not read, and any column stored after them was lost.
- Several event names were wrong, for example `SQL:StmtStarting` was shown as "Audit Database Object Access". All events now have SQL Server's names, and so do all columns (`HostName`, `NestLevel`).
- Picking `app.trc` could also load unrelated files such as `app_old.trc`, or every file with a date in its name.
- The CSV showed `System.Byte[]` for binary values, dropped milliseconds and replaced an existing file.
- **Replace the table** dropped the old table before the load. A failed load now leaves it as it was.
- Table names are checked and quoted.
- Damaged and cut-off files are reported instead of ending silently.
- Loading into a table with other columns gives a clear message.

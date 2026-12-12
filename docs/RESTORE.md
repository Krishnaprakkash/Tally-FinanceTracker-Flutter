# Restoring from a backup

## Take backups

In the app, an admin taps **More → Export data** and saves both files somewhere off the phone (Drive, email to yourself, a laptop):

- `finance-backup-<date>.json`: the whole vault. This is the one a restore uses.
- `finance-transactions-<date>.csv`: transactions for a spreadsheet. It can't be restored from.

Take one regularly, and always before pushing a database migration. The files hold all the family's finances, so keep them private.

## What comes back

Vault, members and their roles, accounts, categories, transactions, budgets and recurring transactions, including deleted rows. Invite codes are not saved; make new ones.

Anything entered after the backup was taken is lost.

## Restore

Run these in PowerShell from the project folder. You need the database password in `%APPDATA%\postgresql\pgpass.conf` or `$env:PGPASSWORD`.

### 1. Prepare the database

**Same Supabase project** (data was damaged or deleted): nothing to prepare. You will add `-v wipe=1` below, which **deletes all current data** and replaces it with the backup, in one transaction. If the app still works, export once more first.

**New Supabase project** (the old one is gone):

1. Create it, and enable **Anonymous sign-ins** in the dashboard (see session 0.1 in `BUILD_PLAN.md`).
2. `supabase link --project-ref <new ref>`
3. `supabase db push --remote --yes`

Use the same version of the code that made the backup, or a newer one.

### 2. Dry run

```powershell
$psql = 'C:\Program Files\PostgreSQL\19\bin\psql.exe'
$url = (Get-Content .\supabase\.temp\pooler-url -Raw).Trim()
$file = 'C:\path\to\finance-backup-2026-12-11.json'

& $psql -X -w -d $url -v file="$file" -v wipe=1 -f supabase/restore/restore.sql
```

Leave out `-v wipe=1` for a new project.

This does the whole restore and then rolls it back. Check that there are no errors, that the row counts look right, and that it ends with `Dry run only`.

### 3. Restore for real

The same command with `-v commit=1`:

```powershell
& $psql -X -w -d $url -v file="$file" -v wipe=1 -v commit=1 -f supabase/restore/restore.sql
```

It ends with `Restored.` If anything fails, nothing is changed.

## Reconnect the phones

Each phone still holds its old copy of the data, so each one has to start fresh.

1. **New project only:** put the new URL and publishable key in `env.json`, build a new APK and send it round.
2. Get a re-link code for one admin. Replace `Asha` with the admin's name in the app:

   ```powershell
   & $psql -X -w -d $url -c "select display_name, private.issue_code(vault_id, 'relink', id) ->> 'code' as code from public.members where role = 'admin' and active and display_name = 'Asha'"
   ```

3. On that phone: Android **Settings → Apps → finance_tracker → Storage → Clear storage** (install the new APK first if there is one). Open the app, choose the re-link option and enter the code. It expires in 24 hours.
4. For everyone else, the admin creates a re-link code in **More → Members**, and they do step 3.

## For developers

`supabase/restore/_import.psql` lists every column it restores. A migration that adds a column must add it there; `supabase/tests/08_restore.test.sql` fails until the column counts match. That test restores a fixture vault inside a rolled-back transaction:

```powershell
.\supabase\tests\run_all.ps1 08*
```

A new column that is `NOT NULL` also needs a fallback in `_import.psql` (`coalesce`), or older backups will no longer restore.

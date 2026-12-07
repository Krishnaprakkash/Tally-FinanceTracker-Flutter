# Runs every *.test.sql in this folder against the linked hosted project.
# Each file wraps itself in BEGIN ... ROLLBACK, so nothing is left behind.
#
# The database password is never stored in the repo. Provide it one of two ways:
#   * a line in %APPDATA%\postgresql\pgpass.conf (host:port:database:user:password), or
#   * $env:PGPASSWORD for the current shell.
# Set $env:SUPABASE_DB_URL to override the connection string.
#
# Usage:  .\supabase\tests\run_all.ps1            all files
#         .\supabase\tests\run_all.ps1 02*        matching files only

param([string]$Filter = '*')

$psql = 'C:\Program Files\PostgreSQL\19\bin\psql.exe'
if (-not (Test-Path $psql)) {
    $found = Get-Command psql -ErrorAction SilentlyContinue
    if (-not $found) { Write-Host 'psql not found.' -ForegroundColor Red; exit 2 }
    $psql = $found.Source
}

$url = $env:SUPABASE_DB_URL
if (-not $url) {
    $poolerFile = Join-Path $PSScriptRoot '..\.temp\pooler-url'
    if (-not (Test-Path $poolerFile)) {
        Write-Host 'No connection string. Run "supabase link" or set $env:SUPABASE_DB_URL.' -ForegroundColor Red
        exit 2
    }
    $url = (Get-Content $poolerFile -Raw).Trim()
}
$env:PGCLIENTENCODING = 'UTF8'

$files = @(Get-ChildItem -Path $PSScriptRoot -Filter '*.test.sql' |
    Where-Object { $_.Name -like $Filter } | Sort-Object Name)
if ($files.Count -eq 0) { Write-Host 'No test files matched.' -ForegroundColor Red; exit 2 }

$failed = 0
foreach ($file in $files) {
    # -w: fail instead of prompting. pgTAP failures do not set psql's exit code,
    # so the TAP output is checked as well.
    $output = @(& $psql -X -q -t -A -w -v ON_ERROR_STOP=1 -d $url -f $file.FullName 2>&1 |
        ForEach-Object { "$_" })
    $code = $LASTEXITCODE
    $passed = @($output | Where-Object { $_ -match '^ok ' }).Count
    $bad = @($output | Where-Object { $_ -match '^not ok |^# Looks like' }).Count

    if ($code -eq 0 -and $bad -eq 0 -and $passed -gt 0) {
        Write-Host "PASS  $($file.Name)  ($passed tests)" -ForegroundColor Green
    } else {
        $failed++
        Write-Host "FAIL  $($file.Name)  (psql exit $code)" -ForegroundColor Red
        $output | Where-Object { $_ -notmatch '^ok ' } | ForEach-Object { Write-Host "      $_" }
    }
}

if ($failed -gt 0) { Write-Host "$failed of $($files.Count) file(s) failed." -ForegroundColor Red; exit 1 }
Write-Host "All $($files.Count) file(s) passed."

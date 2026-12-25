# swift build with the environment a new Windows shell has: maker/build.sh runs in MSYS2's.
param([string]$Package)
$env:Path = [Environment]::SystemDirectory + ';' + [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
$env:SDKROOT = [Environment]::GetEnvironmentVariable('SDKROOT', 'User'); if (-not $env:SDKROOT) { $env:SDKROOT = [Environment]::GetEnvironmentVariable('SDKROOT', 'Machine') }
Set-Location -LiteralPath $Package
& (Join-Path ([Environment]::SystemDirectory) 'cmd.exe') /c "swift build -c release 2>&1"
exit $LASTEXITCODE

<#
  publish.ps1 - publish DeskPilot to npm.

  Run it after `pnpm login` once (docs/SUBMIT.md explains). It refuses to run
  without an auth token, publishes, and prints what landed on the registry.

    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\publish.ps1
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\publish.ps1 -DryRun
#>
[CmdletBinding()]
param(
  [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

$here = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$deps = if ($env:DSH_RUNTIME_DEPS) { $env:DSH_RUNTIME_DEPS } else { Join-Path $env:USERPROFILE '.dsh\dsh-runtimes\dsh-primary-runtime\dependencies' }
$node = Join-Path $deps 'node\bin\node.exe'
$pnpm = Join-Path $deps 'pnpm\bin\pnpm.mjs'

if (-not (Test-Path $node)) { throw "node not found at $node (set DSH_RUNTIME_DEPS)" }
if (-not (Test-Path $pnpm)) { throw "pnpm not found at $pnpm (set DSH_RUNTIME_DEPS)" }

$pkg = Get-Content (Join-Path $here 'package.json') -Raw -Encoding UTF8 | ConvertFrom-Json
"package : $($pkg.name)@$($pkg.version)"

$npmrc = Join-Path $env:USERPROFILE '.npmrc'
$hasToken = (Test-Path $npmrc) -and ((Get-Content $npmrc -Raw) -match '_authToken')
if (-not $hasToken) {
  "auth    : MISSING"
  "          run this first, then approve in the browser:"
  "          `"$node`" `"$pnpm`" login --registry https://registry.npmjs.org/"
  exit 1
}
"auth    : token present in ~/.npmrc"

if ($DryRun) {
  "mode    : dry run, nothing published"
  & $node $pnpm publish --access public --no-git-checks --dry-run 2>&1 | Select-Object -Last 15
  exit 0
}

"publishing ..."
& $node $pnpm publish --access public --no-git-checks --registry https://registry.npmjs.org/ 2>&1 | Select-Object -Last 20

Start-Sleep -Seconds 3
try {
  $meta = Invoke-RestMethod "https://registry.npmjs.org/$($pkg.name)/$($pkg.version)" -TimeoutSec 20
  "registry: $($pkg.name)@$($meta.version) is live"
  "url     : https://www.npmjs.com/package/$($pkg.name)"
} catch {
  "registry: not readable yet, check https://www.npmjs.com/package/$($pkg.name)"
}
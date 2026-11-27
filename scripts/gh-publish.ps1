# Push this plugin to GitHub using a personal access token (classic, repo + workflow).
# The token is read from tools\gh-token.txt and is never echoed.
$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)   # ...\plugins\deskpilot -> workspace
$repoDir = Split-Path -Parent $PSScriptRoot
$tokenFile = Join-Path $root 'tools\gh-token.txt'
$git = Join-Path $root 'tools\portable\git\cmd\git.exe'
$repoName = 'dsh-deskpilot'
$owner = 'zh666524'

if (-not (Test-Path $tokenFile)) { throw "token file missing: $tokenFile" }
$token = (Get-Content $tokenFile -Raw).Trim()
if ($token.Length -lt 20) { throw "token file looks empty or too short" }
if (-not (Test-Path $git)) { throw "portable git missing: $git" }

Write-Host "[1/3] checking token..." -ForegroundColor Cyan
$headers = @{ Authorization = "token $token"; Accept = 'application/vnd.github+json'; 'User-Agent' = 'dsh-deskpilot' }
$who = Invoke-RestMethod 'https://api.github.com/user' -Headers $headers -TimeoutSec 25
Write-Host "      logged in as $($who.login)"

Write-Host "[2/3] ensuring repository..." -ForegroundColor Cyan
$full = "$owner/$repoName"
$exists = $false
try { Invoke-RestMethod "https://api.github.com/repos/$full" -Headers $headers -TimeoutSec 25 | Out-Null; $exists = $true } catch { }
if (-not $exists) {
  $body = @{
    name        = $repoName
    description = 'Desktop control for DeepSeek Harness: read the Windows UI tree, click controls, type Chinese where paste is blocked'
    private     = $false
    has_issues  = $true
  } | ConvertTo-Json
  $created = Invoke-RestMethod "https://api.github.com/user/repos" -Method Post -Headers $headers -ContentType 'application/json' -Body $body -TimeoutSec 30
  Write-Host "      created $($created.full_name)"
} else { Write-Host "      already exists" }

Write-Host "[3/3] pushing..." -ForegroundColor Cyan
$b64 = [Convert]::ToBase64String([System.Text.Encoding]::ASCII.GetBytes("x-access-token:$token"))
Push-Location $repoDir
try {
  & $git remote remove origin 2>$null
  & $git remote add origin "https://github.com/$full.git"
  $ok = $false
  for ($i = 1; $i -le 8; $i++) {
    $out = & $git -c http.extraheader="AUTHORIZATION: basic $b64" push -u origin main 2>&1
    if ($LASTEXITCODE -eq 0) { $ok = $true; break }
    Write-Host "      attempt $i failed, retrying in 10s" -ForegroundColor Yellow
    Start-Sleep -Seconds 10
  }
  if (-not $ok) { throw "push failed after 8 attempts: $($out -join ' ')" }
} finally { Pop-Location }

Write-Host ""
Write-Host "Done: https://github.com/$full" -ForegroundColor Green
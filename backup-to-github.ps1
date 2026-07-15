param(
  [string]$RepoName = "ai-software-company-workbench"
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $root

$tempRoot = Join-Path $root "temp"
New-Item -ItemType Directory -Force -Path $tempRoot | Out-Null
$env:TEMP = $tempRoot
$env:TMP = $tempRoot

function Find-Gh {
  $cmd = Get-Command gh -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  $defaultPath = "C:\Program Files\GitHub CLI\gh.exe"
  if (Test-Path $defaultPath) { return $defaultPath }
  throw "GitHub CLI was not found. Run the GitHub CLI installer first."
}

function Run-Git($args) {
  & git @args
  if ($LASTEXITCODE -ne 0) {
    throw "git command failed: git $($args -join ' ')"
  }
}

$gh = Find-Gh
& $gh auth status | Out-Null
if ($LASTEXITCODE -ne 0) {
  Write-Host "GitHub is not logged in." -ForegroundColor Yellow
  Write-Host "Run LoginGitHub.bat first, finish browser authorization, then run this backup again."
  exit 1
}

$status = git status --short
if ($status) {
  Run-Git @("add", ".")
  $message = "Backup " + (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
  Run-Git @("commit", "-m", $message)
} else {
  Write-Host "No local source changes to commit."
}

$remote = git remote get-url origin 2>$null
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($remote)) {
  Write-Host "No GitHub remote found. Creating private repo: $RepoName"
  & $gh repo create $RepoName --private --source $root --remote origin --push
  if ($LASTEXITCODE -ne 0) {
    throw "Failed to create and push GitHub repo."
  }
} else {
  Write-Host "Pushing to existing remote: $remote"
  Run-Git @("push", "-u", "origin", "main")
}

Write-Host "GitHub backup finished." -ForegroundColor Green
git remote -v

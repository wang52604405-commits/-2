param(
  [switch]$DryRun
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$packageDir = Join-Path $root "agent-packages"
$resultRoot = Join-Path $root "agent-results"
$workspaceRoot = Join-Path $root "project-workspaces"
$backupRoot = Join-Path $root "workspace-backups"
$tempRoot = Join-Path $root "temp"

New-Item -ItemType Directory -Force -Path $packageDir, $resultRoot, $workspaceRoot, $backupRoot, $tempRoot | Out-Null
$env:TEMP = $tempRoot
$env:TMP = $tempRoot

function Write-Title($text) {
  Write-Host ""
  Write-Host "==== $text ====" -ForegroundColor Cyan
}

function Get-LatestPackage {
  $candidates = @()
  foreach ($dir in @($packageDir, $root)) {
    if (Test-Path $dir) {
      $candidates += Get-ChildItem -LiteralPath $dir -Filter "codex-agent-task*.json" -File -ErrorAction SilentlyContinue
    }
  }
  $candidates | Sort-Object LastWriteTime -Descending | Select-Object -First 1
}

function Safe-Name($name) {
  $safe = ([string]$name -replace '[\\/:*?"<>|]', "_").Trim()
  if ([string]::IsNullOrWhiteSpace($safe)) { return "software-project" }
  return $safe
}

function Read-Package($path) {
  $raw = Get-Content -Raw -Encoding UTF8 -LiteralPath $path
  $pkg = $raw | ConvertFrom-Json
  if ((-not $pkg.project) -or (-not $pkg.agents)) {
    throw "Bad task package: missing project or agents."
  }
  return $pkg
}

function Backup-Workspace($workspace, $runId, $safeProjectName) {
  if (-not (Test-Path -LiteralPath $workspace)) {
    return "No backup: workspace did not exist before this run."
  }
  $items = Get-ChildItem -LiteralPath $workspace -Force -ErrorAction SilentlyContinue
  if (-not $items) {
    return "No backup: workspace was empty before this run."
  }
  $backupFile = Join-Path $backupRoot ($runId + "-" + $safeProjectName + "-workspace.zip")
  Compress-Archive -LiteralPath (Join-Path $workspace "*") -DestinationPath $backupFile -Force
  return $backupFile
}

function Join-Lines($items) {
  return ($items -join [Environment]::NewLine)
}

function Build-AgentPrompt($pkg, $agent, $previousOutputs) {
  $projectJson = $pkg.project | ConvertTo-Json -Depth 12
  $gates = Join-Lines ($pkg.gates | ForEach-Object { "- " + $_ })
  if ($previousOutputs.Count -gt 0) {
    $previous = Join-Lines ($previousOutputs | ForEach-Object { "[" + $_.Role + "] " + $_.Path })
  } else {
    $previous = "None yet."
  }

  $lines = @(
    "You are a real Codex agent, not a label in the web page.",
    "",
    "Role: " + $agent.role,
    "Mode: " + $agent.mode,
    "",
    "Task:",
    $agent.prompt,
    "",
    "Project data:",
    $projectJson,
    "",
    "Delivery gates:",
    $gates,
    "",
    "Previous agent output files:",
    $previous,
    "",
    "Rules:",
    "1. Work only on this project.",
    "2. Final answer must say what you completed, what you found, and the next step.",
    "3. If you are the review agent, explicitly say PASS, NEEDS_FIX, or FAIL.",
    "4. If you edit code, edit only inside the project workspace, not this workbench."
  )
  return (Join-Lines $lines)
}

Write-Title "AI Software Company Agent Runner"

$codexCmd = Get-Command codex -ErrorAction SilentlyContinue
if (-not $codexCmd) {
  Write-Host "Codex command was not found. Install/login Codex first." -ForegroundColor Red
  exit 1
}

$codexVersion = (& codex --version) 2>$null
if ($LASTEXITCODE -ne 0) {
  Write-Host "Codex exists, but it did not respond to --version. Please open Codex and check login first." -ForegroundColor Red
  exit 1
}

$packageFile = Get-LatestPackage
if (-not $packageFile) {
  Write-Host "No task package found." -ForegroundColor Yellow
  Write-Host "Open index.html and click the task package button first."
  Write-Host "Put codex-agent-task-*.json in this D-drive workbench or in agent-packages."
  exit 1
}

$pkg = Read-Package $packageFile.FullName
$safeProjectName = Safe-Name $pkg.project.name
$workspace = [string]$pkg.project.workspacePath
if ([string]::IsNullOrWhiteSpace($workspace)) {
  $workspace = Join-Path $workspaceRoot $safeProjectName
}
New-Item -ItemType Directory -Force -Path $workspace | Out-Null

$runId = Get-Date -Format "yyyyMMdd-HHmmss"
$resultDir = Join-Path $resultRoot "$runId-$safeProjectName"
New-Item -ItemType Directory -Force -Path $resultDir | Out-Null

Copy-Item -LiteralPath $packageFile.FullName -Destination (Join-Path $resultDir "task-package.json") -Force

$backupInfo = "DryRun: no workspace backup was created."
if (-not $DryRun) {
  $backupInfo = Backup-Workspace $workspace $runId $safeProjectName
}

Write-Host ("Task package: " + $packageFile.FullName)
Write-Host ("Project workspace: " + $workspace)
Write-Host ("Result folder: " + $resultDir)
Write-Host ("Codex: " + $codexVersion)
Write-Host ("Backup: " + $backupInfo)
Write-Host ("Temp folder: " + $tempRoot)
if ($DryRun) {
  Write-Host "DryRun: prompts will be generated without calling Codex." -ForegroundColor Yellow
}

$previousOutputs = @()
$summary = @()

foreach ($agent in $pkg.agents) {
  Write-Title $agent.role
  $agentName = Safe-Name $agent.role
  $promptFile = Join-Path $resultDir ($agentName + "-prompt.txt")
  $outputFile = Join-Path $resultDir ($agentName + "-output.md")
  $prompt = Build-AgentPrompt $pkg $agent $previousOutputs
  Set-Content -LiteralPath $promptFile -Value $prompt -Encoding UTF8

  if ($DryRun) {
    Set-Content -LiteralPath $outputFile -Value ("DryRun only. Prompt file: " + $promptFile) -Encoding UTF8
    $exitCode = 0
  } else {
    $sandbox = "read-only"
    if (($agent.mode -eq "can-edit") -or ($agent.mode -eq "verify")) {
      $sandbox = "workspace-write"
    }
    $prompt | codex --ask-for-approval never exec -C $workspace --skip-git-repo-check --sandbox $sandbox --output-last-message $outputFile -
    $exitCode = $LASTEXITCODE
  }

  $previousOutputs += [pscustomobject]@{
    Role = [string]$agent.role
    Path = $outputFile
    ExitCode = $exitCode
  }
  $summary += (($agent.role) + ": ExitCode=" + $exitCode + "; Output=" + $outputFile)

  if ($exitCode -ne 0) {
    Write-Host (($agent.role) + " failed. Later agents will still receive existing outputs.") -ForegroundColor Yellow
  } else {
    Write-Host (($agent.role) + " completed.")
  }
}

$summaryFile = Join-Path $resultDir "manager-summary.txt"
$summaryLines = @(
  "AI Software Company Agent Run Summary",
  ("Time: {0}" -f (Get-Date)),
  ("Project: {0}" -f $pkg.project.name),
  ("Project workspace: {0}" -f $workspace),
  ("Result folder: {0}" -f $resultDir),
  ("Codex: {0}" -f $codexVersion),
  ("Backup: {0}" -f $backupInfo),
  ("Temp folder: {0}" -f $tempRoot),
  "",
  (Join-Lines $summary),
  "",
  "Owner checklist:",
  "1. Read the review agent output first.",
  "2. Look for PASS, NEEDS_FIX, or FAIL.",
  "3. If it is not PASS, fix the listed issues before delivery."
)
Set-Content -LiteralPath $summaryFile -Value (Join-Lines $summaryLines) -Encoding UTF8

Write-Title "Done"
Write-Host ("Summary: " + $summaryFile) -ForegroundColor Green
Write-Host "Read the review agent output before delivery."

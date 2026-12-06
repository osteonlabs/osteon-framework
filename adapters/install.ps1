<#
.SYNOPSIS
Install OSTEON for Antigravity, Codex, or generic AGENTS.md-compatible agents on Windows.

.EXAMPLE
irm https://raw.githubusercontent.com/osteonlabs/osteon-framework/main/adapters/install.ps1 | iex

.EXAMPLE
.\adapters\install.ps1 -Target codex -LocalRepo .
#>
[CmdletBinding()]
param(
    [ValidateSet("antigravity", "codex", "agents")]
    [string]$Target = "antigravity",

    [string]$Dir = "",

    [string]$Ref = "main",

    [string]$LocalRepo = "",

    [switch]$Uninstall
)

$ErrorActionPreference = "Stop"
$RepoUrl = "https://github.com/osteonlabs/osteon-framework"

if ([string]::IsNullOrWhiteSpace($Dir)) {
    if ($Target -eq "antigravity") {
        $Dir = Join-Path $env:USERPROFILE ".gemini\config\plugins\osteon"
    } elseif ($Target -eq "codex") {
        $Dir = Join-Path $env:USERPROFILE ".codex"
    } else {
        $Dir = Join-Path $env:USERPROFILE ".agents\osteon"
    }
}

$OsteonSkills = @(
    "bone-adr", "bone-contract", "bone-curator", "bone-git", "bone-init",
    "bone-onboard", "bone-review", "bone-standup", "osteon-capture", "osteon-framework",
    "osteon-ossification-delivery-teaching", "osteon-ossification-plan-implementor",
    "osteon-ossification-plan-starter", "osteon-ossification-planner-project-daily",
    "osteon-single-session-ossification"
)

if ($Uninstall) {
    if ($Target -eq "codex") {
        $skillsManifest = Join-Path $Dir "osteon\.installed-skills"
        $skillsToRemove = if (Test-Path $skillsManifest) {
            Get-Content $skillsManifest | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
        } else {
            $OsteonSkills
        }
        foreach ($s in $skillsToRemove) {
            $sp = Join-Path $Dir "skills\$($s.Trim())"
            if (Test-Path $sp) { Remove-Item -Recurse -Force $sp }
        }
        $oh = Join-Path $Dir "osteon"
        if (Test-Path $oh) { Remove-Item -Recurse -Force $oh }
        $agentsMd = Join-Path $Dir "AGENTS.md"
        if (Test-Path $agentsMd) {
            $raw = Get-Content -Raw $agentsMd
            $cleaned = [regex]::Replace($raw, "(?s)\r?\n?<!-- OSTEON-ADAPTER:START -->.*?<!-- OSTEON-ADAPTER:END -->\r?\n?", "`n").Trim()
            if ([string]::IsNullOrWhiteSpace($cleaned)) {
                Remove-Item -Force $agentsMd
            } else {
                [System.IO.File]::WriteAllText($agentsMd, $cleaned + "`n", [System.Text.UTF8Encoding]::new($false))
            }
        }
        Write-Host "Removed OSTEON (codex) from $Dir (preserved existing Codex files)"
    } elseif (Test-Path $Dir) {
        Remove-Item -Recurse -Force $Dir
        Write-Host "Removed OSTEON ($Target) from $Dir"
    } else {
        Write-Host "Nothing installed at $Dir"
    }
    exit 0
}

function Find-PosixShell {
    $candidates = @(
        "C:\Program Files\Git\bin\sh.exe",
        "C:\Program Files (x86)\Git\bin\sh.exe"
    )
    $gitCmd = Get-Command git -ErrorAction SilentlyContinue
    if ($gitCmd) {
        $gitDir = Split-Path (Split-Path $gitCmd.Source -Parent) -Parent
        $candidates = @((Join-Path $gitDir "bin\sh.exe"), (Join-Path $gitDir "usr\bin\sh.exe")) + $candidates
    }
    foreach ($c in $candidates) {
        if ($c -and (Test-Path $c)) { return $c }
    }
    throw "Git for Windows POSIX shell (sh.exe) not found. Install Git for Windows first."
}

$shExe = Find-PosixShell
$gitExe = Get-Command git -ErrorAction SilentlyContinue
if (-not $gitExe) { throw "git is required on PATH." }

$tempDir = $null
try {
    if ([string]::IsNullOrWhiteSpace($LocalRepo)) {
        $tempDir = Join-Path $env:TEMP ("osteon-install-" + [Guid]::NewGuid().ToString("N"))
        Write-Host "Downloading osteon-framework ($Ref)..."
        & git clone --depth 1 --branch $Ref $RepoUrl $tempDir | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Failed to clone $RepoUrl (ref: $Ref)" }
        $srcRepo = $tempDir
    } else {
        $srcRepo = (Resolve-Path $LocalRepo).Path
    }

    $buildSh = Join-Path $srcRepo "adapters\build.sh"
    if (-not (Test-Path $buildSh)) {
        throw "adapters\build.sh not found in $srcRepo"
    }

    $parentDir = Split-Path $Dir -Parent
    if (-not (Test-Path $parentDir)) {
        New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
    }

    # Normalize paths with forward slashes for POSIX sh.
    $buildShPosix = $buildSh -replace '\\', '/'
    $dirPosix = $Dir -replace '\\', '/'

    # Normalize CRLF -> LF on adapters/build.sh in TEMP so we never dirty $srcRepo.
    $runDir = Join-Path $env:TEMP ("osteon-build-sh-" + [Guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $runDir -Force | Out-Null
    try {
        $shContent = (Get-Content -Raw $buildSh) -replace "`r`n", "`n"
        $buildCopy = Join-Path $runDir "build.sh"
        [System.IO.File]::WriteAllText($buildCopy, $shContent, [System.Text.UTF8Encoding]::new($false))
        $env:OSTEON_REPO_ROOT = $srcRepo -replace '\\', '/'
        try {
            & $shExe ($buildCopy -replace '\\', '/') --target $Target --out $dirPosix --plugin-root $dirPosix
            if ($LASTEXITCODE -ne 0) { throw "adapters/build.sh failed with exit code $LASTEXITCODE" }
        } finally {
            Remove-Item Env:OSTEON_REPO_ROOT -ErrorAction SilentlyContinue
        }
    } finally {
        Remove-Item -Recurse -Force $runDir -ErrorAction SilentlyContinue
    }

    if ($Target -eq "codex") {
        $boneInitPosix = (Join-Path $Dir "osteon\scaffold\bone-init.sh") -replace '\\', '/'
    } else {
        $boneInitPosix = (Join-Path $Dir "scaffold\bone-init.sh") -replace '\\', '/'
    }
    & $shExe $boneInitPosix --lint-templates | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "bone-init template lint failed after install" }

    Write-Host ""
    Write-Host "Installed OSTEON ($Target) to: $Dir"
    if ($Target -eq "antigravity") {
        Write-Host "Antigravity discovers the plugin automatically on next turn/session."
        Write-Host 'To scaffold a BONE, ask Antigravity: "Use bone-init to create a BONE for <project> with prefix <pfx> in <dir>"'
    } elseif ($Target -eq "codex") {
        Write-Host "Codex discovers the 15 skills in $Dir\skills and adapter rules in $Dir\AGENTS.md."
        Write-Host 'To scaffold a BONE, ask Codex: "Use bone-init to create a BONE for <project> with prefix <pfx> in <dir>"'
    }
} finally {
    if ($tempDir -and (Test-Path $tempDir)) {
        Remove-Item -Recurse -Force $tempDir -ErrorAction SilentlyContinue
    }
}

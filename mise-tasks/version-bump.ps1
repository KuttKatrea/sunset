#MISE description="Bump version (YYYY.M.N), commit, create local git tag, and optionally push"
#MISE interactive=true
#MISE shell="powershell -NoProfile -ExecutionPolicy Bypass -File"

$ErrorActionPreference = "Stop"

function Invoke-Checked {
    param([Parameter(Mandatory)][scriptblock]$Command, [string]$ErrorMessage)
    & $Command
    if ($LASTEXITCODE -ne 0) {
        throw $ErrorMessage
    }
}

$ErrorActionPreference = "Continue"
$repoRoot = (git -C $PSScriptRoot rev-parse --show-toplevel 2>$null)
$rootExit = $LASTEXITCODE
$ErrorActionPreference = "Stop"
if ($rootExit -ne 0 -or [string]::IsNullOrWhiteSpace($repoRoot)) {
    throw "Script must be located inside a git repository."
}
$repoRoot = $repoRoot.Trim()

Push-Location $repoRoot
try {
    $ErrorActionPreference = "Continue"
    $branch = (git symbolic-ref --short HEAD 2>$null)
    $branchExit = $LASTEXITCODE
    $ErrorActionPreference = "Stop"
    if ($branchExit -ne 0 -or [string]::IsNullOrWhiteSpace($branch)) {
        throw "Cannot bump version in detached HEAD state."
    }
    $branch = $branch.Trim()

    $dirty = git status --porcelain
    if ($LASTEXITCODE -ne 0) { throw "Failed to check git status." }
    if ($dirty) {
        throw "Working tree is not clean. Commit or stash changes before bumping version."
    }

    $cargoTomlPath = Join-Path $repoRoot "Cargo.toml"
    $cargoTomlRaw = [System.IO.File]::ReadAllText($cargoTomlPath)
    $nl = if ($cargoTomlRaw.Contains("`r`n")) { "`r`n" } else { "`n" }

    $lines = $cargoTomlRaw -split "\r?\n", -1
    $inPackage = $false
    $versionLineIndex = -1
    $currentVersion = $null
    for ($i = 0; $i -lt $lines.Length; $i++) {
        $trimmed = $lines[$i].Trim()
        if ($trimmed -match '^\[(.+)\]$') {
            $inPackage = ($matches[1].Trim() -eq 'package')
            continue
        }
        if ($inPackage -and $lines[$i] -match '^(\s*version\s*=\s*)"([^"]+)"(.*)$') {
            $versionLineIndex = $i
            $currentVersion = $matches[2]
            break
        }
    }
    if ($versionLineIndex -lt 0) {
        throw "Could not find [package] version in Cargo.toml."
    }

    $now = Get-Date
    $year = $now.Year
    $month = $now.Month
    $prefix = "$year.$month."
    $maxRelease = 0

    if ($currentVersion -match "^$([regex]::Escape($prefix))(\d+)$") {
        $n = [int]$matches[1]
        if ($n -gt $maxRelease) { $maxRelease = $n }
    }

    $existingTags = git tag -l "v$prefix*"
    if ($LASTEXITCODE -ne 0) { throw "Failed to list git tags." }
    foreach ($t in $existingTags) {
        if ($t.Trim() -match "^v$([regex]::Escape($prefix))(\d+)$") {
            $n = [int]$matches[1]
            if ($n -gt $maxRelease) { $maxRelease = $n }
        }
    }

    $newVersion = "$prefix$($maxRelease + 1)"
    $tagName = "v$newVersion"

    $ErrorActionPreference = "Continue"
    git rev-parse -q --verify "refs/tags/$tagName" *> $null
    $tagExists = ($LASTEXITCODE -eq 0)
    $ErrorActionPreference = "Stop"
    if ($tagExists) {
        throw "Git tag '$tagName' already exists."
    }

    Write-Host "Bumping version: $currentVersion -> $newVersion"
    $lines[$versionLineIndex] = $lines[$versionLineIndex] -replace '^(\s*version\s*=\s*)"([^"]+)"', "`$1`"$newVersion`""
    $utf8NoBom = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText($cargoTomlPath, ($lines -join $nl), $utf8NoBom)

    Invoke-Checked { cargo update --workspace --offline } "Failed to update Cargo.lock."
    Invoke-Checked { git add Cargo.toml Cargo.lock } "Failed to stage Cargo.toml and Cargo.lock."
    Invoke-Checked { git commit -m "Version bump to $newVersion" } "Failed to commit version bump."
    Invoke-Checked { git tag $tagName } "Failed to create git tag '$tagName'."

    Write-Host "Committed version $newVersion on '$branch' and created local tag '$tagName'."

    $ErrorActionPreference = "Continue"
    $remote = (git config --get "branch.$branch.remote" 2>$null)
    $remoteExit = $LASTEXITCODE
    $ErrorActionPreference = "Stop"
    if ($remoteExit -ne 0 -or [string]::IsNullOrWhiteSpace($remote)) {
        $remotes = @(git remote)
        if ($remotes -contains "origin") {
            $remote = "origin"
        } elseif ($remotes.Count -gt 0) {
            $remote = $remotes[0]
        } else {
            $remote = $null
        }
    } else {
        $remote = $remote.Trim()
    }

    if (-not $remote) {
        Write-Host "No git remote configured; skipping push."
        exit 0
    }

    $answer = Read-Host "Push branch '$branch' and tag '$tagName' to '$remote'? [y/N]"
    if ($answer -match '^(y|yes)$') {
        Invoke-Checked { git push $remote $branch "refs/tags/$tagName" } "Failed to push branch and tag to '$remote'."
        Write-Host "Pushed '$branch' and '$tagName' to '$remote'."
    } else {
        Write-Host "Skipped push. Local commit and tag '$tagName' kept."
    }
} finally {
    Pop-Location
}

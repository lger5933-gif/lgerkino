<#
.SYNOPSIS
    Sync the latest GitHub Actions unsigned IPA from lger5933-gif/lgerkino to the public
    SideStore release repo (lger5933-gif/lgerkino-releases) using local GitHub CLI (gh).
.EXAMPLE
    .\scripts\publish-sidestore-release.ps1
    .\scripts\publish-sidestore-release.ps1 -RunId 47636027059 -Notes "V1.0.0 正式版"
#>
param(
    [string]$RunId = "",
    [string]$Notes = "",
    [string]$ReleasesRepo = "lger5933-gif/lgerkino-releases"
)

$ErrorActionPreference = "Stop"

$gh = if (Get-Command gh -ErrorAction SilentlyContinue) { "gh" } else { "C:\Program Files\GitHub CLI\gh.exe" }
if (-not (Test-Path $gh) -and $gh -ne "gh") {
    throw "GitHub CLI (gh) not found. Please install gh and run 'gh auth login'."
}

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$tmpDir = Join-Path $env:TEMP ("lgerkino-sidestore-" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null

try {
    if (-not $RunId) {
        $runInfo = & $gh run list --branch main --status success --limit 1 --json databaseId,number,displayTitle | ConvertFrom-Json
        if (-not $runInfo -or $runInfo.Count -eq 0) {
            throw "No successful main-branch GitHub Actions run found."
        }
        $RunId = "$($runInfo[0].databaseId)"
        $runNum = "$($runInfo[0].number)"
        if (-not $Notes) {
            $Notes = "$($runInfo[0].displayTitle) (CI Run #$runNum)"
        }
    } else {
        $runInfo = & $gh run view $RunId --json number,displayTitle | ConvertFrom-Json
        $runNum = "$($runInfo.number)"
        if (-not $Notes) {
            $Notes = "$($runInfo.displayTitle) (CI Run #$runNum)"
        }
    }

    $artifactDir = Join-Path $tmpDir "artifact"
    New-Item -ItemType Directory -Force -Path $artifactDir | Out-Null
    Write-Host "Downloading artifact from Run $RunId (run #$runNum)..." -ForegroundColor Cyan
    & $gh run download $RunId -n "Lgerkino-unsigned-ipa-run-$runNum" -D $artifactDir

    $ipaSrc = Join-Path $artifactDir "Lgerkino-unsigned.ipa"
    if (-not (Test-Path $ipaSrc)) {
        throw "Lgerkino-unsigned.ipa not found inside downloaded artifact."
    }

    $metaJson = python -c "import zipfile, plistlib, json, sys; zf=zipfile.ZipFile(sys.argv[1]); n=[x for x in zf.namelist() if x.startswith('Payload/') and x.endswith('.app/Info.plist')][0]; p=plistlib.loads(zf.read(n)); print(json.dumps({'version': p.get('CFBundleShortVersionString','1.0.0'), 'build': p.get('CFBundleVersion','1')}))" "$ipaSrc"
    $meta = $metaJson | ConvertFrom-Json
    $tag = "v$($meta.version)-b$($meta.build)"
    $assetName = "Lgerkino-$tag.ipa"
    $assetPath = Join-Path $tmpDir $assetName
    $shaPath = "$assetPath.sha256"

    Copy-Item $ipaSrc $assetPath -Force
    $hash = (Get-FileHash $assetPath -Algorithm SHA256).Hash.ToLower()
    "$hash  $assetName" | Set-Content -Path $shaPath -Encoding ASCII

    Write-Host "Publishing GitHub Release $tag to $ReleasesRepo..." -ForegroundColor Cyan
    $prevErrPref = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    & $gh release view $tag --repo $ReleasesRepo 2>$null | Out-Null
    $releaseExists = ($LASTEXITCODE -eq 0)
    $ErrorActionPreference = $prevErrPref
    if ($releaseExists) {
        & $gh release upload $tag $assetPath $shaPath --repo $ReleasesRepo --clobber
    } else {
        & $gh release create $tag $assetPath $shaPath --repo $ReleasesRepo --title "Lgerkino v$($meta.version) (Build $($meta.build))" --notes $Notes
    }
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to publish GitHub Release $tag (exit code $LASTEXITCODE)."
    }

    $cloneDir = Join-Path $tmpDir "releases-repo"
    $ErrorActionPreference = "Continue"
    & $gh repo clone $ReleasesRepo $cloneDir
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to clone $ReleasesRepo (exit code $LASTEXITCODE)."
    }
    $ErrorActionPreference = $prevErrPref

    Copy-Item (Join-Path $repoRoot "ios\Lgerkino\Resources\Assets.xcassets\AppIcon.appiconset\AppIcon-Default.png") (Join-Path $cloneDir "icon.png") -Force

    $downloadUrl = "https://gh-proxy.com/https://github.com/$ReleasesRepo/releases/download/$tag/$assetName"
    $iconUrl = "https://fastly.jsdelivr.net/gh/$ReleasesRepo@main/icon.png"

    python (Join-Path $repoRoot "scripts\update_sidestore_source.py") `
        --ipa $assetPath `
        --download-url $downloadUrl `
        --icon-url $iconUrl `
        --website "https://github.com/$ReleasesRepo" `
        --existing (Join-Path $cloneDir "apps.json") `
        --output (Join-Path $cloneDir "apps.json") `
        --release-notes $Notes
    if ($LASTEXITCODE -ne 0) {
        throw "update_sidestore_source.py failed (exit code $LASTEXITCODE)."
    }

    Push-Location $cloneDir
    try {
        $ErrorActionPreference = "Continue"
        git config user.name (git -C $repoRoot config user.name)
        git config user.email (git -C $repoRoot config user.email)
        git add icon.png apps.json
        git diff --cached --quiet
        if ($LASTEXITCODE -ne 0) {
            git commit -m "chore: publish Lgerkino $tag SideStore source"
            if ($LASTEXITCODE -ne 0) { throw "git commit failed." }
            git push origin main
            if ($LASTEXITCODE -ne 0) { throw "git push failed." }
        }
        $ErrorActionPreference = $prevErrPref
    } finally {
        Pop-Location
    }

    Write-Host ""
    Write-Host "Published $tag successfully!" -ForegroundColor Green
    Write-Host "SideStore Source URL: https://gh-proxy.com/https://raw.githubusercontent.com/$ReleasesRepo/main/apps.json" -ForegroundColor Yellow
} finally {
    if (Test-Path $tmpDir) {
        Remove-Item -Recurse -Force $tmpDir
    }
}

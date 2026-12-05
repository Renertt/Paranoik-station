[CmdletBinding()]
param(
    [switch]$SkipPull,
    [switch]$SkipResources,
    [ValidateSet("Release", "Debug")]
    [string]$Configuration = "Release"
)

$ErrorActionPreference = "Stop"
$stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

function Show-Error {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message,
        [string]$Hint = ""
    )

    $fullText = if ($Hint) { "$Message`n`nHint: $Hint" } else { $Message }
    Write-Host "`n[ERROR] $fullText" -ForegroundColor Red

    # Show an error dialog if the environment supports WPF (don't crash in headless/console environments)
    try {
        if ([System.Threading.Thread]::CurrentThread.ApartmentState -eq 'STA') {
            Add-Type -AssemblyName PresentationFramework -ErrorAction Stop
            [System.Windows.MessageBox]::Show($fullText, "Build Error", "OK", "Error") | Out-Null
        }
    }
    catch {
        # Ignore GUI dialog errors; the text has already been printed to the console
    }

    exit 1
}

function Test-CommandExists {
    param([string]$Name)
    return [bool](Get-Command $Name -ErrorAction SilentlyContinue)
}

# Change to the repository root relative to the script location
$repoPath = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not (Test-Path -LiteralPath $repoPath)) {
    Show-Error "Failed to determine the repository directory path."
}

Push-Location -LiteralPath $repoPath
try {
    Write-Host "====================================================" -ForegroundColor Cyan
    Write-Host " Project Update and Build (.NET 10 / $Configuration)" -ForegroundColor Cyan
    Write-Host "====================================================" -ForegroundColor Cyan

    # 1. Environment check
    Write-Host "`n[1/4] Checking environment..." -ForegroundColor Yellow

    if (-not (Test-CommandExists "git")) {
        Show-Error "Git was not found on the system." "Install Git or run start.bat."
    }

    if (-not (Test-CommandExists "dotnet")) {
        Show-Error ".NET CLI (dotnet) was not found on the system." "Install the .NET 10 SDK and restart your terminal or PC."
    }

    $installedSdks = & dotnet --list-sdks 2>$null
    if ($LASTEXITCODE -ne 0 -or -not ($installedSdks | Where-Object { $_ -match '^10\.0\.' })) {
        $foundList = if ($installedSdks) { ($installedSdks -join "; ") } else { "no SDKs found" }
        Show-Error "No installed .NET 10 SDK found (10.0.x branch)." "Install the .NET 10 SDK. Found: $foundList"
    }
    Write-Host "  OK: Git and .NET 10 SDK found." -ForegroundColor Green

    # 2. Update repository and submodules
    Write-Host "`n[2/4] Updating repository and submodules..." -ForegroundColor Yellow
    if ($SkipPull) {
        Write-Host "  Skipped (-SkipPull)." -ForegroundColor DarkGray
    }
    else {
        # Warn about uncommitted changes so pull doesn't fail unexpectedly
        $dirtyStatus = & git status --porcelain 2>$null
        if ($LASTEXITCODE -eq 0 -and $dirtyStatus) {
            Write-Host "  [Warning] There are local changes in the working directory. If git pull fails, commit or stash them (git stash)." -ForegroundColor DarkYellow
        }

        & git pull --ff-only
        if ($LASTEXITCODE -ne 0) {
            Show-Error "Failed to run git pull." "Check your network connection, access rights, or conflicting local changes."
        }

        & git submodule update --init --recursive
        if ($LASTEXITCODE -ne 0) {
            Show-Error "Failed to update Git submodules." "Check access to the submodule repositories and run 'git submodule sync --recursive'."
        }
        Write-Host "  OK: Repository and submodules are up to date." -ForegroundColor Green
    }

    # 3. Generate resources via Python
    Write-Host "`n[3/4] Generating resources..." -ForegroundColor Yellow
    $scriptFile = Join-Path $repoPath "RUN_THIS.py"
    if ($SkipResources) {
        Write-Host "  Skipped (-SkipResources)." -ForegroundColor DarkGray
    }
    elseif (Test-Path -LiteralPath $scriptFile) {
        $pythonRunner = $null
        $pythonArgs = @()

        if (Test-CommandExists "py") {
            $pythonRunner = "py"
            $pythonArgs = @("-3", $scriptFile)
        }
        elseif (Test-CommandExists "python") {
            $pythonRunner = "python"
            $pythonArgs = @($scriptFile)
        }
        elseif (Test-CommandExists "python3") {
            $pythonRunner = "python3"
            $pythonArgs = @($scriptFile)
        }
        else {
            Show-Error "Python was not found on the system." "Install Python 3 and make sure it is added to PATH (or the py launcher is available)."
        }

        & $pythonRunner @pythonArgs
        if ($LASTEXITCODE -ne 0) {
            Show-Error "The resource generation script RUN_THIS.py failed (exit code $LASTEXITCODE)." "Check the Python logs above and the installed dependencies."
        }
        Write-Host "  OK: Resources generated." -ForegroundColor Green
    }
    else {
        Write-Host "  [Warning] RUN_THIS.py not found, step skipped." -ForegroundColor DarkYellow
    }

    # 4. Build the .NET 10 project
    Write-Host "`n[4/4] Building the project (.NET 10, $Configuration configuration)..." -ForegroundColor Yellow
    & dotnet build --configuration $Configuration
    if ($LASTEXITCODE -ne 0) {
        Show-Error "dotnet build compilation error (exit code $LASTEXITCODE)." "Review the error messages above. Make sure all game projects are migrated to net10.0."
    }

    $stopwatch.Stop()
    $elapsed = "{0:mm\:ss}" -f $stopwatch.Elapsed

    Write-Host "`n====================================================" -ForegroundColor Green
    Write-Host " SUCCESS! Build completed in $elapsed." -ForegroundColor Green
    Write-Host " Client: bin\Content.Client\Content.Client.exe" -ForegroundColor Cyan
    Write-Host "====================================================" -ForegroundColor Green
}
finally {
    Pop-Location
}

Read-Host "`nPress Enter to close this window..."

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

    $fullText = if ($Hint) { "$Message`n`nПодсказка: $Hint" } else { $Message }
    Write-Host "`n[ОШИБКА] $fullText" -ForegroundColor Red

    # Показываем окно ошибки, если среда поддерживает WPF (не падаем в headless/консольном окружении)
    try {
        if ([System.Threading.Thread]::CurrentThread.ApartmentState -eq 'STA') {
            Add-Type -AssemblyName PresentationFramework -ErrorAction Stop
            [System.Windows.MessageBox]::Show($fullText, "Ошибка сборки", "OK", "Error") | Out-Null
        }
    }
    catch {
        # Игнорируем ошибку GUI-диалога, текст уже выведен в консоль
    }

    exit 1
}

function Test-CommandExists {
    param([string]$Name)
    return [bool](Get-Command $Name -ErrorAction SilentlyContinue)
}

# Переходим в корень репозитория относительно расположения скрипта
$repoPath = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not (Test-Path -LiteralPath $repoPath)) {
    Show-Error "Не удалось определить путь к каталогу репозитория."
}

Push-Location -LiteralPath $repoPath
try {
    Write-Host "====================================================" -ForegroundColor Cyan
    Write-Host " Обновление и сборка проекта (.NET 10 / $Configuration)" -ForegroundColor Cyan
    Write-Host "====================================================" -ForegroundColor Cyan

    # 1. Проверка окружения
    Write-Host "`n[1/4] Проверка окружения..." -ForegroundColor Yellow

    if (-not (Test-CommandExists "git")) {
        Show-Error "Git не найден в системе." "Установите Git или запустите start.bat."
    }

    if (-not (Test-CommandExists "dotnet")) {
        Show-Error ".NET CLI (dotnet) не найден в системе." "Установите .NET 10 SDK и перезапустите терминал или ПК."
    }

    $installedSdks = & dotnet --list-sdks 2>$null
    if ($LASTEXITCODE -ne 0 -or -not ($installedSdks | Where-Object { $_ -match '^10\.0\.' })) {
        $foundList = if ($installedSdks) { ($installedSdks -join "; ") } else { "SDK не найдены" }
        Show-Error "Не найден установленный .NET 10 SDK (ветка 10.0.x)." "Установите .NET 10 SDK. Найдено: $foundList"
    }
    Write-Host "  OK: Git и .NET 10 SDK найдены." -ForegroundColor Green

    # 2. Обновление репозитория и сабмодулей
    Write-Host "`n[2/4] Обновление репозитория и сабмодулей..." -ForegroundColor Yellow
    if ($SkipPull) {
        Write-Host "  Пропущено (-SkipPull)." -ForegroundColor DarkGray
    }
    else {
        # Предупреждаем о несохранённых изменениях, чтобы pull не сорвался неожиданно
        $dirtyStatus = & git status --porcelain 2>$null
        if ($LASTEXITCODE -eq 0 -and $dirtyStatus) {
            Write-Host "  [Внимание] В рабочей директории есть локальные изменения. Если git pull не удастся, закоммитьте или сохраните их (git stash)." -ForegroundColor DarkYellow
        }

        & git pull --ff-only
        if ($LASTEXITCODE -ne 0) {
            Show-Error "Не удалось выполнить git pull." "Проверьте подключение к сети, права доступа или наличие конфликтующих локальных изменений."
        }

        & git submodule update --init --recursive
        if ($LASTEXITCODE -ne 0) {
            Show-Error "Не удалось обновить Git-сабмодули." "Проверьте доступ к репозиториям сабмодулей и выполните 'git submodule sync --recursive'."
        }
        Write-Host "  OK: Репозиторий и сабмодули актуальны." -ForegroundColor Green
    }

    # 3. Генерация ресурсов через Python
    Write-Host "`n[3/4] Генерация ресурсов..." -ForegroundColor Yellow
    $scriptFile = Join-Path $repoPath "RUN_THIS.py"
    if ($SkipResources) {
        Write-Host "  Пропущено (-SkipResources)." -ForegroundColor DarkGray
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
            Show-Error "Python не найден в системе." "Установите Python 3 и убедитесь, что он добавлен в PATH (или доступен лаунчер py)."
        }

        & $pythonRunner @pythonArgs
        if ($LASTEXITCODE -ne 0) {
            Show-Error "Скрипт генерации ресурсов RUN_THIS.py завершился с ошибкой (код $LASTEXITCODE)." "Проверьте логи Python выше и установленные зависимости."
        }
        Write-Host "  OK: Ресурсы сгенерированы." -ForegroundColor Green
    }
    else {
        Write-Host "  [Внимание] RUN_THIS.py не найден, шаг пропущен." -ForegroundColor DarkYellow
    }

    # 4. Сборка проекта на .NET 10
    Write-Host "`n[4/4] Сборка проекта (.NET 10, конфигурация $Configuration)..." -ForegroundColor Yellow
    & dotnet build --configuration $Configuration
    if ($LASTEXITCODE -ne 0) {
        Show-Error "Ошибка компиляции dotnet build (код $LASTEXITCODE)." "Изучите сообщения об ошибках выше. Убедитесь, что все проекты игры мигрированы на net10.0."
    }

    $stopwatch.Stop()
    $elapsed = "{0:mm\:ss}" -f $stopwatch.Elapsed

    Write-Host "`n====================================================" -ForegroundColor Green
    Write-Host " УСПЕХ! Сборка завершена за $elapsed." -ForegroundColor Green
    Write-Host " Клиент: bin\Content.Client\Content.Client.exe" -ForegroundColor Cyan
    Write-Host "====================================================" -ForegroundColor Green
}
finally {
    Pop-Location
}

Read-Host "`nНажмите Enter, чтобы закрыть окно..."

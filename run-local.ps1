$ErrorActionPreference = 'Stop'

$projectRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$clientDir = Join-Path $projectRoot 'client'
$serverDir = Join-Path $projectRoot 'server'
$pythonDir = Join-Path $projectRoot 'python'

$frontendUrl = 'http://127.0.0.1:8080'
$backendHealthUrl = 'http://127.0.0.1:5000/api/health'
$pythonHealthUrl = 'http://127.0.0.1:8000/health'

function Write-Step {
    param([string]$Message)
    Write-Host "[exam-flow] $Message" -ForegroundColor Cyan
}

function Test-Health {
    param(
        [string]$Url,
        [int]$TimeoutSeconds = 3
    )

    try {
        $response = Invoke-WebRequest -UseBasicParsing $Url -TimeoutSec $TimeoutSeconds
        return $response.StatusCode -ge 200 -and $response.StatusCode -lt 300
    } catch {
        return $false
    }
}

function Get-ListenerPid {
    param([int]$Port)

    $connection = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue |
        Select-Object -First 1

    if ($connection) {
        return $connection.OwningProcess
    }

    return $null
}

function Stop-KnownPortOwner {
    param(
        [int]$Port,
        [string]$ExpectedProcessPattern
    )

    $listenerPid = Get-ListenerPid -Port $Port
    if (-not $listenerPid) {
        return
    }

    $process = Get-CimInstance Win32_Process -Filter "ProcessId = $listenerPid" -ErrorAction SilentlyContinue
    if (-not $process) {
        return
    }

    $commandLine = $process.CommandLine
    if ($commandLine -and $commandLine -match $ExpectedProcessPattern) {
        Write-Step "Stopping stale process on port $Port (PID $listenerPid)"
        Stop-Process -Id $listenerPid -Force
        Start-Sleep -Seconds 2
        return
    }

    throw "Port $Port is already in use by PID $listenerPid and it does not look like an Exam Flow process."
}

function Start-BackgroundProcess {
    param(
        [string]$Name,
        [string]$WorkingDirectory,
        [string]$FilePath,
        [string[]]$Arguments,
        [string]$HealthUrl,
        [int]$Port,
        [string]$ExpectedProcessPattern,
        [int]$StartupSeconds = 45
    )

    if (Test-Health -Url $HealthUrl) {
        Write-Step "$Name is already running"
        return
    }

    Stop-KnownPortOwner -Port $Port -ExpectedProcessPattern $ExpectedProcessPattern

    $stdout = Join-Path $WorkingDirectory "$Name-local.log"
    $stderr = Join-Path $WorkingDirectory "$Name-local.err.log"

    if (Test-Path $stdout) { Remove-Item -Force $stdout }
    if (Test-Path $stderr) { Remove-Item -Force $stderr }

    Write-Step "Starting $Name"
    $process = Start-Process -FilePath $FilePath `
        -ArgumentList $Arguments `
        -WorkingDirectory $WorkingDirectory `
        -RedirectStandardOutput $stdout `
        -RedirectStandardError $stderr `
        -PassThru

    $deadline = (Get-Date).AddSeconds($StartupSeconds)
    while ((Get-Date) -lt $deadline) {
        if (Test-Health -Url $HealthUrl) {
            Write-Step "$Name is ready"
            return
        }

        if ($process.HasExited) {
            $stderrText = if (Test-Path $stderr) { Get-Content $stderr -Raw } else { '' }
            $stdoutText = if (Test-Path $stdout) { Get-Content $stdout -Raw } else { '' }
            throw "$Name exited before becoming healthy.`nSTDOUT:`n$stdoutText`nSTDERR:`n$stderrText"
        }

        Start-Sleep -Seconds 2
    }

    throw "$Name did not become healthy within $StartupSeconds seconds."
}

Write-Step 'Launching local stack'

Start-BackgroundProcess `
    -Name 'python' `
    -WorkingDirectory $pythonDir `
    -FilePath (Join-Path $pythonDir '.venv\Scripts\python.exe') `
    -Arguments @('-m', 'uvicorn', 'proctoring_server:app', '--host', '127.0.0.1', '--port', '8000') `
    -HealthUrl $pythonHealthUrl `
    -Port 8000 `
    -ExpectedProcessPattern 'proctoring_server:app'

Start-BackgroundProcess `
    -Name 'server' `
    -WorkingDirectory $serverDir `
    -FilePath 'npm.cmd' `
    -Arguments @('start') `
    -HealthUrl $backendHealthUrl `
    -Port 5000 `
    -ExpectedProcessPattern 'server\.js'

Start-BackgroundProcess `
    -Name 'client' `
    -WorkingDirectory $clientDir `
    -FilePath 'npm.cmd' `
    -Arguments @('run', 'dev', '--', '--host', '127.0.0.1') `
    -HealthUrl $frontendUrl `
    -Port 8080 `
    -ExpectedProcessPattern 'vite'

Write-Step 'Opening browser'
Start-Process $frontendUrl

Write-Host ''
Write-Host 'Exam Flow is running locally:' -ForegroundColor Green
Write-Host "Frontend: $frontendUrl"
Write-Host "Backend:  $backendHealthUrl"
Write-Host "Python:   $pythonHealthUrl"

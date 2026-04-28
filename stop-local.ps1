$ErrorActionPreference = 'SilentlyContinue'

$patterns = @(
    'proctoring_server:app',
    'server\.js',
    'vite'
)

foreach ($pattern in $patterns) {
    $processes = Get-CimInstance Win32_Process | Where-Object {
        $_.CommandLine -and
        $_.CommandLine -match 'exam-flow-app-main' -and
        $_.CommandLine -match $pattern
    }

    foreach ($process in $processes) {
        try {
            Stop-Process -Id $process.ProcessId -Force
            Write-Host "[exam-flow] Stopped PID $($process.ProcessId)" -ForegroundColor Yellow
        } catch {
        }
    }
}

Write-Host '[exam-flow] Local services stopped' -ForegroundColor Green

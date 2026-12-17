param([switch]$OversizedOnly, [switch]$PlatformFixturesOnly, [switch]$RaceFixtures, [switch]$TargetedClosure, [switch]$IsolatedWriter)
$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath (Split-Path -Parent $PSScriptRoot)
if ($TargetedClosure -and ($OversizedOnly -or $PlatformFixturesOnly -or $RaceFixtures)) {
    throw 'Run TargetedClosure on its own.'
}
if ($IsolatedWriter -and $RaceFixtures) { throw 'The delegated grant fixture is separate from the self-only signed writer.' }

$node = Get-Command node.exe -ErrorAction SilentlyContinue
if ($node) {
    $nodePath = $node.Source
} else {
    $nodePath = Join-Path $env:ProgramFiles 'nodejs\node.exe'
    if (-not (Test-Path -LiteralPath $nodePath)) { throw 'Node.js is required.' }
}

$publicKey = $env:KAN7_ISOLATED_PUBLIC_KEY
if (-not $publicKey) {
    $publicKey = Read-Host 'Isolated project publishable API key' -AsSecureString
    try {
        $keyCredential = [pscredential]::new('Publishable key', $publicKey)
        $publishable = $keyCredential.GetNetworkCredential().Password
    } finally {
        $publicKey.Dispose()
        $keyCredential = $null
    }
} else {
    $publishable = $publicKey
}
if ($publishable -notmatch '^sb_publishable_[A-Za-z0-9_-]+$') {
    throw 'Use the isolated project publishable API key.'
}

$testName = if ($TargetedClosure) { 'prescription-targeted-hosted.mjs' } else { 'prescription-integration.mjs' }
$test = Join-Path $PSScriptRoot $testName
$start = [System.Diagnostics.ProcessStartInfo]::new()
$start.FileName = $nodePath
$start.Arguments = '"' + $test + '" --isolated-kan7'
if ($IsolatedWriter) {
    $start.Arguments += ' --isolated-writer'
    if (-not $TargetedClosure) { $start.Arguments += ' --phase1' }
}
if ($OversizedOnly) { $start.Arguments += ' --oversized-only' }
if ($PlatformFixturesOnly) { $start.Arguments += ' --platform-fixtures-only' }
if ($RaceFixtures) { $start.Arguments += ' --race-fixtures' }
$start.WorkingDirectory = (Get-Location).Path
$start.UseShellExecute = $false
$start.RedirectStandardOutput = -not $TargetedClosure
$start.RedirectStandardError = -not $TargetedClosure
$start.EnvironmentVariables['KAN7_ISOLATED_PUBLIC_KEY'] = $publishable
$publishable = $null

$variables = @{
    KAN7_OWNER_EMAIL = 'First synthetic user email'
    KAN7_OWNER_PASSWORD = 'First synthetic user password'
    KAN7_OTHER_EMAIL = 'Second synthetic user email'
    KAN7_OTHER_PASSWORD = 'Second synthetic user password'
}
$process = $null
try {
    $inputNames = @('KAN7_OWNER_EMAIL','KAN7_OWNER_PASSWORD')
    if (-not ($OversizedOnly -or $TargetedClosure)) { $inputNames += @('KAN7_OTHER_EMAIL','KAN7_OTHER_PASSWORD') }
    foreach ($name in $inputNames) {
        $inputValue = Read-Host $variables[$name] -AsSecureString
        try {
            if ($inputValue.Length -eq 0) { throw "$($variables[$name]) is required." }
            $credential = [pscredential]::new($name, $inputValue)
            $start.EnvironmentVariables[$name] = $credential.GetNetworkCredential().Password
        } finally {
            $inputValue.Dispose()
            $credential = $null
        }
    }
    $process = [System.Diagnostics.Process]::Start($start)
} finally {
    foreach ($name in $variables.Keys) {
        $start.EnvironmentVariables.Remove($name)
    }
    $start.EnvironmentVariables.Remove('KAN7_ISOLATED_PUBLIC_KEY')
}

if ($TargetedClosure) {
    try {
        $process.WaitForExit()
        exit $process.ExitCode
    } finally {
        if (-not $process.HasExited) { $process.Kill() }
        $process.Dispose()
    }
}

try {
    $stdoutTask = $process.StandardOutput.ReadToEndAsync()
    $stderrTask = $process.StandardError.ReadToEndAsync()
    $process.WaitForExit()
    $stdout = $stdoutTask.GetAwaiter().GetResult()
    $stderr = $stderrTask.GetAwaiter().GetResult()
    $exitCode = $process.ExitCode
} finally {
    $process.Dispose()
}

Write-Host $stdout.TrimEnd()
if ($stderr) { Write-Host $stderr.TrimEnd() }
$reportLine = $stdout -split '\r?\n' | Where-Object { $_.StartsWith('HTML report: ') } | Select-Object -Last 1
if ($reportLine) {
    Invoke-Item -LiteralPath $reportLine.Substring('HTML report: '.Length)
}
exit $exitCode

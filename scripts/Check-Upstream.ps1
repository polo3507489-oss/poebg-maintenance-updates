param([string]$Package = "$PSScriptRoot/../release-input/assets/PoeBG-maintenance.zip",
      [switch]$RequireMatch)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
function Read-CoreVersion([string]$Path) {
    $zip = [IO.Compression.ZipFile]::OpenRead($Path)
    $temp = [IO.Path]::GetTempFileName()
    try {
        $members = @($zip.Entries | Where-Object FullName -eq 'PoeBG.exe')
        if ($members.Count -ne 1 -or ($members[0].Length -lt 1024 -or $members[0].Length -gt 64MB)) { throw 'Invalid core archive' }
        [IO.Compression.ZipFileExtensions]::ExtractToFile($members[0],$temp,$true)
        $version = [Diagnostics.FileVersionInfo]::GetVersionInfo($temp).FileVersion
        if ($version -notmatch '^[0-9]+(\.[0-9]+){3}$') {throw 'Invalid file version'}
        return [version]$version
    } finally { $zip.Dispose(); [IO.File]::Delete($temp) }
}
function Read-Upstream {
    $raw = (Invoke-WebRequest 'https://poebg.cc/eric/api.php?cmd=GetVerInfo&param=AppInfo' -TimeoutSec 30 -MaximumRedirection 0 -UserAgent 'PoeBG-Maintenance-Notice/1.0').Content
    if ($raw -is [byte[]]) { $raw = [Text.Encoding]::UTF8.GetString($raw) }
    $value = $raw.Trim().Trim('"').Split('@')[0]
    if ($value -notmatch '^[0-9]+(\.[0-9]+){3}$') {throw 'Unexpected upstream announcement'}
    return [version]$value
}
function Confirm-Mirrors([version]$Expected) {
    $urls = @('https://poebg.cc/dl/PBUpdate.zip','https://raw.githubusercontent.com/hsien70/hsien70.github.io/refs/heads/master/PBUpdate.zip')
    $client = [Net.Http.HttpClient]::new()
    $client.MaxResponseContentBufferSize = 64MB
    $client.Timeout = [TimeSpan]::FromSeconds(60)
    $temp = [IO.Path]::GetTempFileName()
    try {
        $hashes = foreach ($url in $urls) {
            [IO.File]::WriteAllBytes($temp,$client.GetByteArrayAsync($url).GetAwaiter().GetResult())
            if ((Read-CoreVersion $temp) -ne $Expected) { throw 'Announcement and mirror version disagree' }
            (Get-FileHash $temp -Algorithm SHA256).Hash
        }
        if ($hashes[0] -ne $hashes[1]) { throw 'Mirror hashes disagree' }
        return $hashes[0]
    } finally { $client.Dispose(); [IO.File]::Delete($temp) }
}
$upstream = Read-Upstream
$core = Read-CoreVersion (Resolve-Path -LiteralPath $Package).Path
$match = $core -eq $upstream
$state = if ($match) {'版本相符，仍須驗證簽章'} elseif ($core -lt $upstream) {'等待相容版本，保留現有發行版'} else {'原版版本落後，停止發布'}
$summary = "原版 $upstream · 待發布套件核心 $core · $state"
Write-Host $summary
if ($env:GITHUB_STEP_SUMMARY) { Add-Content $env:GITHUB_STEP_SUMMARY "## $summary" }
if ($env:GITHUB_OUTPUT) { Add-Content $env:GITHUB_OUTPUT ("matched="+$match.ToString().ToLowerInvariant()) }
if (!$match -and $RequireMatch) {throw 'Release blocked: version mismatch'}
if (!$match -or $RequireMatch) {
    $digest = Confirm-Mirrors $upstream
    Write-Host "Both upstream archives match SHA256 $digest"
    if ($env:GITHUB_STEP_SUMMARY) { Add-Content $env:GITHUB_STEP_SUMMARY "兩個來源的 ZIP 一致。SHA256 $digest" }
}

<# : batch portion
@echo off
title Practice environment setup
rem Practice environment setup (Windows). Run this file in CMD or PowerShell.
rem This batch part only starts PowerShell; the PowerShell code below does the work.
setlocal
set "PRACTICE_SETUP_FILE=%~f0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "& ([ScriptBlock]::Create([IO.File]::ReadAllText($env:PRACTICE_SETUP_FILE, [Text.Encoding]::UTF8)))"
echo.
pause
exit /b
#>

# ============================================================================
#  실습 환경 설정
#  - 항목마다 확인하고, 없으면 설정한다. 이미 설정된 항목은 건드리지 않는다.
#  - 중간에 실패해도 멈추지 않고 끝까지 진행한 뒤 완료/실패 목록을 보여준다.
# ============================================================================
$ErrorActionPreference = 'Continue'
$Proxy     = '168.219.61.252:8080'
$ProxyUrl  = "http://$Proxy"        # git / pip / npm 설정용 (npm 은 http:// 가 있어야 인식)
$PythonMin = [version]'3.10'
$NodeMin   = [version]'22.15.0'     # NODE_OPTIONS=--use-system-ca 를 지원하는 최소 버전
$Results   = New-Object System.Collections.ArrayList

# --- 공통 함수 ---------------------------------------------------------------
function Step([string]$Name, [scriptblock]$Action) {
    # 한 항목을 실행하고 결과를 기록한다. 실패(throw)해도 다음 항목으로 넘어간다.
    Write-Host (' [{0,2}] {1}' -f ($Results.Count + 1), $Name)
    try {
        $detail = & $Action
        [void]$Results.Add([pscustomobject]@{ Name = $Name; Ok = $true; Detail = "$detail" })
    } catch {
        [void]$Results.Add([pscustomobject]@{ Name = $Name; Ok = $false; Detail = $_.Exception.Message })
    }
}

function Invoke-Native([string]$Exe, [string[]]$Arguments) {
    # 프로그램을 실행해 표준 출력(Out)과 오류 출력(Err)을 나눠 돌려준다.
    $cmd = Get-Command -Name $Exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $cmd) { return [pscustomobject]@{ Ok = $false; Out = ''; Err = "$Exe 명령을 찾을 수 없음" } }
    $all = @(& $cmd.Source @Arguments 2>&1)
    $ok = ($LASTEXITCODE -eq 0)
    $out = ($all | Where-Object { $_ -isnot [Management.Automation.ErrorRecord] } | ForEach-Object { "$_" }) -join "`n"
    $err = ($all | Where-Object { $_ -is [Management.Automation.ErrorRecord] } | ForEach-Object { "$_" }) -join "`n"
    return [pscustomobject]@{ Ok = $ok; Out = $out.Trim(); Err = $err.Trim() }
}

function Get-Version([string]$Exe) {
    $run = Invoke-Native $Exe @('--version')
    if ($run.Ok -and $run.Out -match '(\d+\.\d+(\.\d+)?)') { return [version]$Matches[1] }
    return $null
}

function Compare-Proxy([string]$Value) {
    # 'empty' = 설정 없음, 'same' = 실습용 프록시와 같음, 'other' = 다른 값
    if ([string]::IsNullOrWhiteSpace($Value) -or $Value -in @('null', 'undefined')) { return 'empty' }
    if (($Value.Trim() -replace '^\w+://', '').TrimEnd('/') -eq $Proxy) { return 'same' }
    return 'other'
}

function Update-SessionPath {
    # 방금 설치한 프로그램을 이 창에서도 찾을 수 있도록 PATH 를 다시 읽는다.
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    if ($machine) { $env:Path = $machine + ';' + [Environment]::GetEnvironmentVariable('Path', 'User') }
}

function Install-Program([string]$Exe, [string]$WingetId, [version]$MinVersion, [string]$Url) {
    $version = Get-Version $Exe
    if ($version -and $version -ge $MinVersion) { return "이미 설치됨 ($version)" }
    if (Get-Command -Name 'winget' -ErrorAction SilentlyContinue) {
        $wingetArgs = @('install', '--id', $WingetId, '--exact', '--source', 'winget', '--accept-source-agreements', '--accept-package-agreements')
        Start-Process -FilePath 'winget' -ArgumentList $wingetArgs -NoNewWindow -Wait
        Update-SessionPath
        $version = Get-Version $Exe
        if ($version -and $version -ge $MinVersion) { return "설치함 ($version)" }
    }
    if ($version) { throw "버전이 낮음 ($version, $MinVersion 이상 필요) -> $Url 에서 설치" }
    throw "설치되어 있지 않음 -> $Url 에서 설치"
}

# --- 항목별 설정 -------------------------------------------------------------
function Set-ProxyEnv([string]$Name) {
    $current = [Environment]::GetEnvironmentVariable($Name, 'User')
    if (-not $current) { $current = [Environment]::GetEnvironmentVariable($Name, 'Machine') }
    switch (Compare-Proxy $current) {
        'same'  { return "이미 설정됨 ($current)" }
        'other' { throw "다른 값($current)이 이미 있어 그대로 둠 -> 바꾸려면: setx $Name `"$Proxy`"" }
    }
    [Environment]::SetEnvironmentVariable($Name, $Proxy, 'User')   # setx 와 같은 위치에 저장
    return "설정함 ($Proxy)"
}

function Set-GitProxy {
    if (-not (Get-Version 'git')) { throw 'Git 이 없어 설정할 수 없음' }
    $current = (Invoke-Native 'git' @('config', '--global', '--get', 'http.proxy')).Out
    switch (Compare-Proxy $current) {
        'same'  { return "이미 설정됨 ($current)" }
        'other' { throw "다른 값($current)이 이미 있어 그대로 둠 -> 바꾸려면: git config --global http.proxy $ProxyUrl" }
    }
    $run = Invoke-Native 'git' @('config', '--global', 'http.proxy', $ProxyUrl)
    if (-not $run.Ok) { throw $run.Err }
    return "설정함 ($ProxyUrl)"
}

function Set-PipProxy {
    if (-not (Get-Version 'python')) { throw 'Python 이 없어 설정할 수 없음' }
    $current = (Invoke-Native 'python' @('-m', 'pip', 'config', 'get', 'global.proxy')).Out
    switch (Compare-Proxy $current) {
        'same'  { return "이미 설정됨 ($current)" }
        'other' { throw "다른 값($current)이 이미 있어 그대로 둠 -> 바꾸려면: python -m pip config set global.proxy $ProxyUrl" }
    }
    $run = Invoke-Native 'python' @('-m', 'pip', 'config', 'set', 'global.proxy', $ProxyUrl)
    if (-not $run.Ok) { throw $run.Err }
    return "설정함 ($ProxyUrl)"
}

function Set-NodeOptions {
    $node = Get-Version 'node'
    if ($node -and $node -lt $NodeMin) { throw "Node.js $node 는 --use-system-ca 를 지원하지 않음 ($NodeMin 이상 필요)" }
    $current = [Environment]::GetEnvironmentVariable('NODE_OPTIONS', 'User')
    if (-not $current) { $current = [Environment]::GetEnvironmentVariable('NODE_OPTIONS', 'Machine') }
    if ($current -match '(^|\s)--use-system-ca(\s|$)') { $env:NODE_OPTIONS = $current; return "이미 설정됨 ($current)" }
    $new = ("$current --use-system-ca").Trim()   # 기존 값이 있으면 지우지 않고 뒤에 붙인다
    [Environment]::SetEnvironmentVariable('NODE_OPTIONS', $new, 'User')
    $env:NODE_OPTIONS = $new
    return "설정함 ($new)"
}

function Set-NpmProxy {
    if (-not (Get-Version 'npm')) { throw 'npm 이 없어 설정할 수 없음 (Node.js 먼저 설치)' }
    $changed = @()
    $kept = @()
    foreach ($key in @('proxy', 'https-proxy')) {
        $current = (Invoke-Native 'npm' @('config', 'get', $key)).Out
        $state = Compare-Proxy $current
        if ($state -eq 'other') { $kept += "$key=$current"; continue }
        if ($state -eq 'same' -and $current -match '^https?://') { continue }
        $run = Invoke-Native 'npm' @('config', 'set', $key, $ProxyUrl)
        if (-not $run.Ok) { throw $run.Err }
        $changed += $key
    }
    if ($kept) { throw "다른 값이 이미 있어 그대로 둠 ($($kept -join ', ')) -> 바꾸려면: npm config set proxy $ProxyUrl / npm config set https-proxy $ProxyUrl" }
    if ($changed) { return "설정함 ($($changed -join ', ') = $ProxyUrl)" }
    return "이미 설정됨 ($ProxyUrl)"
}

function Install-Codex {
    $version = Get-Version 'codex'
    if ($version) { return "이미 설치됨 ($version)" }
    $npm = Get-Command -Name 'npm' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $npm) { throw 'npm 이 없어 설치할 수 없음 (Node.js 먼저 설치)' }
    Start-Process -FilePath $npm.Source -ArgumentList @('install', '-g', '@openai/codex') -NoNewWindow -Wait
    Update-SessionPath
    $version = Get-Version 'codex'
    if ($version) { return "설치함 ($version)" }
    throw '설치 실패 -> 새 창에서 npm install -g @openai/codex 를 실행해 오류를 확인'
}

function Set-ExecutionPolicyForUser {
    # PowerShell 에서 codex / npm 명령(.ps1)이 막히지 않도록 한다.
    $allowed = @('RemoteSigned', 'Unrestricted', 'Bypass')
    $gpo = Get-ExecutionPolicy -List | Where-Object { "$($_.Scope)" -like '*Policy' -and "$($_.ExecutionPolicy)" -ne 'Undefined' } | Select-Object -First 1
    if ($gpo) {
        if ($allowed -contains "$($gpo.ExecutionPolicy)") { return "이미 설정됨 ($($gpo.ExecutionPolicy))" }
        throw "회사 정책으로 $($gpo.ExecutionPolicy) 고정 -> PowerShell 대신 CMD 에서 codex 를 실행"
    }
    $current = "$(Get-ExecutionPolicy -Scope CurrentUser)"
    if ($current -eq 'Undefined') { $current = "$(Get-ExecutionPolicy -Scope LocalMachine)" }
    if ($allowed -contains $current) { return "이미 설정됨 ($current)" }
    # 이 창은 Bypass 로 실행 중이라 경고가 날 수 있으므로, 결과는 실제 값으로 확인한다.
    try { Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned -Force -ErrorAction Stop } catch { }
    if ("$(Get-ExecutionPolicy -Scope CurrentUser)" -eq 'RemoteSigned') { return '설정함 (RemoteSigned)' }
    throw '변경 실패 -> PowerShell 대신 CMD 에서 codex 를 실행'
}

function Set-WinHttpProxy {
    $show = (Invoke-Native 'netsh' @('winhttp', 'show', 'proxy')).Out
    if ($show -match [regex]::Escape($Proxy)) { return "이미 설정됨 ($Proxy)" }
    if ($show -match '\S+:\d{2,5}') { throw "다른 프록시($($Matches[0]))가 이미 있어 그대로 둠" }
    # 관리자 권한이 필요하므로 이 명령만 관리자 권한으로 실행한다. (권한 확인 창)
    $arguments = "winhttp set proxy proxy-server=`"$Proxy`" bypass-list=`"<local>;localhost;127.0.0.1`""
    Start-Process -FilePath 'netsh.exe' -ArgumentList $arguments -Verb RunAs -Wait -WindowStyle Hidden -ErrorAction Stop
    if ((Invoke-Native 'netsh' @('winhttp', 'show', 'proxy')).Out -match [regex]::Escape($Proxy)) { return "설정함 ($Proxy)" }
    throw "설정 실패 -> 관리자 PowerShell 에서: netsh winhttp set proxy proxy-server=`"$Proxy`""
}

# ============================================================================
#  실행 순서
# ============================================================================
if ($env:OS -ne 'Windows_NT') { Write-Host 'Windows 에서만 실행할 수 있습니다.' -ForegroundColor Red; return }
Update-SessionPath
# 낮은 버전 Node 는 --use-system-ca 때문에 실행 자체가 안 되므로, 버전 확인 전에는 이 창에서 비워 둔다.
Remove-Item -Path 'Env:\NODE_OPTIONS' -ErrorAction SilentlyContinue

Write-Host ''
Write-Host ' 실습 환경 설정을 시작합니다. 설치 창이나 관리자 권한 확인 창이 뜨면 [예]를 눌러 주세요.'
Write-Host ''

Step 'HTTP_PROXY 환경변수'   { Set-ProxyEnv 'HTTP_PROXY' }
Step 'HTTPS_PROXY 환경변수'  { Set-ProxyEnv 'HTTPS_PROXY' }
Step 'Git 설치'              { Install-Program 'git' 'Git.Git' '2.0' 'https://git-scm.com/download/win' }
Step 'Git 프록시'            { Set-GitProxy }
Step 'Python 설치'           { Install-Program 'python' 'Python.Python.3.12' $PythonMin "https://www.python.org/downloads/windows/ ('Add python.exe to PATH' 체크)" }
Step 'pip 프록시'            { Set-PipProxy }
Step 'Node.js 설치'          { Install-Program 'node' 'OpenJS.NodeJS.LTS' $NodeMin 'https://nodejs.org/ko/download (LTS)' }
Step 'NODE_OPTIONS 환경변수' { Set-NodeOptions }
Step 'npm 프록시'            { Set-NpmProxy }
Step 'Codex CLI 설치'        { Install-Codex }
Step 'PowerShell 실행 정책'  { Set-ExecutionPolicyForUser }
Step 'WinHTTP 프록시'        { Set-WinHttpProxy }

# --- 결과 --------------------------------------------------------------------
$done = @($Results | Where-Object { $_.Ok })
$failed = @($Results | Where-Object { -not $_.Ok })
Write-Host ''
Write-Host " 완료 ($($done.Count))" -ForegroundColor Green
foreach ($r in $done) { Write-Host "   - $($r.Name): $($r.Detail)" }
Write-Host ''
if ($failed.Count -gt 0) {
    Write-Host " 실패 ($($failed.Count))" -ForegroundColor Red
    foreach ($r in $failed) { Write-Host "   - $($r.Name): $($r.Detail)" -ForegroundColor Yellow }
} else {
    Write-Host ' 실패 (0)' -ForegroundColor Green
}
Write-Host ''
Write-Host ' 설정은 새로 여는 CMD / PowerShell / VS Code 창부터 적용됩니다.'

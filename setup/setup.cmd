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
#  - 프로그램은 설치 여부만 확인한다. (설치는 사용자가 직접)
#  - 프록시 등 설정은 없으면 추가한다. 이미 설정된 항목은 건드리지 않는다.
#  - 중간에 실패해도 멈추지 않고 끝까지 진행한 뒤 결과를 보여준다.
# ============================================================================
$ErrorActionPreference = 'Continue'
$Proxy     = '168.219.61.252:8080'
$ProxyUrl  = "http://$Proxy"        # git / pip / npm 설정용 (npm 은 http:// 가 있어야 인식)
$PythonMin = [version]'3.10'
$NodeMin   = [version]'22.15.0'     # NODE_OPTIONS=--use-system-ca 를 지원하는 최소 버전
$Results   = New-Object System.Collections.ArrayList
$Ui        = @{ Group = '' }

# Windows Terminal / VS Code 터미널이면 이어지는 선(─)을, 기존 콘솔이면 '-' 를 쓴다.
$RuleChar = '-'
if ($env:WT_SESSION -or $env:TERM_PROGRAM -eq 'vscode') { $RuleChar = [string][char]0x2500 }
$Rule = '  ' + ($RuleChar * 64)

# --- 화면 출력 ---------------------------------------------------------------
function Format-Cell([string]$Text, [int]$Width) {
    # 한글은 화면에서 두 칸을 차지하므로 그만큼 계산해 칸을 맞춘다.
    $wide = [regex]::Matches($Text, '[ᄀ-ᅟ⺀-꓏가-힣豈-﫿＀-｠￠-￦]').Count
    return $Text + (' ' * [Math]::Max(1, $Width - $Text.Length - $wide))
}

function Write-Group([string]$Title) {
    $Ui.Group = $Title
    Write-Host ''
    Write-Host "  $Title" -ForegroundColor White
}

function Write-Row([string]$Name, $Result) {
    $style = @{ Done = @('√', 'Green'); Changed = @('√', 'Cyan'); Failed = @('×', 'Red'); Skipped = @('·', 'DarkGray') }[$Result.State]
    Write-Host ('    ' + $style[0] + '  ') -ForegroundColor $style[1] -NoNewline
    Write-Host (Format-Cell $Name 17) -NoNewline
    Write-Host (Format-Cell $Result.Label 14) -ForegroundColor $style[1] -NoNewline
    Write-Host $Result.Detail -ForegroundColor DarkGray
}

# --- 항목 실행 / 결과 ---------------------------------------------------------
function Step([string]$Name, [scriptblock]$Action) {
    # 한 항목을 실행하고 결과를 한 줄로 보여준다. 실패해도 다음 항목으로 넘어간다.
    $result = [pscustomobject]@{ Name = "$($Ui.Group) $Name"; State = 'Done'; Label = '완료'; Detail = ''; Fix = '' }
    try {
        $returned = @(& $Action) | Select-Object -Last 1
        if ($returned) { $result.State = $returned.State; $result.Label = $returned.Label; $result.Detail = $returned.Detail }
    } catch {
        $data = $_.Exception.Data
        if ($data.Contains('State')) {
            $result.State = $data['State']; $result.Label = $data['Label']; $result.Detail = $data['Detail']; $result.Fix = $data['Fix']
        } else {
            $result.State = 'Failed'; $result.Label = '오류'; $result.Detail = $_.Exception.Message
        }
    }
    [void]$Results.Add($result)
    Write-Row $Name $result
}

function Report-Ok([string]$Label, [string]$Detail) { [pscustomobject]@{ State = 'Done'; Label = $Label; Detail = $Detail } }
function Report-Changed([string]$Label, [string]$Detail) { [pscustomobject]@{ State = 'Changed'; Label = $Label; Detail = $Detail } }
function Stop-Step([string]$State, [string]$Label, [string]$Detail, [string]$Fix) {
    $ex = New-Object System.Exception $Label
    $ex.Data['State'] = $State; $ex.Data['Label'] = $Label; $ex.Data['Detail'] = $Detail; $ex.Data['Fix'] = $Fix
    throw $ex
}
function Report-Fail([string]$Label, [string]$Detail, [string]$Fix) { Stop-Step 'Failed' $Label $Detail $Fix }
function Report-Skip([string]$Detail) { Stop-Step 'Skipped' '건너뜀' $Detail '' }

# --- 공통 함수 ---------------------------------------------------------------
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

function Get-Env([string]$Name) {
    # 새 창에서 보이는 값: 사용자 변수가 있으면 사용자 변수, 없으면 시스템 변수
    $value = [Environment]::GetEnvironmentVariable($Name, 'User')
    if (-not $value) { $value = [Environment]::GetEnvironmentVariable($Name, 'Machine') }
    return $value
}

function Compare-Proxy([string]$Value) {
    # 'empty' = 설정 없음, 'same' = 실습용 프록시와 같음, 'other' = 다른 값
    if ([string]::IsNullOrWhiteSpace($Value) -or $Value -in @('null', 'undefined')) { return 'empty' }
    if (($Value.Trim() -replace '^\w+://', '').TrimEnd('/') -eq $Proxy) { return 'same' }
    return 'other'
}

function Update-SessionPath {
    # 이 창을 연 뒤에 설치한 프로그램도 찾을 수 있도록 PATH 를 다시 읽는다.
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    if ($machine) { $env:Path = $machine + ';' + [Environment]::GetEnvironmentVariable('Path', 'User') }
}

# --- 항목별 확인 / 설정 -------------------------------------------------------
function Test-Program([string]$Exe, [version]$MinVersion, [string]$Fix) {
    $version = Get-Version $Exe
    if ($version -and $version -ge $MinVersion) { return Report-Ok '설치됨' "$version" }
    if ($version) { Report-Fail '버전 낮음' "$version ($MinVersion 이상 필요)" $Fix }
    Report-Fail '설치 안 됨' '' $Fix
}

function Assert-Program([string]$Exe, [string]$Name) {
    if (-not (Get-Version $Exe)) { Report-Skip "$Name 설치 후 다시 실행" }
}

function Set-ProxyEnv([string]$Name) {
    $current = Get-Env $Name
    switch (Compare-Proxy $current) {
        'same'  { return Report-Ok '이미 설정됨' $current }
        'other' { Report-Fail '다른 값 있음' $current "바꾸려면: setx $Name `"$Proxy`"" }
    }
    [Environment]::SetEnvironmentVariable($Name, $Proxy, 'User')   # setx 와 같은 위치에 저장
    return Report-Changed '설정함' $Proxy
}

function Set-ConfigProxy([string]$Exe, [string[]]$GetArgs, [string[]]$SetArgs, [switch]$RequireScheme) {
    # git / pip / npm 의 프록시 설정 값을 확인하고, 없으면 $ProxyUrl 로 설정한다.
    $current = (Invoke-Native $Exe $GetArgs).Out
    $state = Compare-Proxy $current
    if ($state -eq 'same' -and ($current -match '^\w+://' -or -not $RequireScheme)) { return Report-Ok '이미 설정됨' $current }
    if ($state -eq 'other') { Report-Fail '다른 값 있음' $current "바꾸려면: $Exe $(($SetArgs -join ' '))" }
    $run = Invoke-Native $Exe $SetArgs
    if (-not $run.Ok) { Report-Fail '설정 실패' $run.Err '' }
    return Report-Changed '설정함' $ProxyUrl
}

function Set-NodeOptions {
    $current = Get-Env 'NODE_OPTIONS'
    if ($current -match '(^|\s)--use-system-ca(\s|$)') { return Report-Ok '이미 설정됨' $current }
    $node = Get-Version 'node'
    if ($node -and $node -lt $NodeMin) { Report-Skip "Node.js $NodeMin 이상 설치 후 다시 실행" }
    $new = ("$current --use-system-ca").Trim()   # 기존 값이 있으면 지우지 않고 뒤에 붙인다
    [Environment]::SetEnvironmentVariable('NODE_OPTIONS', $new, 'User')
    return Report-Changed '설정함' $new
}

function Set-PolicyForUser {
    # PowerShell 에서 codex / npm 명령(.ps1)이 막히지 않도록 한다.
    $allowed = @('RemoteSigned', 'Unrestricted', 'Bypass')
    $gpo = Get-ExecutionPolicy -List | Where-Object { "$($_.Scope)" -like '*Policy' -and "$($_.ExecutionPolicy)" -ne 'Undefined' } | Select-Object -First 1
    if ($gpo) {
        if ($allowed -contains "$($gpo.ExecutionPolicy)") { return Report-Ok '이미 설정됨' "$($gpo.ExecutionPolicy)" }
        Report-Fail '회사 정책' "$($gpo.ExecutionPolicy) 고정" 'PowerShell 대신 CMD 에서 codex 를 실행'
    }
    $current = "$(Get-ExecutionPolicy -Scope CurrentUser)"
    if ($current -eq 'Undefined') { $current = "$(Get-ExecutionPolicy -Scope LocalMachine)" }
    if ($allowed -contains $current) { return Report-Ok '이미 설정됨' $current }
    # 이 창은 Bypass 로 실행 중이라 경고가 날 수 있으므로, 결과는 실제 값으로 확인한다.
    try { Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned -Force -ErrorAction Stop } catch { }
    if ("$(Get-ExecutionPolicy -Scope CurrentUser)" -eq 'RemoteSigned') { return Report-Changed '설정함' 'RemoteSigned' }
    Report-Fail '설정 실패' $current 'PowerShell 대신 CMD 에서 codex 를 실행'
}

# ============================================================================
#  실행 순서
# ============================================================================
if ($env:OS -ne 'Windows_NT') { Write-Host 'Windows 에서만 실행할 수 있습니다.' -ForegroundColor Red; return }
Update-SessionPath
# 낮은 버전 Node 는 --use-system-ca 때문에 실행 자체가 안 되므로, 버전 확인 전에는 이 창에서 비워 둔다.
Remove-Item -Path 'Env:\NODE_OPTIONS' -ErrorAction SilentlyContinue

Write-Host ''
Write-Host '  실습 환경 점검' -ForegroundColor Cyan -NoNewline
Write-Host "    프록시 $Proxy" -ForegroundColor DarkGray
Write-Host $Rule -ForegroundColor DarkGray

Write-Group '환경변수'
Step 'HTTP_PROXY'      { Set-ProxyEnv 'HTTP_PROXY' }
Step 'HTTPS_PROXY'     { Set-ProxyEnv 'HTTPS_PROXY' }

Write-Group 'Git'
Step '설치'            { Test-Program 'git' '2.0' 'https://git-scm.com/download/win 에서 설치' }
Step 'http.proxy'      { Assert-Program 'git' 'Git'
                         Set-ConfigProxy 'git' @('config', '--global', '--get', 'http.proxy') @('config', '--global', 'http.proxy', $ProxyUrl) }

Write-Group 'Python'
Step '설치'            { Test-Program 'python' $PythonMin "https://www.python.org/downloads/windows/ 에서 설치 ('Add python.exe to PATH' 체크)" }
Step 'pip 프록시'      { Assert-Program 'python' 'Python'
                         Set-ConfigProxy 'python' @('-m', 'pip', 'config', 'get', 'global.proxy') @('-m', 'pip', 'config', 'set', 'global.proxy', $ProxyUrl) }

Write-Group 'Node.js'
Step '설치'            { Test-Program 'node' $NodeMin 'https://nodejs.org/ko/download 에서 LTS 버전 설치' }
Step 'NODE_OPTIONS'    { Set-NodeOptions }
Step 'npm proxy'       { Assert-Program 'npm' 'Node.js'
                         Set-ConfigProxy 'npm' @('config', 'get', 'proxy') @('config', 'set', 'proxy', $ProxyUrl) -RequireScheme }
Step 'npm https-proxy' { Assert-Program 'npm' 'Node.js'
                         Set-ConfigProxy 'npm' @('config', 'get', 'https-proxy') @('config', 'set', 'https-proxy', $ProxyUrl) -RequireScheme }

Write-Group 'Codex'
Step 'CLI 설치'        { Test-Program 'codex' '0.0' '새 창에서 npm install -g @openai/codex' }

Write-Group 'PowerShell'
Step '실행 정책'       { Set-PolicyForUser }

# --- 요약 --------------------------------------------------------------------
$done    = @($Results | Where-Object { $_.State -eq 'Done' -or $_.State -eq 'Changed' })
$changed = @($Results | Where-Object { $_.State -eq 'Changed' })
$failed  = @($Results | Where-Object { $_.State -eq 'Failed' })
$skipped = @($Results | Where-Object { $_.State -eq 'Skipped' })

Write-Host ''
Write-Host $Rule -ForegroundColor DarkGray
Write-Host '   완료 ' -NoNewline
Write-Host $done.Count -ForegroundColor Green -NoNewline
if ($changed.Count) { Write-Host " (이번에 설정 $($changed.Count))" -ForegroundColor Cyan -NoNewline }
Write-Host '     실패 ' -NoNewline
Write-Host $failed.Count -ForegroundColor $(if ($failed.Count) { 'Red' } else { 'Green' }) -NoNewline
if ($skipped.Count) { Write-Host "     건너뜀 $($skipped.Count)" -ForegroundColor DarkGray -NoNewline }
Write-Host ''
Write-Host ''

if ($failed.Count) {
    Write-Host '   해결할 일' -ForegroundColor Yellow
    $number = 0
    foreach ($item in $failed) {
        $number++
        $how = $item.Fix
        if (-not $how) { $how = $item.Detail }
        Write-Host ('    {0}. ' -f $number) -NoNewline
        Write-Host (Format-Cell $item.Name 24) -NoNewline
        Write-Host ([string][char]0x2192 + ' ' + $how)
    }
    Write-Host ''
    Write-Host '   해결한 뒤 새 창에서 setup.cmd 를 다시 실행하세요.' -ForegroundColor DarkGray
} else {
    Write-Host '   모든 항목이 준비되었습니다.' -ForegroundColor Green
}
if ($changed.Count) { Write-Host '   바뀐 설정은 새로 여는 CMD / PowerShell / VS Code 창부터 적용됩니다.' -ForegroundColor DarkGray }

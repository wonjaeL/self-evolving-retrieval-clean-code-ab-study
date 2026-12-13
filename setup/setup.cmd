<# : batch portion
@echo off
title Practice environment setup
rem ==========================================================================
rem  Practice environment auto setup (Windows). Just double-click this file.
rem  This batch part only starts PowerShell; the PowerShell code below does
rem  the work. Items that are already set up are skipped.
rem ==========================================================================
setlocal
set "PRACTICE_SETUP_FILE=%~f0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "& ([ScriptBlock]::Create([IO.File]::ReadAllText($env:PRACTICE_SETUP_FILE, [Text.Encoding]::UTF8)))"
echo.
pause
exit /b
#>

# ============================================================================
#  실습 환경 자동 설정
#  - Git, Python, Node.js, Codex CLI 가 없으면 설치합니다.
#  - 사내 프록시/인증서 설정을 추가합니다.
#  - 이미 설치/설정된 항목은 건드리지 않고 건너뜁니다.
#  - 끝나면 해결이 필요한 문제만 알려줍니다.
# ============================================================================
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

$Proxy     = '168.219.61.252:8080'     # setx HTTP_PROXY / HTTPS_PROXY 값
$ProxyUrl  = "http://$Proxy"           # npm 은 http:// 가 붙은 주소만 인식한다
$NodeMin   = [version]'22.15.0'        # NODE_OPTIONS=--use-system-ca 를 지원하는 최소 버전
$PythonMin = [version]'3.10'
$GuideUrl  = 'https://github.com/wonjaeL/self-evolving-retrieval-clean-code-ab-study/tree/main/setup'

$Problems = New-Object System.Collections.ArrayList
$Skipped  = New-Object System.Collections.ArrayList

function Add-Problem([string]$Message, [string]$Fix) {
    [void]$Problems.Add([pscustomobject]@{ Message = $Message; Fix = $Fix })
}
function Add-Skipped([string]$Item) { [void]$Skipped.Add($Item) }
function Write-Action([string]$Message) { Write-Host "  - $Message" -ForegroundColor Cyan }

# --- 환경변수 / PATH ---------------------------------------------------------
function ConvertTo-HostPort([string]$Value) {
    if ([string]::IsNullOrWhiteSpace($Value)) { return '' }
    return ($Value.Trim() -replace '^[A-Za-z][A-Za-z0-9+.-]*://', '').TrimEnd('/').ToLowerInvariant()
}

function Test-SameProxy([string]$A, [string]$B) {
    $left = ConvertTo-HostPort $A
    return ($left -ne '' -and $left -eq (ConvertTo-HostPort $B))
}

function Get-EffectiveEnv([string]$Name) {
    # 새 창에서 보이는 값: 사용자 변수가 있으면 사용자 변수, 없으면 시스템 변수
    $value = [Environment]::GetEnvironmentVariable($Name, 'User')
    if ([string]::IsNullOrEmpty($value)) { $value = [Environment]::GetEnvironmentVariable($Name, 'Machine') }
    return $value
}

function Set-ProcessEnv([string]$Name, [string]$Value) {
    if ([string]::IsNullOrEmpty($Value)) { Remove-Item -Path "Env:\$Name" -ErrorAction SilentlyContinue }
    else { Set-Item -Path "Env:\$Name" -Value $Value }
}

function Set-UserEnv([string]$Name, [string]$Value) {
    # setx 와 같은 위치(HKCU\Environment)에 저장한다.
    [Environment]::SetEnvironmentVariable($Name, $Value, 'User')
    Set-ProcessEnv $Name $Value
}

function Update-SessionPath {
    # 방금 설치한 프로그램을 이 창에서도 찾을 수 있도록 PATH 를 다시 읽는다.
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $user = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = (@($machine, $user) | Where-Object { $_ }) -join ';'
}

function Test-InPath([string]$Dir) {
    $target = $Dir.TrimEnd('\').ToLowerInvariant()
    foreach ($entry in ($env:Path -split ';')) {
        if ($entry -and [Environment]::ExpandEnvironmentVariables($entry).TrimEnd('\').ToLowerInvariant() -eq $target) { return $true }
    }
    return $false
}

function Add-UserPath([string[]]$Dirs, [switch]$Prepend) {
    # %USERPROFILE% 같은 변수를 풀지 않고 보존하기 위해 레지스트리를 직접 수정한다.
    try {
        $raw = [string](Get-Item -Path 'HKCU:\Environment' -ErrorAction Stop).GetValue('Path', '', 'DoNotExpandEnvironmentNames')
        $parts = @($raw -split ';' | Where-Object { $_ })
        $existing = @($parts | ForEach-Object { [Environment]::ExpandEnvironmentVariables($_).TrimEnd('\').ToLowerInvariant() })
        $add = @($Dirs | Where-Object { $existing -notcontains $_.TrimEnd('\').ToLowerInvariant() })
        if ($add.Count -gt 0) {
            if ($Prepend) { $parts = $add + $parts } else { $parts = $parts + $add }
            Set-ItemProperty -Path 'HKCU:\Environment' -Name 'Path' -Value ($parts -join ';') -Type ExpandString -ErrorAction Stop
            # 새로 여는 창이 바뀐 PATH 를 읽도록 알림(WM_SETTINGCHANGE)을 보낸다.
            [Environment]::SetEnvironmentVariable('PRACTICE_SETUP_REFRESH', '1', 'User')
            [Environment]::SetEnvironmentVariable('PRACTICE_SETUP_REFRESH', $null, 'User')
        }
        Update-SessionPath
        return $true
    } catch {
        Add-Problem "PATH 에 추가하지 못했습니다: $($Dirs -join ', ')" '시스템 환경 변수 편집 > 환경 변수 > 사용자 변수 Path 에 직접 추가하세요.'
        return $false
    }
}

# --- 외부 명령 ---------------------------------------------------------------
function Invoke-Tool([string]$Command, [string]$Arguments = '', [int]$TimeoutSec = 60) {
    # 출력을 캡처하고 시간 제한을 둔다. 명령이 없으면 $null.
    $cmd = Get-Command -Name $Command -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $cmd) { return $null }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    if ($cmd.Source -match '\.(cmd|bat)$') {
        $psi.FileName = $env:ComSpec
        $psi.Arguments = '/d /s /c ""' + $cmd.Source + '" ' + $Arguments + '"'
    } else {
        $psi.FileName = $cmd.Source
        $psi.Arguments = $Arguments
    }
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    # node/npm/python 은 파이프에 UTF-8 로 쓴다. (한글 사용자 폴더 경로가 깨지지 않도록)
    $psi.StandardOutputEncoding = New-Object System.Text.UTF8Encoding $false
    $psi.StandardErrorEncoding = New-Object System.Text.UTF8Encoding $false

    $result = [pscustomobject]@{ Path = $cmd.Source; ExitCode = -1; StdOut = ''; Output = '' }
    $stdErr = ''
    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        if ($proc.WaitForExit($TimeoutSec * 1000)) {
            $proc.WaitForExit()
            $result.ExitCode = $proc.ExitCode
        } else {
            try { & taskkill.exe /T /F /PID $proc.Id 2>&1 | Out-Null } catch { try { $proc.Kill() } catch { } }
            $stdErr = "시간 초과(${TimeoutSec}초)"
        }
        if ($outTask.Wait(3000)) { $result.StdOut = $outTask.Result.Trim() }
        if ($errTask.Wait(3000)) { $stdErr = ($errTask.Result.Trim() + "`n" + $stdErr).Trim() }
    } catch {
        $stdErr = $_.Exception.Message
    }
    $result.Output = (@($result.StdOut, $stdErr) | Where-Object { $_ }) -join "`n"
    return $result
}

function Get-ToolVersion([string]$Command, [string]$Pattern = '(\d+\.\d+(?:\.\d+)?)') {
    $run = Invoke-Tool -Command $Command -Arguments '--version' -TimeoutSec 30
    if (-not $run) { return $null }
    $version = $null
    $match = [regex]::Match($run.Output, $Pattern)
    if ($run.ExitCode -eq 0 -and $match.Success) { $version = [version]$match.Groups[1].Value }
    return [pscustomobject]@{ Path = $run.Path; Version = $version }
}

function Test-VersionOk($Tool, [version]$Min) {
    return [bool]($Tool -and $Tool.Version -and $Tool.Version -ge $Min)
}

function Get-LastLine([string]$Text) {
    $lines = @($Text -split "`r?`n" | Where-Object { $_.Trim() })
    if ($lines.Count -eq 0) { return '' }
    return $lines[-1].Trim()
}

function Get-ErrorLine([string]$Text) {
    # 오류 출력에서 원인을 보여주는 첫 줄 (로그 파일 안내 줄은 제외)
    foreach ($line in ($Text -split "`r?`n")) {
        if ($line -match '(?i)error|fatal|failed|refused|timed out|certificate|시간 초과' -and $line -notmatch 'complete log') { return $line.Trim() }
    }
    return (Get-LastLine $Text)
}

function Test-TcpPort([string]$HostName, [int]$Port, [int]$TimeoutMs = 3000) {
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $async = $client.BeginConnect($HostName, $Port, $null, $null)
        if (-not $async.AsyncWaitHandle.WaitOne($TimeoutMs)) { return $false }
        $client.EndConnect($async)
        return $true
    } catch {
        return $false
    } finally {
        $client.Close()
    }
}

# --- 설치 --------------------------------------------------------------------
function Install-WithWinget([string]$WingetId) {
    if (-not (Get-Command -Name 'winget' -ErrorAction SilentlyContinue)) { return $false }
    $arguments = @('install', '--id', $WingetId, '--exact', '--source', 'winget', '--accept-source-agreements', '--accept-package-agreements')
    [void](Start-Process -FilePath 'winget' -ArgumentList $arguments -NoNewWindow -Wait -PassThru)
    Update-SessionPath
    return $true
}

function Assert-Tool([string]$Name, [string]$Command, [string]$WingetId, [string]$Fix, [version]$MinVersion = '0.0') {
    $tool = Get-ToolVersion $Command
    if (Test-VersionOk $tool $MinVersion) { Add-Skipped "$Name $($tool.Version)"; return $tool }

    $reason = '설치되어 있지 않습니다'
    if ($tool -and $tool.Version) { $reason = "버전이 낮습니다 (현재 $($tool.Version), $MinVersion 이상 필요)" }
    Write-Action "$Name 설치 중... ($reason)"
    if (Install-WithWinget $WingetId) {
        $tool = Get-ToolVersion $Command
        if (Test-VersionOk $tool $MinVersion) { Write-Action "$Name $($tool.Version) 설치 완료"; return $tool }
    }
    Add-Problem "$Name - $reason." $Fix
    return $tool
}

function Find-PythonDir {
    # PATH 에는 없지만 설치되어 있는 Python 을 찾는다. (py 런처 -> 기본 설치 폴더 순)
    $run = Invoke-Tool -Command 'py' -Arguments '-3 -c "import sys; print(sys.executable)"' -TimeoutSec 20
    if ($run -and $run.ExitCode -eq 0) {
        $exe = Get-LastLine $run.StdOut
        if ($exe -and (Test-Path $exe)) { return (Split-Path -Path $exe -Parent) }
    }
    $best = $null
    $bestVersion = $null
    foreach ($root in @((Join-Path $env:LOCALAPPDATA 'Programs\Python'), $env:ProgramFiles)) {
        if (-not $root -or -not (Test-Path $root)) { continue }
        foreach ($dir in Get-ChildItem -Path $root -Directory -Filter 'Python3*' -ErrorAction SilentlyContinue) {
            if ($dir.Name -notmatch '^Python3(\d+)') { continue }
            if (-not (Test-Path (Join-Path $dir.FullName 'python.exe'))) { continue }
            $version = [version]('3.' + $Matches[1])
            if (-not $bestVersion -or $version -gt $bestVersion) { $best = $dir.FullName; $bestVersion = $version }
        }
    }
    return $best
}

function Get-Python {
    $python = Get-ToolVersion 'python' 'Python (\d+\.\d+\.\d+)'
    if (Test-VersionOk $python $PythonMin) { return $python }
    # 설치는 되어 있는데 PATH 에만 없는 경우
    $dir = Find-PythonDir
    if ($dir -and -not (Test-InPath $dir) -and (Add-UserPath -Dirs @($dir, (Join-Path $dir 'Scripts')) -Prepend)) {
        Write-Action "Python 경로를 PATH 에 추가: $dir"
        $python = Get-ToolVersion 'python' 'Python (\d+\.\d+\.\d+)'
    }
    return $python
}

function Assert-Python {
    $python = Get-ToolVersion 'python' 'Python (\d+\.\d+\.\d+)'
    $isStoreAlias = ($python -and -not $python.Version -and $python.Path -like '*\Microsoft\WindowsApps\*')
    $python = Get-Python
    if (Test-VersionOk $python $PythonMin) { Add-Skipped "Python $($python.Version)"; return $python }

    Write-Action 'Python 설치 중...'
    if (Install-WithWinget 'Python.Python.3.12') {
        $python = Get-Python
        if (Test-VersionOk $python $PythonMin) { Write-Action "Python $($python.Version) 설치 완료"; return $python }
    }
    $fix = "https://www.python.org/downloads/windows/ 에서 설치('Add python.exe to PATH' 체크)한 뒤 이 파일을 다시 실행하세요."
    if ($isStoreAlias) { $fix = "설정 > 앱 > 고급 앱 설정 > 앱 실행 별칭에서 python.exe, python3.exe 를 끄고, $fix" }
    Add-Problem "Python $PythonMin 이상이 설치되어 있지 않습니다." $fix
    return $null
}

# --- 설정 --------------------------------------------------------------------
function Set-ProxyVariable([string]$Name) {
    $current = Get-EffectiveEnv $Name
    if (Test-SameProxy $current $Proxy) { Add-Skipped $Name; Set-ProcessEnv $Name $current; return }
    if ($current) {
        Add-Problem "$Name 이 다른 값($current)으로 이미 설정되어 있어 그대로 두었습니다." "실습용 값으로 바꾸려면 CMD 에서: setx $Name `"$Proxy`""
        return
    }
    Set-UserEnv $Name $Proxy
    Write-Action "$Name = $Proxy 설정"
}

function Set-NodeOptions([bool]$NodeTooOld) {
    $current = Get-EffectiveEnv 'NODE_OPTIONS'
    if ($current -match '(^|\s)--use-system-ca(\s|$)') {
        Add-Skipped 'NODE_OPTIONS'
    } elseif (-not $NodeTooOld) {
        # 기존 값이 있으면 지우지 않고 뒤에 붙인다.
        $current = ("$current --use-system-ca").Trim()
        [Environment]::SetEnvironmentVariable('NODE_OPTIONS', $current, 'User')
        Write-Action "NODE_OPTIONS = $current 설정"
    }
    # 낮은 버전의 Node 는 이 옵션을 몰라 실행 자체가 안 되므로 이 창에는 버전이 맞을 때만 적용한다.
    if (-not $NodeTooOld) { Set-ProcessEnv 'NODE_OPTIONS' $current }
}

function Set-NpmProxy {
    foreach ($key in @('proxy', 'https-proxy')) {
        $current = Get-LastLine (Invoke-Tool -Command 'npm' -Arguments "config get $key").StdOut
        if ($current -in @('null', 'undefined')) { $current = '' }
        if ($current -match '^https?://' -and (Test-SameProxy $current $ProxyUrl)) { Add-Skipped "npm $key"; continue }
        if ($current -and -not (Test-SameProxy $current $ProxyUrl)) {
            Add-Problem "npm $key 가 다른 값($current)으로 이미 설정되어 있어 그대로 두었습니다." "실습용 값으로 바꾸려면: npm config set $key $ProxyUrl"
            continue
        }
        # 비어 있거나, 같은 주소인데 http:// 가 빠져 있는 경우
        [void](Invoke-Tool -Command 'npm' -Arguments "config set $key $ProxyUrl")
        Write-Action "npm $key = $ProxyUrl 설정"
    }
}

function Assert-NpmPath {
    $prefix = Get-LastLine (Invoke-Tool -Command 'npm' -Arguments 'prefix -g').StdOut
    if ($prefix -and -not (Test-InPath $prefix) -and (Add-UserPath -Dirs @($prefix))) {
        Write-Action "npm 전역 설치 경로를 PATH 에 추가: $prefix"
    }
}

function Assert-Codex {
    $codex = Get-ToolVersion 'codex'
    if (Test-VersionOk $codex '0.0') { Add-Skipped "Codex CLI $($codex.Version)"; return }
    Write-Action 'Codex CLI 설치 중... (npm install -g @openai/codex)'
    $npmPath = (Get-Command -Name 'npm' -CommandType Application | Select-Object -First 1).Source
    [void](Start-Process -FilePath $npmPath -ArgumentList @('install', '-g', '@openai/codex') -NoNewWindow -Wait -PassThru)
    Update-SessionPath
    $codex = Get-ToolVersion 'codex'
    if (Test-VersionOk $codex '0.0') { Write-Action "Codex CLI $($codex.Version) 설치 완료" }
    else { Add-Problem 'Codex CLI 설치에 실패했습니다.' '새 CMD 창에서 npm install -g @openai/codex 를 실행해 오류 내용을 확인하세요.' }
}

function Assert-ExecutionPolicy {
    # 이 창은 -ExecutionPolicy Bypass 로 실행됐으므로 Process 범위는 빼고, 새 PowerShell 창 기준으로 판단한다.
    $policy = @{}
    foreach ($entry in Get-ExecutionPolicy -List) { $policy["$($entry.Scope)"] = "$($entry.ExecutionPolicy)" }
    $effective = 'Restricted'
    $byGroupPolicy = $false
    foreach ($scope in @('MachinePolicy', 'UserPolicy', 'CurrentUser', 'LocalMachine')) {
        if ($policy[$scope] -and $policy[$scope] -ne 'Undefined') {
            $effective = $policy[$scope]
            $byGroupPolicy = ($scope -like '*Policy')
            break
        }
    }
    if (@('RemoteSigned', 'Unrestricted', 'Bypass') -contains $effective) { Add-Skipped 'PowerShell 실행 정책'; return }
    if ($byGroupPolicy) {
        Add-Problem 'PowerShell 실행 정책이 회사 정책으로 막혀 있어 PowerShell 에서 codex 명령이 실행되지 않습니다.' 'PowerShell 대신 CMD 에서 codex 를 실행하세요.'
        return
    }
    try { Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned -Force -ErrorAction Stop } catch { }
    # 이 창의 Bypass 때문에 "더 구체적인 범위가 우선" 경고가 날 수 있어 실제 값으로 확인한다.
    if ("$(Get-ExecutionPolicy -Scope CurrentUser)" -eq 'RemoteSigned') { Write-Action 'PowerShell 실행 정책 = RemoteSigned 설정 (현재 사용자)' }
    else { Add-Problem 'PowerShell 실행 정책을 바꾸지 못했습니다.' 'PowerShell 대신 CMD 에서 codex 를 실행하세요.' }
}

function Get-WinHttpProxy {
    # netsh 출력은 언어마다 달라서 레지스트리 값을 직접 읽는다.
    try {
        $bytes = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings\Connections' -Name 'WinHttpSettings' -ErrorAction Stop).WinHttpSettings
        if ($bytes.Length -ge 16 -and ([BitConverter]::ToInt32($bytes, 8) -band 2)) {
            $length = [BitConverter]::ToInt32($bytes, 12)
            if ($length -gt 0 -and (16 + $length) -le $bytes.Length) { return [Text.Encoding]::ASCII.GetString($bytes, 16, $length) }
        }
    } catch { }
    $show = Invoke-Tool -Command 'netsh' -Arguments 'winhttp show proxy' -TimeoutSec 15
    if ($show -and $show.Output -match [regex]::Escape($Proxy)) { return $Proxy }
    return ''
}

function Assert-WinHttpProxy {
    if (Get-WinHttpProxy) { Add-Skipped 'WinHTTP 프록시'; return }
    Write-Action 'WinHTTP 프록시 설정 중... (관리자 권한 확인 창이 뜨면 [예])'
    $arguments = "winhttp set proxy proxy-server=`"$Proxy`" bypass-list=`"<local>;localhost;127.0.0.1`""
    try {
        $options = @{ FilePath = 'netsh.exe'; ArgumentList = $arguments; Wait = $true; WindowStyle = 'Hidden'; ErrorAction = 'Stop' }
        if (-not $IsAdmin) { $options.Verb = 'RunAs' }
        Start-Process @options
    } catch { }
    if (-not (Get-WinHttpProxy)) {
        Add-Problem 'WinHTTP 프록시를 설정하지 못했습니다. (관리자 권한 필요)' "관리자 PowerShell 에서: netsh winhttp set proxy proxy-server=`"$Proxy`" bypass-list=`"<local>`""
    }
}

# --- 연결 확인 (성공하면 아무것도 출력하지 않음) -----------------------------
function Test-GitConnection {
    $arguments = 'ls-remote https://github.com/git/git.git HEAD'
    $run = Invoke-Tool -Command 'git' -Arguments $arguments -TimeoutSec 40
    if ($run.ExitCode -eq 0) { return }
    if ($run.Output -match 'SSL certificate problem|unable to get local issuer|self[- ]signed certificate') {
        # 사내 인증서를 신뢰하도록 Windows 인증서 저장소(schannel)를 쓰게 한다.
        [void](Invoke-Tool -Command 'git' -Arguments 'config --global http.sslBackend schannel')
        Write-Action 'Git 인증서 설정: http.sslBackend = schannel'
        $run = Invoke-Tool -Command 'git' -Arguments $arguments -TimeoutSec 40
        if ($run.ExitCode -ne 0 -and $run.Output -match 'revocation|CRYPT_E_') {
            [void](Invoke-Tool -Command 'git' -Arguments 'config --global http.schannelCheckRevoke false')
            Write-Action 'Git 인증서 설정: http.schannelCheckRevoke = false'
            $run = Invoke-Tool -Command 'git' -Arguments $arguments -TimeoutSec 40
        }
        if ($run.ExitCode -eq 0) { return }
    }
    Add-Problem "Git 으로 github.com 에 접속할 수 없습니다: $(Get-ErrorLine $run.Output)" '사내망/프록시 연결을 확인하세요.'
}

function Test-NpmConnection {
    $run = Invoke-Tool -Command 'npm' -Arguments 'ping --fetch-retries=0 --fetch-timeout=20000' -TimeoutSec 60
    if ($run.ExitCode -eq 0) { return }
    $fix = '사내망/프록시 연결을 확인하세요.'
    if ($run.Output -match 'CERT|certificate') { $fix = '새 CMD 창에서 echo %NODE_OPTIONS% 로 --use-system-ca 가 있는지 확인하세요.' }
    Add-Problem "npm 으로 registry.npmjs.org 에 접속할 수 없습니다: $(Get-ErrorLine $run.Output)" $fix
}

function Test-PipConnection {
    $run = Invoke-Tool -Command 'python' -Arguments '-m pip index versions pip --disable-pip-version-check --retries 0 --timeout 20' -TimeoutSec 60
    if ($run.ExitCode -eq 0) { return }
    $fix = '사내망/프록시 연결을 확인하세요.'
    if ($run.Output -match 'CERTIFICATE_VERIFY_FAILED|SSLError') { $fix = 'pip 24.2 이상이 필요합니다 (Windows 인증서 저장소 사용). 최신 Python 을 설치하세요.' }
    elseif ($run.Output -match 'No module named pip') { $fix = 'python -m ensurepip --upgrade 를 실행하세요.' }
    Add-Problem "pip 으로 pypi.org 에 접속할 수 없습니다: $(Get-ErrorLine $run.Output)" $fix
}

function Test-OpenAIConnection {
    # 인증 없이 호출하면 OpenAI API 는 401 을 돌려준다. 401 을 받으면 프록시/인증서 경로가 정상이다.
    $options = @{ Uri = 'https://api.openai.com/v1/models'; UseBasicParsing = $true; TimeoutSec = 20; ErrorAction = 'Stop'; Proxy = $ProxyUrl; ProxyUseDefaultCredentials = $true }
    $status = $null
    $message = ''
    try {
        $status = [int](Invoke-WebRequest @options).StatusCode
    } catch {
        if ($_.Exception.PSObject.Properties['Response'] -and $_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode }
        $message = $_.Exception.Message
    }
    if ($status -eq 401 -or $status -eq 200) { return }
    if ($status) { $message = "HTTP $status" }
    Add-Problem "OpenAI 서버(api.openai.com)에 연결할 수 없습니다: $message" 'Codex 를 쓰려면 이 연결이 필요합니다. 사내망/프록시 연결을 확인하세요.'
}

# ============================================================================
#  실행
# ============================================================================
if ($env:OS -ne 'Windows_NT') { Write-Host 'Windows 에서만 실행할 수 있습니다.' -ForegroundColor Red; return }

$IsAdmin = $false
try { $IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) } catch { }
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
$env:PYTHONIOENCODING = 'utf-8'   # 이 창에서 실행하는 python 출력만 UTF-8 로
Update-SessionPath

Write-Host ''
Write-Host ' 실습 환경 자동 설정을 시작합니다. 설치가 필요하면 몇 분 걸릴 수 있습니다.' -ForegroundColor White
Write-Host ' 설치 창이나 관리자 권한 확인 창이 뜨면 [예]를 눌러 주세요.' -ForegroundColor DarkGray
Write-Host ''

# 1. 프록시
$proxyParts = $Proxy.Split(':')
$proxyReachable = Test-TcpPort -HostName $proxyParts[0] -Port ([int]$proxyParts[1])
if (-not $proxyReachable) {
    Add-Problem "프록시 서버($Proxy)에 연결할 수 없습니다." '사내망에 연결한 뒤 이 파일을 다시 실행하세요.'
}
Set-ProxyVariable 'HTTP_PROXY'
Set-ProxyVariable 'HTTPS_PROXY'

# 2. 프로그램
$git = Assert-Tool -Name 'Git' -Command 'git' -WingetId 'Git.Git' `
    -Fix 'https://git-scm.com/download/win 에서 설치한 뒤 이 파일을 다시 실행하세요.'
$python = Assert-Python

Set-ProcessEnv 'NODE_OPTIONS' $null   # 버전 확인 전에는 비워 둔다 (낮은 버전 Node 는 --use-system-ca 때문에 실행이 안 됨)
$node = Assert-Tool -Name 'Node.js' -Command 'node' -WingetId 'OpenJS.NodeJS.LTS' -MinVersion $NodeMin `
    -Fix "https://nodejs.org/ko/download 에서 LTS 버전을 설치한 뒤 이 파일을 다시 실행하세요. ($NodeMin 미만은 NODE_OPTIONS=--use-system-ca 때문에 실행되지 않음)"
$nodeTooOld = [bool]($node -and $node.Version -and $node.Version -lt $NodeMin)
Set-NodeOptions $nodeTooOld

$npm = Get-ToolVersion 'npm'
if (Test-VersionOk $npm '0.0') {
    Set-NpmProxy
    Assert-NpmPath
    Assert-Codex
} elseif (Test-VersionOk $node '0.0') {
    Add-Problem 'npm 을 찾을 수 없습니다.' 'Node.js 를 다시 설치한 뒤 이 파일을 다시 실행하세요.'
}

# 3. 관리자 / PowerShell 설정
Assert-ExecutionPolicy
Assert-WinHttpProxy

# 4. 연결 확인 (프록시에 연결되지 않으면 모두 실패하므로 건너뜀)
if ($proxyReachable) {
    Write-Action '연결 확인 중...'
    $env:GIT_TERMINAL_PROMPT = '0'
    if (Test-VersionOk $git '0.0') { Test-GitConnection }
    if (Test-VersionOk $npm '0.0') { Test-NpmConnection }
    if ($python) { Test-PipConnection }
    Test-OpenAIConnection
}

# 결과
Write-Host ''
Write-Host ' ------------------------------------------------------------'
if ($Skipped.Count -gt 0) { Write-Host (' 이미 되어 있어 건너뜀: ' + ($Skipped -join ', ')) -ForegroundColor DarkGray }
Write-Host ''
if ($Problems.Count -eq 0) {
    Write-Host ' [완료] 문제 없음. 실습 준비가 끝났습니다.' -ForegroundColor Green
} else {
    Write-Host " [확인 필요] 해결해야 할 문제가 $($Problems.Count)개 있습니다." -ForegroundColor Red
    $number = 1
    foreach ($problem in $Problems) {
        Write-Host "  $number. $($problem.Message)" -ForegroundColor Yellow
        if ($problem.Fix) { Write-Host "     -> $($problem.Fix)" }
        $number++
    }
    Write-Host ''
    Write-Host " 해결한 뒤 이 파일을 다시 실행하세요. 안내: $GuideUrl" -ForegroundColor DarkGray
}
Write-Host ''
Write-Host ' 열려 있는 CMD, PowerShell, VS Code 를 모두 닫고 새로 연 뒤 codex 를 실행해 로그인하세요.'

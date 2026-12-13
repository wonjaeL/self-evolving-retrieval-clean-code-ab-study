<#
.SYNOPSIS
    실습 환경 점검 및 자동 설정 (Windows)

.DESCRIPTION
    Git, Python, Node.js, Codex CLI 의 설치 여부와 버전을 점검하고
    사내 프록시/인증서 설정을 자동으로 추가합니다.

      - 사용자 환경변수 HTTP_PROXY, HTTPS_PROXY      (setx 와 같은 위치에 저장)
      - 사용자 환경변수 NODE_OPTIONS=--use-system-ca (기존 값은 유지하고 뒤에 추가)
      - npm 프록시 설정 (npm 은 http:// 가 붙은 주소만 인식)
      - PowerShell 실행 정책 RemoteSigned (codex.ps1 / npm.ps1 실행 허용)
      - WinHTTP 시스템 프록시 (관리자 권한 - 이 단계에서만 UAC 창이 뜸)

    없는 프로그램은 winget 으로 설치할지 묻습니다.
    관리자 권한으로 실행할 필요가 없습니다.

.PARAMETER CheckOnly
    아무것도 바꾸지 않고 점검 결과만 보여줍니다.

.PARAMETER Yes
    묻지 않고 모든 설치/설정을 진행합니다.

.PARAMETER SkipProxy
    프록시 관련 설정을 건너뜁니다. (사외망/집에서 프로그램만 점검할 때)

.PARAMETER Undo
    이 스크립트가 바꾼 프록시/인증서 설정을 원래대로 되돌립니다.
    설치한 프로그램과 실행 정책은 그대로 둡니다.

.PARAMETER Proxy
    프록시 주소. 기본값 168.219.61.252:8080

.EXAMPLE
    .\setup-env.cmd
.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\setup-env.ps1 -CheckOnly
#>
[CmdletBinding()]
param(
    [switch]$CheckOnly,
    [switch]$Yes,
    [switch]$SkipProxy,
    [switch]$Undo,
    [string]$Proxy = '168.219.61.252:8080'
)

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'   # Windows PowerShell 5.1 의 느린 진행 표시줄 끄기

# ---------------------------------------------------------------------------
# 실습 요구사항 - 필요하면 이 블록만 수정하세요.
# ---------------------------------------------------------------------------
$Req = @{
    GitMin        = [version]'2.30'
    PythonMin     = [version]'3.10'
    NodeMin       = [version]'22.15.0'   # NODE_OPTIONS=--use-system-ca 를 지원하는 최소 버전
    CodexPackage  = '@openai/codex'
    WingetGit     = 'Git.Git'
    WingetPython  = 'Python.Python.3.12'
    WingetNode    = 'OpenJS.NodeJS.LTS'
    WinHttpBypass = '<local>;localhost;127.0.0.1'
    GuideUrl      = 'https://github.com/wonjaeL/self-evolving-retrieval-clean-code-ab-study/tree/main/setup'
}
$Urls = @{
    Git    = 'https://git-scm.com/download/win'
    Python = 'https://www.python.org/downloads/windows/'
    Node   = 'https://nodejs.org/ko/download'
}

# ---------------------------------------------------------------------------
# 출력 / 입력
# ---------------------------------------------------------------------------
$script:Results = New-Object System.Collections.ArrayList
$StatusColor = @{ OK = 'Green'; FIXED = 'Cyan'; WARN = 'Yellow'; FAIL = 'Red'; SKIP = 'DarkGray' }

function Write-Section([string]$Title) {
    Write-Host ''
    Write-Host "== $Title" -ForegroundColor White
}

function Write-Info([string]$Message) {
    Write-Host "          $Message" -ForegroundColor DarkGray
}

function Add-Result([string]$Item, [string]$Status, [string]$Detail = '') {
    [void]$script:Results.Add([pscustomobject]@{ Item = $Item; Status = $Status; Detail = $Detail })
    Write-Host ('  [{0,-5}] ' -f $Status) -ForegroundColor ($StatusColor[$Status]) -NoNewline
    if ($Detail) { Write-Host "$Item - $Detail" } else { Write-Host $Item }
}

function Confirm-Step([string]$Question, [switch]$DefaultNo) {
    if ($CheckOnly) { return $false }
    if ($Yes) { return $true }
    $hint = '[Y/n]'
    if ($DefaultNo) { $hint = '[y/N]' }
    $answer = Read-Host "  ? $Question $hint"
    if ($null -eq $answer) { $answer = '' }
    $answer = $answer.Trim()
    if ($answer -eq '') { return (-not $DefaultNo) }
    return ($answer -match '^(y|yes|ㅛ|예|네)$')
}

function Get-LastLine([string]$Text) {
    $lines = @($Text -split "`r?`n" | Where-Object { $_.Trim() })
    if ($lines.Count -eq 0) { return '' }
    return $lines[-1].Trim()
}

function Get-ErrorLine([string]$Text) {
    # 오류 출력에서 원인을 보여주는 첫 줄 (로그 파일 안내 줄은 제외)
    foreach ($line in ($Text -split "`r?`n")) {
        if ($line -match '(?i)error|fatal|failed|refused|timed out|certificate' -and $line -notmatch 'complete log') {
            return $line.Trim()
        }
    }
    return (Get-LastLine $Text)
}

# ---------------------------------------------------------------------------
# 프록시 / 환경변수
# ---------------------------------------------------------------------------
function ConvertTo-HostPort([string]$Value) {
    if ([string]::IsNullOrWhiteSpace($Value)) { return '' }
    return ($Value.Trim() -replace '^[A-Za-z][A-Za-z0-9+.-]*://', '').TrimEnd('/').ToLowerInvariant()
}

function Test-SameProxy([string]$A, [string]$B) {
    $left = ConvertTo-HostPort $A
    return ($left -ne '' -and $left -eq (ConvertTo-HostPort $B))
}

function Get-UserEnv([string]$Name) {
    return [Environment]::GetEnvironmentVariable($Name, 'User')
}

function Get-EffectiveEnv([string]$Name) {
    # 새 창에서 보이는 값: 사용자 변수가 있으면 사용자 변수, 없으면 시스템 변수
    $value = Get-UserEnv $Name
    if ([string]::IsNullOrEmpty($value)) { $value = [Environment]::GetEnvironmentVariable($Name, 'Machine') }
    return $value
}

function Set-ProcessEnv([string]$Name, [string]$Value) {
    if ([string]::IsNullOrEmpty($Value)) {
        Remove-Item -Path "Env:\$Name" -ErrorAction SilentlyContinue
    } else {
        Set-Item -Path "Env:\$Name" -Value $Value
    }
}

function Set-UserEnv([string]$Name, [string]$Value) {
    # setx 와 같은 위치(HKCU\Environment)에 저장. 빈 값이면 삭제.
    if ([string]::IsNullOrEmpty($Value)) { $Value = $null }
    [Environment]::SetEnvironmentVariable($Name, $Value, 'User')
    Set-ProcessEnv $Name $Value
}

function Send-EnvironmentChange {
    # 레지스트리를 직접 고친 뒤 새로 여는 창이 바뀐 값을 읽도록 알림(WM_SETTINGCHANGE)을 보낸다.
    try {
        [Environment]::SetEnvironmentVariable('PRACTICE_SETUP_REFRESH', '1', 'User')
        [Environment]::SetEnvironmentVariable('PRACTICE_SETUP_REFRESH', $null, 'User')
    } catch { }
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
        if ($entry -and [Environment]::ExpandEnvironmentVariables($entry).TrimEnd('\').ToLowerInvariant() -eq $target) {
            return $true
        }
    }
    return $false
}

function Add-UserPath([string[]]$Dirs, [switch]$Prepend) {
    # %USERPROFILE% 같은 변수를 풀지 않고 그대로 보존하기 위해 레지스트리를 직접 수정한다.
    $key = Get-Item -Path 'HKCU:\Environment'
    $raw = [string]$key.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
    $parts = @($raw -split ';' | Where-Object { $_ })
    $existing = @($parts | ForEach-Object { [Environment]::ExpandEnvironmentVariables($_).TrimEnd('\').ToLowerInvariant() })
    $add = @($Dirs | Where-Object { $existing -notcontains $_.TrimEnd('\').ToLowerInvariant() })
    if ($add.Count -eq 0) { return }
    if ($Prepend) { $parts = $add + $parts } else { $parts = $parts + $add }
    Set-ItemProperty -Path 'HKCU:\Environment' -Name 'Path' -Value ($parts -join ';') -Type ExpandString
    Send-EnvironmentChange
    Update-SessionPath
}

# ---------------------------------------------------------------------------
# 되돌리기(-Undo)용 백업: 처음 바꾸기 직전의 값만 기록한다.
# ---------------------------------------------------------------------------
function Get-Backup {
    $table = @{}
    if (Test-Path $BackupFile) {
        try {
            $json = Get-Content -Path $BackupFile -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($prop in $json.PSObject.Properties) { $table[$prop.Name] = $prop.Value }
        } catch { }
    }
    return $table
}

function Save-Backup([string]$Key, [string]$PreviousValue) {
    $table = Get-Backup
    if ($table.ContainsKey($Key)) { return }
    if ([string]::IsNullOrEmpty($PreviousValue)) { $table[$Key] = $null } else { $table[$Key] = $PreviousValue }
    ($table | ConvertTo-Json) | Set-Content -Path $BackupFile -Encoding UTF8
}

# ---------------------------------------------------------------------------
# 외부 명령 실행
# ---------------------------------------------------------------------------
function Invoke-Tool([string]$Command, [string]$Arguments = '', [int]$TimeoutSec = 60) {
    # 출력을 캡처하고 시간 제한을 둔다. 명령이 없으면 $null.
    $cmd = Get-Command -Name $Command -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $cmd) { return $null }
    $path = $cmd.Source
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    if ($path -match '\.(cmd|bat)$') {
        $psi.FileName = $env:ComSpec
        $psi.Arguments = '/d /s /c ""' + $path + '" ' + $Arguments + '"'
    } else {
        $psi.FileName = $path
        $psi.Arguments = $Arguments
    }
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    # node/npm/python 은 파이프에 UTF-8 로 쓴다. (한글 사용자 폴더 경로가 깨지지 않도록)
    $psi.StandardOutputEncoding = New-Object System.Text.UTF8Encoding $false
    $psi.StandardErrorEncoding = New-Object System.Text.UTF8Encoding $false

    $result = [pscustomobject]@{ Path = $path; ExitCode = -1; StdOut = ''; StdErr = ''; Output = ''; TimedOut = $false }
    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        if ($proc.WaitForExit($TimeoutSec * 1000)) {
            $proc.WaitForExit()
            $result.ExitCode = $proc.ExitCode
        } else {
            $result.TimedOut = $true
            try { & taskkill.exe /T /F /PID $proc.Id 2>&1 | Out-Null } catch { try { $proc.Kill() } catch { } }
        }
        if ($outTask.Wait(3000)) { $result.StdOut = $outTask.Result.Trim() }
        if ($errTask.Wait(3000)) { $result.StdErr = $errTask.Result.Trim() }
    } catch {
        $result.StdErr = $_.Exception.Message
    }
    if ($result.TimedOut) { $result.StdErr = ("$($result.StdErr)`n시간 초과(${TimeoutSec}초)").Trim() }
    $result.Output = (@($result.StdOut, $result.StdErr) | Where-Object { $_ }) -join "`n"
    return $result
}

function Get-ToolVersion([string]$Command, [string]$Arguments = '--version', [string]$Pattern = '(\d+\.\d+(?:\.\d+)?)') {
    $run = Invoke-Tool -Command $Command -Arguments $Arguments -TimeoutSec 30
    if (-not $run) { return $null }
    $version = $null
    $match = [regex]::Match($run.Output, $Pattern)
    if ($run.ExitCode -eq 0 -and $match.Success) { $version = [version]$match.Groups[1].Value }
    return [pscustomobject]@{ Path = $run.Path; Version = $version; Output = $run.Output }
}

function Get-VersionProblem($Tool, [version]$MinVersion, [string]$Note = '') {
    if (-not $Tool -or -not $Tool.Version) { return '설치되어 있지 않음' }
    if ($Tool.Version -lt $MinVersion) {
        $message = "현재 $($Tool.Version), $MinVersion 이상 필요"
        if ($Note) { $message += " ($Note)" }
        return $message
    }
    return $null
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

function Invoke-Elevated([string]$FilePath, [string]$Arguments) {
    # 관리자 권한이 필요한 명령만 UAC 로 따로 실행한다. 취소하면 $null.
    try {
        $options = @{ FilePath = $FilePath; ArgumentList = $Arguments; Wait = $true; PassThru = $true; WindowStyle = 'Hidden' }
        if (-not $script:IsAdmin) { $options.Verb = 'RunAs' }
        $proc = Start-Process @options -ErrorAction Stop
        return $proc.ExitCode
    } catch {
        Write-Info "관리자 권한 실행 실패: $($_.Exception.Message)"
        return $null
    }
}

# ---------------------------------------------------------------------------
# 설치
# ---------------------------------------------------------------------------
function Install-WithWinget([string]$Name, [string]$WingetId, [string]$Problem) {
    if (-not (Get-Command -Name 'winget' -ErrorAction SilentlyContinue)) {
        Write-Info 'winget 을 찾을 수 없어 자동 설치를 할 수 없습니다. 아래 주소에서 직접 설치하세요.'
        return $false
    }
    if (-not (Confirm-Step "${Name}: $Problem. winget 으로 설치할까요?")) { return $false }
    Write-Info "winget install --id $WingetId  (설치 창이나 UAC 창이 뜨면 진행해 주세요)"
    $wingetArgs = @('install', '--id', $WingetId, '--exact', '--source', 'winget', '--accept-source-agreements', '--accept-package-agreements')
    $proc = Start-Process -FilePath 'winget' -ArgumentList $wingetArgs -NoNewWindow -Wait -PassThru
    if ($proc.ExitCode -ne 0) { Write-Info "winget 종료 코드: $($proc.ExitCode)" }
    Update-SessionPath
    return $true
}

function Assert-Tool([string]$Name, [string]$Command, [version]$MinVersion, [string]$WingetId, [string]$Url, [string]$Note = '') {
    $tool = Get-ToolVersion -Command $Command
    $problem = Get-VersionProblem $tool $MinVersion $Note
    if (-not $problem) {
        Add-Result $Name 'OK' "$($tool.Version)  ($($tool.Path))"
        return $tool
    }
    if (-not $CheckOnly -and (Install-WithWinget -Name $Name -WingetId $WingetId -Problem $problem)) {
        $tool = Get-ToolVersion -Command $Command
        if (-not (Get-VersionProblem $tool $MinVersion $Note)) {
            Add-Result $Name 'FIXED' "$($tool.Version) 설치 완료"
            return $tool
        }
    }
    Add-Result $Name 'FAIL' "$problem -> 설치: $Url"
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

function Install-NpmGlobal([string]$Spec) {
    $npmPath = (Get-Command -Name 'npm' -CommandType Application | Select-Object -First 1).Source
    Write-Info "npm install -g $Spec"
    $proc = Start-Process -FilePath $npmPath -ArgumentList @('install', '-g', $Spec) -NoNewWindow -Wait -PassThru
    $ok = ($proc.ExitCode -eq 0)
    Update-SessionPath
    return $ok
}

# ---------------------------------------------------------------------------
# 단계별 점검
# ---------------------------------------------------------------------------
function Set-ProxyEnv([string]$Name) {
    $current = Get-EffectiveEnv $Name
    if (Test-SameProxy $current $Proxy) {
        Add-Result "환경변수 $Name" 'OK' $current
        Set-ProcessEnv $Name $current
        return
    }
    $before = '설정 안 됨'
    if ($current) { $before = "현재값 $current" }
    if ($CheckOnly) {
        Add-Result "환경변수 $Name" 'FAIL' "$before (필요: $Proxy)"
        return
    }
    Save-Backup "env:$Name" (Get-UserEnv $Name)
    Set-UserEnv $Name $Proxy
    $detail = $Proxy
    if ($current) { $detail += " (이전: $current)" }
    Add-Result "환경변수 $Name" 'FIXED' $detail
}

function Set-NpmProxy {
    foreach ($key in @('proxy', 'https-proxy')) {
        $current = Get-LastLine (Invoke-Tool -Command 'npm' -Arguments "config get $key").StdOut
        if ($current -in @('null', 'undefined')) { $current = '' }
        if ($current -match '^https?://' -and (Test-SameProxy $current $ProxyUrl)) {
            Add-Result "npm $key" 'OK' $current
        } elseif ($CheckOnly) {
            Add-Result "npm $key" 'FAIL' "필요: $ProxyUrl (npm 은 http:// 가 없는 주소를 인식하지 못함)"
        } else {
            Save-Backup "npm:$key" $current
            $run = Invoke-Tool -Command 'npm' -Arguments "config set $key $ProxyUrl"
            if ($run.ExitCode -eq 0) { Add-Result "npm $key" 'FIXED' $ProxyUrl }
            else { Add-Result "npm $key" 'FAIL' (Get-ErrorLine $run.Output) }
        }
    }
}

function Test-Python {
    $pattern = 'Python (\d+\.\d+\.\d+)'
    $py = Get-ToolVersion -Command 'python' -Pattern $pattern
    $isStoreAlias = ($py -and -not $py.Version -and $py.Path -like '*\Microsoft\WindowsApps\*')
    $problem = Get-VersionProblem $py $Req.PythonMin
    $fixed = $false

    # 1) 설치는 되어 있는데 PATH 에만 없는 경우
    if ($problem) {
        $dir = Find-PythonDir
        if ($dir -and -not (Test-InPath $dir)) {
            if ($CheckOnly) {
                Add-Result 'Python PATH' 'FAIL' "$dir 에 설치되어 있지만 PATH 에 없음"
            } elseif (Confirm-Step "Python 이 $dir 에 설치되어 있지만 PATH 에 없습니다. PATH 에 추가할까요?") {
                Add-UserPath -Dirs @($dir, (Join-Path $dir 'Scripts')) -Prepend
                Add-Result 'Python PATH' 'FIXED' "$dir 추가"
                $py = Get-ToolVersion -Command 'python' -Pattern $pattern
                $problem = Get-VersionProblem $py $Req.PythonMin
            }
        }
    }

    # 2) 설치가 필요한 경우
    if ($problem -and -not $CheckOnly -and (Install-WithWinget -Name 'Python' -WingetId $Req.WingetPython -Problem $problem)) {
        $py = Get-ToolVersion -Command 'python' -Pattern $pattern
        if (Get-VersionProblem $py $Req.PythonMin) {
            # 설치 프로그램이 PATH 를 추가하지 않은 경우
            $dir = Find-PythonDir
            if ($dir) {
                Add-UserPath -Dirs @($dir, (Join-Path $dir 'Scripts')) -Prepend
                $py = Get-ToolVersion -Command 'python' -Pattern $pattern
            }
        }
        $problem = Get-VersionProblem $py $Req.PythonMin
        $fixed = -not $problem
    }

    if ($problem) {
        Add-Result 'Python' 'FAIL' "$problem -> 설치: $($Urls.Python) (설치 첫 화면에서 'Add python.exe to PATH' 체크)"
        if ($isStoreAlias) {
            Write-Info "'python' 이 Microsoft Store 실행 별칭으로 연결되어 있습니다."
            Write-Info '설정 > 앱 > 고급 앱 설정 > 앱 실행 별칭 에서 python.exe / python3.exe 를 끄세요.'
        }
        return $null
    }
    if ($fixed) { Add-Result 'Python' 'FIXED' "$($py.Version) 설치 완료" }
    else { Add-Result 'Python' 'OK' "$($py.Version)  ($($py.Path))" }

    $pip = Invoke-Tool -Command 'python' -Arguments '-m pip --version' -TimeoutSec 30
    if ($pip -and $pip.ExitCode -eq 0 -and $pip.Output -match 'pip (\S+)') {
        $pipVersion = $Matches[1]
        if ([version]($pipVersion -replace '[^\d.].*$', '') -lt [version]'24.2') {
            Add-Result 'pip' 'WARN' "$pipVersion - 24.2 미만은 Windows 인증서 저장소를 쓰지 않음 -> python -m pip install --upgrade pip"
        } else {
            Add-Result 'pip' 'OK' $pipVersion
        }
    } else {
        Add-Result 'pip' 'FAIL' 'pip 를 찾을 수 없음 -> python -m ensurepip --upgrade'
    }
    return $py
}

function Test-ExecutionPolicy {
    # -ExecutionPolicy Bypass 로 실행된 이 창(Process 범위)은 빼고, 새 PowerShell 창 기준으로 판단한다.
    $list = Get-ExecutionPolicy -List
    $policy = @{}
    foreach ($entry in $list) { $policy["$($entry.Scope)"] = "$($entry.ExecutionPolicy)" }
    $gpo = $null
    foreach ($scope in @('MachinePolicy', 'UserPolicy')) {
        if ($policy[$scope] -and $policy[$scope] -ne 'Undefined') { $gpo = $policy[$scope]; break }
    }
    $effective = 'Restricted'
    foreach ($scope in @('MachinePolicy', 'UserPolicy', 'CurrentUser', 'LocalMachine')) {
        if ($policy[$scope] -and $policy[$scope] -ne 'Undefined') { $effective = $policy[$scope]; break }
    }

    $name = 'PowerShell 실행 정책'
    if (@('RemoteSigned', 'Unrestricted', 'Bypass') -contains $effective) {
        Add-Result $name 'OK' $effective
    } elseif ($gpo) {
        Add-Result $name 'WARN' "그룹 정책으로 $gpo 고정 -> PowerShell 에서는 codex 대신 codex.cmd 로 실행하거나 CMD 를 사용하세요"
    } elseif ($CheckOnly) {
        Add-Result $name 'FAIL' "$effective -> PowerShell 에서 codex/npm 명령이 막힘"
    } elseif (Confirm-Step "실행 정책이 $effective 라서 PowerShell 에서 codex/npm 명령이 막힙니다. 현재 사용자 범위를 RemoteSigned 로 바꿀까요?") {
        try { Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned -Force -ErrorAction Stop } catch { }
        # 이 창의 Bypass 설정 때문에 "더 구체적인 범위가 우선" 경고가 날 수 있어 실제 값으로 확인한다.
        if ("$(Get-ExecutionPolicy -Scope CurrentUser)" -eq 'RemoteSigned') { Add-Result $name 'FIXED' 'CurrentUser = RemoteSigned' }
        else { Add-Result $name 'FAIL' '변경 실패 -> PowerShell 에서는 codex.cmd 로 실행하거나 CMD 를 사용하세요' }
    } else {
        Add-Result $name 'WARN' "$effective -> PowerShell 에서는 codex.cmd 로 실행하거나 CMD 를 사용하세요"
    }
}

function Get-WinHttpProxy {
    # netsh 출력은 언어마다 달라서 레지스트리 값을 직접 읽는다.
    try {
        $bytes = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings\Connections' -Name 'WinHttpSettings' -ErrorAction Stop).WinHttpSettings
        if ($bytes.Length -ge 16 -and ([BitConverter]::ToInt32($bytes, 8) -band 2)) {
            $length = [BitConverter]::ToInt32($bytes, 12)
            if ($length -gt 0 -and (16 + $length) -le $bytes.Length) {
                return [Text.Encoding]::ASCII.GetString($bytes, 16, $length)
            }
        }
    } catch { }
    $show = Invoke-Tool -Command 'netsh' -Arguments 'winhttp show proxy' -TimeoutSec 15
    if ($show -and $show.Output -match [regex]::Escape($ProxyHostPort)) { return $ProxyHostPort }
    return ''
}

function Set-WinHttpProxy {
    $name = 'WinHTTP 프록시 (관리자)'
    $current = Get-WinHttpProxy
    if (Test-SameProxy $current $ProxyHostPort) {
        Add-Result $name 'OK' $current
    } elseif ($current) {
        Add-Result $name 'WARN' "이미 다른 프록시($current)가 설정되어 있어 변경하지 않음"
    } elseif ($CheckOnly) {
        Add-Result $name 'FAIL' '프록시 없음(직접 연결)'
    } elseif (Confirm-Step '관리자 권한으로 WinHTTP 프록시를 설정합니다. UAC 창이 뜨면 [예]를 눌러 주세요. 진행할까요?') {
        $arguments = 'winhttp set proxy proxy-server="{0}" bypass-list="{1}"' -f $ProxyHostPort, $Req.WinHttpBypass
        [void](Invoke-Elevated -FilePath 'netsh.exe' -Arguments $arguments)
        if (Test-SameProxy (Get-WinHttpProxy) $ProxyHostPort) { Add-Result $name 'FIXED' $ProxyHostPort }
        else { Add-Result $name 'FAIL' '설정 실패 -> 관리자 PowerShell 에서 직접 실행 (안내 페이지 2-5)' }
    } else {
        Add-Result $name 'WARN' '건너뜀'
    }
}

function Set-GitGlobal([string]$Key, [string]$Value) {
    $current = Get-LastLine (Invoke-Tool -Command 'git' -Arguments "config --global --get $Key").StdOut
    Save-Backup "git:$Key" $current
    [void](Invoke-Tool -Command 'git' -Arguments "config --global $Key $Value")
}

function Test-GitConnection {
    $name = 'Git -> github.com'
    $arguments = 'ls-remote https://github.com/git/git.git HEAD'
    $run = Invoke-Tool -Command 'git' -Arguments $arguments -TimeoutSec 40
    if ($run.ExitCode -eq 0) { Add-Result $name 'OK'; return }

    $isCertError = ($run.Output -match 'SSL certificate problem|unable to get local issuer|self[- ]signed certificate')
    if ($isCertError -and (Confirm-Step 'Git 이 사내 인증서를 신뢰하지 못합니다. Windows 인증서 저장소(schannel)를 쓰도록 바꿀까요?')) {
        Set-GitGlobal 'http.sslBackend' 'schannel'
        $run = Invoke-Tool -Command 'git' -Arguments $arguments -TimeoutSec 40
        if ($run.ExitCode -ne 0 -and $run.Output -match 'revocation|CRYPT_E_') {
            Set-GitGlobal 'http.schannelCheckRevoke' 'false'
            $run = Invoke-Tool -Command 'git' -Arguments $arguments -TimeoutSec 40
        }
        if ($run.ExitCode -eq 0) { Add-Result $name 'FIXED' 'git http.sslBackend=schannel 로 해결'; return }
    }
    $detail = Get-ErrorLine $run.Output
    if ($isCertError) { $detail += ' -> git config --global http.sslBackend schannel' }
    Add-Result $name 'FAIL' $detail
}

function Test-NpmConnection {
    $name = 'npm -> registry.npmjs.org'
    $run = Invoke-Tool -Command 'npm' -Arguments 'ping --fetch-retries=0 --fetch-timeout=20000' -TimeoutSec 60
    if ($run.ExitCode -eq 0) { Add-Result $name 'OK'; return }
    $detail = Get-ErrorLine $run.Output
    if ($run.Output -match 'Invalid URL') { $detail += ' -> npm 프록시에 http:// 필요 (안내 페이지 2-4)' }
    elseif ($run.Output -match 'CERT|certificate') { $detail += ' -> 새 창에서 echo %NODE_OPTIONS% 로 --use-system-ca 확인' }
    Add-Result $name 'FAIL' $detail
}

function Test-PipConnection {
    $name = 'pip -> pypi.org'
    $run = Invoke-Tool -Command 'python' -Arguments '-m pip index versions pip --disable-pip-version-check --retries 0 --timeout 20' -TimeoutSec 60
    if ($run.ExitCode -eq 0) { Add-Result $name 'OK'; return }
    $detail = Get-ErrorLine $run.Output
    if ($run.Output -match 'CERTIFICATE_VERIFY_FAILED|SSLError') { $detail += ' -> pip 24.2 이상 필요 (Windows 인증서 저장소 사용)' }
    Add-Result $name 'FAIL' $detail
}

function Test-OpenAIConnection {
    # 인증 없이 호출하면 OpenAI API 는 401 을 돌려준다. 401 을 받으면 프록시/인증서 경로가 정상이다.
    # (프록시가 막으면 응답이 없거나 403/407 이 온다)
    $name = 'OpenAI API -> api.openai.com'
    $options = @{ Uri = 'https://api.openai.com/v1/models'; UseBasicParsing = $true; TimeoutSec = 20; ErrorAction = 'Stop' }
    if ($ApplyProxy) { $options.Proxy = $ProxyUrl; $options.ProxyUseDefaultCredentials = $true }
    $status = $null
    try {
        $status = [int](Invoke-WebRequest @options).StatusCode
    } catch {
        if ($_.Exception.PSObject.Properties['Response'] -and $_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode }
        $message = $_.Exception.Message
    }
    if ($status -eq 401 -or $status -eq 200) { Add-Result $name 'OK' "HTTP $status (연결 정상)" }
    elseif ($status) { Add-Result $name 'WARN' "HTTP $status - 프록시에서 차단되었을 수 있음" }
    else { Add-Result $name 'FAIL' $message }
}

# ---------------------------------------------------------------------------
# -Undo
# ---------------------------------------------------------------------------
function Invoke-Undo {
    Write-Section '프록시 / 인증서 설정 되돌리기'
    $backup = Get-Backup

    foreach ($name in @('HTTP_PROXY', 'HTTPS_PROXY')) {
        $current = Get-UserEnv $name
        if ($backup.ContainsKey("env:$name")) {
            Set-UserEnv $name $backup["env:$name"]
            if ($backup["env:$name"]) { Add-Result "환경변수 $name" 'FIXED' "이전 값 $($backup["env:$name"]) 으로 복원" }
            else { Add-Result "환경변수 $name" 'FIXED' '삭제' }
        } elseif (Test-SameProxy $current $Proxy) {
            Set-UserEnv $name $null
            Add-Result "환경변수 $name" 'FIXED' '삭제'
        } else {
            Add-Result "환경변수 $name" 'SKIP' '변경할 것 없음'
        }
    }

    $nodeOptions = Get-UserEnv 'NODE_OPTIONS'
    if ($backup.ContainsKey('env:NODE_OPTIONS')) {
        Set-UserEnv 'NODE_OPTIONS' $backup['env:NODE_OPTIONS']
        Add-Result '환경변수 NODE_OPTIONS' 'FIXED' '이전 값으로 복원'
    } elseif ($nodeOptions -match '(^|\s)--use-system-ca(\s|$)') {
        $rest = (($nodeOptions -replace '(^|\s)--use-system-ca(?=\s|$)', ' ') -replace '\s+', ' ').Trim()
        Set-UserEnv 'NODE_OPTIONS' $rest
        Add-Result '환경변수 NODE_OPTIONS' 'FIXED' '--use-system-ca 제거'
    } else {
        Add-Result '환경변수 NODE_OPTIONS' 'SKIP' '변경할 것 없음'
    }

    if (Get-Command -Name 'npm' -CommandType Application -ErrorAction SilentlyContinue) {
        foreach ($key in @('proxy', 'https-proxy')) {
            $current = Get-LastLine (Invoke-Tool -Command 'npm' -Arguments "config get $key").StdOut
            if ($backup.ContainsKey("npm:$key")) {
                if ($backup["npm:$key"]) { [void](Invoke-Tool -Command 'npm' -Arguments "config set $key $($backup["npm:$key"])") }
                else { [void](Invoke-Tool -Command 'npm' -Arguments "config delete $key") }
                Add-Result "npm $key" 'FIXED' '복원'
            } elseif ($current -match '^https?://' -and (Test-SameProxy $current $ProxyUrl)) {
                [void](Invoke-Tool -Command 'npm' -Arguments "config delete $key")
                Add-Result "npm $key" 'FIXED' '삭제'
            }
        }
    }

    if (Get-Command -Name 'git' -CommandType Application -ErrorAction SilentlyContinue) {
        foreach ($key in @('http.sslBackend', 'http.schannelCheckRevoke')) {
            if (-not $backup.ContainsKey("git:$key")) { continue }
            if ($backup["git:$key"]) { [void](Invoke-Tool -Command 'git' -Arguments "config --global $key $($backup["git:$key"])") }
            else { [void](Invoke-Tool -Command 'git' -Arguments "config --global --unset $key") }
            Add-Result "git $key" 'FIXED' '복원'
        }
    }

    if (Test-SameProxy (Get-WinHttpProxy) $ProxyHostPort) {
        [void](Invoke-Elevated -FilePath 'netsh.exe' -Arguments 'winhttp reset proxy')
        if (Get-WinHttpProxy) { Add-Result 'WinHTTP 프록시' 'FAIL' '관리자 PowerShell 에서 netsh winhttp reset proxy 실행' }
        else { Add-Result 'WinHTTP 프록시' 'FIXED' '직접 연결로 복원' }
    }

    Remove-Item -Path $BackupFile -ErrorAction SilentlyContinue
    Write-Host ''
    Write-Host '  새로 여는 CMD / PowerShell / VS Code 창부터 적용됩니다.' -ForegroundColor Yellow
}

# 테스트에서 함수만 불러올 때(dot-source)는 여기서 멈춘다.
if ($MyInvocation.InvocationName -eq '.') { return }

# ===========================================================================
# 실행
# ===========================================================================
if ($env:OS -ne 'Windows_NT') {
    Write-Host '이 스크립트는 Windows 전용입니다.' -ForegroundColor Red
    exit 2
}

$ProxyHostPort = ConvertTo-HostPort $Proxy
if ($ProxyHostPort -notmatch '^[^:/\s]+:\d+$') {
    Write-Host "프록시 주소 형식이 올바르지 않습니다: $Proxy  (예: 168.219.61.252:8080)" -ForegroundColor Red
    exit 2
}
$ProxyHost = $ProxyHostPort.Split(':')[0]
$ProxyPort = [int]$ProxyHostPort.Split(':')[1]
$ProxyUrl = "http://$ProxyHostPort"
$BackupFile = Join-Path $env:USERPROFILE '.practice-setup-backup.json'
$script:IsAdmin = $false
try {
    $script:IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
} catch { }

$LogFile = Join-Path $env:TEMP ('practice-setup-{0}.log' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
try { Start-Transcript -Path $LogFile -ErrorAction Stop | Out-Null } catch { $LogFile = $null }
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
Update-SessionPath
$env:PYTHONIOENCODING = 'utf-8'   # 이 창에서 실행하는 python 출력만 UTF-8 로 (시스템 설정은 바꾸지 않음)

$mode = '대화형 (항목마다 확인)'
if ($Undo) { $mode = '되돌리기 (-Undo)' }
elseif ($CheckOnly) { $mode = '점검만 (변경 없음)' }
elseif ($Yes) { $mode = '자동 (묻지 않고 진행)' }

Write-Host ''
Write-Host '============================================================' -ForegroundColor Cyan
Write-Host '  실습 환경 점검 / 설정  (Git, Python, Node.js, Codex CLI)' -ForegroundColor Cyan
Write-Host '============================================================' -ForegroundColor Cyan
Write-Host "  모드       : $mode"
if ($SkipProxy) { Write-Host '  프록시     : 설정 안 함 (-SkipProxy)' } else { Write-Host "  프록시     : $Proxy" }
Write-Host "  PowerShell : $($PSVersionTable.PSVersion)"
if ($script:IsAdmin) {
    Write-Host '  ! 관리자 권한으로 실행 중입니다. 다른 관리자 계정으로 실행했다면 설정이 그 계정에 적용됩니다.' -ForegroundColor Yellow
}

if ($Undo) {
    Invoke-Undo
    if ($LogFile) { try { Stop-Transcript | Out-Null } catch { } }
    exit 0
}

# --- 1. 프록시 / 인증서 환경변수 ---------------------------------------------
Write-Section '1. 프록시 환경변수'
$ApplyProxy = -not $SkipProxy
if ($ApplyProxy) {
    if (Test-TcpPort -HostName $ProxyHost -Port $ProxyPort) {
        Add-Result '프록시 서버 연결' 'OK' "$ProxyHostPort 응답"
    } else {
        Add-Result '프록시 서버 연결' 'WARN' "$ProxyHostPort 에 연결할 수 없음 (사내망 연결 확인)"
        if (-not $CheckOnly -and -not (Confirm-Step '사외망에서는 프록시를 설정하면 인터넷이 안 될 수 있습니다. 그래도 설정할까요?' -DefaultNo)) {
            $ApplyProxy = $false
        }
    }
}
if ($ApplyProxy) {
    Set-ProxyEnv 'HTTP_PROXY'
    Set-ProxyEnv 'HTTPS_PROXY'
} else {
    Add-Result '프록시 환경변수' 'SKIP' '프록시 설정 건너뜀'
}

# --- 2. Git ------------------------------------------------------------------
Write-Section '2. Git'
$git = Assert-Tool -Name 'Git' -Command 'git' -MinVersion $Req.GitMin -WingetId $Req.WingetGit -Url $Urls.Git
$gitOk = ($git -and $git.Version -and $git.Version -ge $Req.GitMin)
if ($gitOk -and $ApplyProxy) {
    $gitProxy = Get-LastLine (Invoke-Tool -Command 'git' -Arguments 'config --global --get http.proxy').StdOut
    if ($gitProxy -and -not (Test-SameProxy $gitProxy $Proxy)) {
        Add-Result 'git http.proxy' 'WARN' "$gitProxy 가 환경변수보다 우선 적용됨 -> git config --global --unset http.proxy"
    }
}

# --- 3. Python ---------------------------------------------------------------
Write-Section '3. Python'
$python = Test-Python

# --- 4. Node.js / npm --------------------------------------------------------
Write-Section '4. Node.js / npm'
$nodeOptions = Get-EffectiveEnv 'NODE_OPTIONS'
# 오래된 Node 는 --use-system-ca 를 몰라 실행 자체가 안 되므로, 버전 확인 전에는 비워 둔다.
Set-ProcessEnv 'NODE_OPTIONS' $null
$node = Assert-Tool -Name 'Node.js' -Command 'node' -MinVersion $Req.NodeMin -WingetId $Req.WingetNode -Url $Urls.Node -Note 'NODE_OPTIONS=--use-system-ca 지원'
$nodeTooOld = ($node -and $node.Version -and $node.Version -lt $Req.NodeMin)
$hasCaFlag = ($nodeOptions -match '(^|\s)--use-system-ca(\s|$)')

if ($nodeTooOld) {
    if ($hasCaFlag) {
        Add-Result 'NODE_OPTIONS' 'FAIL' "--use-system-ca 가 설정되어 있지만 Node $($node.Version) 은 이 옵션을 몰라 node/npm/codex 가 실행되지 않음 -> Node.js 업그레이드"
    } else {
        Add-Result 'NODE_OPTIONS' 'FAIL' "Node.js 를 $($Req.NodeMin) 이상으로 업그레이드한 뒤 다시 실행하세요"
    }
} elseif ($hasCaFlag) {
    Add-Result 'NODE_OPTIONS' 'OK' $nodeOptions
} elseif ($CheckOnly) {
    Add-Result 'NODE_OPTIONS' 'FAIL' '--use-system-ca 미설정'
} else {
    $newOptions = ("$nodeOptions --use-system-ca").Trim()
    Save-Backup 'env:NODE_OPTIONS' (Get-UserEnv 'NODE_OPTIONS')
    Set-UserEnv 'NODE_OPTIONS' $newOptions
    $nodeOptions = $newOptions
    Add-Result 'NODE_OPTIONS' 'FIXED' $newOptions
}
if (-not $nodeTooOld) { Set-ProcessEnv 'NODE_OPTIONS' $nodeOptions }

$npm = Get-ToolVersion -Command 'npm'
if ($npm -and $npm.Version) {
    Add-Result 'npm' 'OK' "$($npm.Version)"
    if ($ApplyProxy) { Set-NpmProxy }
    $npmPrefix = Get-LastLine (Invoke-Tool -Command 'npm' -Arguments 'prefix -g').StdOut
    if ($npmPrefix) {
        if (Test-InPath $npmPrefix) {
            Add-Result 'npm 전역 설치 경로 PATH' 'OK' $npmPrefix
        } elseif ($CheckOnly) {
            Add-Result 'npm 전역 설치 경로 PATH' 'FAIL' "$npmPrefix 가 PATH 에 없음"
        } else {
            Add-UserPath -Dirs @($npmPrefix)
            Add-Result 'npm 전역 설치 경로 PATH' 'FIXED' "$npmPrefix 추가"
        }
    }
} else {
    $npm = $null
    if ($node -and $node.Version) { Add-Result 'npm' 'FAIL' 'npm 을 찾을 수 없음 -> Node.js 재설치' }
    else { Add-Result 'npm' 'SKIP' 'Node.js 설치 후 다시 실행' }
}

# --- 5. Codex CLI ------------------------------------------------------------
Write-Section '5. Codex CLI'
$codex = Get-ToolVersion -Command 'codex'
$codexOk = ($codex -and $codex.Version)
if (-not $npm) {
    if ($codexOk) { Add-Result 'Codex CLI' 'OK' "$($codex.Version)" }
    else { Add-Result 'Codex CLI' 'FAIL' 'npm 이 없어 설치할 수 없음 -> Node.js 먼저 설치' }
} else {
    $latest = $null
    $view = Invoke-Tool -Command 'npm' -Arguments "view $($Req.CodexPackage) version --fetch-retries=0 --fetch-timeout=20000" -TimeoutSec 60
    if ($view -and $view.ExitCode -eq 0 -and (Get-LastLine $view.StdOut) -match '^(\d+\.\d+\.\d+)$') { $latest = [version]$Matches[1] }

    if (-not $codexOk) {
        if ($CheckOnly) {
            Add-Result 'Codex CLI' 'FAIL' "설치되어 있지 않음 -> npm install -g $($Req.CodexPackage)"
        } elseif (Confirm-Step "Codex CLI 를 설치할까요? (npm install -g $($Req.CodexPackage))") {
            [void](Install-NpmGlobal $Req.CodexPackage)
            $codex = Get-ToolVersion -Command 'codex'
            $codexOk = ($codex -and $codex.Version)
            if ($codexOk) { Add-Result 'Codex CLI' 'FIXED' "$($codex.Version) 설치 완료" }
            else { Add-Result 'Codex CLI' 'FAIL' '설치 실패 -> 위 npm 오류 확인 (프록시/인증서 설정 후 새 창에서 다시 시도)' }
        } else {
            Add-Result 'Codex CLI' 'FAIL' '설치되어 있지 않음'
        }
    } elseif ($latest -and $codex.Version -lt $latest) {
        if (Confirm-Step "Codex CLI $($codex.Version) -> 최신 $latest 으로 업데이트할까요?") {
            [void](Install-NpmGlobal "$($Req.CodexPackage)@latest")
            $codex = Get-ToolVersion -Command 'codex'
            if ($codex -and $codex.Version -and $codex.Version -ge $latest) { Add-Result 'Codex CLI' 'FIXED' "$($codex.Version) 로 업데이트" }
            else { Add-Result 'Codex CLI' 'WARN' "업데이트 실패 (현재 $($codex.Version))" }
        } else {
            Add-Result 'Codex CLI' 'WARN' "$($codex.Version) (최신 $latest) -> npm install -g $($Req.CodexPackage)@latest"
        }
    } else {
        Add-Result 'Codex CLI' 'OK' "$($codex.Version)"
    }
}
if ($codexOk) {
    $codexHome = $env:CODEX_HOME
    if (-not $codexHome) { $codexHome = Join-Path $env:USERPROFILE '.codex' }
    if (Test-Path (Join-Path $codexHome 'auth.json')) { Add-Result 'Codex 로그인' 'OK' '로그인 정보 있음' }
    else { Add-Result 'Codex 로그인' 'WARN' '아직 로그인 전 -> 새 창에서 codex 실행 후 로그인' }
}

# --- 6. PowerShell 실행 정책 -------------------------------------------------
Write-Section '6. PowerShell 실행 정책'
Test-ExecutionPolicy

# --- 7. WinHTTP 프록시 (관리자) ----------------------------------------------
Write-Section '7. WinHTTP 시스템 프록시 (관리자 권한)'
if ($ApplyProxy) { Set-WinHttpProxy } else { Add-Result 'WinHTTP 프록시' 'SKIP' '프록시 설정 건너뜀' }

# --- 8. 연결 테스트 ----------------------------------------------------------
Write-Section '8. 네트워크 연결 테스트'
$env:GIT_TERMINAL_PROMPT = '0'
if ($gitOk) { Test-GitConnection } else { Add-Result 'Git -> github.com' 'SKIP' 'Git 설치 후 다시 실행' }
if ($npm) { Test-NpmConnection } else { Add-Result 'npm -> registry.npmjs.org' 'SKIP' 'Node.js 설치 후 다시 실행' }
if ($python) { Test-PipConnection } else { Add-Result 'pip -> pypi.org' 'SKIP' 'Python 설치 후 다시 실행' }
Test-OpenAIConnection

# --- 요약 --------------------------------------------------------------------
$count = @{}
foreach ($status in @('OK', 'FIXED', 'WARN', 'FAIL', 'SKIP')) {
    $count[$status] = @($script:Results | Where-Object { $_.Status -eq $status }).Count
}
Write-Host ''
Write-Host '============================================================' -ForegroundColor Cyan
Write-Host ('  결과: 정상 {0} / 이번에 설정 {1} / 확인 필요 {2} / 실패 {3}' -f $count.OK, $count.FIXED, $count.WARN, $count.FAIL)
Write-Host '============================================================' -ForegroundColor Cyan
foreach ($r in @($script:Results | Where-Object { $_.Status -eq 'FAIL' -or $_.Status -eq 'WARN' })) {
    Write-Host ('  [{0,-5}] ' -f $r.Status) -ForegroundColor ($StatusColor[$r.Status]) -NoNewline
    Write-Host "$($r.Item) - $($r.Detail)"
}

Write-Host ''
Write-Host '  다음 단계' -ForegroundColor White
Write-Host '   1. 열려 있는 CMD / PowerShell / VS Code 를 모두 닫고 새로 여세요. (환경변수는 새 창부터 적용)'
Write-Host '   2. 새 창에서 setup-env.cmd -CheckOnly 로 다시 확인하세요.'
Write-Host '   3. 새 창에서 codex 를 실행해 로그인하세요.'
Write-Host "   안내 페이지: $($Req.GuideUrl)"
if ($LogFile) { Write-Host "   실행 기록  : $LogFile" -ForegroundColor DarkGray }

if ($LogFile) { try { Stop-Transcript | Out-Null } catch { } }
if ($count.FAIL -gt 0) { exit 1 }
exit 0

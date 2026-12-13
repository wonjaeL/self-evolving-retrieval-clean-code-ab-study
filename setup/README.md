# 실습 환경 설정 가이드 (Windows)

실습에는 아래 프로그램과 사내 프록시·인증서 설정이 필요합니다.
**실습 시작 전에 `setup-env.cmd`를 한 번 실행**하면 빠진 항목을 점검하고 대부분 자동으로 설정합니다.

| 항목 | 필요 조건 | 확인 명령 (새 CMD 창) |
|---|---|---|
| Git | 2.30 이상 | `git --version` |
| Python | 3.10 이상 (3.12 권장) | `python --version` |
| Node.js | **22.15 이상** (LTS 권장) | `node --version` |
| Codex CLI | 최신 버전 | `codex --version` |
| 프록시·인증서 | `HTTP_PROXY`, `HTTPS_PROXY`, `NODE_OPTIONS` | `set HTTP` / `echo %NODE_OPTIONS%` |

> Node.js가 22.15보다 낮으면 `NODE_OPTIONS=--use-system-ca`를 인식하지 못해 `node`, `npm`, `codex`가
> 모두 실행되지 않습니다. 반드시 Node.js를 먼저 확인하세요.

## 1. 자동 점검·설정 (권장)

1. 파일 받기
   - Git이 없으면: 이 저장소 GitHub 페이지에서 **Code → Download ZIP** 후 **압축을 모두 해제**
   - Git이 있으면: `git clone https://github.com/wonjaeL/self-evolving-retrieval-clean-code-ab-study.git`
2. `setup` 폴더의 **`setup-env.cmd`를 더블클릭**합니다.
   - 관리자 권한으로 실행하지 않아도 됩니다. 관리자 권한이 필요한 단계(WinHTTP 프록시)에서만 UAC 창이 뜨니 **[예]**를 누르세요.
   - "Windows의 PC 보호" 또는 보안 경고 창이 뜨면 **추가 정보 → 실행**을 누르세요.
3. 빠진 프로그램은 설치할지 묻습니다. `Y` 또는 Enter를 누르면 winget으로 설치합니다.
4. 마지막 결과 요약에서 `FAIL` 항목을 확인하고, 아래 [2. 수동 설정](#2-수동-설정-스크립트가-실패했을-때)의 해당 항목을 따라 하세요.
5. **열려 있는 CMD, PowerShell, VS Code를 모두 닫고 새로 연 뒤** `codex`를 실행해 로그인합니다.

결과 표시: `OK` 정상 · `FIXED` 이번에 설정/설치함 · `WARN` 확인 필요 · `FAIL` 조치 필요 · `SKIP` 건너뜀

추가 옵션 (CMD에서 `setup` 폴더로 이동한 뒤 실행):

| 명령 | 동작 |
|---|---|
| `setup-env.cmd -CheckOnly` | 아무것도 바꾸지 않고 점검만 |
| `setup-env.cmd -Yes` | 묻지 않고 모두 설치·설정 |
| `setup-env.cmd -SkipProxy` | 프록시 설정 없이 프로그램만 점검·설치 (사외망) |
| `setup-env.cmd -Undo` | 이 스크립트가 바꾼 프록시·인증서 설정을 원래대로 (사외망에서 인터넷이 안 될 때) |

실행 기록은 `%TEMP%\practice-setup-날짜-시간.log`에 남습니다. 도움을 요청할 때 이 파일을 함께 보내 주세요.

### 스크립트가 하는 일

| 단계 | 내용 | 비고 |
|---|---|---|
| 1 | `HTTP_PROXY`, `HTTPS_PROXY` 사용자 환경변수 설정 | `setx`와 같은 위치에 저장. 프록시 서버 연결도 확인 |
| 2 | Git 확인·설치 | |
| 3 | Python 확인·설치 | PATH 누락, Microsoft Store 별칭 문제 감지 |
| 4 | Node.js 확인·설치, `NODE_OPTIONS=--use-system-ca`, npm 프록시 | 기존 `NODE_OPTIONS` 값은 유지하고 뒤에 추가 |
| 5 | Codex CLI 설치·업데이트 | `npm install -g @openai/codex` |
| 6 | PowerShell 실행 정책 `RemoteSigned` (현재 사용자) | PowerShell에서 `codex`가 막히지 않도록 |
| 7 | WinHTTP 시스템 프록시 (관리자) | 이미 다른 프록시가 있으면 바꾸지 않음 |
| 8 | Git, npm, pip, OpenAI API 연결 테스트 | Git 인증서 오류 시 `schannel` 전환 제안 |

## 2. 수동 설정 (스크립트가 실패했을 때)

### 2-1. Git

- <https://git-scm.com/download/win>에서 받아 기본 옵션으로 설치
  - "Choosing HTTPS transport backend" 단계에서 **Use the native Windows Secure Channel library**를 고르면 사내 인증서 오류를 피할 수 있습니다.
- 또는 `winget install --id Git.Git -e`

### 2-2. Python

- <https://www.python.org/downloads/windows/>에서 3.12 설치
- 설치 첫 화면에서 **"Add python.exe to PATH" 체크** (필수)
- 또는 `winget install --id Python.Python.3.12 -e`
- `python`을 입력했을 때 Microsoft Store가 열리면:
  **설정 → 앱 → 고급 앱 설정 → 앱 실행 별칭**에서 `python.exe`, `python3.exe`를 끄세요.

### 2-3. Node.js

- <https://nodejs.org/ko/download>에서 **LTS** 버전(22.15 이상) 설치
- 또는 `winget install --id OpenJS.NodeJS.LTS -e`

### 2-4. 프록시·인증서 환경변수 (CMD)

CMD 창에서 실행합니다.

```bat
setx NODE_OPTIONS --use-system-ca
setx HTTP_PROXY "168.219.61.252:8080"
setx HTTPS_PROXY "168.219.61.252:8080"

rem npm은 http:// 가 붙은 주소만 인식하므로 따로 설정합니다
npm config set proxy http://168.219.61.252:8080
npm config set https-proxy http://168.219.61.252:8080
```

- `setx`는 **새로 여는 창부터** 적용됩니다. 실행한 뒤 창을 닫고 새로 여세요.
- `NODE_OPTIONS`에 이미 다른 값이 있으면 `setx NODE_OPTIONS "기존값 --use-system-ca"`처럼 함께 적으세요.
- npm 설정을 하지 않으면 `npm install` 시 `npm error Invalid URL`이 납니다.

### 2-5. 관리자 PowerShell 설정 (Codex CLI)

시작 메뉴에서 **PowerShell 우클릭 → 관리자 권한으로 실행** 후:

```powershell
# 시스템(WinHTTP) 프록시
netsh winhttp set proxy proxy-server="168.219.61.252:8080" bypass-list="<local>;localhost;127.0.0.1"
netsh winhttp show proxy

# PowerShell에서 codex / npm 명령이 막히지 않도록 (현재 사용자만)
Set-ExecutionPolicy -Scope CurrentUser RemoteSigned -Force
```

### 2-6. Codex CLI

2-4 설정 후 **새** CMD 창에서:

```bat
npm install -g @openai/codex
codex --version
codex
```

처음 실행하면 로그인 화면이 나옵니다. 실습 진행자가 안내한 방법으로 로그인하세요.

## 3. 최종 확인

새 CMD 창에서 `setup-env.cmd -CheckOnly`를 실행해 모든 항목이 `OK`이면 준비가 끝난 것입니다.
직접 확인하려면:

```bat
git --version
python --version
node --version
npm ping
codex --version
echo %HTTP_PROXY% %HTTPS_PROXY% %NODE_OPTIONS%
```

## 4. 자주 겪는 문제

| 증상 | 해결 |
|---|---|
| `node: --use-system-ca is not allowed in NODE_OPTIONS` | Node.js가 22.15보다 낮음 → 2-3에 따라 LTS 설치 |
| `npm error Invalid URL` | npm 프록시에 `http://`가 없음 → 2-4의 `npm config` 두 줄 실행 |
| `codex.ps1 ... 이 시스템에서 스크립트를 실행할 수 없으므로` | 2-5의 `Set-ExecutionPolicy` 실행, 또는 CMD에서 `codex` 실행 |
| `python` 입력 시 Store가 열리거나 아무 반응이 없음 | 2-2의 앱 실행 별칭 끄기, PATH 확인 |
| Git `SSL certificate problem: unable to get local issuer certificate` | `git config --global http.sslBackend schannel` |
| 위 설정 뒤 Git `CRYPT_E_NO_REVOCATION_CHECK` | `git config --global http.schannelCheckRevoke false` |
| npm `UNABLE_TO_GET_ISSUER_CERT_LOCALLY`, `SELF_SIGNED_CERT_IN_CHAIN` | `NODE_OPTIONS`가 적용되지 않음 → 새 창에서 `echo %NODE_OPTIONS%` 확인 |
| pip `CERTIFICATE_VERIFY_FAILED` | pip 24.2 이상은 Windows 인증서 저장소를 사용 → 최신 Python 설치 또는 pip 업그레이드 |
| Python 코드(requests 등)에서 `CERTIFICATE_VERIFY_FAILED` | `pip install truststore` 후 코드 맨 앞에 `import truststore; truststore.inject_into_ssl()` |
| 설정했는데 그대로임 | 이미 열린 창과 VS Code에는 반영되지 않음 → 모두 닫고 다시 열기 |
| 사외망·집에서 인터넷 연결 오류 | `setup-env.cmd -Undo` (프록시 설정 원복) |

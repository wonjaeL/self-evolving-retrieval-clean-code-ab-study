# 실습 환경 설정 (Windows)

## 실행 방법

1. [`setup.cmd`](setup.cmd) 파일을 내려받습니다. (파일 화면 오른쪽 위 다운로드 버튼)
2. 내려받은 `setup.cmd`를 **더블클릭**합니다.
   - 설치 창이나 관리자 권한 확인 창이 뜨면 **[예]**를 누릅니다.
   - "Windows의 PC 보호" 창이 뜨면 **추가 정보 → 실행**을 누릅니다.
3. 끝나면 결과가 나옵니다.
   - **[완료]**: 열려 있는 CMD, PowerShell, VS Code를 모두 닫고 새로 연 뒤 `codex`를 실행해 로그인합니다.
   - **[확인 필요]**: 표시된 문제를 해결한 뒤 `setup.cmd`를 다시 실행합니다.

여러 번 실행해도 괜찮습니다. 이미 설치·설정된 항목은 건드리지 않고 건너뜁니다.

## 자동으로 하는 일

- Git, Python 3.10+, Node.js 22.15+, Codex CLI가 없으면 설치
- 환경변수 `HTTP_PROXY`, `HTTPS_PROXY`, `NODE_OPTIONS=--use-system-ca` 설정
- npm 프록시, PowerShell 실행 정책, WinHTTP 프록시(관리자) 설정
- 마지막에 Git, npm, pip, OpenAI 서버 연결 확인

## 직접 설정할 때

스크립트를 쓸 수 없으면 아래를 직접 실행합니다. Node.js는 **22.15 이상**이어야 합니다.
그보다 낮으면 `NODE_OPTIONS=--use-system-ca` 때문에 `node`와 `codex`가 실행되지 않습니다.

CMD:

```bat
setx NODE_OPTIONS --use-system-ca
setx HTTP_PROXY "168.219.61.252:8080"
setx HTTPS_PROXY "168.219.61.252:8080"
rem npm은 http:// 가 붙은 주소만 인식합니다
npm config set proxy http://168.219.61.252:8080
npm config set https-proxy http://168.219.61.252:8080
```

관리자 권한 PowerShell:

```powershell
netsh winhttp set proxy proxy-server="168.219.61.252:8080" bypass-list="<local>;localhost;127.0.0.1"
Set-ExecutionPolicy -Scope CurrentUser RemoteSigned -Force
```

새 CMD 창에서 Codex CLI 설치:

```bat
npm install -g @openai/codex
```

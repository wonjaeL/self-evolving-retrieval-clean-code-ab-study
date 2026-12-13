# Self-Evolving Retrieval: Technical Debt vs Clean Architecture A/B

실제 [`self-evolving-retrieval-edit`](https://github.com/wonjaeL/self-evolving-retrieval-edit)
프로젝트의 같은 commit(`ec9c70351d90f4467e6a81ff38e4f5e170eb6afd`)에서 두
worktree를 만든 뒤, 하나는 실행 가능한 중복과 거대 분기를 가진 **Debt** 구조로,
다른 하나는 Strategy·Factory·Application Service와 작은 책임 단위의 **Clean**
구조로 바꾸어 비교한 결과다.

이 저장소에는 비교 대상 전체 소스 대신 측정 결과, 클래스 다이어그램, 실제 코드
발췌 3쌍을 담았다.

> **실습 환경 설정:** Git, Python, Node.js, Codex CLI 설치와 사내 프록시 설정은
> [실습 환경 설정 가이드](setup/README.md)를 참고한다. Windows에서는
> `setup/setup-env.cmd`를 실행하면 빠진 항목을 점검하고 자동으로 설정한다.

## 핵심 결과

| 지표 | Debt | Clean | Clean 차이 |
|---|---:|---:|---:|
| Active `framework` production effective LOC | 7,400 | 5,602 | **24.3% 감소** |
| 복합 ensemble 기능 production 순증 LOC | 1,165 | 720 | **38.2% 감소** |
| 기능 추가 context + patch token proxy | 23,213 | 16,205 | **30.2% 감소** |
| 기능 추가 workflow-turn proxy | 11 | 9 | **18.2% 감소** |
| 5개 코드 탐색 context token proxy | 5,753 | 3,654 | **36.5% 감소** |
| 5개 코드 탐색 turn proxy | 33 | 26 | **21.2% 감소** |

동작 동등성은 양쪽에서 같은 36개 회귀 테스트가 통과했고, score·ranking·trace를
포함한 5,793-byte cross-worktree JSON fingerprint가 byte 단위로 일치하는 것으로
확인했다.

> Token과 turn은 모델의 실제 청구 telemetry가 아니다. Token은 `cl100k_base`로
> 계산한 코드 context/patch proxy이고, turn은 독립 변경 영역 또는 검색 후 읽어야
> 하는 chunk 수에 기반한 재현 가능한 workflow proxy다.

## 문서

- [종합 측정 결과와 방법](docs/MEASUREMENTS.md)
- [Debt 클래스 다이어그램](docs/DEBT_CLASS_DIAGRAM.md)
- [Clean 클래스 다이어그램](docs/CLEAN_CLASS_DIAGRAM.md)
- [구조를 대표하는 실제 코드 샘플 3쌍](docs/STRUCTURE_CODE_SAMPLES.md)

## 해석

전체 repository LOC 차이는 3.6%로 작아 보이지만, 실행 경로 밖의 대규모 실험·분석
코드가 양쪽에 공통으로 존재하기 때문이다. 실제 변경 대상인 active `framework`
production에서는 debt가 clean보다 1,798 effective LOC, 즉 32.1% 더 크다.

이 실험이 지지하는 주장은 “clean code는 언제나 모든 지표에서 우월하다”가 아니다.
동일한 동작과 테스트 범위를 유지한 이번 구조에서는 중복 실행 경로를 제거하고
변경 이유별 확장점을 만든 결과, 복합 기능 추가와 관련 코드 탐색에서 변경량과 읽기
context가 모두 감소했다는 것이다.

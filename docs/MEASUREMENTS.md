# 종합 측정 결과

## 1. 비교 설계

두 구현은 원본 프로젝트의 동일 commit
`ec9c70351d90f4467e6a81ff38e4f5e170eb6afd`에서 출발했다.

- **Debt:** 실제 CLI가 canonical 구현의 복제본을 호출하게 하고, preset 조립,
  orchestration, editor, score normalization/fusion을 여러 실행 영역에 반복했다.
- **Clean:** CLI adapter, application service, policy factory, scoring strategy,
  ensemble normalization/fusion strategy를 변경 이유별 경계로 분리했다.
- **통제:** 같은 기능 계약과 같은 테스트를 적용했다. `archive/`를 인위적으로
  늘리거나 삭제해 LOC 차이를 만들지 않았다.

## 2. 현재 구조 크기

### 전체 repository source

Python, Shell, JavaScript 소스를 집계했다. `Effective LOC`는 빈 줄과 순수 주석
행을 제외한다.

| 지표 | Debt | Clean | 차이 |
|---|---:|---:|---:|
| Source files | 722 | 737 | Clean +15 |
| Physical LOC | 59,457 | 57,407 | Debt +2,050 |
| Effective LOC | **51,763** | **49,957** | Debt +1,806 (**+3.6%**) |
| 평균 Python file effective LOC | 102.51 | 95.53 | Debt +7.3% |
| 평균 class physical LOC | 47.33 | 41.56 | Debt +13.9% |
| 평균 callable physical LOC | 16.07 | 15.16 | Debt +6.0% |

### Active `framework` production

실제 구조 비교의 주 지표다. `framework/runs`와 테스트 파일은 제외한다. 평균
callable에는 함수와 메서드가 모두 포함된다.

| 지표 | Debt | Clean | 차이 |
|---|---:|---:|---:|
| Production source files | 35 | 50 | Clean +15 |
| Effective LOC | **7,400** | **5,602** | Debt +1,798 (**+32.1%**) |
| 평균 production file effective LOC | **211.43** | **112.04** | Debt +88.7% |
| 평균 class physical LOC | **48.06** | **35.45** | Debt +35.6% |
| 평균 callable physical LOC | **19.56** | **13.93** | Debt +40.4% |
| Ensemble feature 최대 파일 LOC | 1,130 | 322 | Clean -71.5% |
| `EnsembleRetriever` class LOC | 931 | 301 | Clean -67.7% |
| 가장 큰 ensemble 핵심 method LOC | 184 | 74 | Clean -59.8% |

Clean은 파일 수가 더 많지만 파일·class·callable은 더 작다. Debt의 전체 저장소
차이가 3.6%에 그치는 이유는 약 50K LOC 중 상당 부분이 양쪽에 공통인 실행 경로
밖의 실험·분석 코드이기 때문이다.

## 3. 300+ LOC 복합 기능 추가

여러 실제 `DenseRetriever.score()` vector를 결합하는 resilient ensemble
retriever를 양쪽 production 경로에 추가했다.

- identity, min-max, sigmoid z-score, deterministic rank normalization
- weighted sum, weighted maximum, reciprocal-rank fusion
- source별 candidate 상한과 최소 source 동의 수
- fail-fast 또는 skip-failed, 최소 성공 source 수
- source contribution/failure trace
- score/retrieve batch API와 lifecycle 위임
- configuration 기반 multi-score-mode composition

### 변경 LOC

| 변경 영역 | Debt | Clean | Clean 감소 |
|---|---:|---:|---:|
| Production diff | +1,167 / -2 | +722 / -2 |  |
| Production 순증 | **1,165** | **720** | **38.2%** |
| Test 순증 | 297 | 297 | 동일 |
| 전체 순증 | **1,462** | **1,017** | **30.4%** |

양쪽 모두 production 순증 300 LOC 조건을 넘고, 동일한 297 LOC 테스트를 사용했다.
Clean의 감소분은 테스트 범위 축소가 아니라 production 구현 구조에서 나왔다.

### 기능 추가 token과 turn

| 지표 | Debt | Clean | Clean 감소 |
|---|---:|---:|---:|
| Governing context token proxy | 12,201 | 8,213 | 32.7% |
| Production patch token proxy | 8,266 | 5,246 | 36.5% |
| Test patch token proxy | 2,746 | 2,746 | 0% |
| 전체 patch token proxy | 11,012 | 7,992 | 27.4% |
| **Context + patch token proxy** | **23,213** | **16,205** | **30.2%** |
| **Workflow-turn proxy** | **11** | **9** | **18.2%** |

기능 추가 context는 안전한 변경을 위해 읽어야 하는 config, retriever contract,
composition point, 기존 테스트 style의 token 수다. Workflow turn은 독립 production
변경 영역, test 변경, 검증 pass를 합산한 구조적 작업 단위다.

Debt에서는 `score()` 125 LOC와 `_score_for_deep()` 125 LOC가 함수명 외 동일하고,
`score_with_trace()` 184 LOC와 `_score_with_trace_for_batch()` 184 LOC도 함수명 외
동일하다. `score_many()` 169 LOC에는 같은 normalization·fusion·failure logic이
한 번 더 존재한다. Clean에서는 모든 public API가 74 LOC `_execute()`를 공유한다.

## 4. 서로 다른 목적의 코드 탐색 5회

각 identifier를 다음 조건으로 한 번씩 검색했다.

```bash
rg -n --glob '*.py' --glob '!test_*.py' --glob '!runs/**' '<identifier>' framework
```

각 hit 앞뒤 8행을 같은 파일 안에서 병합해 chunk를 만들었다. Token은 병합된
chunk의 `cl100k_base` 수이고, turn은 `검색 1회 + 검토 chunk 수`다.

| 찾는 목적 | Debt: hit / chunk / LOC / token / turn | Clean: hit / chunk / LOC / token / turn |
|---|---:|---:|
| score normalizer 구현 | 29 / 12 / 342 / 2,842 / 13 | 14 / 9 / 178 / 1,572 / 10 |
| `failure_policy` 처리 | 10 / 8 / 148 / 1,243 / 9 | 6 / 4 / 80 / 830 / 5 |
| `SourceContribution` trace | 5 / 5 / 81 / 522 / 6 | 6 / 5 / 95 / 562 / 6 |
| `score_many` batch API | 1 / 1 / 17 / 169 / 2 | 1 / 1 / 17 / 133 / 2 |
| `ensemble_modes` composition | 5 / 2 / 54 / 977 / 3 | 3 / 2 / 45 / 557 / 3 |
| **합계** | **50 / 28 / 642 / 5,753 / 33** | **30 / 21 / 415 / 3,654 / 26** |

Clean은 전체 검색 context token을 36.5%, turn proxy를 21.2% 줄였다. 단,
`SourceContribution` 탐색은 clean이 더 작지 않았다. 모델과 serialization 책임이
명시적으로 분리되어 identifier가 한 곳 더 나타나는 반례도 결과에 그대로 포함했다.

## 5. 반복적인 score policy 5개 추가 보조 실험

완성된 debt/clean 구조에 conservative blend, aggressive blend, boosted max,
margin-gated, capped lift를 순서대로 추가한 별도 실험이다. 각 mode는 실제
NumPy/Torch score 경로에서 같은 결과를 내도록 구현했다.

| 지표 | Debt | Clean | Clean 감소 |
|---|---:|---:|---:|
| Production 순증 LOC | 80 | 34 | 57.5% |
| Test 순증 LOC | 26 | 26 | 동일 |
| 전체 순증 LOC | 106 | 60 | 43.4% |
| Production governing-context token proxy | 10,124 | 1,385 | 86.3% |
| 전체 patch token proxy | 1,393 | 772 | 44.6% |
| Workflow-turn proxy | 25 | 18 | 28.0% |

Clean도 첫 reusable policy를 만드는 단계에서는 비용이 들었다. 이후 mode는 이미
만들어진 `KeyLiftScoreMode` parameter와 factory mapping을 재사용했다. 선행 비용을
숨기지 않고 다섯 기능의 누적값에 포함했다.

## 6. 동작 동등성 검증

2026-08-06 현재 양쪽에서 다음 명령을 다시 실행했다.

```bash
python -m unittest \
  framework.test_retriever_modes \
  framework.test_pipeline_orchestration \
  framework.test_ensemble_retriever
```

| 검증 | Debt | Clean |
|---|---:|---:|
| LLM-free regression tests | 36 / 36 passed | 36 / 36 passed |
| Ensemble contract test source | 동일한 297 LOC | 동일한 297 LOC |
| Cross-worktree JSON fingerprint | 5,793 bytes | byte-identical |
| `git diff --check` / `py_compile` | passed | passed |

Fingerprint는 min-max/weighted-sum, rank/maximum, identity/RRF, candidate
limit, minimum-source agreement, skip-failed trace, two-query batch 결과의 score,
ranking, contribution, failure 정보를 포함한다.

## 7. 측정 한계

- 이 환경은 실제 LLM input/output·billable token과 대화 turn telemetry를 제공하지
  않는다. 따라서 token/turn은 위에서 정의한 **proxy**다.
- live embedding·LLM·corpus benchmark는 수행하지 않았다. 여기서 확인한 동등성은
  deterministic production code path, 수식, CPU/Torch 결과, orchestration이다.
- LOC가 작다는 사실만으로 설계 품질이 보장되지는 않는다. 이 비교에서는 동일한
  기능·테스트 조건에서 중복 변경 surface와 탐색 context가 함께 감소했는지를 본다.
- Debt는 자연 발생 프로젝트를 관찰한 것이 아니라, 같은 원본에서 전형적인 실행
  중복과 거대 분기를 의도적으로 만든 통제된 대비군이다.

# 구조를 대표하는 실제 코드 샘플 3쌍

아래 코드는 비교 worktree의 실제 production 구현에서 핵심 부분만 발췌했다. `...`는
설명과 관계없는 주변 코드 생략을 뜻한다. 샘플은 LOC를 극적으로 보이게 하는 가장
긴 파일이 아니라, 두 구조의 변경 방식 차이를 가장 잘 보여주는 세 지점을 골랐다.

## 1. Ensemble normalization과 fusion

### Debt: orchestration 안의 반복 분기

`framework/ensemble.py`의 `EnsembleRetriever.score()`는 source 수집, shape 검증,
candidate 선정, normalization, fusion, failure policy를 한 메서드에서 처리한다.

```python
normalized = np.zeros_like(raw, dtype=np.float64)
if self.config.normalizer == "identity":
    normalized[active] = raw[active]
elif self.config.normalizer == "minmax":
    values = raw[active]
    if values.size:
        low = float(values.min())
        spread = float(values.max()) - low
        if spread <= self.config.epsilon:
            normalized[active] = 1.0
        else:
            normalized[active] = (values - low) / spread
elif self.config.normalizer == "zscore":
    ...
elif self.config.normalizer == "rank":
    ...

contributions = []
for signal in signals:
    source = signal["source"]
    active = signal["active"]
    if self.config.fusion == "weighted_sum":
        contribution = np.where(
            active, source.weight * signal["normalized"], 0.0
        )
    elif self.config.fusion == "maximum":
        contribution = np.where(
            active, source.weight * signal["normalized"], -np.inf
        )
    else:
        contribution = np.where(
            active,
            source.weight / (self.config.rrf_k + signal["ranks"]),
            0.0,
        )
    contributions.append(contribution)
```

이 algorithm은 `score()`에만 있는 것이 아니다.

| 실행 영역 | LOC | 관계 |
|---|---:|---|
| `score()` | 125 | 기준 구현 |
| `_score_for_deep()` | 125 | 함수명 외 동일한 복제 |
| `score_with_trace()` | 184 | trace를 섞어 재구현 |
| `_score_with_trace_for_batch()` | 184 | 함수명 외 동일한 복제 |
| `score_many()` | 169 | batch loop 안에서 재구현 |

새 normalizer를 추가하거나 edge case를 수정하면 최대 다섯 실행 영역의 일관성을
확인해야 한다.

### Clean: Strategy와 단일 execution spine

`framework/ensemble/normalization.py`는 normalization 자체만 책임지는 abstract
contract를 둔다.

```python
class ScoreNormalizer(ABC):
    @abstractmethod
    def normalize(self, scores: np.ndarray, active: np.ndarray) -> np.ndarray:
        raise NotImplementedError


class MinMaxNormalizer(ScoreNormalizer):
    def __init__(self, epsilon: float) -> None:
        self._epsilon = epsilon

    def normalize(self, scores: np.ndarray, active: np.ndarray) -> np.ndarray:
        result = np.zeros_like(scores, dtype=np.float64)
        values = scores[active]
        if values.size == 0:
            return result
        low = float(values.min())
        spread = float(values.max()) - low
        if spread <= self._epsilon:
            result[active] = 1.0
        else:
            result[active] = (values - low) / spread
        return result
```

`EnsembleRetriever._execute()`는 구체 수식을 알지 않고 strategy에 위임한다.

```python
active, ranks = self._candidate_view(raw)
normalized = self._normalizer.normalize(raw, active)
signals.append(
    SourceSignal(source.name, source.weight, normalized, ranks, active)
)

...

contributions = tuple(
    self._fusion.contribution(signal) for signal in signals
)
fused = self._fusion.combine(contributions)
```

`score()`, `score_with_trace()`, `score_many()`는 이 74 LOC `_execute()`를 공유한다.
따라서 새 normalization algorithm은 `ScoreNormalizer` 구현과 factory mapping이라는
명시적 확장점에 들어가고, retrieval workflow 자체는 바뀌지 않는다.

**구조 효과:** 같은 복합 ensemble 기능에서 production 순증은 debt 1,165 LOC,
clean 720 LOC였고, 최대 class는 931 LOC에서 301 LOC로 줄었다.

## 2. NumPy/Torch score mode

### Debt: backend마다 mode branch 복제

`DenseRetriever.score()`의 NumPy 경로는 mode 수식을 직접 가진다.

```python
if self.mode == "capped-lift":
    lifted = np.maximum(base, key)
    out = np.where(has_key, np.minimum(lifted, base + 0.10), base)
    if self.ix.preserve_oneshot:
        osc = np.where(self.ix.has_oneshot, self.ix.oneshot_emb @ q_emb, -1e9)
        out = np.maximum(out, osc)
    return out
```

`DenseRetriever._score_gpu()`에는 같은 정책의 Torch 버전이 별도로 있다.

```python
if self.mode == "capped-lift":
    lifted = t.maximum(base, key)
    out = t.where(hk, t.minimum(lifted, base + 0.10), base)
    if mv_doc is not None:
        out = t.maximum(out, mv_doc)
    if ix.preserve_oneshot:
        out = t.maximum(out, t.where(hos, osc, t.full_like(osc, NEG)))
    return out.cpu().numpy()
```

mode 하나를 추가할 때 constructor validation, NumPy branch, Torch branch가 함께
늘어난다. 두 수식 중 하나만 수정되면 backend별 결과가 달라질 수 있다.

### Clean: backend-polymorphic Strategy

`ScoreMode` 구현은 NumPy와 Torch가 공통으로 제공하는 작은 helper를 사용한다.

```python
class ScoreMode(ABC):
    requires_threshold = False

    @abstractmethod
    def combine(self, base, key, has_key, threshold=None):
        raise NotImplementedError


class KeyLiftScoreMode(ScoreMode):
    def __init__(self, *, key_bias: float = 0.0, minimum_lift: float = 0.0,
                 maximum_lift: float | None = None) -> None:
        self._key_bias = key_bias
        self._minimum_lift = minimum_lift
        self._maximum_lift = maximum_lift

    def combine(self, base, key, has_key, threshold=None):
        adjusted_key = key + self._key_bias
        selected = _where(adjusted_key >= base + self._minimum_lift,
                          adjusted_key, base)
        if self._maximum_lift is not None:
            selected = _minimum(selected, base + self._maximum_lift)
        return _where(has_key, selected, base)
```

두 backend 경로는 같은 객체를 호출한다.

```python
# NumPy path
out = self._score_mode.combine(base, key, has_key, tau)

# Torch path
out = self._score_mode.combine(base, key, hk, tau_t)
```

`boosted-max`, `margin-gated`, `capped-lift`는 각각 bias, minimum lift, maximum lift
parameter로 같은 policy를 재사용한다.

**구조 효과:** score policy 5개 누적 추가에서 production 순증은 debt 80 LOC,
clean 34 LOC였고, 안전한 수정에 필요한 governing context token proxy는 10,124에서
1,385로 감소했다. 양쪽 모두 같은 CPU/Torch 회귀 테스트를 사용했다.

## 3. Pipeline preset 조립과 실행 진입점

### Debt: 두 개의 executable preset switch

`framework/pipeline/run.py`에 preset switch가 있다.

```python
def build_slots(preset, cov, sample):
    sig = S.Doc2QuerySignals(sample=sample)
    gen = S.EditorGenerator()
    ground = S.GroundMarginRefiner()
    union = S.UnionStorage()
    stop = S.CoverageQuota(cov)
    if preset == "random":
        return S.NullSignals(), S.RandomSelector(), gen, ground, union, stop
    if preset == "demand":
        return sig, S.DemandSelector(), gen, ground, union, stop
    ...
    if preset == "quality-first":
        refiner = S.RefinerChain(
            ground, S.QualityFloorRefiner(min_words=12)
        )
        return sig, S.DemandSelector(), gen, refiner, union, stop
```

실제 CLI가 호출하는 `framework/pipeline/legacy_spaghetti.py`에도 독립 switch가
있다.

```python
def build_slots(preset, cov, sample):
    sig = Doc2QuerySignals(sample=sample)
    gen = EditorGenerator()
    ground = GroundMarginRefiner()
    union = UnionStorage()
    stop = CoverageQuota(cov)
    if preset == "random":
        return NullSignals(), RandomSelector(), gen, ground, union, stop
    if preset == "demand":
        return sig, DemandSelector(), gen, ground, union, stop
    ...
    if preset == "quality-first":
        refiner = RefinerChain(ground, QualityFloorRefiner(min_words=12))
        return sig, DemandSelector(), gen, refiner, union, stop
```

두 함수는 비슷해 보이지만 서로 다른 import namespace를 사용하고 독립적으로
편집된다. 실제 entry point는 두 번째 함수를 호출하고, 첫 번째도 import 가능한
경로로 남아 있어 preset 변경 시 둘을 동기화해야 한다. 같은 이유로 CLI는 canonical
`Editor`와 `EvolveSpine` 대신 `LegacyEditor`와 `SpaghettiEvolveRunner`를 사용한다.

### Clean: Factory와 얇은 CLI adapter

`PresetFactory`가 조립 지식을 한 곳에 둔다.

```python
class PresetFactory:
    def create(self, preset: str, coverage_percent: int,
               signal_sample_size: int) -> PipelineSlots:
        parts = self._standard_parts(coverage_percent, signal_sample_size)
        recipes = self._recipes(parts, coverage_percent, signal_sample_size)
        try:
            return recipes[preset]()
        except KeyError as error:
            raise ValueError(f"unknown preset {preset}") from error

    def _recipes(self, parts, coverage_percent, signal_sample_size):
        return {
            "random": lambda: self._slots(
                parts, strategies.RandomSelector(),
                signal=strategies.NullSignals(),
            ),
            "demand": lambda: self._slots(parts, strategies.DemandSelector()),
            "quality-first": lambda: self._demand_with_quality_floor(parts, 12),
            ...
        }
```

CLI module은 application service로 위임한다.

```python
def main(argv=None):
    from framework.application.runtime import main as application_main
    return application_main(argv)
```

`PipelineApplication.execute()`는 load → context composition → baseline evaluation →
slot creation → spine execution → output persistence의 순서를 조정하고, 각 단계의
세부 구현은 목적별 메서드와 component에 맡긴다.

**구조 효과:** `quality-first` preset 하나를 완성된 두 구조에 추가했을 때
production 변경은 debt +6 LOC(두 switch), clean +1 LOC(factory recipe)였다. Clean
구조는 compatibility adapter를 유지하면서도 preset 지식의 source of truth를 하나로
제한한다.

## 세 샘플의 공통점

| 변화 축 | Debt | Clean |
|---|---|---|
| Ensemble algorithm | public API별 알고리즘 복제 | Strategy + 단일 `_execute()` |
| Retrieval backend | NumPy/Torch별 mode 복제 | 공통 `ScoreMode` |
| Pipeline preset | 두 switch와 forked runner | `PresetFactory` + application service |

Clean 쪽의 핵심은 “class를 많이 만든 것”이 아니라 **변화가 독립적인 세 축을 각각
한 곳에서 수정할 수 있게 만든 것**이다. 이 경계가 기능 추가 LOC뿐 아니라 관련
코드를 찾고 읽는 context도 줄였다.

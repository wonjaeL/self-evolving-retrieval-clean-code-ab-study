# Clean 구조 클래스 다이어그램

아래 다이어그램은 실제 실행 흐름과 주요 확장 경계를 중심으로 그린 구조도다. CLI,
application orchestration, pipeline policy 조립, retrieval scoring, ensemble fusion이
서로 다른 변경 이유를 갖도록 분리되어 있다.

```mermaid
classDiagram
    direction LR

    class PipelineRun {
      +main(argv)
      +build_slots(...)
    }
    class PipelineApplication {
      +execute(request)
      -_load_evaluation_set()
      -_build_context()
      -_build_slots()
      -_write_outputs()
    }
    class RunRequest
    class EvaluationSet
    class PresetFactory {
      +create(preset, coverage, sample) PipelineSlots
      -_recipes(...)
      -_demand_with_quality_floor(...)
    }
    class PipelineSlots
    class EvolveSpine {
      +run()
      +_run_round()
    }
    class SignalSource {
      <<abstract>>
    }
    class DocSelector {
      <<abstract>>
    }
    class ViewGenerator {
      <<abstract>>
    }
    class ViewRefiner {
      <<abstract>>
    }
    class StoragePolicy {
      <<abstract>>
    }
    class StopPolicy {
      <<abstract>>
    }
    class Doc2QuerySignals
    class DemandSelector
    class EditorGenerator
    class RefinerChain
    class UnionStorage
    class CoverageQuota
    class DenseRetriever
    class ScoreMode {
      <<abstract>>
      +combine(...)
    }
    class MaxViewScoreMode
    class GatedScoreMode
    class BlendScoreMode
    class KeyOnlyScoreMode
    class KeyLiftScoreMode
    class EnsembleRetriever {
      +score(...)
      +score_with_trace(...)
      +score_many(...)
      -_execute(...) 74 LOC
    }
    class EnsembleConfig
    class EnsembleSource
    class ScoreNormalizer {
      <<abstract>>
      +normalize(...)
    }
    class FusionStrategy {
      <<abstract>>
      +contribution(...)
      +combine(...)
    }
    class MinMaxNormalizer
    class RankNormalizer
    class WeightedSumFusion
    class ReciprocalRankFusion

    PipelineRun --> PipelineApplication : delegates
    PipelineApplication --> RunRequest
    PipelineApplication --> EvaluationSet
    PipelineApplication --> PresetFactory
    PipelineApplication --> EvolveSpine : composes
    PipelineApplication --> DenseRetriever : composition root
    PresetFactory --> PipelineSlots : creates
    PipelineSlots --> SignalSource
    PipelineSlots --> DocSelector
    PipelineSlots --> ViewGenerator
    PipelineSlots --> ViewRefiner
    PipelineSlots --> StoragePolicy
    PipelineSlots --> StopPolicy
    EvolveSpine --> PipelineSlots : consumes policies
    SignalSource <|-- Doc2QuerySignals
    DocSelector <|-- DemandSelector
    ViewGenerator <|-- EditorGenerator
    ViewRefiner <|-- RefinerChain
    StoragePolicy <|-- UnionStorage
    StopPolicy <|-- CoverageQuota
    DenseRetriever --> ScoreMode : delegates score combination
    ScoreMode <|-- MaxViewScoreMode
    ScoreMode <|-- GatedScoreMode
    ScoreMode <|-- BlendScoreMode
    ScoreMode <|-- KeyOnlyScoreMode
    ScoreMode <|-- KeyLiftScoreMode
    PipelineApplication --> EnsembleRetriever : composition root
    EnsembleRetriever o-- EnsembleSource
    EnsembleSource --> DenseRetriever
    EnsembleRetriever --> ScoreNormalizer
    EnsembleRetriever --> FusionStrategy
    ScoreNormalizer <|-- MinMaxNormalizer
    ScoreNormalizer <|-- RankNormalizer
    FusionStrategy <|-- WeightedSumFusion
    FusionStrategy <|-- ReciprocalRankFusion
```

## 읽는 법

- `pipeline.run`은 기존 호출자를 위한 얇은 adapter이고 실제 실행은
  `PipelineApplication`에 위임한다.
- `PresetFactory`가 이름 있는 policy 조합을 만들고 immutable `PipelineSlots`가
  `EvolveSpine`에 전달한다.
- 구체 pipeline policy는 `pipeline/strategies/{signals,selectors,views,storage,
  stopping}.py`에 책임별로 나뉜다.
- `DenseRetriever`의 NumPy/Torch 경로는 같은 `ScoreMode.combine()`을 호출한다.
- `EnsembleRetriever`의 public score/retrieve/batch/trace API는 하나의
  `_execute()` spine을 공유한다.
- 새 normalizer나 fusion은 abstract contract 구현과 factory 등록으로 확장한다.

중복 상속을 늘리는 구조가 아니라, 변화가 생기는 축에만 작은 polymorphic boundary를
두고 application layer에서 조합하는 구조다.

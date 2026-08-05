# Debt 구조 클래스 다이어그램

아래 다이어그램은 utility 전체를 나열하는 대신 실제 CLI 실행 경로와 중복 변경
surface를 중심으로 그린 구조도다. Canonical 구현이 트리에 남아 있지만 CLI는
의도적으로 fork된 editor, strategy builder, runner를 사용한다.

```mermaid
classDiagram
    direction LR

    class PipelineRun {
      +main()
      +build_slots()
      +SpaghettiEvolveRunner
    }
    class SpaghettiEvolveRunner {
      +run()
      +_run_round()
      +_process_chunk()
    }
    class EvolveSpine {
      +run()
      +_run_round()
      +_process_chunk()
    }
    class LegacyEditor {
      +propose()
      +_finish_mv()
    }
    class CanonicalEditor {
      +propose()
      +_finish_mv()
    }
    class LegacySpaghetti {
      +build_slots()
      +Doc2QuerySignals
      +DemandSelector
      +QualityFloorRefiner
    }
    class CanonicalStrategies {
      +build_slots()
      +Doc2QuerySignals
      +DemandSelector
      +QualityFloorRefiner
    }
    class DenseRetriever {
      +score()
      +_score_gpu()
      +mode branches
    }
    class EnsembleRetriever {
      +score() 125 LOC
      +_score_for_deep() 125 LOC copy
      +score_with_trace() 184 LOC
      +_score_with_trace_for_batch() 184 LOC copy
      +score_many() 169 LOC
    }
    class EnsembleConfig
    class EnsembleSource
    class Context
    class SignalSource
    class DocSelector
    class ViewGenerator
    class ViewRefiner
    class StoragePolicy
    class StopPolicy

    PipelineRun --> LegacyEditor : instantiates
    PipelineRun --> LegacySpaghetti : actual preset source
    PipelineRun --> SpaghettiEvolveRunner : instantiates
    PipelineRun --> DenseRetriever : direct composition
    PipelineRun --> EnsembleRetriever : optional composition
    EnsembleRetriever o-- EnsembleSource
    EnsembleSource --> DenseRetriever
    SpaghettiEvolveRunner --> Context
    SpaghettiEvolveRunner --> SignalSource
    SpaghettiEvolveRunner --> DocSelector
    SpaghettiEvolveRunner --> ViewGenerator
    SpaghettiEvolveRunner --> ViewRefiner
    SpaghettiEvolveRunner --> StoragePolicy
    SpaghettiEvolveRunner --> StopPolicy
    LegacySpaghetti ..> SignalSource : concrete policies
    LegacySpaghetti ..> DocSelector : concrete policies
    LegacySpaghetti ..> ViewGenerator : concrete policies
    LegacySpaghetti ..> ViewRefiner : concrete policies
    LegacySpaghetti ..> StoragePolicy : concrete policies
    LegacySpaghetti ..> StopPolicy : concrete policies
    CanonicalStrategies ..> LegacySpaghetti : 859/860 lines duplicated
    CanonicalEditor ..> LegacyEditor : 886/888 lines duplicated
    EvolveSpine ..> SpaghettiEvolveRunner : forked instead of reused
```

## 읽는 법

- `pipeline.run.main()`은 `LegacyEditor`와 `LegacySpaghetti`를 직접 import한다.
  복제본은 archive나 dead code가 아니다.
- preset 지식은 `PipelineRun.build_slots()`와
  `LegacySpaghetti.build_slots()`에 중복된다.
- orchestration 수정은 `EvolveSpine`과 `SpaghettiEvolveRunner`가 어긋나지 않게
  관리해야 한다.
- ensemble normalization·fusion·failure handling은 `EnsembleRetriever`의 다섯
  algorithm region에 반복된다.
- `DenseRetriever`는 mode별 수식을 NumPy와 Torch 분기에 각각 보유한다.

결과적으로 “어느 구현이 실제 경로인가”를 먼저 판별한 뒤 canonical과 fork를 함께
고쳐야 안전한 구조다.

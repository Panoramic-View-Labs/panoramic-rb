# panoramic-rb

Thin Ruby gem (`panoramic_view`) and optional Rails guard (`panoramic_view/rails/append_only`) for **Panoramic View Labs**, extracted from `media-pipeline` with zero mandatory runtime dependencies.

## Modules

- `PanoramicView::Semconv` — generated `panoramic.*` constants and `METRIC_SAFE_ATTRIBUTES` from [`Panoramic-View-Labs/spec`](https://github.com/Panoramic-View-Labs/spec).
- `PanoramicView::Event` & `PanoramicView::JsonlSink` — `panoramic.event.v1` builder, validator, metric label filter, and thread-safe JSONL writer.
- `PanoramicView::Carrier` — `ENV` and HTTP header propagation (`PANORAMIC_*` / `X-Panoramic-*` / `TRACEPARENT`).
- `PanoramicView::Calibration` — cohort-isolated (`operational` vs `control`) empirical percentiles (`p50`/`p90`/`p95`/`p99`).
- `PanoramicView::SloEvaluator` — policy-window SLO evaluation with `minimum_samples` and `sustain_windows` alerting state machine.
- `PanoramicView::Rails::AppendOnly` — opt-in ActiveRecord `before_update`/`before_destroy` immutability guard.

## Verification

```sh
rubocop
rspec
```

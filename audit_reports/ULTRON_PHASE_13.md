# Phase 13 — Reproducible offline research benchmark

The authoritative corridor engine was exercised using seeded synthetic traffic only. This adds a repeatable command, CSV/JSON evidence, eleven independently specified scenario expectations and four regression tests. No production decision thresholds were changed.

## Measured results (one cloud host, December 28, 2026)

Seed 20261228; 30 measured cycles per population, two untimed initial/repeat checks. The full prediction plus evaluation time is measured with a high-resolution monotonic clock. The same fixture is rerun to control variability and compare deduplication; traffic mix is deliberately balanced, not a sample of real traffic.

| Synthetic participants | Broadcast baseline | Targeted advisories | Reduction | Median engine ms | P95 engine ms | P99 engine ms |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 4 | 4 | 2 | 50% | 0.697 | 4.514 | 6.193 |
| 25 | 25 | 13 | 48% | 1.824 | 8.227 | 12.116 |
| 100 | 100 | 50 | 50% | 5.256 | 8.925 | 9.904 |
| 250 | 250 | 125 | 50% | 16.066 | 29.237 | 56.200 |

All 11 isolated scenario expectations matched; unchanged scenes generated zero new positive advisory decisions. All 120 timed cycles retained the same expected decision counts at each size. Python 3.12.16, Linux x86_64, Shapely 2.2.0, Pydantic 2.14.4. Raw CSV and source-hashed JSON are generated locally, not fabricated. Reproduce using the command in backend/README.md. Timing varies across machines and runs.

**Important:** this is engine-only timing, not alert delivery latency, actual GPS/road accuracy, FCM delivery, driver response or a real-world alert reduction study. The baseline is a hypothetical broadcast to every included fixture within the 500 m score radius. No lane-clearance assurance. Controlled physical-device and field evidence remain necessary before deployment.

## Regression suite

44 backend tests passed (including four benchmark tests), 24 driver Flutter tests passed, 18 emergency Flutter tests passed on the unchanged mobile app. **86 automated tests** for the cumulative draft. Previous verified phase-11 test APKs were delivered; phase 12 re-build is separate. Main remains unchanged.

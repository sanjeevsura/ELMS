# Phase 1 Algorithm Comparison Report (`PHASE_1_ALGORITHM_COMPARISON.md`)

**Objective:** Quantify before-and-after mathematical performance of the ELMS GPS filtering, corridor projection, ahead-of-path filtering, safety gating, and engine scaling (`N = 4` to `1000`) using reproducible seeded benchmarks.

---

## 1. GPS Processing Mathematical Change

### Baseline (`LegacyPositionOnlyGpsEmaFilter`)
$$\mathbf{p}_{\text{smooth},t} = \alpha \mathbf{p}_{\text{raw},t} + (1 - \alpha) \mathbf{p}_{\text{smooth},t-1}, \quad \alpha = 0.35$$
Because zero velocity is assumed between updates, constant motion $v \cdot \Delta t$ converges to a systematic trailing offset:
$$\lim_{t\to\infty} \|\mathbf{p}_{\text{true},t} - \mathbf{p}_{\text{smooth},t}\| = \frac{1 - \alpha}{\alpha} v \Delta t$$
At $v = 15\text{ m/s}$ ($54\text{ km/h}$), $\Delta t = 1\text{ s}$, theoretical bias is **$27.86\text{ m}$**.

### Phase 1 Upgrade (`GpsEmaFilter`: Velocity-Compensated + Accuracy-Adaptive + Stationary Hold)
1. **Dead-Reckoning Feed-Forward ($0 < \Delta t \le 10\text{ s}$, speed $> 0.5\text{ km/h}$):**
   $$\mathbf{p}_{\text{pred},t} = \text{destination\_point}(\mathbf{p}_{\text{smooth},t-1},\ H_{t-1},\ v_{t-1} \cdot \Delta t)$$
   $$\mathbf{p}_{\text{smooth},t} = \alpha_{\text{eff}} \mathbf{p}_{\text{raw},t} + (1 - \alpha_{\text{eff}}) \mathbf{p}_{\text{pred},t}$$
2. **GPS Accuracy Weighting ($\alpha_{\text{eff}}$):**
   - $\text{acc} \le 5\text{ m} \implies \alpha_{\text{eff}} = \max(\alpha, 0.65)$
   - $5 < \text{acc} < 20\text{ m} \implies$ linear taper $0.65 \to 0.20$
   - $\text{acc} \ge 20\text{ m} \implies \alpha_{\text{eff}} = \min(\alpha, 0.20)$
3. **Stationary Heading Hold + Circular Smoothing:** Below $5.0\text{ km/h}$, holds `last_moving_heading`; otherwise applies circular mean across $0^\circ/360^\circ$. Out-of-order timestamps ($\Delta t < -1\text{ ms}$) raise `ValueError`.

### Measured Benchmark Comparison (Seed `42`, `54 km/h`, `3.0 m` GNSS Gaussian Noise)
| Metric | Legacy EMA (`alpha=0.35`) | Upgraded Filter | Delta / Improvement |
|---|---:|---:|---:|
| Zero-Noise Trailing Lag (Cycle 10 @ 54 km/h) | `27.482 m` | `0.000 m` | **-100.0% lag eliminated** |
| Noisy 54 km/h Mean Position Error | `25.005 m` | `1.652 m` | **-93.4% error** |
| Noisy 54 km/h Max Position Error | `29.027 m` | `4.527 m` | **-84.4% max error** |
| Stationary Heading Mean Error ($\pm 140^\circ$ bounce @ 1.2 km/h) | `76.18 deg` | `0.00 deg` | **100% jitter suppressed** |
| Outlier Jump Rejection (5 km teleport in 1 s) | `1/1 rejected` | `1/1 rejected` | Preserved (`100%`) |
| Mean CPU Filter Time per Fix | `0.0058 ms` | `0.0109 ms` | `+0.0051 ms` negligible overhead |

---

## 2. Corridor Filtering & Safety Gate Comparison

| Scenario | Audit Baseline (Phase 0) | Phase 1 Remediated Engine | Evidence |
|---|---|---|---|
| Trailing vehicle `BEHIND1` (`-80 m`, same heading) | `S_obs = 92.03`, `MOVE_RIGHT_WHEN_SAFE` (**False Positive**) | `S_obs = 0.0`, `NO_ALERT` (`BEHIND_EMERGENCY`) | `LIVE_REPRO` / `P1-LIVE-BEHIND` |
| Vehicle past corridor horizon (`+470 m`, `D_p = 450 m`) | `S_obs = 47.05` (clamped `long_m=450.0`) | `S_obs = 0.0`, `NO_ALERT` (`BEYOND_CORRIDOR`) | `test_repro_elms001...` |
| Emergency self-ID in `vehicles` collection | Evaluated as surrounding vehicle | `S_obs = 0.0`, `NO_ALERT` (`SELF_EXCLUDED`) | `test_repro_elms001...` |
| Stale vehicle (`> 30 s` old) | Scored & alerted indefinitely | Excluded / `NO_ALERT` (`STALE_TELEMETRY`) | `test_corridor_edge_geometries...` |
| Parallel road vehicle (`lateral > 6.5 m`) | Evaluated near `D_STAY` | `NO_ALERT` (`ADJACENT_ROAD`) | `test_corridor_edge_geometries...` |
| Unverified GPS-only vehicle inside corridor | Blind `MOVE_LEFT_WHEN_SAFE` / `MOVE_RIGHT_WHEN_SAFE` | Safe `GENERAL_WARNING` (`"Emergency vehicle approaching. Give way when safe."`) | `test_repro_unsafe_directional...` |
| Stopping one concurrent emergency (`AMB001` vs `FIRE001`) | Wiped `V_FIRE` to `NO_ALERT` | `V_FIRE` preserves `GENERAL_WARNING`; `AMB001` states cleared | `LIVE_REPRO` / `P1-LIVE-CONC` |

---

## 3. Labeled Multi-Scale Engine Latency & Classification (`PHASE_1_RESEARCH_METRICS.csv`)

Evaluated across `10` deterministic cycles per vehicle count (`4` to `1000`) with balanced labeled ground truth (forward corridor obstructions vs trailing, opposite-direction, parallel adjacent-road, and stale traffic):

| Vehicles (`N`) | Evaluations | TP | FP | FN | TN | Precision | Recall | Mean (ms) | Median (ms) | P95 (ms) | P99 (ms) | Dedup Reduction (%) |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| `4` | 40 | 4 | 0 | 0 | 36 | `1.000` | `1.000` | `0.246` | `0.208` | `0.404` | `0.434` | `97.50%` |
| `10` | 100 | 14 | 0 | 0 | 86 | `1.000` | `1.000` | `0.790` | `0.481` | `2.138` | `3.000` | `96.00%` |
| `20` | 200 | 34 | 0 | 0 | 166 | `1.000` | `1.000` | `3.255` | `1.659` | `9.828` | `13.191` | `96.50%` |
| `50` | 500 | 94 | 0 | 0 | 406 | `1.000` | `1.000` | `3.327` | `2.528` | `6.803` | `8.749` | `97.00%` |
| `100` | 1000 | 181 | 0 | 0 | 819 | `1.000` | `1.000` | `7.733` | `5.419` | `19.540` | `26.286` | `97.40%` |
| `250` | 2500 | 460 | 0 | 0 | 2040 | `1.000` | `1.000` | `27.524` | `20.436` | `66.860` | `74.925` | `97.60%` |
| `500` | 5000 | 921 | 0 | 0 | 4079 | `1.000` | `1.000` | `79.059` | `57.849` | `184.875` | `194.084` | `97.74%` |
| `1000` | 10000 | 1831 | 0 | 0 | 8169 | `1.000` | `1.000` | `218.513` | `186.650` | `311.113` | `315.859` | `97.66%` |

**Scaling Note:** Above `N = 250`, `_check_adjacent_space` exhibits $O(N^2)$ pairwise complexity (`79.06 ms` at `N=500`, `218.51 ms` at `N=1000`) when many vehicles simultaneously require directional clearance checks—still within a `1.0 s` update budget on single-core Python, but worth spatial binning/grid indexing in future optimization (`ELMS-011`).

**Live MongoDB End-to-End Simulation Runs (`P1-SCALE-4..100`):**
All 5 isolated live MongoDB runs (`N = 4, 10, 20, 50, 100`) spawned cleanly via `POST /api/sim/scenario`, ran 3–4 full async engine/DB/WebSocket cycles without contaminating one another, and achieved aggregate simulation engine latency `2.51–3.08 ms` mean (`5.70–7.80 ms` P95).

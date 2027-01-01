---
name: post-deploy-validation
version: "1.0.0"
description: Use AFTER a deployment has been human-confirmed, to validate changed services or guests against the observability contract via the local Grafana/Loki/Prometheus stack — staged smoke/resource/sustained checkpoints covering both capacity (limits, throttling, restarts, parity) and operational normalcy (declared indicators, error-class diffs vs baseline). Triggers on "deploy is done, check it", post-deploy checks, or leak/trend review.
---

# Post-Deploy Validation

READ-ONLY, staged, contract-mediated, honest about blindness. Selectors/windows
methodology belongs to `container-load-profiling`.

## Tool precedence (absolute)

1. **Grafana MCP (primary):** PromQL via `query_prometheus` (instant/range); LogQL
   via `query_loki_logs`/`query_loki_patterns`; `analyze_loki_labels` for stream
   discovery; alert rules, dashboards, datasource context are MCP-only. Resolve
   datasource UIDs at RUNTIME via `list_datasources` — never hardcode UIDs. Fire
   independent queries concurrently (execute tool, `Promise.allSettled`).
2. **Direct LAN (fallback ONLY when the MCP is unavailable):** derive base URLs from
   `services.prometheus`/`services.loki` records in `common/config.nix` at runtime
   (plain HTTP, no token). Use the IP:port record — never a public hostname behind
   Authelia. Declare loudly in the runbook: fallback used, and why.
3. **Token posture:** the Grafana service-account token exists ONLY in the MCP
   server's env. Never read, echo, paste, or persist it. Diagnostic credentials:
   ask the user, out-of-band, runtime only.

## Define "normal" (expectancy sources, most specific first)

1. Contract expectations: health declarations (advancing indicator series,
   error-rate invariants, functional counters).
2. Empirical baseline: diff the post-change window against pre-change history
   (365 d retained in BOTH Prometheus and Loki; container-load-profiling's
   "~30 days" note predates those records — modules/prometheus and
   modules/loki govern); an error class newly absent-then-present, or repeating
   above baseline rate, IS an operational finding. Use Loki patterns for
   repeat-offender detection.
3. Generic invariants: no stale/flatlined series, up-probes green, no restart/error
   clustering.

No telemetry ⇒ report "operational normalcy unverifiable". Never silently green.

## Staged checkpoints

Persist progress in `docs/runbooks/<YYYY-MM-DD>-<change>-validate.md` across
sessions.

| Stage           | Capacity axis                                                                                                                                                                                            | Operation axis                                                                                                                                                                                                                                                                      |
| --------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Smoke ≈15 min   | Guest reachable; no restart storm                                                                                                                                                                        | Config-derived probes answer; Loki error scan in window; declared liveness present; first-pass error-class diff vs baseline; error scans cover BOTH label spaces: guest-internal `{host="<guest>"}` and lifecycle `{host="<hypervisor>", systemd_unit="container@<guest>.service"}` |
| Resource ≈1 h   | RAM/CPU min/max/avg/current vs limits (working-set; rate() for CPU; quota÷period→cores); CFS throttling; restart clustering via `container_start_time_seconds`; live `container_spec_*` vs config parity | Error volume/patterns vs baseline; declared functional counters advancing (not stuck/cliffing); latency/queue trends per the service's declared list; contract-gap report                                                                                                           |
| Sustained ≈24 h | Leak slope; steady posture; alert state; dashboard sanity                                                                                                                                                | Day-cycle rhythm sanity; daily error budget vs baseline week; slow drift (latency, log volume, cardinality); no interim regression. Rhythm/drift judgements are HEURISTIC, WATCH-ONLY (ceiling 🟡); only baselined quantified breaches escalate                                     |

Window→step discipline and PromQL selector pitfalls: delegated to
`container-load-profiling`.

## Findings & report

Severity: 🔴 breach (cap proximity, active throttling, new/repeated error classes vs
baseline, absent/stuck declared indicator, parity mismatch) · 🟡 watch (trends
toward cap, unmatched error noise, lone restart outlier, mild drift) · ℹ️ note
(contract gap, fallback used, unverifiable normalcy).

Chat verdict first (EN-AU), then the runbook: container-load-profiling table
format (RAM-MB/CPU-cores/Limit/Peak%/Throttled) with operation-axis columns,
plus a triage timeline for "help me address issues" entries.

## Red flags

- Green verdicts with no queried evidence this session.
- Fabricated or recalled metrics ("usually it's around…").
- Touching the deployed system beyond read-only telemetry (no SSH, no restarts).
- Hardcoded IPs/ports/UIDs/tokens anywhere.
- Marking a blind service as passing.

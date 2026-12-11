---
name: container-load-profiling
version: "1.0.0"
description: Profile and validate per-container (systemd-nspawn) resource load on a cadvisor-monitored host over a multi-hour window, using cadvisor metrics exposed through Prometheus and reached via the Grafana datasource proxy. Use this whenever the user wants to check container CPU/memory usage, load, throttling, memory headroom, peaks, restarts, or to verify that configured CPUQuota/MemoryMax limits are actually live — even if they don't say "profile" or name cadvisor/Prometheus. Produces a per-container min/max/average/current table plus findings. Requires a Grafana API token, which must be requested from the user and never embedded or stored.
user-invocable: true
---

# Container Load Profiling

Build a per-container resource view for the systemd-nspawn guests on a cadvisor-monitored
host and profile it over a multi-hour window, then report min/max/average/current per guest
with a short findings section. The data already exists — cadvisor scrapes the
`/machine.slice` subtree and alloy remote-writes it to Prometheus — so this skill is
about querying and interpreting it correctly, not deploying anything.

Use it for "how are the containers doing", "check load over the last few hours",
"is anything near its limit / throttling / restarting", or "confirm the limits in
config are live". It also covers the natural follow-on: bumping a limit for a guest
that is pinned at its cap, building, and committing only that change.

## Secrets — ask the user, never embed

A Grafana API token is needed for the Grafana datasource-proxy path. **Always ask the
user to provide it out-of-band** (e.g. "please share the Grafana API token"). Never
write a token into a file, this repo, a dashboard payload, or a commit. When running
queries through the `execute` tool, pass the token only as a runtime variable in the
JS — do not persist it anywhere.

Direct Prometheus (below) needs no token at all, so if the user only wants the numbers
and not the Grafana path, you can skip the token entirely.

## Connection details — prompt the user, don't assume

Do not hardcode or silently assume any endpoint. Before querying, ask the user to supply
(or confirm) the connection details. Collect these up front:

- **Prometheus base URL** — `http://<host>:<port>` (used directly, no token).
- **Grafana base URL** — the address that accepts the bearer token (see Authelia note).
- **Grafana API token** — only for the proxy path (see Secrets above).
- **Prometheus datasource uid** — only for the proxy path; ask, or discover it (below).
- **cadvisor port** — read from `common/config.nix` under `services.cadvisor.port`, or ask.
- **host label** — the `host=` value the cadvisor series carry (ask the user; don't assume it).

If the user already gave some of these in their request, use them; otherwise ask before
running anything. The reference environment looks like the examples below, but treat them
as a template for the question, not as defaults to use silently.

| Source     | Example (confirm first) | Auth                         |
| ---------- | ----------------------- | ---------------------------- |
| Prometheus | `http://<ip>:9092`      | none (LAN) — simplest source |
| Loki       | `http://<ip>:3100`      | none (LAN)                   |
| Grafana    | `http://<ip>:3002`      | bearer token                 |

All cadvisor series carry `job="cadvisor"`, `host="<host>"`,
`instance="127.0.0.1:<cadvisor-port>"`. Limits come from each host's `container` block in
`common/config.nix`, applied onto `container@<name>.service` by
`hosts/<host>/containers.nix`, and reported back as `container_spec_*` series — so
usage and limits can be checked side by side.

### Two ways to reach the metrics

1. **Direct Prometheus** (`<prometheus-base>/api/v1/query`) — no token, the path of least
   resistance for pure number-crunching.
2. **Grafana datasource proxy** — `<grafana-base>/api/datasources/proxy/uid/<uid>/api/v1/query`
   with header `Authorization: Bearer <token>`. Use this when the user supplies a token or
   asks to leverage Grafana; it returns the same Prometheus JSON and additionally proves the
   Grafana→Prometheus datasource is wired correctly. If the user didn't give the uid, ask or
   discover it with `GET <grafana-base>/api/datasources` (token).

**Authelia gotcha:** if the Grafana address the user gives is a public hostname that
302-redirects API calls to an Authelia login (ignoring the bearer header), ask for the
direct IP:port instead — the token only authenticates against Grafana directly, not
through the SSO front-end.

## Selector gotcha

The methodology doc's anchored regex `id=~"/machine.slice/container@[^/]+\\.service"`
fails through the Grafana proxy with `parse error: unknown escape sequence U+002E '.'`
(a `\.` is an invalid escape in a PromQL double-quoted string). Use instead:

```
id=~"/machine.slice/container@[^/]+"
```

The `[^/]+` already excludes nested sub-cgroups (`.control`, `payload`, …) because those
have a slash after `.service`, so this returns exactly the top-level guests (17 of them).
Keep it anchored to `/machine.slice/container@` — dropping that prefix double-counts the
whole `/machine.slice` tree.

## Tooling

Prefer the `execute` tool's `fetch` to run every query concurrently and join the results
per container in JS — far cleaner than sed/awk for combining min/max/avg/current. If you
must use the shell, there is no `curl` or `jq` in PATH; discover curl with
`CURL=$(ls -d /nix/store/*curl-*-bin/bin/curl | head -1)` and parse JSON with sed/awk.

## Workflow

1. **Confirm window** — default 4 h ("last few hours"); pick step from the table below.
2. **Gather** — fire all queries in parallel (one `execute` call, `Promise.allSettled`).
3. **Compute** — join per container into min/max/avg/current for RAM and CPU.
4. **Cross-check limits** — compare live `container_spec_*` against `common/config.nix`;
   a mismatch means the deployment is stale (limits changed in config but not deployed).
5. **Restart / error checks** — uptime from `container_start_time_seconds`, plus a Loki
   scan for OOM/kill/failed-to-start.
6. **Present** — the report template below, then findings.

### Window → step

| Window    | step   |
| --------- | ------ |
| up to 6 h | 300 s  |
| 6–24 h    | 900 s  |
| 1–7 d     | 3600 s |

Prometheus retains ~30 days, so any window up to that works.

### Core queries (instant, per container)

Use `min_over_time` / `max_over_time` / `avg_over_time` over `[4h]` for the window stats
and a plain instant query for "current" — simpler than parsing `query_range` values.

```
mem_min   min_over_time(container_memory_working_set_bytes{$SEL}[4h])
mem_max   max_over_time(container_memory_working_set_bytes{$SEL}[4h])
mem_avg   avg_over_time(container_memory_working_set_bytes{$SEL}[4h])
mem_cur   container_memory_working_set_bytes{$SEL}
mem_limit container_spec_memory_limit_bytes{$SEL}
cpu_cur   rate(container_cpu_usage_seconds_total{$SEL}[5m])
cpu_min   min_over_time(rate(container_cpu_usage_seconds_total{$SEL}[5m])[4h:5m])
cpu_max   max_over_time(rate(container_cpu_usage_seconds_total{$SEL}[5m])[4h:5m])
cpu_avg   avg_over_time(rate(container_cpu_usage_seconds_total{$SEL}[5m])[4h:5m])
cpu_quota container_spec_cpu_quota{$SEL}      # ÷ cpu_period → cores (200000/100000 = 2)
cpu_period container_spec_cpu_period{$SEL}
throttle  rate(container_cpu_cfs_throttled_seconds_total{$SEL}[1h])
```

### Restart detection (cleaner than Loki)

`container_start_time_seconds{$SEL}` → `uptime_h = (now - start)/3600`. A cluster of
similar uptimes means one host-wide event (a rebuild/reboot), not a per-container restart
loop. Anything well below the cluster is an individual restart worth a Loki look.

### Loki error scan

```
{host="<host>"} |~ "(?i)(oom-kill|killed process|segfault|failed to start|core dumped)"
```

Run over the same window via `<loki-base>/api/v1/query_range` (user-supplied). Correlate
hits (e.g. `Failed to start Container '<container>'`) with the affected guest's memory spike.

### Extended (optional)

```
disk_r  rate(container_fs_reads_bytes_total{$SEL}[1h])
disk_w  rate(container_fs_writes_bytes_total{$SEL}[1h])
headroom container_spec_memory_limit_bytes{$SEL} - container_memory_working_set_bytes{$SEL}
```

## Execution pattern (execute tool)

Fire all core queries concurrently, parse each into a `name → value` map keyed by the
container name extracted from `id`, then build rows. `$SEL` is the selector above; `base`
is the chosen endpoint (proxy or direct).

```js
// base + token come from the user (see Connection details above) — never assume them
const base = "<grafana-base>/api/datasources/proxy/uid/<uid>/api/v1/query";
const token = "<ask user; runtime only>"; // omit header for direct Prometheus
const SEL = 'id=~"/machine.slice/container@[^/]+"';
async function q(query) {
  const headers = { "Content-Type": "application/x-www-form-urlencoded" };
  if (token) headers["Authorization"] = "Bearer " + token;
  const res = await fetch(base, {
    method: "POST",
    headers,
    body: "query=" + encodeURIComponent(query),
  });
  const j = await res.json();
  const m = {};
  for (const r of (j.data && j.data.result) || []) {
    const x = (r.metric.id || "").match(/container@(.+?)\.service/);
    if (x) m[x[1]] = parseFloat(r.value[1]);
  }
  return m;
}
const keys = Object.keys(queries); // the core map above
const results = await Promise.allSettled(keys.map((k) => q(queries[k])));
// join into rows keyed by container name; convert bytes→MB (÷1048576), cores = quota/period
```

For direct Prometheus, set `base` to `<prometheus-base>/api/v1/query` (user-supplied) and
drop the token/header.

## Report template

Two tables (RAM in MB, CPU in cores), then findings.

```
### Memory working set (MB)
| Container | Min | Max | Avg | Current | Limit | Peak % of limit |

### CPU (cores)
| Container | Min | Max | Avg | Current | Limit | Throttled |
```

Follow with findings: any guest ≥90% of its memory limit at peak (and especially any
pinned at ~100% — that is the cgroup clamped at `MemoryMax`, not a compute burst if CPU
stayed low), any nonzero throttling, any restarts/errors from Loki, and whether live
limits match `common/config.nix`.

## Interpretation notes

- `working_set` excludes reclaimable page cache — the right value to compare to `MemoryMax`.
  A guest can sit near its cap in `usage_bytes` purely from cache; prefer `working_set`.
- CPU usage is cumulative seconds — always wrap in `rate()`.
- `cpu_quota 200000 / cpu_period 100000 = 2 cores = configured cpuQuota "200%"`.
- `CPUQuota` is a burst ceiling, not a reservation: lowering it saves no capacity (idle CPU
  is shared anyway) and only caps burst grab. "No throttling" alone does not justify
  lowering a quota — it just means usage never approaches even a 1-core cap. Check a 7–30 d
  window before cutting burst headroom.
- Host-level `node_*` metrics are NOT per-container; only `job="cadvisor"` series are.

## Optional follow-on: remediate a guest pinned at its cap

When a guest is at its memory ceiling and the user wants it raised:

1. Edit that host's `container.memoryMax` in `common/config.nix` (e.g. `"2G"` → `"4G"`).
   Match the surrounding indentation; scope the edit with the `<container> = {` / `container = {`
   context so the value is unique.
2. Build to verify: `nix build .#nixosConfigurations.<host>.config.system.build.toplevel --no-link`
   (use Lix; `--no-link` avoids a stray `result` symlink).
3. Commit **only** that change. `common/config.nix` often carries unrelated edits, so stage
   just the one hunk: generate a standard unified diff with `git -c core.pager=cat diff
--no-ext-diff --no-color common/config.nix` (this repo uses an external side-by-side diff
   tool that produces no `@@` hunks — `--no-ext-diff` bypasses it), extract the single hunk,
   then `git apply --cached` it and `git commit -F .tmp/commit-msg.txt`. Follow the
   `git-commit` skill for the message format.

This only changes committed config; applying it to the running host needs a separate
`nixos-rebuild switch` and should be confirmed with the user.

## Optional: Grafana dashboard

To make the view persistent instead of ad-hoc, POST a dashboard JSON to
`/api/dashboards/db` on the Grafana IP:port (with the token) using the Prometheus datasource
uid, one timeseries panel per query above. Never put the token in the payload or the repo.

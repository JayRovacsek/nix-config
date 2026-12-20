# Nginx External-Request Geomap (geolite-legacy) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.
>
> Repo convention deviation (owner-approved during planning, 2026-12-20): steps do NOT include git commits; the owner reviews the working-tree diff first. Australian English (EN-AU) in all prose/comments per AGENTS.md.

**Goal:** Map external client request origins (country granularity) as a Grafana geomap heat layer coloured by request count, reusing the already-pinned `pkgs.geolite-legacy` database (the same package `modules/deluge/default.nix` consumes), with no new secrets and no outbound runtime calls.

**Architecture:** A per-host Python stdlib daemon (systemd service) tails the local nginx JSON access log, classifies external client IPs with the same regex the dashboard uses, resolves them against the legacy GeoIP `.dat` trie (frozen ~2017 data), and exposes cumulative Prometheus counters labelled with ISO country code plus a precision-5 geohash of the country centroid. Alloy (static-config mode) scrapes it as a new `nginx-geo` job; Prometheus remote-writes as usual. The Grafana geomap panel runs `sum by (country_iso, geohash) (increase(nginx_geo_external_requests_total[$__range]))` (instant) and relies on the map's native `geohash` field auto-detection — no field-type transforms.

**Tech Stack:** NixOS modules, Python 3 stdlib only (no third-party packages), Grafana 10.4 geomap panel, Alloy static scrape config, existing Prometheus remote-write.

---

## Locked contract (panel ↔ service — must match exactly)

- Metric name: `nginx_geo_external_requests_total` — COUNTER, monotonically increasing since service start (includes first-run replay of the current log file), resets only on service restart without persisted state loss (state survives reboots via StateDirectory).
- Label set per series:
  - `country_iso` — ISO 3166-1 alpha-2 uppercase, e.g. `AU`.
  - `geohash` — precision-5 base32 geohash string of the country's reference centroid (RFC 1178-ish standard interleaved-bit algorithm; southern/western hemispheres encoded correctly with negative coords).
  - `host` — `config.networking.hostName` equivalent, added by Alloy static_config labels (NOT by the service; the service endpoint itself need not emit it, matching how other jobs only carry `host` via Alloy label injection — VERIFY against existing jobs: yes, `nginx-prom-config` injects `host` via Alloy `labels`; the exporter binary does not emit it).
- Scrape: job_name `nginx-geo`, scheme http, target `127.0.0.1:<services.nginx-geo.port>`, default port **9119** (grep repo first to confirm no clash; pick next free if taken).
- Resolution misses (unresolvable public IP) are dropped from counters entirely and counted in a debug log line only; unresolved must NEVER inflate a real country.
- Internal-scope exclusion regex: byte-for-byte the same pattern the dashboard's internal panels use (10/8, 127/8, 169.254/16, 100.64/10, 172.16/12, 192.168/16, ::1, fc00::/7, fe80::/10) — port it to Python; IPv6 externals are currently unresolvable by the legacy dat and are therefore also dropped (documented limitation).
- Log path assumption: `/var/log/nginx/access.log` on the host (same absolute path the existing `nginx-access-promtail-config` in `modules/alloy/default.nix` uses). JSON fields used: `remote_addr`, `server_name`, `status` (status unused for counting — all requests count regardless of status; keep parser tolerant).

## File structure

- Create: `modules/nginx-geo/default.nix` — NixOS module: options `services.nginx-geo.{enable (mkDefault false unless set; wire default to config.services.nginx.enable? NO — see Task 6 decision), port, package?}`, systemd service + timer-less looping daemon unit, DynamicUser + SupplementaryGroups=["nginx"] (mirrors the alloy module's log-access pattern, `modules/alloy/default.nix:159-166`), StateDirectory="nginx-geo", sandboxing hardening consistent with repo style.
- Create: `modules/nginx-geo/nginx_geo_counter.py` — single-file daemon: legacy `.dat` trie reader, country centroid table (ISO → (lat, lng)), geohash encoder, log tailer with inode/offset state persistence, stdlib `ThreadingHTTPServer` exposition on 127.0.0.1:port, `/metrics` Prometheus text format (HELP/TYPE counter lines, label escaping).
- Create: `modules/nginx-geo/test_nginx_geo_counter.py` — stdlib `unittest` suite (runnable via plain python3, no pytest dependency) covering Tasks 2–5 below.
- Modify: `modules/alloy/default.nix` — add `nginx-geo-prom-config` block beside `nginx-prom-config` (~line 89-100) and append to `metrics.configs[0].scrape_configs` list (~line 237-245) gated by `lib.hasAttrByPath [ "services" "nginx-geo" ] config` combined with `.enable` — CRITICAL: `nixosConfigurations` test hosts import the nginx module but NOT this new module; an ungated `config.services.nginx-geo.enable` reference would throw "undefined option" on those evaluations. The `hasAttrByPath` guard keeps every existing eval green.
- Modify: `hosts/nidorina/default.nix`, `hosts/nidorino/default.nix`, `hosts/nidoking/default.nix` — add `nginx-geo` to the `imports = with self.nixosModules; [...]` list, inserted after the existing `nginx` entry without reordering anything else. FIRST verify each file actually contains both `nginx` and `alloy` imports (nidorino and nidoking confirmed 2026-12-20; confirm nidorina; skip-and-report any host lacking alloy).
- DO NOT TOUCH: `modules/grafana/dashboards/nginx.json` — the geomap panel is authored separately by the orchestrating session in parallel; contract above is the coupling point.

---

### Task 1: Lock the legacy `.dat` binary format spec

**Files:** research only; outcome recorded as comments in `nginx_geo_counter.py` module docstring.

- [ ] Step 1: Determine the authoritative layout of MaxMind GeoLite Legacy `GeoIP.dat` (post-"GEO"+YYYYMMDD+version header; little-endian; recursive binary trie walked MSB-first over the 4 octets; node packing with `!` leaf marker + packed country code; database sections/addresses indirection as found). Sources: MaxMind archived legacy format docs, libGeoIP C source, established open-source parsers. Record citations as comments.
- [ ] Step 2: Confirm `pkgs.geolite-legacy` exists in THIS repo's pinned nixpkgs (`modules/deluge/default.nix:43` already references it — strong evidence) and note its store path layout (`${pkgs.geolite-legacy}/share/GeoIP/GeoIP.dat`).

### Task 2: Trie reader — TDD

**Files:**

- Create: `modules/nginx-geo/test_nginx_geo_counter.py`
- Create: `modules/nginx-geo/nginx_geo_counter.py` (reader portion)

- [ ] Step 1: Build a SYNTHETIC mini `.dat` fixture in the test (hand-assembled bytes per the Task-1 spec exercising: exact-match leaf, longest-prefix within section, wildcard/miss branch, and a multi-octet chain), plus a header-format unit test rejecting malformed magic.
- [ ] Step 2: Write failing tests asserting the reader returns `None` for misses, raises `ValueError` on truncated/garbage input, and resolves fixture-covered prefixes to expected country codes.
- [ ] Step 3: Run (`python3 -m unittest discover -s modules/nginx-geo -v` via `nix shell nixpkgs#python3 -c ...` per nix-tooling-workflow fallback rules if python3 absent locally) — expect FAIL (module absent).
- [ ] Step 4: Implement reader minimally to green.
- [ ] Step 5: Fuzz check: sample ≥500 random public IPv4 addresses; every result is either `None` or a 2-letter uppercase ISO; ≥90% resolve (real-db smoke, manual, documented in test output when run against the store path).

### Task 3: Geohash encoder — TDD

- [ ] Step 1: Failing tests: encode((51.5074, -0.1278), 5) round-trips — decode(encode(xy,5)) reproduces a bounding box containing xy; hemisphere sign handling; precision parameter honoured; known-good vector pairs computed once and frozen as regression fixtures.
- [ ] Step 2: Implement base32 interleaved-bit algorithm; pass.

### Task 4: Log tailer + state persistence — TDD

- [ ] Step 1: Failing tests over a temp fixture log: first run replays whole file and seeds totals; subsequent runs count only appended bytes; inode change (simulated rotation) resets offsets while PRESERVING accumulated totals per contract (totals continue, offset restarts at 0 of new file — document that Prometheus-visible series therefore continue smoothly across rotation); malformed JSON lines are skipped, never fatal; internal-regex exclusion verified with representative RFC1918/CGNAT/IPv6-ULA examples.
- [ ] Step 2: Implement; pass. State file schema documented in code comment (`state.json`: {inode, offset, totals}).

### Task 5: HTTP exposition — TDD

- [ ] Step 1: Failing test: bootstrap counters dict + serve once via stdlib http.server on an ephemeral port; assert body parses as valid Prometheus text exposition (starts `# HELP nginx_geo_external_requests_total counter`, one `nginx_geo_external_requests_total{country_iso="XX",geohash="yyyyy"} N` line per country, values integral, label values escaped, sorted output for determinism).
- [ ] Step 2: Implement; pass. Daemon loop: rescanning every 30s (configurable constant), serving continuously; SIGTERM-clean exit; no stderr spam beyond warnings.

### Task 6: NixOS module + Alloy stanza + host wiring

**Files:**

- Create: `modules/nginx-geo/default.nix`
- Modify: `modules/alloy/default.nix`
- Modify: `hosts/nidorina/default.nix`, `hosts/nidorino/default.nix`, `hosts/nidoking/default.nix`

- [ ] Step 1: Author module. Enablement decision (LOCKED): default `enable = false`; each of the three hosts sets `services.nginx-geo.enable = true` explicitly (avoids surprise activation on any future nginx host and keeps test evals untouched). Service runs `ExecStart=${pkgs.python3}/bin/python3 ${./nginx_geo_counter.py} --db-path ${pkgs.geolite-legacy}/share/GeoIP/GeoIP.dat --log-path /var/log/nginx/access.log --state-directory %S --port %i? NO: pass --state-file and --port explicitly from Nix values`, `DynamicUser=true`, `SupplementaryGroups=[ "nginx" ]`, `StateDirectory="nginx-geo"`, `Restart=always`, bind confined to 127.0.0.1 inside the script.
- [ ] Step 2: Alloy: add `nginx-geo-prom-config` (job_name "nginx-geo", scheme http, static_configs with `labels.host` + target `127.0.0.1:${toString config.services.nginx-geo.port}`) and splice into the scrape_configs list via the `hasAttrByPath` guard described in File structure. Follow the file's existing let-bindings + `lib.optional` idiom exactly.
- [ ] Step 3: Host imports per File structure; confirm nidorina's list first.
- [ ] Step 4: Verification: `/nix/store`-provided `nix-instantiate --parse` (or `nix fmt`/nixfmt if available per nix-build-verification skill conventions) on every touched `.nix`; then attempt `nix eval --raw .#nixosConfigurations.<host>.config.systemd.services` smoke or full eval of one touched host IF the machine can afford it (timeout 10m; on resource limits, record DEFERRED VERIFICATION in the final report rather than guessing success). Ensure previously-evaluable configs remain evaluable: specifically eval any test derivation that imports modules/alloy without nginx-geo (guards intact).

### Task 7: Report

- [ ] Deliver: list of files created/modified (with `git status --porcelain` output), full unittest output, eval results (pass/deferred + command lines), any contract deviations JUSTIFIED, and the exact store paths/closure deltas introduced (python3 + geolite-legacy references).

---

## Rollout notes (informational, not part of implementation)

- Dashboard side (orchestrating session, parallel): appends row id 21 "Origins (external, GeoLite-legacy)" at y=52 and geomap panel id 22 at y=53 (w=24, h=12) with the locked expr above.
- Deployment requires rebuilding/activating nidorina, nidorino, nidoking and the Grafana host (mr-mime) to pick up the provisioned dashboard; expect empty map until the first scrape+remote-write cycle populates the metric (minutes after deploy).
- Data vintage caveat (2017-era allocations; country granularity; IPv6 externals dropped) must appear in the panel description.

---

## Amendment (2026-12-20, post-implementation owner decision)

Task 6's locked enablement decision ("default `enable = false`; each host sets
`services.nginx-geo.enable = true` explicitly") is SUPERSEDED by owner direction
to follow the repo's module pattern:

- Option declarations extracted to `options/modules/nginx-geo/default.nix` (pure
  declarations; cf. `options/modules/nginx`).
- `modules/nginx-geo/default.nix` now imports that options file relatively and
  assigns `services.nginx-geo.enable = true` internally via
  `config = lib.mkMerge [ … (lib.mkIf cfg.enable { …unit… }) ]` — mirroring
  `modules/nginx` assigning `prometheus.exporters.nginx.enable = true`.
- Hosts retain only the `nginx-geo` import entry; the per-host stanzas were
  removed from nidorina/nidorino/nidoking. Opting out requires a higher-priority
  override (e.g. `lib.mkForce false`), as documented in the options file.

Verification (wizard, 2026-12-20): all five touched .nix files parse clean;
`nix eval` shows `enable = true` on all three hosts with the unit present;
mr-mime remains inert (alloy `hasAttrByPath` gate → 0 occurrences) and a
bellsprout regression eval is green; module rewrite proven zero-drift on the
systemd unit body vs the previously staged blob; nixfmt-clean (EOF newlines
applied). References elsewhere in this plan body to "explicit per-host opt-in"
(Task 6, Steps 1 and 3, File structure) are hereby superseded by this section.

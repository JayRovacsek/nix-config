---
name: observability-contract
version: "1.0.0"
description: Use when designing, authoring, or amending any NixOS module, host, guest, or service in this repository, or when judging whether a service is observable enough to validate after deployment. Triggers on questions like "what proves this is alive", "will we see this in Grafana/Loki", or adding a new module or guest.
---

# Observability Contract

This standing contract makes post-deploy health PROVABLE; breaches leave validation
VISIBLY BLIND, never silently green.

## The contract

1. **Identity record.** Declare the APPLICABLE records (address, port, subdomain,
   protocol — as relevant to the service) in `common/config.nix`, under
   `services.<name>` (or `hosts.<name>` for hosts). This is the ONLY source of
   truth: skills, scripts and validation queries DERIVE endpoints from it at
   runtime — never hardcode an IP or port.
2. **Container guests.** `hosts.<name>.backend = "container"` guests gain automatic
   cadvisor coverage (`machine.slice/container@<name>.service`); unit journals reach
   Loki via alloy, labelled `{host="<hostname>"}`. `container.cpuQuota`/`container.memoryMax`
   reconcile at two checkpoints: declarative consistency (declarations vs guest
   contract) at EVAL time; live parity (against the running `container_spec_*`
   series) at VALIDATION time.
3. **Liveness indicator.** Every listener-bearing service must expose evidence
   ATTRIBUTABLE to that service's availability: a probe of its listener/endpoint, or
   a service-specific counter/series. Host-wide signals (node_exporter, telegraf
   host metrics) are context or reduced-confidence grounds only — never alone
   certifying a specific service is alive; without attributable evidence, record it
   via the `confidence: reduced` directive.
4. **Health declaration.** Beside each module declare expected indicators feeding
   the post-deploy validation operation axis. A comment block sitting immediately
   above the option/module stanza that defines a service associates with it; one
   structured comment per service, one indicator per line:
   `# observability: <kind> "<identifier>" | expected: <advancing|present|quiet|alerting>`
   kind ∈ {metric, log-stream, probe}; identifier a single quoted token — no spaces,
   no `|`. Pairs:
   - metric: advancing (increases over the window) or present (series exists, not stale)
   - log-stream: quiet (no matching error lines within threshold), alerting (expected
     alarm lines appear when healthy), or present (stream receives lines)
   - probe: present only — the probe SUCCEEDS throughout the window; a failed probe
     is a validation finding, never a passing declaration.

Same block, non-indicator line: `# observability: confidence: reduced ("<reason>")`.
Example: `# observability: probe "nextcloud-status-php" | expected: present`.
Range thresholds live in alert rules, not this declaration.

## Design-time questions (ask before writing a module)

- What proves this is alive in Grafana?
- Where do its logs land in Loki, under which labels?
- Which limits/caps apply, and where are they declared?
- Alloy/telemetry work needed for THIS module rides this
  pass — see Gap handling for what never rides it.

## Gap handling

Only work REQUIRED to satisfy the contract for the module being changed (including
any alloy update it needs) rides the current pass. Pre-existing observability debt
discovered while changing an unrelated module is NOT that work: report it as a gap —
"contract gap — validation blindness" in the validate runbook (NOT a pass) — and
OFFER the retro-fit flow, a small separately scoped lifecycle run (instrument →
eval → build → deploy brief → validate it lights up). Retro-fit debt is NEVER
bundled into an unrelated change.

## Red flags — stop and rethink

- Hardcoded IPs/ports anywhere in skills or scripts (derive from `common/config.nix`).
- Declaring a service healthy with no declared indicator behind it.
- "We'll add metrics later" with no retro-fit ticket offered.

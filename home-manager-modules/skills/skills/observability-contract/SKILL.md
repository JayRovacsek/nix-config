---
name: observability-contract
version: "1.0.0"
description: Use when designing, authoring, or amending any NixOS module, host, guest, or service in this repository, or when judging whether a service is observable enough to validate after deployment. Triggers on questions like "what proves this is alive", "will we see this in Grafana/Loki", or adding a new module or guest.
---

# Observability Contract

Standing telemetry contract for this repository. A change that meets it makes
post-deploy health PROVABLE; a change that misses it makes validation VISIBLY BLIND,
never silently green.

## The contract (answer all four at design time)

1. **Identity record.** The APPLICABLE records (address, port, subdomain, protocol —
   as relevant to the service) are declared in `common/config.nix`
   under `services.<name>` (or the host under `hosts.<name>`).
   This is the ONLY source of truth. Skills, scripts, and validation queries DERIVE
   endpoints from these records at runtime — never hardcode an IP or port.
2. **Container guests.** `hosts.<name>.backend = "container"` guests get cadvisor
   coverage automatically (`machine.slice/container@<name>.service`); their unit
   journals must be visible in Loki via alloy with `{host="<hostname>"}` labelling;
   `container.cpuQuota`/`container.memoryMax` limits are reconciled in two stages:
   declarative consistency (declarations vs guest contract) at EVAL time; live parity
   (declared limits vs the running `container_spec_*` series) at VALIDATION time.
3. **Liveness indicator.** Every listener-bearing service exposes at least one
   observable of "alive": an exporter (node_exporter, telegraf, service exporter),
   pushed telemetry, or an explicitly stated honest substitute decided at design time.
   A substitute that only proves the guest/host is alive (e.g. node_exporter) does NOT
   satisfy this item for a specific listener unless it also demonstrates that service's
   availability (a probe of its listener/endpoint, or a service-specific counter);
   otherwise the declaration must record explicit reduced confidence.
4. **Health declaration.** Record the expected indicators beside the module: metric
   series that must advance, error-rate invariants (quiet classes, alarming classes),
   and functional counters worth watching (sessions, queues, sync activity). These
   feed the post-deploy validation operation axis. Declaration convention: record the
   indicators as a structured comment block immediately above the service's option/
   module definition, one indicator per line, in the form
   `# observability: <kind> <identifier> | expected: <advancing|present|quiet|alerting>`
   with kind ∈ {metric, log-stream, probe}. For a genuinely static metric "expected"
   means present and in-range rather than advancing.

## Design-time questions (ask before writing a module)

- What proves this is alive in Grafana?
- Where do its logs land in Loki, under which labels?
- Which limits/caps apply, and where are they declared?
- If alloy updates are needed to forward this module's OWN logs, that change rides
  THIS design/eval pass — it is not a separate initiative; pre-existing observability
  debt elsewhere is reported as a gap and offered as a separately scoped retro-fit
  (see Gap handling).

## Gap handling

Detected gap — including pre-existing observability debt surfaced while changing an
unrelated module ⇒ report "contract gap — validation blindness" in the validate runbook
(NOT a pass) and OFFER the retro-fit flow: a small, separately scoped lifecycle run
(instrument → eval → build → deploy brief → validate it lights up). Only work REQUIRED
to satisfy the contract for the module being changed (including any alloy update it
needs) rides the current pass; retro-fit debt is NEVER bundled into an unrelated change.

## Red flags — stop and rethink

- Hardcoded IPs/ports anywhere in skills or scripts (derive from `common/config.nix`).
- Claiming a service is healthy with no declared indicator behind the claim.
- "We'll add metrics later" with no retro-fit ticket offered.

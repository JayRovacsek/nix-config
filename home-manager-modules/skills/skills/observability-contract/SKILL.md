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

1. **Identity record.** Service addresses/ports/subdomains/protocols are declared in
   `common/config.nix` under `services.<name>` (or the host under `hosts.<name>`).
   This is the ONLY source of truth. Skills, scripts, and validation queries DERIVE
   endpoints from these records at runtime — never hardcode an IP or port.
2. **Container guests.** `hosts.<name>.backend = "container"` guests get cadvisor
   coverage automatically (`machine.slice/container@<name>.service`); their unit
   journals must be visible in Loki via alloy with `{host="<hostname>"}` labelling;
   `container.cpuQuota`/`container.memoryMax` limits are reconciled against live
   `container_spec_*` at eval/validate time.
3. **Liveness indicator.** Every listener-bearing service exposes at least one
   observable of "alive": an exporter (node_exporter, telegraf, service exporter),
   pushed telemetry, or an explicitly stated honest substitute decided at design time.
4. **Health declaration.** Record the expected indicators beside the module: metric
   series that must advance, error-rate invariants (quiet classes, alarming classes),
   and functional counters worth watching (sessions, queues, sync activity). These
   feed the post-deploy validation operation axis.

## Design-time questions (ask before writing a module)

- What proves this is alive in Grafana?
- Where do its logs land in Loki, under which labels?
- Which limits/caps apply, and where are they declared?
- If alloy updates are needed to forward its logs, that change rides THIS
  design/eval pass — it is not a separate initiative.

## Gap handling

Detected gap ⇒ report "contract gap — validation blindness" in the validate runbook
(NOT a pass) and OFFER the retro-fit flow: a small, separately scoped lifecycle run
(instrument → eval → build → deploy brief → validate it lights up). Never bundle
retro-fit silently into an unrelated change.

## Red flags — stop and rethink

- Hardcoded IPs/ports anywhere in skills or scripts (derive from `common/config.nix`).
- Claiming a service is healthy with no declared indicator behind the claim.
- "We'll add metrics later" with no retro-fit ticket offered.

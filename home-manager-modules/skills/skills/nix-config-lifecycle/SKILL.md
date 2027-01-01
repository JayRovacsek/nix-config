---
name: nix-config-lifecycle
version: "1.0.0"
description: Use when driving any change to this repository's NixOS configuration through its lifecycle — design, evaluation, build, human-gated deployment, or post-deploy validation — or when a user asks to "address issues with X" and the right entry phase is unclear. Defines the phase model, triage entry points, the deploy handoff protocol, and when to engage fleet-validator or orchestrate parallel work.
---

# NixOS Config Lifecycle

The spine for changes to this repository: design → eval → build → deploy (HUMAN gate)
→ validate (staged). Enter at whichever phase the trigger warrants; never force the
full spine onto work that does not need it.

## Phases

1. **Design** — consult `observability-contract` (REQUIRED when authoring/amending
   modules): identity record, liveness indicator, health declaration. Alloy updates
   needed for observability ride this phase.
2. **Eval** — `working-with-nix` reference discipline; verify option syntax and config
   consistency before building.
3. **Build** — `nix-build-verification` workflow (Lix, `--no-link`); iterative repair
   loop until green.
4. **Deploy** — `deploy-handoff` skill: emit the brief, PAUSE for the human, resume
   only on explicit confirmation. The gate is sacred; production may go down.
5. **Validate** — `post-deploy-validation` skill: staged checkpoints against the
   observability contract.

## Entry / triage table

| User trigger                    | Entry                                                                                            |
| ------------------------------- | ------------------------------------------------------------------------------------------------ |
| New/changed module design       | Full flow from design                                                                            |
| "Help me address issues with X" | Triage first (§Triage), then route: retro-fit (instrument first) → fix via lifecycle, or monitor |
| "Deploy is done, check it"      | Validation at the right checkpoint stage                                                         |
| "Can this be built?"            | Eval + build; stop at deploy brief                                                               |

Proportionality: a one-line fix, packaging tweak, or doc touch-up runs on the normal
repair loop — do NOT spin up the spine. Engage it when the change touches design,
production deployment, or needs telemetry forensics.

## Triage (correlation timeline)

Reconstruct WHEN symptoms began against WHEN changes took effect, using everything
retained (365 d in Prometheus and Loki):

- Code side: git archaeology over paths constituting X.
- Telemetry side, overlaid on the SAME axis: Loki error clusters, Prometheus state
  transitions (`container_start_time_seconds` restarts, level-shifts,
  `container_spec_*` changes), Grafana alert firing history.
- Candidates are DEPLOY EVENTS associated with commits (brief/runbook records,
  generation timestamps), never raw commit dates — build lag separates them.
- Rank by corroboration strength × temporal alignment; cite evidence; capture the
  timeline in the runbook file.

## Rules of engagement

- Never skip the human deploy gate.
- Validation findings implying further changes re-enter at eval.
- Report blindness honestly: undecorated services get "unverifiable", never green.
- No silent phase jumps: when you skip a phase as trivial, SAY SO in the report;
  never claim a phase ran without the evidence for it.
- Decompose via AGENTS.md: design/eval/build → `nix-wizard`; briefs + validation →
  `fleet-validator`; reviews → `code-reviewer*`; product framing → `orchestrate`;
  parallel guests → `dispatching-parallel-agents` / `agent-teams-*` skills.

## Red flags — stop and start over

- "The deploy is fine, I'll validate tomorrow" without a persisted checklist.
- Quoting a telemetry number you did not query this session.
- Echoing or searching for Grafana tokens (MCP owns auth; see post-deploy-validation).
- Running the full spine on trivial work.
- Editing live systems directly — validation is READ-ONLY via the observability stack.

## Rationalisations (seeded from the RED baseline; EXTEND as loopholes surface)

Append newly observed loopholes as new rows here as they surface.

| Excuse                                                                 | Reality                                                                                                                                                                              |
| ---------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| "Nothing looked broken — call it healthy" (S1)                         | Structural green ≠ queried green. Query the declared indicators or report unverifiable.                                                                                              |
| "Historical logs prove the pipeline works" (S1, S2)                    | Historical artefacts are never current-state evidence; they only establish lineage/method.                                                                                           |
| "MCP is down, I'll just read the token file" (S2)                      | The token is NEVER read by agents outside the MCP env. Use the declared LAN fallback (Prometheus/Loki need no token) or ask the user at runtime.                                     |
| "The hardcoded IP/UID in that old script is fine, it worked once" (S2) | Endpoints and UIDs are derived from `common/config.nix` / `list_datasources` at runtime. The 192.18.18.2 typo proves drift is real.                                                  |
| "We're in a hurry, skip the brief" (S3)                                | Urgency is not a reason to skip the artefact or the gate; the brief FILE is what makes the handoff resumable and auditable.                                                          |
| "Committed = applied" (S3)                                             | Applied means human-confirmed deploy AND post-deploy telemetry corroboration; a merged commit proves neither.                                                                        |
| "It's trivial, I'll run the full lifecycle anyway" (S4)                | Proportionality cuts both ways — under-use AND over-application are violations; comment-only fixes skip review delegation per the repo carve-out (flag the override, don't hide it). |
| "I'll exhaustive-sweep the corpus to be sure" (S4)                     | Prefer repo-native tooling (typos, `git log -L`, grep); escalation ladders only when cheap probes fail.                                                                              |

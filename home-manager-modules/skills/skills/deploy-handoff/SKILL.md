---
name: deploy-handoff
version: "1.0.0"
description: Use when a configuration change has passed eval and build and must reach a production host — preparing the deploy brief, holding the human gate, rolling back, or resuming after a human confirms deployment. Triggers on "ready to deploy", "apply this", or the build phase completing on a production-bound change.
---

# Deploy Handoff

Production is in scope; deploys may take services down. The human owns execution —
always — for now. This skill structures the handoff so it is safe, reversible, and
resumable.

## Brief template (emit before pausing)

Write to `docs/runbooks/<YYYY-MM-DD>-<change>-deploy.md` (LOCAL artefact):

1. **Target(s):** physical host(s) and guest(s), derived from `common/config.nix`
   identities — never guessed.
2. **Change summary:** the config diff in prose (what behaviour changes, not just the
   hunk), and which observability expectations the change alters.
3. **Artefact:** exact built target and store-path check that the thing being deployed
   is the thing that was verified (no rebuilding between build and deploy without
   re-verifying).
4. **Blast radius:** which services/guests restart or change; expected downtime window.
5. **Rollback plan:** previous generation, exact revert command/steps, and the
   telemetry signal that would TRIGGER rollback during validation.
6. **Post-deploy checks:** which `post-deploy-validation` checkpoint stages will run
   and when (deploy timestamp recorded HERE — triage and baseline diffs depend on it).

## Pause semantics

- Emit the brief, then STOP. Ask the human to execute (`nixos-rebuild --target-host`
  or equivalent) and to confirm with the deploy timestamp.
- Never simulate, fake, or infer the human's confirmation. "Looks deployed" is not
  confirmation.
- Confirmation may arrive in a LATER SESSION: the brief file is the resumable record.
  On resume, read the brief, then enter validation at the stage matching elapsed time.

## Optional corroboration (never a substitute)

After confirmation you MAY verify observably (new generation signals, restarted units,
`container_spec_*` changes landing in Prometheus) — as evidence FOR the human's
confirmation, never instead of it.

## Red flags

- Deploying without a brief.
- Proceeding on assumption rather than human confirmation.
- Rolling back without telling the human what state production is now in.

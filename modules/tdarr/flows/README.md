# Tdarr AV1 pipeline — policy assets

This directory holds policy *inputs* for the house AV1 transcoding pipeline: an
operator checklist (this file) paired with its machine-readable twin,
[`av1-policy.json`](./av1-policy.json).

## Division of labour

Tdarr **FlowTemplates live in the Tdarr server database** and are authored there
through Tdarr's web UI. This repository therefore seeds **no live templates** —
only the owner-reviewed constants, and the procedure for building flows around
them.

Deliberate non-goal: **there are no plugin identifiers anywhere in this repo**,
and none may be invented. Operators pick real filters and plugins from the
catalogue the server itself presents, guided by the constants below. Equally,
nothing here is wired into Tdarr automatically — the JSON is a bootstrap aid,
not a config file upstream knows about (see [Keeping in sync](#keeping-in-sync)).

## Per-library-root checklist

Two library roots are covered — `movies` (`/srv/movies`) and `tv` (`/srv/tv`);
Authority: docs/superpowers/plans/2026-12-13-tdarr-controller-worker-split.md §D5.
Author one flow per root, applying the same five stages, with per-root tuning
where noted.

1. **Precondition / filter — skip files that are already AV1.** Place a condition
   at the front of the flow that skips any source whose video codec is already
   `av1`; re-encoding buys nothing and risks regressions.
   Constant: `skipIfCodecAlreadyAv1 = true`.
2. **Source-bitrate floor — skip weak sources.** Low-bitrate sources cannot
   plausibly save meaningful space on re-encode and may come out *larger*. Keep
   only sources at or above the root's floor. Constant: `minSourceBitrateFloorMbps`
   — 2 for movies, 1 for tv (Mbps). This is the deliberate "aware of the
   likelihood of saving vs not" heuristic — when the margin looks poor, do not
   queue the file.
3. **Encode stage — SVT-AV1 software encoding, tiered per root.** Use the SVT-AV1
   software encoder (`encoderPreference = "svt-av1"`) with per-library-root CRF
   targets: `24` for movies, `26` for tv (`crfTargets = { movies = 24; tv = 26 }`).
   **PROVISIONAL** — these numbers are placeholders to be adjusted after the first
   UAT transcode batch; Authority: docs/superpowers/plans/2026-12-13-tdarr-controller-worker-split.md §D12.
   Audio defaults to stream copy (`audioStrategy = "copy"`); do not re-encode audio
   without a specific finding arguing for it.
4. **Post-encode size verification — gate the swap before acting on it.** Compare
   the encoded output against the source and require a reduction of at least
   `minSavingPercentBeforeSwap` (10) percent before treating the swap as
   worthwhile — likewise **provisional**. Authority: docs/superpowers/plans/2026-12-13-tdarr-controller-worker-split.md §D12.
   Smaller savings should leave the original in place for review rather than being
   swapped automatically.
5. **Delete the original — off by default.** The `deleteOriginalAfterSuccess` constant
   is initialised to `false`. Flip it per library root only after a confidence window
   of trusted transcodes for that root has passed — start with deletions switched off
   everywhere and enable a root only once its batches consistently clear stage 4.

## Keeping in sync

`av1-policy.json` is the machine-readable twin of this checklist: change a value
here and change it there in the same commit, and vice versa. Its schema is
**repo-proprietary** — a bootstrap input for whoever authors the FlowTemplates in
the UI; Tdarr neither parses it nor recognises it, so neither file is applied
automatically. Two keys carry structural meaning rather than tunable numbers:
`libraries` pins the legal root names (`movies`, `tv`) that this checklist maps
onto, and `version` stamps the schema generation so an operator who finds a stale
copy in the data directory can tell it apart. Seeding the file into the server
data directory only places it there for reference — it never creates or alters
FlowTemplates. If the two ever disagree, treat both as suspect until reconciled.

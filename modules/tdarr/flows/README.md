# Tdarr AV1 pipeline — policy assets

This directory holds policy _inputs_ for the house AV1 transcoding pipeline: an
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

Two library roots are covered — `movies` (`/srv/movies`) and `tv` (`/srv/tv`); since
2026-12-14 those host paths resolve canonically through `services.media.libraries`
in the inventory;
Authority: docs/superpowers/plans/2026-12-13-tdarr-controller-worker-split.md §D5.
Author one flow per root, applying the same five stages, with per-root tuning
where noted.

1. **Precondition / filter — skip files that are already AV1.** Place a condition
   at the front of the flow that skips any source whose video codec is already
   `av1`; re-encoding buys nothing and risks regressions.
   Constant: `skipIfCodecAlreadyAv1 = true`.
2. **Source-bitrate floor — skip weak sources.** Low-bitrate sources cannot
   plausibly save meaningful space on re-encode and may come out _larger_. Keep
   only sources at or above the root's floor. Constant: `minSourceBitrateFloorMbps`
   — 2 for movies, 1 for tv (Mbps). This is the deliberate "aware of the
   likelihood of saving vs not" heuristic — when the margin looks poor, do not
   queue the file.
3. **Encode stage — SVT-AV1 software encoding, tiered per root.** Use the SVT-AV1
   software encoder (`encoderPreference = "svt-av1"`) with per-library-root CRF
   targets: `24` for movies, `26` for tv (`crfTargets = { movies = 24; tv = 26 }`);
   schema v2 nests these under `encoderDomains.software`, and a parallel
   `encoderDomains.nvenc` domain carries hardware-encoder profile seeds (see the
   NVENC annex below).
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

## NVENC AV1 pipeline references (researched 2026-12-14)

Operator-facing companion to the checklist above, drawn entirely from cited
sources: every identifier below appears verbatim in its linked source, and
confidence is labelled wherever evidence is weaker than official or vendor
documentation. The structured NVENC profiles ship in
[`av1-policy.json`](./av1-policy.json) under `encoderDomains.nvenc`; the
software constants above remain untouched under `encoderDomains.software`. The
two domains coexist deliberately: NVENC trades bits-per-quality for markedly
higher throughput than slow software encodes (confidence: medium-high — vendor
and practitioner sources agree on the direction; exact ratios are
content-dependent), which suits speed-leaning trials, while SVT-AV1 remains the
efficiency anchor.

### Verified Tdarr identifier bank

Sources fetched directly; treat the values below as factual.

- The official **Check Node Hardware Encoder** flow plugin
  ([index.ts at master, HaveAGitGat/Tdarr_Plugins](https://github.com/HaveAGitGat/Tdarr_Plugins/blob/master/FlowPluginsTs/CommunityFlowPlugins/tools/checkNodeHardwareEncoder/1.0.0/index.ts))
  exposes a hardware-encoder dropdown whose values are exactly:
  `hevc_nvenc`, `hevc_amf`, `hevc_rkmpp`, `hevc_vaapi`, `hevc_qsv`,
  `hevc_videotoolbox`, `av1_nvenc`, `av1_amf`, `av1_vaapi`, `av1_qsv`,
  `av1_videotoolbox`. The plugin outputs `"1: Node has hardware"` or
  `"2: Node does not have hardware"`. The token that matters for GPU archival
  work on this fleet is `av1_nvenc`; nothing else in this annex is an
  identifier unless separately attested below.
- The **Set Video Encoder** plugin
  ([Tdarr docs](https://docs.tdarr.io/docs/plugins/flow-plugins/index/ffmpegCommand/Set%20Video%20Encoder))
  takes inputs: `Output Codec`, `Enable FFmpeg Preset`, `FFmpeg Preset`,
  `Enable FFmpeg Quality`, `FFmpeg Quality`, `Hardware Encoding`,
  `Hardware Type`, `Hardware Decoding`, `Force Encoding`. Note the semantics:
  its tooltips describe NVENC presets as **p1–p7** and define quality as
  _"crf (or qp for GPU encoding)"_ — that plugin drives **qp semantics, not cq**.
  Any template relying on `-cq` behaviour is therefore doing its own rate-control
  wiring, not leaning on this plugin's quality knob.
- Job routing to workers is **keyword-based**: jobs whose FFmpeg arguments contain
  `nvenc`, `cuda` or `vaapi` are directed to GPU workers
  ([workers documentation](https://docs.tdarr.io/docs/nodes/workers)). Practical
  consequence: our NVENC profiles must appear in the queued FFmpeg arguments in
  recognisable form for correct routing.
- Community-observed node **OPTION** label: _"Hardware Type: NVENC"_
  ([plexguide/tdarr-av1](https://github.com/plexguide/tdarr-av1)). **Confidence:
  medium** — search-cached evidence, not a fetched primary source; confirm against
  the live UI before scripting anything that depends on it.
- HandBrake GUI-internal encoder keys `nvenc_av1` / `nvenc_av1_10bit` are attested
  in [HandBrake issue #5606](https://github.com/HandBrake/HandBrake/issues/5606).
  **Caution:** the HandBrake CLI `-e` token for AV1-NVENC is **not established** —
  probe the encoder listing from HandBrakeCLI locally on the node build before
  attempting any scripted invocation.

### Profile calibration seeds

**Label: calibration seeds — LOW CONFIDENCE until locally validated under the
existing ten-percent minimum-saving floor. These are not prescriptions.**

Four seed profiles (structured equivalents ship in the policy json under
`encoderDomains.nvenc.profiles`):

| Seed              | Purpose                      | Seed arguments                                                                     |
| ----------------- | ---------------------------- | ---------------------------------------------------------------------------------- |
| HD archival       | 1080p-class library archives | `-c:v av1_nvenc -preset p6 -tune hq -rc vbr -cq 32 -b:v 0` (sweep cq 30 / 32 / 34) |
| UHD archival      | UHD-class library archives   | `-c:v av1_nvenc -preset p6 -rc vbr -cq 36 -b:v 0`                                  |
| Quality anchor    | High-fidelity anchor trial   | `-c:v av1_nvenc -preset p7 -tune hq -rc vbr -cq 26 -b:v 0`                         |
| Speed / low power | Throughput-leaning trials    | `-c:v av1_nvenc -preset p3 -tune hq -rc vbr -cq 36 -b:v 0`                         |

Rationale anchors, each tied to a cited source:

- **Why `-rc vbr -cq N -b:v 0`:** the community consensus archival recipe is
  constant-quality VBR with an explicit zero-video-bitrate, because NVENC's
  _implicit default_ `b:v` is 2 Mb/s, which would silently cap quality. Sources:
  [configure AV1 NVENC rate control](https://salivity.github.io/ffmpeg/article/configure-av1-nvenc-rate-control-and-quality-in-ffmpeg);
  [FFmpeg codecs manual](https://ffmpeg.org/ffmpeg-codecs.html).
- **Do not transpose CRF thinking into cq:** `-cq` is **NOT** on the x264/SVT-AV1
  CRF scale. Integer values lifted from `crfTargets` (our movies 24 / tv 26) must
  never be dropped straight into a cq slot. Source:
  [benchmarking NVENC vs CPU transcoding](https://dev.to/masonwritescode/benchmark-nvenc-vs-cpu-transcoding-and-find-your-real-break-even-with-ffmpeg-5gg5).
- **cq ceiling varies by build:** the current FFmpeg manual documents AV1 cq ranges
  reaching **63**; older 2024-era references said 51. Trust whatever
  `-h encoder=av1_nvenc` prints on the node's own FFmpeg build. Source:
  [FFmpeg codecs manual](https://ffmpeg.org/ffmpeg-codecs.html).
- **Antipattern:** combining a fixed non-zero `b:v` with `-cq` makes the cq target
  effectively moot — the bitrate ceiling overrides the quality mode. Source:
  maintainer testimony in
  [enhancr discussion #29](https://github.com/mafiosnik777/enhancr/discussions/29).

### Adaptable published examples (ranked)

1. **[dennix85/Tdarr-Handbrake-Flow](https://github.com/dennix85/Tdarr-Handbrake-Flow)** —
   closest architectural analogue to our design. Contains a published preset row
   _"NVIDIA_AV1_10bit | NVENC AV1 | slowest | 25"_, plus a SizeDurationChecker that
   rejects outputs larger than their inputs by a threshold — structurally identical
   to our `minSavingPercentBeforeSwap` gate — `[TDARR]`-tag based idempotence gating
   and `failFlow` branching. The author stresses the values are his defaults, not
   universally recommended numbers.
2. **[Smensink/tdarr-vmaf-av1-workflow](https://github.com/Smensink/tdarr-vmaf-av1-workflow)** —
   phase-two inspiration: a per-title cq search scored by VMAF (target 95), a
   worst-1%-frames floor, and awareness of CAMSI banding behaviour because NVENC
   AV1 trades gradient smoothness for bitrate savings in ways VMAF barely registers.
   Reported delivering 4K HDR episodes at 31–59 % size reductions. Notes candidly
   that NVENC achieves fewer bits per quality point than slow SVT-AV1 encodes.
3. **[Nicklas373 av1_nvenc option gist](https://gist.github.com/Nicklas373/6cf92b3594561bff326697a93ffb2e5b)** —
   useful knob checklist: presets; tunes `hq`/`ll`/`ull`/`lossless`/`uhq` (with the
   caveat that `uhq` requires Video Codec SDK ≥ 13.0); multipass
   disabled/`qres`/`fullres`; spatial/temporal adaptive quantisation with
   `aq-strength` 1–15 (default 8); `highbitdepth`; tile rows/columns. Partially
   superseded by the current manual — verify against the deployed FFmpeg build.
4. **[plexguide GUI procedure](https://github.com/plexguide/tdarr-av1)** — applicable
   to HandBrake-preset-import workflows specifically.

### House-empirical baseline

Our own jellyfin-ffmpeg 8.1.3 logs (transcode log dated 2026-12-05) prove
`av1_nvenc` over CUDA hardware frames works on this exact systemd-nspawn
passthrough stack. **However**, that invocation was a playback-oriented profile —
`-preset p1` (fastest/lowest quality), hard `b:v`/maxrate caps, and `tonemap_cuda`
collapsing HDR down to 8-bit yuv420p — and must not be imitated for archival
templates. Retain from it only the CUDA-chain skeleton:
`-init_hw_device cuda -hwaccel cuda -hwaccel_output_format cuda`.

### Preflight probe checklist before trusting any NVENC template

1. In-guest confirmation that the encoder exists:
   `ffmpeg -hide_banner -encoders | grep av1_nvenc`, followed by a one-frame encode
   against the actual Tdarr node image. Note the official installation docs'
   smoke-test exercises only `hevc_nvenc`, never AV1
   ([hardware transcoding docs](https://docs.tdarr.io/docs/installation/docker/hardware-transcoding)),
   so AV1 support is genuinely unverified by upstream testing.
2. Validate colour handling through `av1_nvenc`: use MediaInfo to confirm
   colour-range/primaries/trc retention on HDR trial encodes. **No fetched source
   evidences HDR metadata retention** — treat as unproven; keep
   `deleteOriginalAfterSuccess` as `false` until validated on our own trials.
3. Verify the preset integer range and the cq ceiling against the deployed build
   via `-h encoder=av1_nvenc` rather than assuming either the handbook defaults or
   third-party article figures apply to the node image we actually ship.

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

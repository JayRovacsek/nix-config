# Tdarr Controller/Worker Split on `weezing` — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use @subagent-driven-development (recommended) or @executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. Commit messages MUST follow the @git-commit skill (Conventional Commits, EN-AU prose; repo hooks enforce `conform` + `typos --locale en-au`).

**Goal:** Replace the orphaned `modules/tdarr` Docker-era stub with a controller + worker module pair running as a new nspawn party container (`weezing`) on dragonite, fed by inventory entries in `common/config.nix`, with declaratively seeded AV1 pipeline policy assets and a standalone worker module reusable on bare-metal hosts (e.g. missingno, later).

**Architecture:** Route α — native `pkgs.tdarr` binaries inside an ephemeral-rootfs nspawn guest, mirroring the proven jellyfin-in-goldeen pattern (CUDA base, seven `allowedDevices`, read-only `opengl-driver` bind, `PrivateDevices=false` unit escapes gated on `cudaSupport && boot.isContainer`). A role enum (`controller` | `client` | `both`) composes two modules: `modules/tdarr` (controller half, wraps upstream `nixos/modules/services/misc/tdarr/server.nix`) and `modules/tdarr-node` (worker half, wraps upstream `node.nix`, fills the currently-empty orphan directory). Shared state persists via the existing `shares[] → bindMounts` machinery (real bind mounts, write-through). AV1 pipeline deliverables are policy assets + operator checklist seeded with tmpfiles `C` rules (copy-if-absent, never clobbering operator edits); actual FlowTemplate creation happens in the Tdarr UI. Deliberate non-goal: embedding full FlowTemplate JSON with plugin identifiers — none may be invented.

**Tech Stack:** NixOS modules (pinned nixpkgs rev `f13cc2263db2091fb4650f8029eb334455cbde33`, ships `services.misc.tdarr` + `pkgs.tdarr` v3.10.00 unfree — `allowUnfree=true` already global), systemd-nspawn party containers (`hosts/dragonite/containers.nix`), agenix secrets, Blocky DNS, nixfmt/statix/deadnix pre-commit hooks. Australian English in all prose. Temporary files, if ever needed, go under `.tmp/` in-repo and are cleaned up afterwards (never `/tmp`).

**Owner rule (2026-12-13, ratified post-Task-6):** every literal port or IP value for Tdarr lives SOLELY in the `common/config.nix` `services.tdarr` inventory record (house pattern: bazarr/jellyfin-style fields). Modules and the façade reference inventory FIELD NAMES — in code AND in comments/descriptions/examples — never numeric literals. Consequences applied at ratification: the controller's redundant `serverIP = "0.0.0.0"` assignment is dropped (upstream binds all interfaces by default; a bind-wildcard carries no fleet-relevant address); the façade's fictional-IP `example` is dropped; trailing comments cite fields (e.g. "API port from services.tdarr.port"). Tasks 7–8 (guest assembly, handover docs) MUST obey — including any runbook prose, which should point at the inventory record rather than restate values.

**Evidence anchors** (verified against the pin / repo during planning):

- Upstream options: `services.tdarr.{enable,package,dataDir,libraryDir,user,group}`; `services.tdarr.server.*` as listed above; `services.tdarr.nodes.<id>.{enable,package,name,dataDir,serverURL,serverIP,serverPort,type,priority,pollInterval,startPaused,maxLogSizeMB,cronPluginUpdate,pathTranslators,workers.{transcodeGPU,transcodeCPU,healthcheckGPU,healthcheckCPU},environmentFile}`. Units: `tdarr-server`, `tdarr-node-<id>`, `tdarr-node-config-<id>` (oneshot API sync via curl+jq). Auto user/group creation only when names equal `"tdarr"`; additive merge with our own declarations is expected (proved by Task 5 eval gate).
- Party mechanics: `hosts/dragonite/containers.nix:121-141` (`partyMembers`, strictly alphabetical), `:156-160` (projection **unconditionally** inherits `macAddress`, `vlan`, `shares` — a weezing record omitting any of these fails evaluation), shares become real bind mounts (`:229-260`), container quota/DeviceAllow machinery at `:162-189`, tmpfiles `C` rule precedent for machine-id/key seeding (`:86-93`).
- Container name constraints: no underscores (upstream assertion); hyphenated Pokémon convention. New guests use `system.stateVersion = "26.05"` (goldeen precedent, `hosts/goldeen/default.nix:15`).
- Goldeen record template: `common/config.nix:117-243` (seven allowedDevices `:122-151`, bindMounts incl. ro opengl-driver `:152-188`, quotas `:189-190`, ips/mac `:193-203`, shares `:204-241`, `vlan = "media"` `:242`; media VLAN tag 50 defined ~`:1009-1012`).
- Inventory service-record schema exemplars: bazarr `common/config.nix:1060-1074`, sonarr ~`:1344-1358`; consumer behaviours: Authelia scoping `hosts/nidorino/authelia.nix:15-19`, nginx proxyPass stitching `hosts/nidorina/nginx.nix` (~`:140`, ~`:316-332`), Blocky fqdn map `modules/blocky/default.nix:148-156`.
- GPU unit-escape precedent (verbatim source): `modules/jellyfin/default.nix:12-31`.
- Upstream docs guidance honoured: `serverURL` recommended; `serverIP`/`serverPort` must still match for internal API calls; auth secrets via `environmentFile`, never in the store; mapped nodes need identical library paths on server and node (no path translators required for collocated/identical-mount deployments).

---

## Decision Register

Values marked **AUDIT** are computed during execution by running the stated command (never guessed). Values marked **CHOICE** require owner input — proposed defaults are stated so execution can proceed if the owner waves them through.

| # | Item | Proposed default | Resolver |
|---|------|------------------|----------|
| D1 | weezing IPv4 on media VLAN | next free in `192.168.50.0/24` | AUDIT: `rg -n '192\.168\.50\.' common/config.nix hosts/ \| sort` then pick lowest unused octet ≥ 3 |
| D2 | weezing MAC address | `02:42:c0:a8:` + two-digit zero-padded lowercase hex of D1 octet 3, ":" + same for octet 4 (e.g. `.50.7 → 32:07`; NEVER unpadded — `.50.7 → :32:7` would be malformed) | Derived from D1 (repo encode-IP convention, goldeen `.50.2 → 32:02`). Out-of-repo DHCP reservation is an operator follow-up (flagged in Task 8) |
| D3 | `tdarr` user uid | lowest unused in audited set; known neighbours `{274,275,306,400,401,977,988,998,10002,10105,…}` | AUDIT: `rg -n 'uid = ' common/config.nix \| sort -t= -k2 -n` |
| D4 | Container quotas | ~~`cpuQuota`/`memoryMax`~~ — **RESOLVED: OMITTED at bring-up**; add only if post-UAT measurement shows starvation or contention on dragonite | Owner choice (gate, 2026-12-13): no quotas initially; revisit via Task 8's UAT loop |
| D5 | Library scope | **RESOLVED: `/srv/movies` + `/srv/tv` only** (full goldeen parity); `/srv/music` excluded from video transcoding; `/srv/osts` **not** mounted initially | Owner choice (gate, 2026-12-13): confirmed |
| D6 | Auth posture | **RESOLVED: LAN-trust for bring-up** — `authelia = false` in inventory; auth enablement is a deferred flip governed by Task 8's precondition (agenix import + age.secrets + guest path verification, dash-prefix interim tolerance) | Owner choice (gate, 2026-12-13): defer secrets; harden after first trusted UAT pass |
| D7 | Ports | Adopt upstream defaults: API 8266, web UI 8265 (fleet audit shows 8260–8280 otherwise unclaimed) | Auto-adopted unless objected |
| D8 | Web UI / subdomain / protocol | subdomain `tdarr`, protocol `http`, single FQDN `weezing.local` (no service alias needed — container name already matches) | Auto-adopted |
| D9 | Display node name | `${hostname}-local` = upstream default behaviour (e.g. `weezing-local`) | Auto-adopted |
| D10 | State version | `26.05` | Auto (newest guest convention) |
| D11 | Missingno worker phase | **RESOLVED: deferred** to a follow-up spec (needs a storage-access mechanism that does not exist today + AMD VAAPI provisioning absent from repo); modules/tdarr-node is nonetheless written standalone-ready so that day costs only a host file | Owner confirmation (gate, 2026-12-13) |
| D12 | AV1 crf targets (`movies`/`tv`) + `minSavingPercentBeforeSwap` floor | **RESOLVED: provisional values accepted** — crf 24 movies / 26 tv, `minSavingPercentBeforeSwap` 10%, marked provisional in the seeded README; tune after first UAT transcode batch; original-delete stays OFF until trusted | Owner choice (gate, 2026-12-13): tune-later path confirmed |

---

## File Structure

| File | Responsibility | Action |
|------|----------------|--------|
| `common/config.nix` | Inventory: new `hosts.weezing` party record; new `services.tdarr` record (identity, users, ports, auth flag) | Modify |
| `linux/default.nix` | Standalone flake output registration so `weezing` is evaluable offline (`.#nixosConfigurations.weezing`) | Modify |
| `hosts/weezing/default.nix` | Guest module tree: imports `container-guest`, `time`, `timesyncd`, `tdarr`; hostname + stateVersion; inventory-fed user/group declaration (oddish pattern `hosts/oddish/default.nix:15-25`) | Create |
| `options/modules/tdarr/default.nix` | Bespoke option façade: `role` enum + assertions, worker preset knobs, AV1 policy tunables, inventory-fed port defaults (jellyfin options-layer pattern `options/modules/jellyfin/default.nix:22-34`) | Create |
| `modules/tdarr/default.nix` | **Rewrite** (delete orphan content wholesale): controller assembly — upstream server wiring, GPU unit escapes (jellyfin pattern), tmpfiles `C` seeds for AV1 policy assets, users glue notes | Modify (replace) |
| `modules/tdarr/flows/README.md` | Operator checklist for creating AV1 FlowTemplates in the UI (no invented plugin ids) | Create |
| `modules/tdarr/flows/av1-policy.json` | Machine-readable policy constants seeded into the server data dir; explicitly bootstrap input, not runtime auto-config | Create |
| `modules/tdarr-node/default.nix` | **Fill orphan directory**: standalone worker assembly — `nodes.<id>` config sourced from inventory defaults, preset-driven worker counts, optional environmentFile; rides the shared options façade via its own import (jellyfin double-import precedent), no dependency on the controller module itself | Create |
| `hosts/dragonite/containers.nix` | Append `"weezing"` to `partyMembers` (alphabetical tail) | Modify |

Dependency order matters: flows assets (Task 3) exist before the controller module references them (Task 5); options façade (Task 4) exists before both modules consume it.

---

### Task 0: Workspace Hygiene

> **Completion note (Task 8 handover):** workspace hygiene was delivered by orchestration via
> isolated-worktree setup — a dedicated `git worktree` off the ratified plan, with the baseline
> expectation (only the known recon diff) verified at creation; steps ticked as satisfied.

**Files:**
- Inspect: `modules/tdarr/default.nix` (currently modified vs HEAD — whitespace-only diff per recon)
- Delete: `modules/tdarr-node/` empty directory is intentionally **kept** and filled in Task 6 (resolves the dangling `nixosModules.tdarr-node` trap instead of deleting the name)

- [x] **Step 1: Record baseline state**

Run: `git status --porcelain` and `git --no-pager diff -- modules/tdarr/`
Expected: only the known whitespace diff on `modules/tdarr/default.nix`; nothing else unexpected. If unrelated dirty files appear, STOP and ask the owner before proceeding.

- [x] **Step 2: Preserve the legacy file intentionally**

The whole file is replaced in Task 5; the pre-existing whitespace diff is moot. Commit nothing here — proceed directly once Step 1 is clean. (If the owner prefers a preservation commit of the legacy state first, use: `git add modules/tdarr && git commit` with message `chore(tdarr): snapshot legacy module before controller/worker rewrite` — @git-commit skill.)

---

### Task 1: Inventory Surgery — `common/config.nix`

**Files:**
- Modify: `common/config.nix` — add `hosts.weezing` (alphabetical position after the last `s*` host entry; anchor search: `rg -n '^    tentacruel|^    staryu' common/config.nix`) and `services.tdarr` (alphabetical among `services` entries; anchor: `rg -n '^    staryu = |^    tentacruel = ' common/config.nix` inside the services attrset)

- [x] **Step 1: Audit D1/D2/D3 via the Decision Register commands; select concrete values**

- [x] **Step 2: Add the party host record**

Mirror goldeen (`common/config.nix:117-243`) — GPU device block copied **verbatim** (seven `allowedDevices` + bindMounts incl. ro `opengl-driver`), plus:

```nix
    weezing = {
      container = {
        # NVENC/CUDA passthrough mirrors goldeen/nidoking: DeviceAllow opens
        # the container's cgroup gate; nspawn's private /dev exposes just API
        # nodes, so each device is also bind-mounted via bindMounts below.
        allowedDevices = [ /* goldeen block, verbatim */ ];
        bindMounts = { /* goldeen block, verbatim */ };
        # D4 RESOLVED: no cpuQuota/memoryMax at bring-up (owner gate decision);
        # revisit only if UAT/post-deploy measurement shows starvation on dragonite.
      };
      hostname = "weezing";
      # Projection in hosts/dragonite/containers.nix inherits macAddress,
      # vlan and shares unconditionally — all three MUST be present.
      ips = [
        {
          address = "<D1>";
          fqdn = "weezing.local";
        }
      ];
      macAddress = "<D2>";
      shares = [
        { hostPath = "/srv/movies"; isReadOnly = false; mountPoint = "/srv/movies"; name = "movies"; }
        { hostPath = "/srv/tv"; isReadOnly = false; mountPoint = "/srv/tv"; name = "tv"; }
        { hostPath = "/var/lib/tdarr"; isReadOnly = false; mountPoint = "/var/lib/tdarr"; name = "tdarr"; }
      ];
      vlan = "media";
    };
```

`/var/lib/tdarr` as a share is what survives the ephemeral rootfs: upstream tmpfiles/`StateDirectory` rules create it idempotently inside the guest, but only this bind mount makes server state, node configs and seeded flows persist across reboots. Shares are real write-through bind mounts (no CoW), so transcodes written into `/srv/movies` land on the host dataset directly.

- [x] **Step 3: Add the service record**

```nix
    tdarr = {
      authelia = false;   # D6 RESOLVED: LAN-trust bring-up; flip + secrets wiring per Task 8 precondition later
      ipv4 = "<D1>";                       # must equal the hosting container's ips.address
      port = 8266;                         # API (upstream default serverPort)
      protocol = "http";
      subdomain = "tdarr";
      users = {
        tdarr = {
          group = "media";                 # servarr-suite precedent
          isSystemUser = true;
          name = "tdarr";
          uid = <D3>;
        };
      };
    };
```

Additionally record the web UI port using the repo's multi-port precedent (jellyfin uses `https-port`): add `webui-port = 8265;`. Confirm no schema consumer rejects extra keys — none observed; the only hard consumers are `lib/nginx.nix` (`protocol/ipv4/port` stitched by host files), `modules/blocky` (host `ips`), and `hosts/nidorino/authelia.nix` (presence+truthiness of `authelia`).

- [x] **Step 4: Verify `media` VLAN exists and eval parses**

Run: `rg -n 'name = "media"' common/config.nix` — expect the networks entry (tag 50, ~`:1009-1012`).
Run: `nix-instantiate --parse common/config.nix` — expect silent success (exit 0).

- [x] **Step 5: Commit**

`git add common/config.nix && git commit` — message as executed: `feat(common): add weezing party host and tdarr service records` (scope corrected from the original `feat(inventory)` draft to a conform-whitelisted value; @git-commit skill).

---

### Task 2: Register the Standalone Host Output

**Files:**
- Modify: `linux/default.nix` (containers section ~`:66-87`; goldeen line at `:68` is the template)

- [x] **Step 1: Add the weezing definition**

```nix
  # Tdarr controller+worker guest: CUDA base mirrors goldeen — NVENC AV1
  # transcodes need cudaSupport-enabled nixpkgs inside the guest.
  weezing = extend-host-as-container unstable-x86-cuda-base "weezing";
```

Place adjacent to goldeen with the explanatory comment (keeps CUDA-base guests grouped; avoids guessing the file's global ordering rule).

- [x] **Step 2: Syntax gate**

Run: `nix-instantiate --parse linux/default.nix` — expect exit 0.

- [x] **Step 3: Commit**

Message as executed: `feat(linux): register weezing container output` (scope corrected from the original `feat(hosts)` draft to a conform-whitelisted value).

---

### Task 3: AV1 Pipeline Assets (no Nix consumers yet — safe standalone)

**Files:**
- Create: `modules/tdarr/flows/README.md`
- Create: `modules/tdarr/flows/av1-policy.json`

- [x] **Step 1: Write the operator checklist**

`README.md` content requirements (EN-AU): explain that Tdarr FlowTemplates live in the server DB and are authored in the web UI; the repo seeds *policy inputs*, not live templates. Provide a per-library-root checklist with neutral, source-verifiable settings: (1) precondition/filter — skip when video codec is already `av1`; (2) skip when source bitrate is below a floor (re-encoding gains nothing and can enlarge files — the "aware of the likelihood of saving vs not" rule); (3) encode stage — SVT-AV1 software presets tiered by library (`movies`/`tv` crf placeholders marked *tune after first UAT pass*), audio stream copy default; (4) post-encode size verification; (5) delete original **only after** a confidence window — default OFF, flip per library once trusted. Cross-reference the JSON fields to the UI settings they inform.

- [x] **Step 2: Write the policy constants file**

```json
{
  "_note": "Bootstrap policy constants consumed by operators when authoring Tdarr FlowTemplates in the UI. Not automatically applied by Tdarr; keep in sync with flows/README.md checklist. Schema is repo-proprietary — do not expect upstream recognition.",
  "version": 1,
  "encoderPreference": "svt-av1",
  "skipIfCodecAlreadyAv1": true,
  "minSourceBitrateFloorMbps": { "movies": 2, "tv": 1 },
  "crfTargets": { "movies": 24, "tv": 26 },
  "minSavingPercentBeforeSwap": 10,
  "deleteOriginalAfterSuccess": false,
  "audioStrategy": "copy",
  "libraries": ["movies", "tv"]
}
```

D12 RESOLVED at the owner gate: crf 24 (movies) / 26 (tv) accepted as PROVISIONAL — the README must mark them "tune after first UAT transcode batch". `minSavingPercentBeforeSwap: 10` likewise provisional.

- [x] **Step 3: Validate JSON**

Run: `jq -e . modules/tdarr/flows/av1-policy.json >/dev/null && echo OK` — expect `OK`.

- [x] **Step 4: Commit**

Message: `feat(modules): seed AV1 pipeline policy assets and operator checklist` (scope corrected to a conform-whitelisted value; `tdarr` is not an allowed scope).

---

### Task 4: Options Façade — `options/modules/tdarr/default.nix`

**Files:**
- Create: `options/modules/tdarr/default.nix`

Pattern source: `options/modules/jellyfin/default.nix` (inventory-fed defaults at `:22-34`; config gated on Linux + enable). Deadnix guard: every declared option must be consumed by Task 5/6 modules — no speculative knobs.

- [x] **Step 1: Declare the façade**

```nix
{ config, lib, pkgs, self, ... }:
let
  cfg = config.services.tdarr;
  inv = self.common.config.services.tdarr;
in
{
  options.services.tdarr = {
    role = lib.mkOption {
      type = lib.types.enum [ "controller" "client" "both" ];
      default = "both";
      description = ''
        Composition of this host: whether it runs the Tdarr server
        (controller), a processing node (client), or both. Colocated
        deployments keep "both".
      '';
    };

    webuiPort = lib.mkOption {
      type = lib.types.port;
      default = inv.webui-port;
      defaultText = lib.literalExpression "self.common.config.services.tdarr.webui-port";
      description = "Port the Tdarr web UI listens on.";
    };

    workerPreset = lib.mkOption {
      type = lib.types.enum [ "auto" "gpu" "cpu" ];
      default = "auto";
      description = ''
        Worker-count preset for local nodes. "auto" selects GPU workers when
        the host evaluates with cudaSupport (dragonite-family guests), CPU
        workers otherwise. Counts remain overridable per node via upstream
        services.tdarr.nodes.<id>.workers.
      '';
    };

    serverUrl = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        Override for the controller URL local nodes dial into. Null (default)
        derives http://<services.tdarr.ipv4>:<serverPort> from inventory —
        correct for collocated "both" hosts and for guests sharing one
        inventory record. Pure-client hosts belonging to a REMOTE controller
        must set this explicitly (see assertion).
      '';
      example = "http://192.168.50.7:8266";
    };

    localNodeId = lib.mkOption {
      type = lib.types.str;
      default = "local";
      description = ''
        Identifier of the single local worker node this repo convention creates.
        Shared between modules/tdarr (GPU-escape unit naming) and
        modules/tdarr-node (the nodes.<id> attribute) so the two halves can
        never silently drift apart.
      '';
    };

    av1 = {
      policyFile = lib.mkOption {
        type = lib.types.path;
        default = ../modules/tdarr/flows/av1-policy.json;
        defaultText = lib.literalExpression "modules/tdarr/flows/av1-policy.json";
        description = "Policy constants seeded into the server data directory (copy-if-absent).";
      };
    };
  };

  config = lib.mkIf (pkgs.stdenv.hostPlatform.isLinux && (cfg.enable || cfg.server.enable || cfg.nodes != { })) {
    assertions = [
      {
        assertion = cfg.role != "client" || cfg.serverUrl != null || cfg.server.enable;
        message = ''
          services.tdarr.role = "client" needs an explicit services.tdarr.serverUrl
          (scheme://host:port) or a locally enabled server.
        '';
      }
      {
        assertion = cfg.serverUrl == null || builtins.match "[a-z]+://[^:/]+:[0-9]+" cfg.serverUrl != null;
        message = ''
          services.tdarr.serverUrl override must look like http://host:port — the
          port is required because it seeds the node's serverIP/serverPort fields.
        '';
      }
    ];
  };
}
```

- [x] **Step 2: Syntax + format gates**

Run: `nix-instantiate --parse options/modules/tdarr/default.nix`; then `nix fmt options/modules/tdarr/` (or let the pre-commit nixfmt hook normalise on commit).

- [x] **Step 3: Commit**

Message: `feat(options): declare tdarr role/preset/policy façade`.

---

### Task 5: Controller Module — rewrite `modules/tdarr/default.nix`

**Files:**
- Modify (full replacement): `modules/tdarr/default.nix`

Delete wholesale: oci-container block, `lib.docker`/`lib.users` helper usage, hardcoded PUID/PGID 974/10002, `/transcode` mount, flat `healthcheckGPU/transcodeGPU` node options (shape proven incompatible with the pin), explicit firewall ports (upstream `openFirewall` handles them), and the erroneous native `services.tdarr` block.

- [x] **Step 1: Write the replacement**

```nix
{ config, lib, pkgs, self, ... }:
let
  cfg = config.services.tdarr;
  inv = self.common.config.services.tdarr;
  isController = cfg.role == "controller" || cfg.role == "both";
  isWorker = cfg.role == "client" || cfg.role == "both";
  gpuEscapesNeeded = (pkgs.config.cudaSupport or false) && config.boot.isContainer;

  # Locally derived unit list — deliberately NOT read from config.systemd.services:
  # forcing that fixed point from inside this module's own let bindings is
  # non-productive (the key set would depend on the assignment that depends on it)
  # and evaluates to infinite recursion. Static derivation from role flags is
  # provably cycle-free; the localNodeId façade option keeps these names in
  # lockstep with modules/tdarr-node. Gating on isController/isWorker prevents
  # orphan partial-unit definitions when a role does not create that unit.
  workerNodeUnitNames = lib.optionals isWorker (
    lib.flatten (
      map (id: [ "tdarr-node-${id}" "tdarr-node-config-${id}" ]) [ cfg.localNodeId ]
    )
  );
  escapedUnitNames = lib.optionals isController [ "tdarr-server" ] ++ workerNodeUnitNames;
in
{
  imports = [
    ../../options/modules/tdarr
    self.nixosModules.tdarr-node
  ];

  config = lib.mkMerge [
    (lib.mkIf (isController || cfg.nodes != { }) {
      services.tdarr = {
        enable = isController;               # convenience switch: server + auto user plumbing
        package = pkgs.tdarr;
        dataDir = "/var/lib/tdarr";          # persisted via weezing share (Task 1)
        libraryDir = [ "/srv/movies" "/srv/tv" ];   # D5 — grants ReadWritePaths on units
        user = "tdarr";                      # matches inventory name; upstream additive merge OK
        group = "media";
        server = lib.mkIf isController {
          enable = true;
          serverPort = inv.port;             # 8266 from inventory
          webUIPort = cfg.webuiPort;         # façade default <- inventory webui-port
          serverIP = "0.0.0.0";
          openFirewall = true;
          cronPluginUpdate = "0 2 * * *";    # carried over from legacy intent
          maxLogSizeMB = 10;
          auth.enable = inv.authelia;        # D6 posture flows from inventory truthiness
          environmentFile = lib.mkIf inv.authelia "/run/agenix/tdarr-server-env";
        };
      };

      # Seed AV1 policy assets: plain C copies from the store only when the
      # path is absent, so operator edits survive rebuilds. Column shape mirrors
      # the machine-id precedent verbatim — "C <path> <mode> <user> <group> - - <src>"
      # (two hyphens: age, expiration) at hosts/dragonite/containers.nix:82-93.
      # Miscounted columns fail SILENTLY at runtime; Task 7 inspects the rendered
      # rules and Task 8 verifies the file on first boot.
      systemd.tmpfiles.rules = lib.mkIf isController [
        "d /var/lib/tdarr/flows 0750 tdarr media - -"
        "C /var/lib/tdarr/flows/av1-policy.json 0644 tdarr media - - ${cfg.av1.policyFile}"
      ];
    })
    (lib.mkIf gpuEscapesNeeded {
      # Escapes precedent: modules/jellyfin/default.nix:12-31 (gated so native or
      # CPU-only hosts keep upstream sandbox defaults).
      systemd.services = lib.genAttrs escapedUnitNames ( _unitName: {
        environment.LD_LIBRARY_PATH = "/run/opengl-driver/lib";
        serviceConfig.DeviceAllow = lib.mkForce [
          "/dev/nvidia0 rw"
          "/dev/nvidiactl rw"
          "/dev/nvidia-uvm rw"
          "/dev/nvidia-uvm-tools rw"
          "/dev/nvidia-modeset rw"
        ];
        serviceConfig.PrivateDevices = lib.mkForce false;
      });
    })
  ];
}
```

Implementation notes:

- **Why static unit names rather than prefix-scanning `config.systemd.services`:** upstream names are `tdarr-server`, `tdarr-node-<id>` and `tdarr-node-config-<id>`; deriving them locally from role flags plus `cfg.localNodeId` is acyclic by construction, and the shared façade option eliminates drift between the two modules. If upstream ever renames units, Task 7's eval gate surfaces it immediately (unit properties silently not applied is the failure mode to watch for — verify with `nix eval .#nixosConfigurations.dragonite.config.containers.weezing.config.systemd.services.tdarr-server.serviceConfig.DeviceAllow`). ⚠️ Ratification (Task 7): probe the DRAGONITE PROJECTION, never the standalone `.#nixosConfigurations.weezing` output for escape assertions — the projection wrapper injects `boot.isContainer = true` while the standalone output does not (the shim at `modules/build-container-shim/default.nix` sets neither), so `gpuEscapesNeeded` legitimately evaluates false there and DeviceAllow is empty BY DESIGN on the standalone path.
- **Duplicate top-level `config =` attributes at the same level are a compile error** — hence the single `lib.mkMerge` wrapper with two conditionally merged blocks (services/tmpfiles always-on-eligible; GPU escapes gated on `cudaSupport && boot.isContainer`, exactly mirroring `modules/jellyfin/default.nix:19-31`).
- **User merging:** upstream auto-creates `users.users.tdarr` (isSystemUser/home/createHome) when `cfg.user == "tdarr"`; `hosts/weezing/default.nix` declares the SAME user with the inventory uid + `group = "media"` + `video`/`render` extraGroups. Both definitions merge additively (no mkForce required) — Task 7's eval gate proves it. Group `media` membership comes from the inventory users block (Task 1) consumed oddish-style in the host file, NOT duplicated here.
- **Base-config duplication is intentional and merge-safe:** `modules/tdarr-node` repeats `user`/`group`/`dataDir`/`libraryDir` under `lib.mkDefault` so the controller's plain assignments win on colocated hosts (scalar equality + mkDefault priority avoid both conflict errors AND `listOf` concatenation duplicates), while a standalone worker importing only the node module still resolves working values.
- Deadnix guard: every façade option (`role`, `webuiPort`, `workerPreset`, `serverUrl`, `localNodeId`, `av1.policyFile`) is consumed by Tasks 5–6; add nothing speculative.

- [x] **Step 2: Wire conditional worker inclusion**

`modules/tdarr` imports `self.nixosModules.tdarr-node` unconditionally (as drafted); the worker module itself self-gates on `role != "controller"`. Alternative considered and rejected: `mkIf` around the import inside the host file — rejected because it leaks composition knowledge into every consuming host (violates DRY/house wrapper pattern).

- [x] **Step 3: Syntax gate**

Run: `nix-instantiate --parse modules/tdarr/default.nix` — expect exit 0. Fix any accidental duplicate-attribute errors surfaced here (they are compile-time in Nix).

- [x] **Step 4: Commit**

Message: `feat(modules): rewrite module as controller with GPU escapes and policy seeds` (scope corrected to a conform-whitelisted value).

---

### Task 6: Worker Module — fill `modules/tdarr-node/default.nix`

**Files:**
- Create (fills orphan directory; resolves the dangling `nixosModules.tdarr-node` trap): `modules/tdarr-node/default.nix`

Must be **standalone**: a bare-metal worker (future missingno) imports ONLY this module — upstream option declarations arrive via nixpkgs `module-list.nix` automatically, and the bespoke façade rides along via its own import (double-import safety proven by the jellyfin precedent; see snippet).

- [x] **Step 1: Write the module**

```nix
{ config, lib, pkgs, self, ... }:
let
  cfg = config.services.tdarr;
  inv = self.common.config.services.tdarr;
  isWorker = cfg.role == "client" || cfg.role == "both";
  gpuCapable = pkgs.config.cudaSupport or false;
  useGpu = cfg.workerPreset == "gpu" || (cfg.workerPreset == "auto" && gpuCapable);

  # Inventory-derived default; explicit façade override wins. The Task 4 assertion
  # guarantees any override matches scheme://host:port, so the match below cannot
  # silently yield null on misconfigured input.
  serverUrl =
    if cfg.serverUrl != null then cfg.serverUrl
    else "http://${inv.ipv4}:${toString inv.port}";
  urlParts = builtins.match "[a-z]+://([^:/]+):([0-9]+)" serverUrl;
  serverIp = builtins.head urlParts;
  serverPort = lib.toInt (builtins.elemAt urlParts 1);

  workers = if useGpu
    then { transcodeGPU = 1; transcodeCPU = 0; healthcheckGPU = 1; healthcheckCPU = 1; }
    else { transcodeGPU = 0; transcodeCPU = 2; healthcheckGPU = 0; healthcheckCPU = 1; };
in
{
  # Ride-along façade import keeps this module standalone: a bare-metal worker
  # (future missingno) imports ONLY modules/tdarr-node, so the bespoke options
  # it consumes must be declared in its own closure. Double-import alongside
  # modules/tdarr is proven safe in this repo — options/modules/jellyfin is both
  # bulk-loaded via common/options.nix and explicitly imported by
  # modules/jellyfin/default.nix:10 (goldeen evaluates with both).
  imports = [ ../../options/modules/tdarr ];

  # Outer gate is plain `isWorker` (reviewer rec): the role enum expresses
  # intent, and this block sets nodes.<id>.enable = true itself, activating
  # upstream units — no reliance on services.tdarr.enable, which a pure-client
  # host never sets (the old conjunction could deadlock activation).
  config = lib.mkIf isWorker {
    # mkDefault base assignments: modules/tdarr sets the SAME scalars plainly
    # on colocated hosts. libraryDir is a listOf — equal-priority definitions
    # would CONCATENATE into duplicate paths — so the worker's copies yield to
    # the controller's plain assignments via mkDefault, while a standalone
    # worker (sole definition present) still gets working defaults. Keep the
    # values textually in sync with modules/tdarr (house precedent: jellyfin/
    # nextcloud each carry their own copy of the GPU-escape logic).
    services.tdarr = {
      user = lib.mkDefault "tdarr";
      group = lib.mkDefault inv.users.tdarr.group;   # "media" from inventory
      dataDir = lib.mkDefault "/var/lib/tdarr";
      libraryDir = lib.mkDefault [ "/srv/movies" "/srv/tv" ];   # D5 scope
    };

    # Collocated/identical-mount deployments need NO pathTranslators: server and
    # node see the same canonical /srv paths (upstream docs guidance). A future
    # remote mapped worker behind NFS may need e.g.
    # [{ server = "/srv/movies"; node = "/mnt/media/movies"; }] — left as a comment.

    services.tdarr.nodes.${cfg.localNodeId} = {
      enable = true;
      # name defaults to "${config.networking.hostName}-${localNodeId}" upstream (D9)
      serverURL = serverUrl;
      serverIP = serverIp;                 # must match serverURL host (upstream node
      inherit serverPort;             # binary uses these for internal API calls)
      type = "mapped";
      priority = 0;
      pollInterval = 2000;
      maxLogSizeMB = 10;
      cronPluginUpdate = "0 2 * * *";
      inherit workers;
      environmentFile = lib.mkIf inv.authelia "/run/agenix/tdarr-node-env";
    };
  };
}
```

Notes:

> **Ratification footnote (2026-12-13):** the implementation (commits a68241d7, ceb15cb6) deliberately supersedes two statements in the snippet above — future reviewers should grade against these, not the stale wording: (a) façade double-import safety rests on the ride-along EXPLICIT import plus NixOS module-system path deduplication, NOT on bulk loading — the `all-modules` bundle in `common/options.nix` has no host-facing consumer (hosts assemble from `minimal` + explicit capability imports); (b) permanent-code comments carry no bare register shorthands (D5/(D9)-style) per the house comment convention ratified during review — see the Owner rule paragraph and the self-contained citations in the shipped files.

- dataDir inherits the persisted `/var/lib/tdarr` share; upstream tmpfiles creates `${dataDir}/nodes/<id>` subdirs and the unit's `StateDirectory` handles the `/var/lib/` prefix case idempotently.
- Use explicit `name = value;` assignments wherever the option key differs from the let-binding identifier. Case sensitivity bites here: upstream options are `serverIP`/`serverPort` while the derivations are named `serverIp`/`serverPort` — write `serverIP = serverIp;` explicitly. Plain `inherit workers;` remains valid (names coincide).
- If a future remote-client host lives outside the weezing inventory record, set `services.tdarr.serverUrl` per-host; nothing else changes because the derivation runs off the effective URL.

- [x] **Step 2: Syntax gate**

Run: `nix-instantiate --parse modules/tdarr-node/default.nix` — expect exit 0.

- [x] **Step 3: Commit**

Message: `feat(modules): add standalone worker module consuming inventory defaults` (scope corrected to a conform-whitelisted value).

---

### Task 7: Guest Host Assembly + Offline Eval Gates

**Files:**
- Create: `hosts/weezing/default.nix`
- Modify: `hosts/dragonite/containers.nix:121-141` — append `"weezing"` to `partyMembers` (alphabetical tail after `"tentacruel"`)

- [x] **Step 1: Write the guest host file**

Mirror `hosts/goldeen/default.nix` minimal-set (dropping jellyfin-era extras we do not need yet — agenix/alloy/nix-topology can be added when secrets/metrics wiring lands; time+timesyncd kept for scheduler integrity):

> **Retro-ratification (final review, 2026-12-13):** the shipped `hosts/weezing/default.nix` supersedes the verbose users snippet below in two respects: (a) the media group is inherited wholesale from `services.media.groups` — tdarr reaches the group via the inventory record's PRIMARY `group = "media"` rather than a host-restated members list; (b) `users.tdarr` is the inventory record merged with `// { extraGroups = [ "video" "render" ]; }` — closing the plan snippet's GPU-device-groups gap while keeping every literal uid/gid inside the inventory (owner rule). The "agenix not imported yet" limb of this paragraph was overtaken by the Task 7 collision ratification (Task 8 Step 1 item 2 footnote): the agenix import ships from day one. Probe guidance for projection-targeted gates: `hosts/weezing/README.md` §8.

```nix
{ self, ... }:
{
  imports = with self.nixosModules; [
    container-guest
    tdarr
    time
    timesyncd
  ];

  networking.hostName = "weezing";

  system.stateVersion = "26.05";

  # Inventory-fed user/group declaration (oddish pattern: hosts/oddish/default.nix:15-25).
  # Merges additively with the upstream module's auto-created tdarr user (Task 5 note).
  users = {
    groups.media = {
      gid = self.common.config.services.media.groups.media.gid;
      members = [ "tdarr" ];
    };
    users.tdarr = {
      createHome = false;
      description = "Runs the Tdarr controller/node";
      extraGroups = [ "video" "render" ];
      group = "media";
      isSystemUser = true;
      uid = self.common.config.services.tdarr.users.tdarr.uid;
    };
  };
}
```

(`container-guest` provides the guest shim incl. stateBindMounts + networkd DHCP; required for party semantics.)

- [x] **Step 2: Append to partyMembers**

Insert `"weezing"` after `"tentacruel"` in `hosts/dragonite/containers.nix:140`. The projection inherits `macAddress`, `vlan`, `shares` unconditionally — Task 1 guarantees all three exist.

- [x] **Step 3: Lightweight option/type gate (fast feedback before the heavy build)**

Run: `nix eval --raw .#nixosConfigurations.weezing.config.services.tdarr.role` — expect `both`.
Run: `nix eval --raw .#nixosConfigurations.weezing.config.services.tdarr.nodes.local.type` — expect `mapped`.
Run: `nix eval .#nixosConfigurations.weezing.config.systemd.tmpfiles.rules` — expect the two flows rules, with the `C` row's column shape EXACTLY matching `hosts/dragonite/containers.nix:89` (`C <path> <mode> <user> <group> - - <src>`, two hyphens). A miscount fails silently at runtime — catch it here.
Fix-forward any option-resolution errors (this gate specifically proves the upstream-auto-user vs inventory-user additive merge, the role→nodes gating logic, and the mkDefault base-merge semantics).

- [x] **Step 4: Full closure eval (definitive, offline — no hardware needed)**

Run: `nix build --no-link .#nixosConfigurations.weezing.config.system.build.toplevel.drvPath`
Expected: builds the guest system closure successfully (downloads/derivations aside, this catches: duplicate attribute clashes, missing imports through `self.nixosModules.tdarr-node`, tmpfiles string interpolations, agenix path typos surfacing as option errors, unfree acceptance).
Note: first run may take a while; subsequent runs are incremental. If the closure build stalls on hydra-blocking derivations, fall back to `nix eval .#nixosConfigurations.weezing.config.systemd.services.tdarr-server.environment` + `…services.tdarr.nodes` inspections as a weaker-but-sufficient gate, and record the limitation in the handover notes. ⚠️ Ratification (Task 7): the `.drvPath` suffix form is UNBUILDABLE — Nix rejects the returned store path's flake context ("refers to a complete source and binary closure"). The sanctioned equivalent that fulfils the same obligation: `nix build --no-link .#nixosConfigurations.weezing.config.system.build.toplevel` (succeeded at Task 7: 69 derivations, tdarr 3.10.00 from cache.nixos-cuda.org, toplevel output present). Future gate authors: use the `toplevel` attribute or discard the string context first.

- [x] **Step 5: Repo lint/format gates**

Run: `git add -A && nix flake check` (or the narrower pre-commit subset: `statix check` + `deadnix` + `nixfmt --check` over touched files) — expect clean; fix-forward per @nix-build-verification patterns. Beware deadnix trips on any façade option left unconsumed — prune rather than suppress.

- [x] **Step 6: Commit**

Message: `feat(tree-wide): assemble weezing controller worker guest and join dragonite party` (spans `hosts/weezing/` + `hosts/dragonite/containers.nix`; scope corrected to a conform-whitelisted value).

---

### Task 8: Handover, Secrets Wiring Notes, Follow-ups

**Files:**
- Modify: this plan file (tick checkboxes as tasks complete — commit alongside each task's own commit where practical)
- Optional create (D6-dependent): `secrets/tdarr/server-env.age` / `secrets/tdarr/node-env.age` — **only** when the owner confirms auth posture; generate contents offline (`openssl rand -base64 48` style), NEVER commit plaintext; recipient identities follow the existing per-host agenix wiring (mirror `modules/nextcloud/default.nix:26-41` consumer pattern; exact runtime path under the guest to be confirmed against that module during execution, not guessed here).

- [x] **Step 1: Document operator follow-ups (add to plan or a short `hosts/weezing/README.md`)** — delivered as `hosts/weezing/README.md`, the plan-sanctioned alternative location

1. DHCP reservation for D2 MAC outside this repo (inventory encode-IP convention implies an external lease map).
2. Authelia rules auto-generate from `authelia = true` (nidorino) — nothing to edit there; nginx FQDN vhost (`tdarr.<domain>`) is OPTIONAL phase 2 (wire per `hosts/nidorina/nginx.nix` proxyPass pattern only if UI exposure beyond LAN is wanted). **Auth-enablement precondition:** ~~weezing ships WITHOUT the `agenix` import~~ ⚠️ RATIFICATION (Task 7): precondition (a) is satisfied OUT-OF-BAND — `hosts/weezing/default.nix` imports `agenix` from day one because `container-guest → modules/ssh` ASSIGNS `age.*` options whose DECLARATIONS ship only with the agenix module (goldeen-precedented; the initial no-agenix plan collided at eval and was fix-forwarded). Live obligations on a D6 flip reduce to: (b) declare `age.secrets` for the server/node env files with correct recipient identities (mirror `modules/nextcloud/default.nix:26-41`), (c) verify the decrypted runtime path inside the guest (dragonite auto-binds `/agenix` per `hosts/dragonite/containers.nix:232-237`). Interim tolerance option: dash-prefixed `environmentFile` values (`-/run/agenix/tdarr-server-env`) make systemd ignore absence instead of hard-failing the unit. **Separate PRE-DEPLOY prerequisite (blocks first boot of `container@weezing`, not the merge):** the weezing agent identities (`/agenix/id-ed25519-weezing-primary` [+ secondary per fleet convention]) exist nowhere in-repo — generate host-side via the `generate-host-agenix-keys` app (`apps/agenix.nix`, which iterates `nixosConfigurations` and covers weezing automatically post-registration) and distribute into dragonite's agenix store tree alongside the existing siblings (identical wiring to the other nineteen guests; "secrets never live in this repo" per `containers.nix:52-53`). Until then, any agenix decrypt needing a weezing identity — including the shared `secrets/ssh/type-*.age` blobs activated inside the guest — fails at activation.
3. Missingno worker: deferred (D11) — blocked on a storage-access mechanism (no shares/NFS client exists on that host today) and AMD VAAPI provisioning (absent from repo; `hardware.graphics` stack present but no encode path). Separate spec required.
4. Tdarr package lag: nixpkgs pin carries 3.10.00 vs upstream 3.12.x rolling — accept via `updateScript` cadence; revisit only if a needed feature/plugin demands newer.
5. UAT tuning: first real transcode batch informs the crf targets, `minSavingPercentBeforeSwap`, the D6 auth flip, and whether D4 quotas become necessary.

- [x] **Step 2: Final verification-before-completion sweep (@verification-before-completion)** — sweep evidence (probes, lints, owner-rule scans) committed alongside `9e262263` and re-verified by the final whole-implementation review

Re-run Task 7 Steps 3–5 end to end on the final tree; confirm `git status` clean (aside from this doc), hooks passed, and every checkbox ticked. Only then declare completion — evidence over assertion.

- [ ] **Step 3: Fleet deploy (manual, owner-executed, post-merge)**

`nixos-rebuild switch` on dragonite (or whatever applies party containers), then: `systemctl status container@weezing`, `journalctl -u container@weezing -e`, confirm the tmpfiles `C` seed fired — on the HOST: `ls -l /var/lib/tdarr/flows/av1-policy.json` (visible directly because the share is a real bind mount), browse `http://<D1>:8265`, confirm the local node registers online, run a single-file transcode smoke test, verify output lands in `/srv/...` and original-delete behaviour matches policy defaults (OFF until trusted).

**Handover completion (Task 8, 2026-12-13):** `hosts/weezing/README.md` created as the operator
runbook (first-boot agenix-key prerequisites, deploy + smoke-test sequence, DHCP reservation,
AV1 pipeline operation, auth-flip decision ladder, future-work backlog, verification-gate
cheat-sheet incl. both Task 7 ratifications); Tasks 0–7 checkboxes ticked with ratification
footnotes untouched; Step 1's deliverable landed in this runbook, Step 2's sweep evidence is
committed alongside it, Step 3 (fleet deploy — owner-executed, post-merge) remains outstanding.

---

## Risks & Mitigations

| Risk | Mitigation (encoded above) |
|------|----------------------------|
| Ephemeral rootfs loses server state/flights | `/var/lib/tdarr` share → real write-through bind mount (Task 1); upstream tmpfiles `d` + `StateDirectory` coexist idempotently |
| Upstream auto-user collides with inventory user | Additive merge expected; proven by Task 7 Step 3 eval gate before any fleet deploy |
| `serverURL`/`serverIP` mismatch bricks node internal API calls | Task 6 derivation rule + upstream docs citation; assertion prevents unguided pure-client configs |
| Flow asset clobbering operator edits | tmpfiles plain `C` copy-if-absent semantics only (Task 5); refresh is a deliberate manual act |
| Inventing FlowTemplate plugin ids | Hard non-goal; assets are policy constants + human checklist only (Tasks 3, 8) |
| Quota overcommit on dragonite | D4 RESOLVED — no quotas at bring-up; revisit per Task 8's UAT loop only if measurement demands it |
| Missing secrets runtime path guesswork | Task 8's auth-enablement precondition — agenix import SATISFIED at ship (Task 7 ratification, Task 8 Step 1 item 2); remaining before any D6 flip: age.secrets declarations + in-guest path verification against `modules/nextcloud` precedent, dash-prefix interim tolerance. environmentFile paths without `-` hard-fail units when files are absent. SEPARATE pre-deploy gate: weezing agent identities must be generated host-side (apps/agenix.nix) before first boot |
| Orphan-directory eval trap | `modules/tdarr-node/` filled with a real `default.nix` (Task 6) rather than left dangling |

## Out of Scope (explicit)

- Full FlowTemplate JSON authorship/auto-import via API (future enhancement; seeds today are policy-only).
- Missingno/bare-metal workers, AMD VAAPI stack, NFS/CIFS media access (D11 follow-up spec).
- Nginx/authenticated-FQDN exposure (phase 2, D6/D8 dependent).
- Dual-mode container-image escape hatch (Route γ — deliberately deferred per YAGNI; noted here so the seam survives intellectually).
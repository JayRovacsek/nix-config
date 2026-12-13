# Weezing — operator handover runbook

Tdarr controller + worker guest on dragonite. Design authority and decision register: `docs/superpowers/plans/2026-12-13-tdarr-controller-worker-split.md` ("the plan"). Owner rule (plan §Owner rule): literal addresses/ports/gids live SOLELY in the `services.tdarr` and `hosts.weezing` records of `common/config.nix`; this documentation cites inventory FIELD NAMES, never values.

## 1. What runs where

- `weezing` is a systemd-nspawn party container projected by `hosts/dragonite/containers.nix`, registered standalone-evaluable in `linux/default.nix` on the CUDA base beside its siblings (goldeen et al.), so NVENC AV1 encodes work inside the guest.
- Role `both`: Tdarr server (controller) PLUS one mapped local worker node — units `tdarr-server`, `tdarr-node-local`, `tdarr-node-config-local` (node id is façade option `services.tdarr.localNodeId`, default `local`).
- Persistence: the guest rootfs is ephemeral, so server state lives on the `/var/lib/tdarr` share — a REAL bind mount — while `/srv/movies` and `/srv/tv` are write-through media shares (scope per plan §Decision Register D5).
- Packages: the pinned nixpkgs ships tdarr 3.10.00 (unfree, accepted globally); the official image rolls to 3.12.x. Accepted lag — revisit ONLY via the pin's updateScript cadence, and only if a needed feature demands newer.

## 2. First-boot prerequisites (deployment-blocking)

Weezing's agenix agent identities — `/agenix/id-ed25519-weezing-primary` (+ `-secondary` per fleet convention) — exist NOWHERE in-repo ("secrets never live in this repo", `hosts/dragonite/containers.nix` header comment). Before the first activation of `container@weezing`:

1. Generate them host-side via the `generate-host-agenix-keys` app (`apps/agenix.nix` iterates `nixosConfigurations`, covering weezing automatically post-registration).
2. Distribute the keypair into dragonite's agenix store tree alongside the existing siblings, matching the per-guest layout the bind mounts consume.

Until then EVERY decrypt needing a weezing identity fails at activation — including shared `secrets/ssh/type-*.age` material activated inside the guest. Stands irrespective of auth posture.

## 3. Deploy + smoke-test runbook (manual, owner-executed, post-merge)

On dragonite:

1. `nixos-rebuild switch` on the tree applying party containers (`hosts/dragonite/containers.nix`).
2. `systemctl status container@weezing`; `journalctl -u container@weezing -e`.
3. Confirm the tmpfiles seed fired — visible DIRECTLY on the host (real bind mount): `ls -l /var/lib/tdarr/flows/av1-policy.json`.
4. Browse the web UI at the address recorded in the inventory — `services.tdarr.protocol`, `.ipv4`, `.webui-port` (an FQDN alias exists via the `hosts.weezing` `ips[].fqdn` entry).
5. Confirm the local node registers ONLINE (display name follows the upstream `${hostname}-${localNodeId}` convention).
6. Single-file transcode smoke test on either library root; verify output lands under `/srv/movies` or `/srv/tv`, and original-delete behaviour matches policy — `deleteOriginalAfterSuccess` stays FALSE until the root earns trust (§5).

## 4. DHCP reservation

`hosts.weezing.macAddress` follows the repo's encode-IP convention derived from `services.tdarr.ipv4` (plan §Decision Register D2). The lease map lives OUTSIDE this repo: reserve a stable address for that MAC before relying on `services.tdarr.ipv4` staying reachable.

## 5. AV1 pipeline operation

- FlowTemplates are authored IN THE TDARR WEB UI and live in the server database — never in-repo; no plugin identifiers exist or may be invented (hard non-goal, plan §Out of Scope).
- `modules/tdarr/flows/README.md` is the operator checklist (already-AV1 skip, source-bitrate floor, per-root SVT-AV1 encode, post-encode size gate, delete-after-confidence-window); `modules/tdarr/flows/av1-policy.json` is its machine-readable twin — change one, change the other in the same commit.
- Seeded constants are PROVISIONAL: per-root crf targets and `minSavingPercentBeforeSwap` await tuning after the first UAT transcode batch (owner gate, plan §Decision Register D12).

## 6. Auth flip (deferred owner decision)

Current posture is LAN-trust: `services.tdarr.authelia` is false in inventory and the controller feeds it straight to upstream's `auth.enable`. Authelia-side rules auto-derive from that flag (nidorino scoping pattern), so nothing needs editing THERE on a flip. Enabling auth properly — after a trusted UAT pass — requires, per plan §Task 8 Step 1 item 2:

1. `age.secrets` declarations for the server + node env files, mirroring the recipient pattern in `modules/nextcloud/default.nix`; contents generated offline, plaintext never committed. The modules already wire the guarded `environmentFile` paths to `/run/agenix/tdarr-{server,node}-env`.
2. In-guest verification of the decrypted runtime path — dragonite auto-binds a per-guest `/agenix` tree into each party guest.
3. Optional interim tolerance: dash-prefixed values (`-/run/agenix/...`) let systemd ignore absence instead of hard-failing units mid-transition.
4. Optional phase 2: nginx FQDN vhost (`tdarr.<domain>`) per the `hosts/nidorina/nginx.nix` proxyPass pattern — only if UI exposure beyond the LAN is wanted.

## 7. Future work pointers

- Bare-metal worker (missingno et al.): DEFERRED to its own spec (plan §D11) — no storage-access mechanism (shares/NFS client) exists there today, and AMD VAAPI provisioning is absent from the repo. `modules/tdarr-node` is standalone-ready: a future host imports only that module (façade rides along via its own import; the module documents its assumption of this flake-local inventory singleton).
- Candidate follow-ups from execution — backlog, NOT commitments:
  - `modules/build-container-shim` could set `boot.isContainer = true` so GPU-escape probes fire on standalone evals too (equally benefits goldeen/jellyfin-shaped guests).
  - Pre-existing statix `repeated_keys` warning on three systemd blocks in `hosts/dragonite/containers.nix` — predates this feature.
  - The `modules/tdarr-node` preset comment "reduced health-check footprint" could gain a referent for precision.

## 8. Verification gates cheat-sheet

Core option probes against `.#nixosConfigurations.weezing` — all must hold:

- `services.tdarr.role` → `both`; `services.tdarr.nodes.local.type` → `mapped`.
- `serverURL` consistency: node `serverURL` host:port equals the `serverIP`/`serverPort` pair derived from inventory `ipv4`/`port` (assertion-guarded; mismatch bricks internal API calls).
- `server.serverPort` / `server.webUIPort` equal inventory `port` / `webui-port` respectively.
- User glue: `users.tdarr` uid/group trace inventory; `extraGroups` carry video/render; media gid flows from `services.media.groups.media.gid` (compare at eval; never restate values).
- tmpfiles renders our two rows, `C` row shaped `C <path> <mode> <user> <group> - - <src>` (TWO hyphens — miscounts fail SILENTLY at runtime; other guests' modules add further rows).
- Unit-presence triplet `systemd.services.{tdarr-server,tdarr-node-local,tdarr-node-config-local}` all exist (an upstream rename would SILENTLY deactivate GPU escapes — re-check spellings at every nixpkgs pin bump).

Binding Task 7 ratifications for gate authors:

1. GPU-escape DeviceAllow probes must target the PROJECTION: `nix eval .#nixosConfigurations.dragonite.config.containers.weezing.config.systemd.services.tdarr-server.serviceConfig.DeviceAllow` → five nvidia entries. The standalone output has `boot.isContainer = false` BY DESIGN (shim sets neither), so escapes are legitimately inert there — the wrong graph yields an empty-by-design result.
2. Closure builds must use `nix build --no-link .#nixosConfigurations.weezing.config.system.build.toplevel` — the `.drvPath`-suffix form is UNBUILDABLE under Nix 2.34.9 context rules.

Lint gate before trusting any edit: `nixfmt --check`, `statix check`, `deadnix` over touched paths, plus the owner-rule numeral scan (excluding `common/config.nix` — sanctioned literal-holder).

# OpenCode Jailed Serve Daemon — Case A Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Run a headless `opencode serve` daemon inside an ai-jail (open-yolo posture) on `missingno`, bound to host loopback and exposed **only** to the tailnet via `tailscale serve` (HTTPS, never public), so the official OpenCode mobile app can pair and steer sessions.

**Architecture:** A dedicated system user (`opencode-serve`) runs a `systemd` service whose `ExecStart` is a generated script invoking `ai-jail --network … opencode serve --service --hostname 127.0.0.1 --port 4096` — note **no `--auto`**: opencode 2.4.4 rejects it under `serve` (G16/DP3); yolo parity is instead carried by the generated config's deny-listed default-allow permission base. Because the `--network` posture shares the host loopback, the jailed listener is reachable on `127.0.0.1:4096` without any relay (`--publish-port` is forbidden with `--network` and unnecessary). A second oneshot unit installs a `tailscale serve` HTTPS handler (port 443 → `127.0.0.1:4096`, root path, funnel **off**) once `tailscaled` is up. `missingno` joins the headscale tailnet (magikarp, `https://headscale.rovacsek.com`) via a new tagged pre-auth key (`tag:ai`, `ephemeral = false`). The server password is an agenix secret fed into the jail through `ai-jail --env-from-file` (never the unit environment).

**Tech Stack:** NixOS modules (flake-parts-style `self.nixosModules` fold), ai-jail (flake-pinned `github:akitaonrails/ai-jail`), opencode 2.x (`pkgs.opencode`), agenix, tailscale/headscale (policy v2 ACLs), NixOS VM test (`pkgs.testers.runNixOSTest`).

*Plan review: 2026-12-14 — Approved by an independent reviewer subagent against the live repo (ground-truth spot-checks G1–G14 confirmed, internal consistency and R1–R7 alignment verified); all four advisory recommendations folded in.*

**Execution constraint (amended 2026-12-14, post-review):** the implementation environment has **no shell access to the target machines** (`missingno`, `magikarp`). Everything verifiable locally is built and verified here — module code, secrets, eval gates, the hermetic VM test, docs — and everything requiring target access ships as an operator runbook at `docs/runbooks/opencode-serve-jail-deploy.md` (Task 7). Load-bearing host assumptions (DP1 loopback sharing) are probed **locally on the implementation workstation** where the kernel permits user namespaces; ai-jail's upstream documentation (G4) is the textual basis when the local probe is environmentally impossible, with on-host confirmation as a runbook acceptance item.

**Local toolchain note:** this workstation presents as a stripped guest environment (no `/run/current-system`, minimal PATH, no `openssl`/`age`/`gpg` binaries). The repo-pinned Lix client must be discovered at runtime (`ls -d /nix/store/*-lix-*/bin`, prefer the 2.96.0 matching `flake.nix`) and prepended to PATH — verify with `nix --version`. Never hardcode hashed store paths into committed files (repo rule). Git commits sign with the workstation's SSH signing key (`.git/hooks` active; conform enforces signing).

**Repo conventions that bind this plan** (cite in review, per `NIX-TODO.md`):

1. Options declared in the options space only (`options/modules/<svc>/`); implementation in `modules/<svc>/`.
2. Modules stay host-portable — no host literals outside `hosts/<name>/`.
3. Attribute ordering contract (`@nix-attribute-ordering` skill): `inherit`/`imports` first, `enable*` leads its block, otherwise lexicographic and recursive; expand root attrsets; never reorder list contents or detach comments.
4. EN-AU prose everywhere; commits via `@git-commit` skill (Conventional Commits + AI attribution, enforced by conform hooks — never `--no-verify`).
5. Build verification via `@nix-build-verification`; don't claim done without running it (`@verification-before-completion`).
6. Scratch files only under `.tmp/` (project-local) and cleaned up afterwards.
7. **Commits:** `@git-commit` message-file workflow (write `.tmp/commit-msg.txt` → `git add` → `git commit -F` → remove the message file). Lowercase imperative header ≤140 chars, no trailing period; scopes ONLY from the `.conform.yaml` allow-list (`headscale`/`missingno` are NOT scopes — use `modules`, `options`, `secrets`, `tests`, `checks`, `docs`, `iac` for `hosts/`, or omit the scope when a commit genuinely spans areas). Conform requires GPG/SSH signing (the workstation signs via `.git/hooks` + its signing key); the `Assisted-by: <actual model id> via OpenCode` trailer is mandatory; NEVER `--no-verify` or any bypass variant.

---

## Requirements & constraints (spec)

- **R1.** `opencode serve` runs *inside* an ai-jail, open-yolo style (`--network` posture; yolo parity realised as OpenCode V2's default-allow base policy plus the curated shell deny list in the generated config — `--auto` is NOT a valid `serve` flag in v2.4.4, see G16/DP3).
- **R2.** Exposure is tailnet-only (headscale on magikarp). **No public exposure**: no OpenTunnel (`pair --remote`), no `tailscale serve funnel`, no public firewall holes, no DNS/public-domain front.
- **R3.** The official OpenCode mobile app (publisher: *Anomaly Innovations, Inc.*) connects and steers sessions; iOS ATS rules out plain-HTTP server URLs in-app, hence the HTTPS `tailscale serve` front at the domain **root** (path prefixes break pairing/manual auth — upstream issues #66520, #68912).
- **R4.** Auth: fixed server password from agenix (`OPENCODE_PASSWORD`); Basic-auth username is always `opencode`. Rotating the password must sign out all paired devices (kill-switch, per upstream docs).
- **R5.** Sessions/state persist across reboots (dedicated persistent data dir; `missingno` has no impermanence).
- **R6.** Follow repo module/test/commit conventions above; add a Linux-gated VM test registered in `flake.nix` checks.
- **R7.** Local inference stays on-host: the generated opencode config points at the halogen endpoint (`http://127.0.0.1:11435/v1`, model `halogen-qwen4-35b-a3b`), mirroring `home-manager-modules/opencode/default.nix:61-97`.
- **R8.** No target-machine access from the implementation environment: verification is local-only (eval gates + hermetic VM test + secret round-trips where a local identity permits); deployment, tailnet join, pairing and kill-switch procedures ship as the committed operator runbook (Task 7) and are executed by the operator later.

## Ground truth (verified during investigation — do not re-litigate, but Task 0 empirically confirms the two load-bearing assumptions)

| # | Fact | Source |
|---|------|--------|
| G1 | `opencode serve` flags: `--hostname`, `--port`, `--cors`, `--service`, `--stdio` (installed v2.4.4) | `opencode serve --help` on this machine |
| G2 | Fixed password via `OPENCODE_PASSWORD`; Basic user always `opencode`; health at `/api/info` | opencode.ai/docs/cli/web ("Standalone" + "Authentication") |
| G3 | QR pairing requires the **shared service**; standalone `serve` = manual connect only. ai-jail FAQ sanctions `ai-jail opencode serve --service` in one terminal + `ai-jail opencode pair` in another — ai-jail shares opencode's state dir (incl. the service socket) between jails by default | ai-jail README FAQ ("opencode hangs at Starting background server…"); opencode docs/cli/web |
| G4 | `--network` shares the host loopback (forward/publish ports are *refused* with it: "the sandbox already shares the host loopback"); `--publish-port` is the sanctioned host←jail relay under filtered egress only; published ports never bind `0.0.0.0`, must be ≥1024 | ai-jail README ("Sandbox web UIs from the host", "Host loopback services") |
| G5 | `--env-from-file` injects secrets into the jail env; minimal-env allowlist is the default (so unit-level `Environment=` is *not* relied upon) | ai-jail README (phantom credentials / env sections) |
| G6 | headscale lives on **magikarp** (`modules/headscale`), policy v2, `tagOwners` folded from `services.headscale.preauthKeys`; every `secrets/tailscale/*.age` is auto-ingested as `age.secrets.preauth-<name>` owned by the headscale user; key values must match `^[A-Za-z0-9_-]+$`; `ephemeral = false` for long-lived nodes (work/general/admin precedent) | `options/modules/headscale/default.nix`, `modules/headscale/default.nix:33-77,126-140` |
| G7 | ACLs today: `tag:admin → *:*`, `* → tag:dns:53,8053`, intra-tag, `* → internet` (exit-node rule). A `tag:ai` node is reachable by any `tag:admin` device with **no ACL change**; `tag:ai` enters `tagOwners` automatically via the preauthKeys entry | `modules/headscale/default.nix:79-118` |
| G8 | `modules/tailscale` exists but is consumed by **zero hosts**: sets `networking.nameservers = [ "100.100.100.100" ]` and `services.tailscale.authKeyFile = config.age.secrets.tailnet-preauth.path` | `modules/tailscale/default.nix` |
| G9 | `missingno` is the AI host: imports `modules/ai-jail` (system) + halogen-flash-server; `ai` HM set = `[ai-jail, opencode]`; **no impermanence**; agenix identity `/agenix/id-ed25519-missingno-primary` | `hosts/missingno/default.nix:35-81`, `common/home-manager-sets/ai.nix` |
| G10 | `common/keys.nix` has **no missingno key** — must be harvested on-host and added (blocker for any new missingno-addressed secret) | `common/keys.nix` |
| G11 | `self.nixosModules` is auto-folded from `readDir ../modules`; `options.all-modules` is NOT injected into hosts (only `minimal` is), so new declaration dirs are inert until imported | `common/default.nix:26`, `flake.nix:354+`, `common/options.nix:38-62`, `common/modules.nix` |
| G12 | Conventions exemplars: dragonwilds (dedicated user + `Restart=always` + agenix path option), halogen package runtime (boot-link `wantedBy` comment), headscale tests (VM test style, agenix `mock.nix`), no systemd hardening stanzas anywhere in `modules/` | `options/modules/dragonwilds-server/default.nix`, `options/modules/halogen-flash-server/default.nix:491-520`, `tests/headscale-declarative.nix` |
| G13 | `lib/hostnames.nix` `generate-tailscale-address` → `lookup-tailnet` reads `self.common.tailscale.tailnet.<host>` — **orphaned** (no callers), so enabling tailscale on missingno cannot break eval; do not populate `common.tailscale` in this change | grep: zero external callers |
| G14 | Tree state: branch `staging`, 40 ahead, **dirty** with unrelated in-flight work (`flake.nix` and `common/config.nix` carry unstaged modifications) — implement on a dedicated worktree/branch and expect a `flake.nix` checks-block rebase | `git status` |
| G15 | The implementation workstation is a stripped NixOS guest (27.05 generation): the repo-pinned Lix 2.96.0 client + daemon socket work (`nix eval --impure --expr '2+2'` → 4), `opencode` v2.4.4 sits in jay's per-user profile, but there is no `/agenix` identity dir, no `~/.ssh` keys, no `openssl`/`age`/`gpg` in PATH, and `/run/current-system` is absent — VM-test bootability (KVM) and user-namespace availability for local ai-jail probes are unconfirmed until Task 0 probes them | probe log, 2026-12-14 |
| G16 | OpenCode V2 permission model (docs/permissions + v2.4.4 grammar probed in Task 0): config uses a `permissions` array of `{action, resource, effect}` with **last-match-wins**; the shipped base policy is `{"*","*","allow"}` plus `*.env` read-asks, so a deny-list layered over defaults reproduces `--auto` semantics ("permissions not explicitly denied are auto-approved"); `--auto` parses only as a root/`run` param — `opencode serve --auto …` and `opencode --auto serve …` both fail with `Unrecognized flag: --auto in command opencode serve`; shell deny rules additionally make unanalysable/malformed commands fail safe | Task 0 spike outcomes (DP3 row); https://opencode.ai/docs/permissions/ |

## Decision points resolved by the Task 0 spike

The plan below is written for the **primary path**. The spike (Task 0) exists to confirm or flip exactly three parameters; record outcomes in the table at the end of this document before Task 4.

| DP | Question | Primary path (assume unless spike says otherwise) | Fallback |
|----|----------|---------------------------------------------------|----------|
| DP1 | Does `--network` really share the host loopback (G4 says yes)? | `--network` + bind `127.0.0.1` in jail; tailscale serve fronts host loopback directly | **Variant B**: filtered egress `--no-network --allow-host 127.0.0.1 --forward-port 11435 --publish-port 4096` (publish/forward on *different* ports is legal; same port is not) |
| DP2 | Does ai-jail expose the opencode **config** dir into the private tmpfs home (FAQ documents state sharing; config unconfirmed)? | Rely on defaults; provision `${dataDir}/.config/opencode/opencode.jsonc` on the host and verify visibility inside the jail via the API (`/api/config` or provider list) | Add `--map ${dataDir}/.config/opencode` (ro) — or `--rw-map` if opencode needs to write cache under it |
| DP3 | Argument order for yolo + serve flags (`serve --service --auto` vs `--auto serve`)? | ~~`opencode serve --service --auto …`~~ **RESOLVED (Task 0): DROP `--auto`** — v2.4.4 rejects it under `serve` in either position (G16); the canonical argv is `opencode serve --service --hostname … --port …`, with yolo parity carried by the generated config's deny list | Move `--auto` before `serve`; if `--service` is rejected alongside `--auto`, drop `--auto` (mobile approvals then act as the yolo surface) and note in follow-ups |

> DP1/DP2/DP3 are probed **locally** on the implementation workstation (Task 0) using the pinned ai-jail build and opencode 2.4.4. Where the guest kernel blocks user namespaces or KVM, the affected DP is recorded DEFERRED with its textual basis (G4 for DP1) and the prepared fallback stays armed; on-host confirmation is a runbook acceptance item (§h).

---

## File structure

| File | Role | Action |
|------|------|--------|
| `common/keys.nix` | agenix recipient registry | Modify: add `hardware-token-primary-key`/`-secondary-key` — the canonical home for the token recipients `missingno` already decrypts with (Task 1 strategy change; its own host key cannot be harvested without access) |
| `secrets/opencode-serve/default.nix` | recipient bookkeeping for the server password | Create |
| `secrets/opencode-serve/password.age` | encrypted `OPENCODE_PASSWORD=…` | Create (Task 1) |
| `secrets/tailscale/default.nix` | recipient bookkeeping for preauth keys | Modify: `hardware-token-keys`, `ai-keys`, `"preauth-ai.age"` |
| `secrets/tailscale/preauth-ai.age` | encrypted `tag:ai` pre-auth key value | Create (Task 2; value fabricated locally and charset-validated — on-host regeneration procedure in runbook §b) |
| `modules/headscale/default.nix` | headscale deployment (magikarp) | Modify: append `preauth-ai` entry to `preauthKeys` |
| `options/modules/opencode-serve-jail/default.nix` | **declarations only** (policy 1) | Create |
| `modules/opencode-serve-jail/default.nix` | implementation: users, units, generated config/script, assertions | Create (auto-exposed as `self.nixosModules.opencode-serve-jail`, G11) |
| `tests/opencode-serve-jail.nix` | Linux VM wiring test (stubbed packages, hermetic) | Create |
| `flake.nix` | checks registration | Modify (⚠ dirty file — rebase per G14) |
| `hosts/missingno/default.nix` | host wiring: imports, `age.secrets`, service enablement | Modify |
| `docs/runbooks/opencode-serve-jail-deploy.md` | deferred operator runbook (deploy/verify/pair/rekey) | Create (Task 7) |
| `hosts/README.md`, `TODO-INVESTIGATE.md`, `TODO.md` | docs hygiene | Modify (Task 8) |

Not touched (deliberately): `options/home-manager-modules/ai-jail` and `home-manager-modules/ai-jail` — the system daemon builds its own invocation from `config.programs.ai-jail.package`; the interactive wrappers keep `--standalone` semantics. `modules/tailscale` — imported as-is; its global `nameservers` behaviour is verified via runbook §f and ticketed, not patched ad-hoc. `secrets/ssh/default.nix` — consumed-by-reference only if the boy-scout substitution verifies byte-identical (Task 1 Step 1.1b); otherwise left untouched. Wherever earlier task text says "verify on-host", that now means "verify via the deferred runbook".

---

### Task 0: Local feasibility spike (implementation workstation — no target access needed)

**Files:** no code changes; fill the "Spike outcomes" table at the bottom of this document (rides with a `docs:` commit or Task 8's docs commit). Scratch lives under `.tmp/` inside the worktree.

**Environment brief (probed 2026-12-14):** Lix 2.96.0 client discovers and evaluates (`nix eval --impure --expr '2+2'` → 4); default PATH is stripped (no `bwrap`, `openssl`, `age`, `gpg`, `ss`, `curl`; coreutils `dd`/`od`/`tr` and `ssh-keygen` resolve from jay's profile); `/proc/sys/user/max_user_namespaces` = 2147483647 (kernel allows user namespaces, though the guest may still block them in practice); **no `/dev/kvm`** (Task 5's VM test can be built but likely not booted — the accommodation there is pre-agreed); no local agenix identities (`/agenix` absent, `~/.ssh` empty).

- [x] **Step 0.1: Provision the Lix client at runtime**

```bash
export PATH="$(echo /nix/store/*-lix-*/bin):$PATH"   # prefer the 2.96.0 pin; never hardcode the hash into committed files
nix --version    # expected: nix (Lix, like Nix) 2.96.0
```

If the glob matches several lix versions, pick the one matching the `lix` input pinned in `flake.nix` (2.96.0).

- [x] **Step 0.2: Confirm the packaged opencode version** (R1 prerequisite)

```bash
nix eval --impure --expr 'let f = builtins.getFlake (toString ./.); in f.inputs.nixpkgs.legacyPackages.x86_64-linux.opencode.version'
```

Expected: `2.x.y`. If it errors or is `<2`, set `services.opencode-serve-jail.opencodePackage` explicitly at wiring time and ticket the nixpkgs bump. The workstation additionally carries `opencode` v2.4.4 in jay's per-user profile for behavioural probes.

- [x] **Step 0.3: Build the pinned ai-jail + a bubblewrap provider**

```bash
nix build --impure --print-build-logs \
  --expr 'let f = builtins.getFlake (toString ./.); in f.inputs.ai-jail.packages.x86_64-linux.default.overrideAttrs (old: { doCheck = false; })' \
  --out-link .tmp/ai-jail
nix build --impure --print-build-logs \
  --expr 'let f = builtins.getFlake (toString ./.); in f.inputs.nixpkgs.legacyPackages.x86_64-linux.bubblewrap' \
  --out-link .tmp/bubblewrap
```

`overrideAttrs { doCheck = false; }` mirrors the repo default for the reason documented in `options/modules/ai-jail`; the bubblewrap build supplies a `bwrap` for ai-jail to find (the guest has no system bwrap — put `.tmp/bubblewrap/bin` on PATH ahead of running ai-jail). The Rust closure may take minutes; substitutes should hit. Expected: `.tmp/ai-jail/bin/ai-jail` and `.tmp/bubblewrap/bin/bwrap` exist. If the ai-jail build fails inside the guest, record it and mark the dry-run/probe steps DEFERRED — G4's textual basis then carries DP1 and Variant B stays armed.

- [x] **Step 0.4: Dry-run inspection (DP2/DP3, DP1 corroboration)**

Run from an empty scratch project dir, using the absolute path to the worktree's `.tmp/ai-jail` symlink:

```bash
mkdir -p .tmp/probe && cd .tmp/probe
<worktree>/.tmp/ai-jail/bin/ai-jail --dry-run --network opencode serve --service --auto --hostname 127.0.0.1 --port 4096
```

Record:

- Does it parse without argument errors? If `serve --service --auto` misparses, try `--auto serve …` → **DP3**.
- Which bind/mount lines mention `opencode`: is the **state** dir (`.local/share/opencode`) bound (the FAQ says yes by default), and is the **config** dir visible? → **DP2**.
- That `--network` produces **no** netns-unshare/bridge mounts (shared host network stack → shared loopback, per G4) → **DP1** corroboration.

Dry-run never writes configuration (upstream guarantee) — safe to run anywhere.

- [x] **Step 0.5: Live loopback probe (DP1 confirmation)** — attempt only if bwrap actually launches in this guest (the kernel allows userns, but guests often block them regardless); otherwise record DP1 as DEFERRED-ON-HOST (runbook §h) and proceed on G4's evidence with Variant B armed.

**Safety envelope (mandatory — this workstation hosts a live opencode session, i.e. this very agent):** run WITHOUT `--service` (never occupy or rebind the workstation's shared background service) and WITH `--no-agent-state` (the jailed opencode must not mount or mutate jay's real state/database), cwd an empty `.tmp/probe/` dir, throwaway password, cleanup after:

```bash
cd .tmp/probe
OPENCODE_PASSWORD=probe <worktree>/.tmp/ai-jail/bin/ai-jail --no-agent-state --network \
  opencode serve --hostname 127.0.0.1 --port 4096 &
sleep 20
# ANY HTTP answer proves the jailed listener is visible on the HOST loopback.
# A 401 JSON body is the EXPECTED success signature (auth required, server alive):
if command -v curl >/dev/null; then
  curl -sS -w '\nHTTP %{http_code}\n' http://127.0.0.1:4096/api/info | head -c 300
else
  exec 3<>/dev/tcp/127.0.0.1/4096
  printf 'GET /api/info HTTP/1.0\r\nHost: localhost\r\n\r\n' >&3
  head -c 300 <&3
fi
kill %1   # then confirm the port frees and remove .tmp/probe
```

Expected (primary path): HTTP response from the host's loopback (401 + `UnauthorizedError` JSON, or 200 with credentials) → `--network` shares the host loopback → Case A wiring confirmed. If the connection is refused or bwrap cannot start → DP1 DEFERRED; record the error verbatim.

- [x] **Step 0.6: Record outcomes & capabilities** — fill the "Spike outcomes" table at the bottom of this document: DP1/DP2/DP3 verdicts, ai-jail/bubblewrap build status, userns/bwrap verdict, KVM verdict (governs Task 5 execution vs build-only), and token-key round-trip feasibility (governs Task 1 Step 1.3). Keep `.tmp/ai-jail` until Task 4 completes; retire all `.tmp/` artefacts at the final gate (repo temp-file rule).

- [x] **Step 0.7: No code commits** — the outcomes-table update is documentation; commit it as `docs:` (or fold into Task 8's docs commit).

---

### Task 1: Recipient groundwork & the server password secret (LOCAL)

**Strategy change (no target access):** the original plan harvested `missingno`'s agenix public key on-host; that is impossible now. Instead, missingno-consumed secrets are addressed to the **hardware-token recipient keys** the fleet already uses: `secrets/ssh/builder-id-ed25519.age` (recipients: the two token keys inlined in `secrets/ssh/default.nix`) decrypts successfully on missingno at activation via `modules/remote-builds` (which missingno imports), proving missingno's agenix identity holds one of those two token private keys. Jay's personal keys ride along as recovery recipients (precedent: `secrets/git/default.nix`). **Contingency (runbook §a):** if first-deploy activation ever reports an undecryptable secret, harvest `ssh-keygen -yf /agenix/id-ed25519-missingno-primary` on missingno, add it as `missingno-primary-key` in `common/keys.nix`, re-encrypt, redeploy — a fifteen-minute fix, and never a silent failure.

**Files:**
- Modify: `common/keys.nix` (add the two token keys; lexicographic slot between the `gastly-*` and `igglybuff-*` entries)
- Modify (boy-scout, conditional): `secrets/ssh/default.nix` (consume the new canonical entries instead of the inline lets — ONLY if the substitution verifies byte-identical; otherwise leave untouched and note why)
- Create: `secrets/opencode-serve/default.nix`
- Create: `secrets/opencode-serve/password.age` (encrypted artefact)

- [ ] **Step 1.1: Add the token keys to `common/keys.nix`**

```nix
  # Hardware-token identities (physical keys) used as agenix recipients
  # fleet-wide; canonical copies of the values previously inlined in
  # secrets/ssh/default.nix. missingno demonstrably decrypts secrets
  # addressed to these (builder-id-ed25519.age via modules/remote-builds),
  # which makes them the correct recipient set for missingno-consumed
  # secrets until its own host key can be harvested on-site (runbook §a).
  hardware-token-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOigle2qwhrp1vOybRZlu4k3azwHA1/s61bjaDa54J9f";
  hardware-token-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBlEvnIWwozY75HIpf/0ZPIjkkDk47uCL1nhqdDHUpED";
```

The values MUST be byte-identical to the `primarySshKey`/`secondarySshKey` lets in `secrets/ssh/default.nix` — diff them before committing.

- [ ] **Step 1.1b (conditional boy-scout): de-duplicate `secrets/ssh/default.nix`**

Replace its inline `let` values with imports of the new `common/keys.nix` entries. If any doubt about byte-identity creeps in, SKIP this step and note it — never risk altering a shipping secret's recipient set.

- [ ] **Step 1.2: Create `secrets/opencode-serve/default.nix`**

```nix
let
  keys = import ../../common/keys.nix { };
in
{
  # Password for the jailed OpenCode serve daemon (services.opencode-serve-jail)
  # on missingno. Recipients: the hardware-token identities missingno
  # demonstrably decrypts with (see the common/keys.nix comments), plus Jay's
  # personal keys for offline recovery, mirroring secrets/git/default.nix.
  # The root secrets/default.nix namespaces this folder automatically.
  "password.age".publicKeys = with keys; [
    hardware-token-primary-key
    hardware-token-secondary-key
    jay-primary-key
    jay-secondary-key
  ];
}
```

- [ ] **Step 1.3: Establish the encryption tooling & attempt a local round-trip**

The repo's `.age` files use ssh-ed25519 recipients; the pinned `agenix` flake input (`github:ryantm/agenix`) is the canonical tooling. Materialise its CLI **from the pin** (never a floating `nix run nixpkgs#…`):

```bash
nix build --impure --print-build-logs \
  --expr 'let f = builtins.getFlake (toString ./.); in f.inputs.agenix.packages.x86_64-linux.default' \
  --out-link .tmp/agenix
.tmp/agenix/bin/agenix --help   # learn THIS revision's exact encrypt/decrypt flag shapes
```

Round-trip proof: the workstation exposes **no** `/agenix` identities and no `~/.ssh` keys (G15), so a full local decrypt-proof is probably impossible. Search once for any usable identity (`ls ~/.config/git/` shows only the git signing key; `find /run/secrets /etc/ssh -maxdepth 2 2>/dev/null`); if an identity matches a `jay-*` recipient (compare `ssh-keygen -lf` fingerprints against `common/keys.nix`), encrypt a THROWAWAY string to jay's keys and decrypt it back as proof. If no identity exists locally — the expected case — record "round-trip UNPROVEN locally; recipe equivalence with existing secrets + first-deploy verification (loud activation failure is the detector)" in the Spike outcomes table and proceed.

- [ ] **Step 1.4: Generate & encrypt the real password**

`openssl` is NOT guaranteed in this environment; any CSPRNG hex source works (`dd`/`od` are present). Requirements: 64 lowercase hex chars, dotenv line shape, `umask 077`, project-local scratch:

```bash
mkdir -p .tmp
umask 077
dd if=/dev/urandom bs=32 count=1 2>/dev/null | od -An -tx1 | tr -d ' \n' > .tmp/pw.hex
printf 'OPENCODE_PASSWORD=%s\n' "$(cat .tmp/pw.hex)" > .tmp/opencode-serve-password.txt
# Encrypt with the agenix CLI (flags per Step 1.3) to the FOUR recipients in
# Step 1.2 -> output MUST land at secrets/opencode-serve/password.age
shred -u .tmp/pw.hex .tmp/opencode-serve-password.txt
test -s secrets/opencode-serve/password.age && echo "secret present"
```

Never print, paste or commit the plaintext; the intermediates must be shredded (`.tmp/` rule). The plaintext shape is the single line `OPENCODE_PASSWORD=<secret>` (dotenv style, no quotes, no trailing spaces) — what `ai-jail --env-from-file` consumes verbatim (G5).

- [ ] **Step 1.5: Commit** (via `@git-commit`; spans `common/` + `secrets/` → omit the scope per the skill's spanning rule)

```
feat: add hardware-token recipient keys and opencode-serve password secret

common/keys.nix gains the two hardware-token identities (canonical
copies of the values previously inlined in secrets/ssh/default.nix) so
missingno-consumed secrets can be addressed without its unpublished
host key; secrets/opencode-serve carries the encrypted OPENCODE_PASSWORD
dotenv line for services.opencode-serve-jail. Local round-trip status is
recorded in the plan's spike-outcomes table; runbook §a carries the
on-host verification and the rekey contingency.
```

---

### Task 2: Tailnet registration key & headscale wiring (LOCAL authorship; magikarp deploy deferred)

**Files:**
- Modify: `secrets/tailscale/default.nix`
- Create: `secrets/tailscale/preauth-ai.age` (encrypted artefact)
- Modify: `modules/headscale/default.nix` (append one `preauthKeys` entry)

- [ ] **Step 2.1: Fabricate the pre-auth key value locally** (no magikarp access; the on-host regeneration procedure lives in runbook §b)

```bash
mkdir -p .tmp
umask 077
PREAUTH="tskey-auth-$(dd if=/dev/urandom bs=32 count=1 2>/dev/null | od -An -tx1 | tr -d ' \n')"
[[ $PREAUTH =~ ^[A-Za-z0-9_-]+$ ]] || { echo "charset guard failed"; exit 1; }
printf '%s\n' "$PREAUTH" > .tmp/preauth-ai.txt
```

Rationale: headscale looks pre-auth keys up as opaque strings and the seeding script only enforces the `^[A-Za-z0-9_-]+$` charset (G6), so a locally generated hex-bodied value in canonical `tskey-auth-` shape is functionally equivalent — and the prefix shields against a future headscale that validates shape. If magikarp's headscale ever rejects it at join time, regenerate on-host (`headscale preauthkeys create`; adapt flags to the deployed version, headPlane UI the sanctioned alternative), revoke the stray key, re-encrypt to the same recipient set (runbook §b). Generating on-host first was the original preference precisely so no stray key exists; with no access, the stray-key risk is accepted and documented.

- [ ] **Step 2.2: Extend `secrets/tailscale/default.nix`**

Add the token-key group (alongside the other `*-keys` blocks) and the functional group + entry (keep the existing rough alphabetical habits of each section):

```nix
  hardware-token-keys = with keys; [
    hardware-token-primary-key
    hardware-token-secondary-key
  ];
```

```nix
  # Group keys by function
  ai-keys = magikarp-keys ++ hardware-token-keys;
```

```nix
  ## Tailscale preauth keys
  "preauth-ai.age".publicKeys = ai-keys;
```

Rationale comment to include: *magikarp decrypts it to seed `tag:ai` into the database; missingno decrypts it as its client `authKeyFile` via the hardware-token identities (G6/G8; see the Task 1 strategy note). House style keeps personal keys out of the `secrets/tailscale` groups — the recovery recipients live on the password secret instead.*

- [ ] **Step 2.3: Encrypt the key value**

Plaintext = the single key string from Step 2.1 (no newline padding beyond one trailing `\n`; the seeding script strips `\r\n`). Encrypt to the `ai-keys` recipients using the agenix CLI materialised in Task 1 Step 1.3 → `secrets/tailscale/preauth-ai.age`. Shred the plaintext intermediate (`.tmp/` rule).

Because `modules/headscale` auto-ingests **every** `secrets/tailscale/*.age` into `age.secrets` (G6), the filename must be exactly `preauth-ai.age` → it surfaces as `config.age.secrets.preauth-ai`.

- [ ] **Step 2.4: Append the preauthKeys entry in `modules/headscale/default.nix`**

Insert after the `admin` entry in the `preauthKeys` list (lists are append-ordered here, not alphabetical — do not resort the list, ordering prohibition):

```nix
    {
      name = "ai";
      ephemeral = false;
      inherit (config.age.secrets.preauth-ai) path;
    }
```

Effects (no further changes needed): `tag:ai` is folded into `tagOwners` automatically; ACLs stay as-is because `tag:admin → *:*` already admits Jay's admin-tagged phones to `tag:ai:443` (G7). `ephemeral = false` matters: the module's global `node.ephemeral.inactivity_timeout = "5m"` would otherwise unregister an idle server node.

- [ ] **Step 2.5: Local eval gate (deployment deferred — runbook §b)**

```bash
nix eval --raw .#nixosConfigurations.magikarp.config.system.build.toplevel.drvPath
```

Expected: a drv path printed with no errors — proves the new secret ingestion (`age.secrets.preauth-ai` via the folder auto-ingest), the `tagOwners` fold including `tag:ai`, and every eval-time assertion in the headscale options layer. On-host verification (`headscale preauthkeys list` count incremented, policy inspection, `headscale-preauth-setup` unit logs) moves to runbook §b.

- [ ] **Step 2.6: Commit** (via `@git-commit`)

```
feat: register tag:ai pre-auth key for the missingno serve node

Adds secrets/tailscale/preauth-ai.age (recipients: magikarp + hardware
tokens) and the matching ephemeral=false preauthKeys entry so missingno
can join the tailnet as a persistent tagged node. No ACL change: tag:admin
already reaches *:* and tag:ai enters tagOwners via the key declaration.
Key value fabricated locally under the charset guard; on-host regeneration
is documented in the deferred runbook. Magikarp redeploy is deferred.
```

---

### Task 3: Option declarations

**Files:**
- Create: `options/modules/opencode-serve-jail/default.nix`

- [ ] **Step 3.1: Write the declarations module**

```nix
# Option declarations for services.opencode-serve-jail: a headless, always-on
# OpenCode server sandboxed by ai-jail (open-yolo posture: --network + --auto),
# bound to host loopback and fronted to the tailnet ONLY via `tailscale serve`
# (HTTPS at the domain root, funnel off, never public). Implementation lives
# in ../../../modules/opencode-serve-jail — declarations only here, per the
# options-space policy (NIX-TODO.md rule 1).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.opencode-serve-jail;
in
{
  options.services.opencode-serve-jail = {
    enable = lib.mkEnableOption ''
      the jailed OpenCode serve daemon. Implies programs.ai-jail.enable and,
      when tailscaleServe is on, the tailscale client module.
    '';

    aiJailPackage = lib.mkOption {
      type = lib.types.package;
      default = config.programs.ai-jail.package;
      defaultText = lib.literalExpression "config.programs.ai-jail.package";
      description = ''
        The ai-jail package used to sandbox the server. Taken from the
        system-wide ai-jail module so daemon and interactive wrappers cannot
        drift onto different pinned revisions.
      '';
    };

    dataDir = lib.mkOption {
      type = lib.types.path;
      default = "/var/lib/opencode-serve";
      description = ''
        Persistent home of the service user (systemd StateDirectory). Holds
        the generated opencode config (.config/opencode/opencode.jsonc), the
        default workspace, and — via ai-jail's default opencode state
        sharing — the sessions database (.local/share/opencode). Must NOT
        sit under an impermanence root; missingno currently does not.
      '';
    };

    extraAiJailArgs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Extra ai-jail sandbox flags appended before the harness command
        (e.g. [ "--audit-log" "/var/log/opencode-serve/audit.log" ]).
        NOTE: --publish-port and --forward-port are refused by ai-jail
        alongside --network; they belong to the filtered-egress variant
        (see the plan's DP1 fallback), not to this option's happy path.
      '';
    };

    extraOpenCodeArgs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Extra arguments appended to the opencode invocation (e.g. [ "--cors"
        "https://app.example.com" ]). Placed after the serve flags.
      '';
    };

    hostnameBind = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      description = ''
        Address opencode serve binds INSIDE the jail. With the --network
        posture the jail shares the host loopback, so this is effectively the
        host loopback bind; ingress is intentionally tailnet-only via
        tailscale serve. An assertion keeps this on loopback — binding wider
        would expose the agent API on every network the host joins.
      '';
    };

    inferenceBaseUrl = lib.mkOption {
      type = lib.types.str;
      default = "http://127.0.0.1:11435/v1";
      description = ''
        OpenAI-compatible base URL of the inference endpoint published to the
        jailed opencode as the halogen-server provider. Default mirrors the
        halogen-flash-server deployment on missingno and the provider block
        in home-manager-modules/opencode (kept in sync manually until the
        translation is factored into lib/ — tracked follow-up).
      '';
    };

    inferenceModelId = lib.mkOption {
      type = lib.types.str;
      default = "halogen-qwen4-35b-a3b";
      description = "Model id advertised under the halogen-server provider.";
    };

    opencodePackage = lib.mkOption {
      type = lib.types.package;
      default = pkgs.opencode;
      defaultText = "pkgs.opencode";
      description = ''
        The opencode package whose `serve` subcommand runs in the jail.
        Must be OpenCode 2.x (serve/pair surface); override if the nixpkgs
        pin lags.
      '';
    };

    passwordFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = ''
        Path to a dotenv-style file containing the single line
        OPENCODE_PASSWORD=<secret> — typically an agenix secret path
        (config.age.secrets.<name>.path), per the dragonwilds-server
        precedent. Required when enabled: without a fixed password opencode
        regenerates one on every start and every paired mobile session
        breaks. Delivered via ai-jail --env-from-file so it never lands in
        the unit environment or journal. Rotating the file and rebuilding
        signs out all paired devices (upstream kill-switch behaviour).
      '';
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 4096;
      description = ''
        Loopback port opencode serve binds inside the jail. Explicit and
        stable (the 49374 channel default is ephemeral-looking); this is the
        target of the tailscale serve handler. No firewall rule is needed or
        created: loopback is not firewalled, and tailscaled carries the
        tailnet ingress itself.
      '';
    };

    tailscaleServe = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Manage a `tailscale serve` HTTPS handler fronting the loopback
          port to the tailnet (https://<node>.<tailnet>.ts.net, root path —
          path prefixes break mobile pairing, upstream issue #66520).
          Never enables funnel: tailnet-only by construction. Requires the
          tailscale client (assertion).
        '';
      };

      httpsPort = lib.mkOption {
        type = lib.types.port;
        default = 443;
        description = "Tailnet-facing HTTPS port of the serve handler.";
      };
    };

    workspaceDir = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = ''
        Project directory handed to the agent (its write blast radius per
        ai-jail's threat model). Defaults to <dataDir>/workspace. Point it
        at a real checkout only if that is the intent — the daemon then
        edits those files with --auto approvals.
      '';
    };
  };
}
```

- [ ] **Step 3.2: Format & lint**

```bash
nix fmt options/modules/opencode-serve-jail/default.nix   # or repo's fmt entry point
statix check options/modules/opencode-serve-jail/
```

Expected: no diffs after fmt, no statix findings (fix if any).

- [ ] **Step 3.3: Commit** (via `@git-commit`)

```
feat(options): declare services.opencode-serve-jail options

Loopback-bound, tailscale-serve-fronted OpenCode daemon options with
loopback-only assertion, agenix passwordFile passthrough and yolo
(--network/--auto) defaults. Declarations only; implementation follows.
```

---

### Task 4: Module implementation

**Files:**
- Create: `modules/opencode-serve-jail/default.nix`

- [ ] **Step 4.1: Write the implementation module**

Apply the DP1/DP2/DP3 outcomes from the spike before finalising `runServer`'s flag list (adjustments listed under Step 4.4).

```nix
# Implementation of services.opencode-serve-jail (declarations in
# ../../options/modules/opencode-serve-jail). Runs `opencode serve` inside an
# ai-jail --network sandbox as a dedicated system user, bound to host
# loopback; a tailscale serve oneshot fronts it to the tailnet with managed
# HTTPS at the domain root (never funnel, never public — requirement R2).
#
# No systemd hardening stanza, deliberately: the repo convention is to omit
# them (see NIX-TODO surveys), and nest-ing bubblewrap/Landlock/seccomp under
# ProtectSystem-/SystemCallFilter-style confinement is untested here.
# Containment is ai-jail's job; the blast radius is workspaceDir; the
# perimeter is the tailnet ACL plus the opencode password.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.opencode-serve-jail;

  inherit (lib) concatMapStringsSep concatStringsSep getExe makeBinPath;

  groupName = "opencode-serve";
  userName = groupName;

  workspaceDir =
    if cfg.workspaceDir == null then "${cfg.dataDir}/workspace" else cfg.workspaceDir;

  # Curated mirror of the deny subset of home-manager-modules/agent-permissions
  # (translated to the V2 `permissions` shape: action "shell", last-match-wins).
  # OpenCode's base policy allows everything unmatched (G16), so deny rules
  # alone reproduce the yolo posture — "permissions that are not explicitly
  # denied are auto-approved"; anything denied surfaces to the mobile client
  # instead of the shell, and V2 deny rules additionally make unanalysable
  # commands fail safe. Do not hand-edit one consumer without the other —
  # converging both onto a single lib/ rules source is a tracked follow-up.
  denyPatterns = [
    "rm -rf*"
    "chmod -R 777*"
    "chmod 777*"
    "dd *"
    "mkfs*"
    "shutdown*"
    "reboot*"
    "halt*"
    "poweroff*"
    "init *"
    "kill -9*"
    "killall*"
    "pkill*"
    ":(){*"
    "curl*|*sh"
    "wget*|*sh"
    "sudo*"
    "su *"
    "doas*"
    "find*delete*"
    "find*-delete*"
    "find*-exec*rm*"
    "find*-execdir*rm*"
    "find*-ok*rm*"
    "find*-exec*unlink*"
    "find*-execdir*unlink*"
    "git push --force*"
    "git push -f*"
    "git clean -fd*"
    "git reset --hard*"
    "git commit*--no-verify*"
    "git merge*--no-verify*"
    "git cherry-pick*--no-verify*"
    "git am*--no-verify*"
    "git rebase*--no-verify*"
    "git send-email*--no-verify*"
    "git commit* -n*"
    "git commit*--no-gpg-sign*"
    "npx*"
    "bunx*"
    "pnpx*"
    "pnpm dlx*"
    "yarn dlx*"
    "npm install*"
    "npm i *"
    "npm ci*"
    "yarn install*"
    "yarn add*"
    "pnpm install*"
    "pnpm add*"
    "volta install*"
    "corepack enable*"
    "corepack prepare*"
    "uvx*"
    "pipx run*"
    "pipx install*"
    "pip install*"
    "pip3 install*"
    "uv pip install*"
    "uv tool run*"
    "uv tool install*"
    "poetry *"
    "pdm *"
    "conda *"
    "micromamba *"
    "cargo install*"
    "cargo binstall*"
    "cargo-binstall*"
    "go install*"
    "go run *://*"
    "deno run http*"
    "deno install*"
    "deno add*"
    "gem install*"
    "bundle install*"
    "composer *"
    "nix-env -i*"
    "nix-env --install*"
    "brew install*"
    "brew upgrade*"
    "port install*"
    "apt install*"
    "apt-get install*"
    "yum install*"
    "zypper install*"
    "pacman -S*"
    "apk add*"
    "snap install*"
    "flatpak install*"
    "docker run*"
    "docker pull*"
    "podman run*"
    "podman pull*"
  ];

  denyRules = map (
    resource: {
      inherit resource;
      action = "shell";
      effect = "deny";
    }
  ) denyPatterns;

  # Mirrors the halogen-server provider block in
  # home-manager-modules/opencode/default.nix (source of truth for the model
  # limits: HALOGEN_CTX=524288 on services.halogen-flash-server). Kept in
  # sync manually until the provider/permission translation is factored into
  # lib/ — tracked follow-up, not this change's scope.
  opencodeConfig = pkgs.writeText "opencode.jsonc" (
    builtins.toJSON {
      "$schema" = "https://opencode.ai/config.json";
      permissions = denyRules;
      provider."halogen-server" = {
        npm = "@ai-sdk/openai-compatible";
        name = "halogen-server";
        options.baseURL = cfg.inferenceBaseUrl;
        models.${cfg.inferenceModelId} = {
          name = cfg.inferenceModelId;
          limit = {
            context = 524288;
            output = 65536;
          };
          modalities = {
            input = [
              "text"
              "image"
            ];
            output = [ "text" ];
          };
        };
      };
    }
  );

  # ai-jail flags, then the harness command and its args. The harness stays
  # the bare word `opencode` (resolved via the PATH exported below) so
  # ai-jail's known-harness state sharing keys off the command name, per the
  # upstream FAQ. DP3 resolved as DROP: opencode 2.4.4 rejects `--auto` under
  # `serve` in either position (G16); yolo parity rides in the generated
  # config's deny-listed default-allow permission base instead.
  jailArgs = [
    "--network"
    "--env-from-file"
    (toString cfg.passwordFile)
  ]
  ++ cfg.extraAiJailArgs;

  openCodeArgs = [
    "opencode"
    "serve"
    "--service"
    "--hostname"
    cfg.hostnameBind
    "--port"
    (toString cfg.port)
  ]
  ++ cfg.extraOpenCodeArgs;

  runServer = pkgs.writeShellScript "opencode-serve-jail-run" (
    concatStringsSep "\n" [
      "set -euo pipefail"
      "export PATH=${
        makeBinPath [
          cfg.aiJailPackage
          cfg.opencodePackage
          pkgs.bubblewrap
          pkgs.coreutils
        ]
      }:/run/wrappers/bin"
      "exec ${getExe cfg.aiJailPackage} ${
        concatMapStringsSep " " lib.escapeShellArg (jailArgs ++ openCodeArgs)
      }"
    ]
  );

  # StateDirectory gives us ${cfg.dataDir} owned by the service user before
  # ExecStartPre runs; we add the config/layout on top. The generated config
  # is re-installed on every start — declared state wins over drift, and the
  # sessions database lives elsewhere (.local/share/opencode) so it is never
  # touched by this.
  initialiseLayout = pkgs.writeShellScript "opencode-serve-jail-init" ''
    set -euo pipefail
    install -d -m 0750 -o ${userName} -g ${groupName} \
      "${cfg.dataDir}/.config/opencode" \
      "${workspaceDir}"
    install -m 0640 -o ${userName} -g ${groupName} \
      ${opencodeConfig} \
      "${cfg.dataDir}/.config/opencode/opencode.jsonc"
  '';
in
{
  imports = [
    ../../options/modules/ai-jail
    ../../options/modules/opencode-serve-jail
  ];

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.passwordFile != null;
        message = "services.opencode-serve-jail.passwordFile must be set (agenix path holding OPENCODE_PASSWORD=<secret>): without a fixed password every restart regenerates it and breaks all paired mobile sessions.";
      }
      {
        assertion = config.programs.ai-jail.enable;
        message = "services.opencode-serve-jail.enable requires programs.ai-jail.enable (import self.nixosModules.ai-jail): the daemon runs inside the ai-jail sandbox.";
      }
      {
        assertion = !cfg.tailscaleServe.enable || config.services.tailscale.enable;
        message = "services.opencode-serve-jail.tailscaleServe.enable requires the tailscale client (import self.nixosModules.tailscale): the HTTPS handler is the only intended ingress (requirement R2).";
      }
      {
        assertion =
          builtins.match "127\\.[0-9]+\\.[0-9]+\\.[0-9]+|::1|localhost" cfg.hostnameBind != null;
        message = "services.opencode-serve-jail.hostnameBind must stay on loopback (127.x/::1/localhost): ingress is tailnet-only via tailscale serve; binding wider would expose the unauthenticated-at-TCP-level agent API on every network the host joins.";
      }
    ];

    systemd.services.opencode-serve-jail = {
      description = "OpenCode serve daemon sandboxed by ai-jail (tailnet-fronted, loopback-bound)";

      # wantedBy on multi-user is load-bearing for boot (pitfall documented
      # in options/modules/halogen-flash-server); serve needs no network
      # ordering beyond local filesystems — the tailnet front is a separate
      # unit ordered against tailscaled.
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ];

      serviceConfig = {
        ExecStart = runServer;
        ExecStartPre = initialiseLayout;
        Group = groupName;
        Restart = "always";
        RestartSec = "10s";
        StateDirectory = "opencode-serve";
        TimeoutStopSec = "30s";
        Type = "simple";
        User = userName;
        WorkingDirectory = workspaceDir;
      };
    };

    systemd.services.opencode-serve-jail-tailscale-serve = lib.mkIf cfg.tailscaleServe.enable {
      description = "Front the jailed OpenCode loopback port to the tailnet via tailscale serve (HTTPS at root, never funnel)";

      # tailscaled must be up AND the node registered (pre-auth join is
      # automatic) before a serve handler can be installed and certified.
      # on-failure restarts ride out first-boot registration delays;
      # `tailscale serve` redefinition is idempotent, so re-running each
      # boot is safe. Verify flag syntax against the deployed tailscale
      # version on-host (Task 7) — the serve CLI has shifted across releases.
      after = [
        "opencode-serve-jail.service"
        "tailscaled.service"
      ];
      wants = [ "tailscaled.service" ];
      wantedBy = [ "multi-user.target" ];

      serviceConfig = {
        ExecStart = "${pkgs.tailscale}/bin/tailscale serve --bg --https=${
          toString cfg.tailscaleServe.httpsPort
        } ${cfg.hostnameBind}:${toString cfg.port}";
        RemainAfterExit = true;
        Restart = "on-failure";
        RestartSec = "5s";
        Type = "oneshot";
      };
    };

    users.groups.${groupName} = {
    };

    users.users.${userName} = {
      createHome = true;
      description = "OpenCode jailed serve daemon service user";
      group = groupName;
      home = cfg.dataDir;
      isSystemUser = true;
    };
  };
}
```

- [ ] **Step 4.2: Format & lint** — same commands as Step 3.2.

- [ ] **Step 4.3: Evaluate missingno with the module (pre-wiring smoke)**

```bash
nix eval --raw .#nixosConfigurations.missingno.config.system.build.toplevel.drvPath 2>&1 | head -1
```

Expected: still evaluates (module not yet enabled anywhere → no behavioural change; this proves the new files don't poison the flake). A full evaluation of `missingno` happens at Task 6 wiring.

- [ ] **Step 4.4: Variant B adjustments (ONLY if spike DP1 flipped)**

Replace the `jailArgs`/`openCodeArgs` construction as follows — everything else in this task is unchanged:

```nix
  jailArgs = [
    "--no-network"
    "--allow-host"
    "127.0.0.1"
    "--forward-port"
    (toString 11435)        # host halogen endpoint → jail loopback
    "--publish-port"
    (toString cfg.port)     # jail loopback → host loopback (never 0.0.0.0)
    "--env-from-file"
    (toString cfg.passwordFile)
  ]
  ++ cfg.extraAiJailArgs;
```

and update the module-header comment plus the `port`/`hostnameBind`/`extraAiJailArgs` option descriptions in `options/modules/opencode-serve-jail/default.nix` to describe the filtered posture (publish/forward cannot share a port; both must be ≥1024). Note in follow-ups that Variant B trades the "open-yolo" egress posture for containment and needs an allow-list review (websearch/GitHub/etc. will fail closed until `--allow-host` entries are added).

- [ ] **Step 4.5: Commit** (via `@git-commit`)

```
feat(modules): add opencode-serve-jail implementation

Dedicated system user, StateDirectory-persistent layout, generated
halogen provider config, ai-jail --network/--auto serve invocation with
agenix password via --env-from-file, loopback-only assertion, and a
tailscale serve oneshot (HTTPS at root, funnel off) for tailnet-only
ingress. No firewall rules: loopback bind plus tailscaled carry it.
```

---

### Task 5: Hermetic VM test + checks registration

**Files:**
- Create: `tests/opencode-serve-jail.nix`
- Modify: `flake.nix` (checks block, ~line 604 — ⚠ currently dirty, G14: rebase carefully, insert inside the existing `optionalAttrs isLinux` block after `bedrock-connect-integration`)

- [ ] **Step 5.1: Write the test**

```nix
# Wiring test for services.opencode-serve-jail: stubbed ai-jail/opencode
# packages keep it hermetic and fast (no Rust build, no bwrap/userns needed
# in the VM, no giant closures) while still exercising OUR contract: flag
# assembly and order, env-file plumbing, layout initialisation, user/group
# creation, and the absence of any firewall exposure. Real-package behaviour
# (binds, pairing, tailscale serve) is verified on-host in Task 7.
{ pkgs, self }:
pkgs.testers.runNixOSTest {
  name = "opencode-serve-jail";

  nodes.machine =
    { config, lib, ... }:
    {
      imports = [
        self.nixosModules.ai-jail
        self.nixosModules.opencode-serve-jail
        self.nixosModules.tailscale
        ../options/modules/agenix/mock.nix
      ];

      config = {
        _module.args.self = self;

        age.secrets = {
          opencode-serve-password.path = pkgs.writeText "opencode-serve-password" "OPENCODE_PASSWORD=vm-test-not-real";
          tailnet-preauth.path = pkgs.writeText "tailnet-preauth" "tskey-auth-vm-test-placeholder";
        };

        programs.ai-jail = {
          enable = true;
          package = pkgs.writeShellScriptBin "ai-jail" ''
            printf '%s\n' "$*" >> /tmp/ai-jail-invocation
            exec sleep 100000
          '';
        };

        services.opencode-serve-jail = {
          enable = true;
          opencodePackage = pkgs.writeShellScriptBin "opencode" "sleep 100000";
          passwordFile = config.age.secrets.opencode-serve-password.path;
          # tailscaled cannot register with a controller inside the VM test;
          # the serve front itself is verified on-host (Task 7).
          tailscaleServe.enable = false;
        };

        # modules/tailscale flips global DNS to 100.100.100.100 and would
        # start tailscaled against a placeholder key; neither is wanted here.
        networking.nameservers = lib.mkForce [ "1.1.1.1" ];
        networking.firewall.enable = false;
        systemd.services.tailscaled.wantedBy = lib.mkForce [ ];
      };
    };

  testScript = ''
    machine.wait_for_unit("opencode-serve-jail.service")
    machine.sleep(2)

    invocation = machine.succeed("cat /tmp/ai-jail-invocation")
    assert "--network" in invocation, invocation
    assert "--env-from-file" in invocation, invocation
    assert invocation.rstrip().endswith(
        "opencode serve --service --hostname 127.0.0.1 --port 4096"
    ), invocation

    # Layout initialisation ran as the service user.
    machine.succeed(
        "grep -q halogen-server /var/lib/opencode-serve/.config/opencode/opencode.jsonc"
    )
    # The yolo-parity deny list ships in the generated config (G16/DP3).
    machine.succeed("grep -q deny /var/lib/opencode-serve/.config/opencode/opencode.jsonc")
    machine.succeed("grep -q 'rm -rf' /var/lib/opencode-serve/.config/opencode/opencode.jsonc")
    machine.succeed("test -d /var/lib/opencode-serve/workspace")
    machine.succeed("getent passwd opencode-serve")

    # The port is never bound outside the (stubbed) jail process, and no
    # firewall rule exists for it: ingress is tailnet-only by construction.
    machine.fail("ss -ltn | grep -q ':4096 '")
  '';
}
```

DP3 resolved by the spike as **DROP** — the pinned `endswith` order (`serve --service --hostname … --port …`, no `--auto`) is canonical; do not reintroduce `--auto` (G16).

- [ ] **Step 5.2: Register in `flake.nix` checks** (inside the `optionalAttrs pkgs.stdenv.hostPlatform.isLinux` block, after `bedrock-connect-integration`):

```nix
            # Jailed OpenCode serve daemon wiring test. Stubbed packages keep
            # it hermetic; real-package behaviour is verified on-host.
            opencode-serve-jail = import ./tests/opencode-serve-jail.nix {
              inherit pkgs self;
            };
```

- [ ] **Step 5.3: Build the test (execution capability-dependent)**

```bash
nix build --no-link --print-build-logs .#checks.x86_64-linux.opencode-serve-jail
```

Expected: the build succeeds and materialises the test driver. NOTE: `runNixOSTest` drivers execute the VM *during the build phase*; Task 0 found no `/dev/kvm` on this workstation, so QEMU may fall back to slow TCG or fail to boot. If the driver builds, attempt it with generous patience; if the guest cannot boot the VM, record "driver build-only; execution deferred (runbook §c re-runs it on KVM-capable hardware)" in the Spike outcomes table and proceed — the spec/quality reviewers cover the assertions until then. On genuine failure, read the test-script log and fix the wiring — do not weaken assertions to pass.

- [ ] **Step 5.4: Negative check (manual, one-off)**

Temporarily set `services.opencode-serve-jail.enable = true` without `passwordFile` on a scratch eval and confirm the assertion fires:

```bash
nix eval --impure --expr ''
  (builtins.getFlake (toString ./.)).nixosConfigurations.missingno.extendModule
    "opencode-serve-jail-negative" [ { services.opencode-serve-jail.enable = true; } ]
    # expect an eval ERROR quoting the passwordFile assertion message
'' 2>&1 | grep -o "passwordFile must be set" 
```

(`nixosConfigurations.<host>.extendModule` is not a guaranteed API on the pinned NixOS — if the first attempt errors, go straight to the fallback: comment the wiring line temporarily in a scratch worktree and re-eval. The point is only that the assertion message appears.) Expected output: `passwordFile must be set`. Revert any scratch edits.

- [ ] **Step 5.5: Commit** (via `@git-commit`)

```
test(checks): add hermetic opencode-serve-jail wiring test

VM test with stubbed ai-jail/opencode packages pins flag assembly and
order, env-file plumbing, layout init, user creation and the no-
firewall-exposure invariant. Registered Linux-gated in flake checks.
```

---

### Task 6: Host wiring (missingno)

**Files:**
- Modify: `hosts/missingno/default.nix`

- [ ] **Step 6.1: Import the modules** — insert into the existing lexicographic `imports` list (list contents are order-sensitive only in that the convention is sorted; keep it sorted):

Between `nix-topology` and `openssh`:

```nix
      opencode-serve-jail
```

Between `systemd-networkd` and `time`:

```nix
      tailscale
```

- [ ] **Step 6.2: Declare the secrets** — add next to the existing `age.identityPaths` (line ~81):

```nix
  age.secrets = {
    opencode-serve-password = {
      file = ../../secrets/opencode-serve/password.age;
      group = "opencode-serve";
      mode = "0400";
      owner = "opencode-serve";
    };

    # Client auth key for the tailnet join (tag:ai); modules/tailscale wires
    # this to services.tailscale.authKeyFile.
    tailnet-preauth.file = ../../secrets/tailscale/preauth-ai.age;
  };
```

Contingency (recorded risk): if agenix activation races creation of the not-yet-existing `opencode-serve` user, do the switch twice (first boot creates the user, second decrypts cleanly) or temporarily drop `owner`/`group` and fix via a follow-up; the user is created by the same generation's sysusers pass, which normally precedes activation scripts.

- [ ] **Step 6.3: Enable the service** — inside the existing top-level `services` attrset, before `pipewire` (keep sorted):

```nix
    opencode-serve-jail = {
      enable = true;
      passwordFile = config.age.secrets.opencode-serve-password.path;
    };
```

- [ ] **Step 6.4: Evaluation gate (LOCAL — deploy deferred)**

```bash
nix eval --raw .#nixosConfigurations.missingno.config.system.build.toplevel.drvPath
```

Expected: a drv path printed with no errors — forces the ENTIRE missingno evaluation (module graph, all four assertions including the tailscale-client satisfaction, agenix secret paths from Tasks 1–2, which must exist by now). A full `nix build` of the toplevel closure is an optional stretch (large; the on-host deploy builds it anyway — runbook §c). Ordering dependency: Tasks 1–2 committed first, or eval fails on missing secret paths.

- [ ] **Step 6.5: Commit** (via `@git-commit`)

```
feat(iac): enable jailed opencode serve on missingno

Imports opencode-serve-jail + the (previously unconsumed) tailscale
client module, wires the agenix password and tag:ai pre-auth secret, and
enables the daemon. Ingress is loopback + tailscale serve only: no
firewall rules added. Deploy + on-host verification deferred to
docs/runbooks/opencode-serve-jail-deploy.md.
```

---

### Task 7: Author the deferred operator runbook (LOCAL docs)

**Files:**
- Create: `docs/runbooks/opencode-serve-jail-deploy.md`

- [ ] **Step 7.1: Write the runbook.** Capture every procedure requiring target access as an operator checklist with exact commands and expected outputs. Required sections:

  **§a Pre-deploy (missingno) — recipient hypothesis & rekey contingency.** Watch agenix activation during the first switch: a loud "could not decrypt" failure is the detector for the hardware-token hypothesis (Task 1 strategy note). On failure: `ssh-keygen -yf /agenix/id-ed25519-missingno-primary` on missingno → add `missingno-primary-key` to `common/keys.nix` → re-encrypt `secrets/opencode-serve/password.age` (and `preauth-ai.age` if affected) to include it → redeploy.

  **§b magikarp — headscale registration.** Deploy the module change via the usual rebuild path; restart/verify `headscale-preauth-setup` (journal clean); `headscale preauthkeys list` shows the new key; the generated policy's `tagOwners` contains `tag:ai`. If headscale rejects the fabricated key shape at node join: regenerate on-host (`headscale preauthkeys create`, flags per deployed version; headPlane UI the sanctioned alternative), revoke the stray key, re-encrypt to `ai-keys`.

  **§c missingno — deploy & daemon health.** Rebuild; `systemctl status opencode-serve-jail`; journal shows `server listening on http://127.0.0.1:4096`; `curl -fsS -u "opencode:<password>" http://127.0.0.1:4096/api/info` → 200 JSON. Redact journals before sharing (the startup password line may appear — sanitisation is a filed follow-up). Confirm the service user's trusted ai-jail store (`~/.config/ai-jail` under its home) is ABSENT by design — all grants ride explicit CLI flags and ai-jail fails closed when no trusted config exists (if one ever appears with lax perms, ai-jail refuses to start: loud, not silent). Re-attempt the Task 5 VM-test execution here if KVM-capable hardware is available.

  **§d Tailnet join & front.** `tailscale status` (node online, tags `[ai]`, DNSName `missingno.<tailnet>.ts.net`; record the tailnet suffix); `systemctl start opencode-serve-jail-tailscale-serve`; `tailscale serve status` shows the https handler :443 → 127.0.0.1:4096 with funnel OFF; if the deployed tailscale's `serve` CLI syntax drifted, correct `ExecStart` in `modules/opencode-serve-jail/default.nix` (`fix(modules):` commit) and rebuild. Certificate check from a PEER tailnet device: `curl -fsS -u "opencode:<password>" https://missingno.<tailnet>.ts.net/api/info` → 200 with a valid Tailscale-issued cert (no `-k`). If cert issuance fails → escalation ladder: Manual-connection semantics → Case C plain-tailnet bind → Caddy/internal-CA ticket.

  **§e Negative checks (R2).** From a NON-tailnet device: `curl --max-time 5 http://192.168.1.224:4096/api/info` must refuse/timeout; `ss -ltnp` on missingno shows only `127.0.0.1:4096` TCP (tailscaled carries UDP 4164, never a LAN TCP listener).

  **§f DNS regression (G8 risk).** `resolvectl status`; resolution works with tailscale UP *and* DOWN (`dig +short github.com` in both states). On breakage: host-level nameservers override, or a `modules/tailscale` additive-redesign ticket — never an ad-hoc patch of the shared module.

  **§g Persistence & kill-switch.** Restart the unit → API healthy; create a scratch session → reboot → session survives under `/var/lib/opencode-serve/.local/share/opencode`; rotate the password (fresh CSPRNG hex, re-encrypt to the same recipients, redeploy) → paired devices signed out; record the rotation date (rotation = re-pair).

  **§h DP1 on-host confirmation.** Verify the running daemon's listener sits on the HOST loopback (`ss -ltnp | grep 4096` alongside the service context); if loopback is NOT shared (contra G4), apply the Variant B adjustment (plan Step 4.4) and redeploy.

  **§i Mobile pairing.** Discover the tailnet suffix (`tailscale status --json | jq -r '.Self.DNSName'` or headPlane); QR path: `sudo systemd-run --quiet --wait --pipe --uid=opencode-serve ai-jail --network opencode pair --url "https://missingno.<tailnet>.ts.net"` (one-time link + QR; 5-minute expiry, single use; `ai-jail` resolves via sudo's secure_path — if the runner environment bites, fall back to `sudo -u opencode-serve` with an `XDG_RUNTIME_DIR` under a service-owned tmp dir); install the OpenCode app verifying publisher *Anomaly Innovations, Inc.* (lookalikes abound); scan, or use **Manual** (URL + username `opencode` + password) given the iOS quirks (#66533/#68912); functional check: phone-driven session against `halogen-qwen4-35b-a3b` streams and `--auto` approves non-denied permissions; re-pair after the 30-day pairing expiry.

- [ ] **Step 7.2: Cross-link & commit.** Reference the runbook from this plan and (Task 8) from `hosts/README.md`. Commit via `@git-commit`:

```
docs: add deferred operator runbook for opencode-serve-jail

Captures sections a-i: recipient-hypothesis rekey contingency, magikarp
registration, missingno deploy/health, tailnet join + serve front with
cert check, negative LAN checks, DNS regression, persistence and
kill-switch drills, on-host DP1 confirmation, and mobile pairing.
Written because the implementation environment has no target access.
```

*(Steps 7.5–7.8 of the pre-amendment plan — DNS interaction, reboot persistence, kill-switch drill and the no-commit note — are preserved as runbook sections §f, §g and §g respectively; nothing operational executes locally.)*

---

### Task 8: Documentation hygiene (LOCAL)

**Files:**
- Modify: `hosts/README.md` (missingno entry)
- Modify: `TODO-INVESTIGATE.md` (follow-up register)
- Modify: `TODO.md` (cross-reference on item #8 only)

- [ ] **Step 8.1: (Moved to runbook §§d/i)** Tailnet-suffix discovery and mobile pairing require a joined tailnet and a phone — both ship as runbook content (Task 7) and execute later under operator supervision. Nothing runs locally.

- [ ] **Step 8.3: Documentation edits**

`hosts/README.md` — extend the missingno blurb:

```markdown
… Joins the tailnet as `tag:ai` and runs `services.opencode-serve-jail`:
an OpenCode server sandboxed by ai-jail (open-yolo posture), bound to
loopback and fronted tailnet-only via `tailscale serve` (HTTPS, never
public). The OpenCode mobile app pairs against
`https://missingno.<tailnet>.ts.net`. Operator runbook:
`docs/runbooks/opencode-serve-jail-deploy.md`; design record:
`docs/superpowers/plans/2026-12-14-opencode-serve-jail-case-a.md`.
```

`TODO-INVESTIGATE.md` — append a follow-up register section:

```markdown
## opencode-serve-jail follow-ups (from the Case A plan, 2026-12)

- Factor the opencode provider/permission translation out of
  home-manager-modules/agent-permissions into lib/ so the service-user
  config and the HM config share one source (currently mirrored by hand
  in modules/opencode-serve-jail).
- ACL tightening: dedicated tag for personal devices so phones no longer
  rely on tag:admin → *:* to reach tag:ai:443.
- Populate self.common.tailscale.tailnet to revive the orphaned
  lib/hostnames generate-tailscale-address helper (G13).
- modules/tailscale global nameservers review (additive vs replacing) —
  outcome of runbook §f.
- Prometheus/blackbox probe of /api/info behind the serve front.
- restic backup scope for /var/lib/opencode-serve (sessions DB).
- journald sanitisation of the startup password line (runbook §c).
- Case B (filtered egress + --publish-port) as a containment flip once
  the egress allow-list is understood.
- Converge the opencode-serve-jail deny list and
  home-manager-modules/agent-permissions onto a single lib/ rules source
  (currently mirrored by hand; the V1→V2 field/action rename noted at
  opencode.ai/docs/permissions makes the shared translation non-trivial).
- Execute the deferred operator runbook (§§a–i) once target access exists;
  the first missingno deploy verifies the hardware-token recipient
  hypothesis (runbook §a carries the rekey contingency if activation fails
  loudly).
- Re-run the opencode-serve-jail VM test on KVM-capable hardware (built
  build-only locally — the implementation guest has no /dev/kvm; Task 5).
```

`TODO.md` item #8 ("Expose the opencode halogen-server provider only over tailscale") — add one cross-reference line noting the opencode-server exposure landed via this plan while the halogen provider rebinding remains open. Do not close #8.

- [ ] **Step 8.4: Final verification gate** (`@verification-before-completion`, `@nix-build-verification`)

```bash
nix eval --raw .#nixosConfigurations.missingno.config.system.build.toplevel.drvPath   # host wiring gate
nix build --no-link .#checks.x86_64-linux.opencode-serve-jail                         # VM-test driver (execution per Task 5 capability note)
git status --short                  # only intended files dirty/added
```

(A full `nix flake check` re-evaluates every check in the flake — run it if time permits or leave it to CI; the two targeted gates above cover this change. Also retire the Task 0 `.tmp/` artefacts and the `opencode-serve-jail.husk-*` worktree backup per the temp-file rule.)

- [ ] **Step 8.5: Commit** (via `@git-commit`)

```
docs: record opencode-serve-jail deployment, pairing flow and follow-ups

Updates the missingno host blurb, opens the follow-up register in
TODO-INVESTIGATE.md and cross-references TODO.md #8.
```

---

## Risks & mitigations

| # | Risk | Likelihood | Mitigation |
|---|------|-----------|------------|
| 1 | `--network` does NOT share host loopback (contradicting G4 reading) | Low | Task 0 Steps 0.4–0.5 probe it LOCALLY (dry-run mounts + live loopback answer) where the guest permits bwrap; otherwise G4's textual basis stands (upstream refuses forward/publish under `--network` *because* loopback is shared) and runbook §h confirms on-host; Variant B remains a prepared flip (Step 4.4) |
| 2 | ai-jail state/config sharing differs for a dedicated system user (private tmpfs home) | Medium | DP2 spike inspects the actual dry-run mounts; fallback `--map`/`--rw-map` pins; runbook §g verifies persistence post-reboot |
| 3 | `tailscale serve` CLI syntax drifts across versions | Medium | Module comment flags it; runbook §d verifies against the deployed binary and patches `ExecStart` if needed; oneshot `Restart=on-failure` absorbs first-boot registration delays |
| 4 | headscale cannot issue tailnet TLS certs → iOS ATS blocks plain HTTP in-app | Low (packaged headscale ≥0.29 per module comments) | Runbook §d cert check from a peer device; fallbacks: Manual connection semantics, Case C escalation, ticketed Caddy/internal-CA option |
| 5 | `modules/tailscale` global `nameservers` override degrades desktop DNS on missingno | Medium | First-ever consumption of an orphaned module — runbook §f tests up/down states; host-level override or module ticket, no ad-hoc patching |
| 6 | agenix activation races user creation for `owner = "opencode-serve"` | Low | Step 6.2 contingency (two-pass switch); sysusers normally precede activation |
| 7 | Packaged `pkgs.opencode` lags 2.x features used here | Low | Step 0.2 version check; `opencodePackage` override option exists |
| 8 | `flake.nix` is dirty (G14) → checks-block conflict | Certain-ish | Implement on a dedicated worktree/branch (`@using-git-worktrees`); rebase before pushing; the edit is a 4-line insertion — trivial to redo |
| 9 | Journal leaks the startup password line | Medium | Step 7.2 note: redact before sharing; sanitisation follow-up ticketed (Step 8.3) |
| 10 | YOLO daemon with `--network` egress = exfiltration-capable process inside the jail | Accepted (user's explicit Case A choice) | Blast radius = `workspaceDir` (ai-jail threat model); deny-list permissions are a tracked follow-up (agent-permissions lib factor-out); tailnet ACL + password rotation as perimeter; Case B flip preserved for later |
| 11 | The Task 0 probe touches the workstation's LIVE opencode state (this agent session runs here) | Medium | Mandatory safety envelope: no `--service`, `--no-agent-state`, empty `.tmp/probe/` cwd, throwaway password, the unauthenticated 401-response probe needs no credentials, cleanup after; the on-host daemon runs as its dedicated user with isolated state by design |
| 12 | Hardware-token recipient hypothesis wrong: missingno's agenix identity is not one of the two token keys | Low–Med | First deploy fails LOUDLY at agenix activation (detector, not silent corruption); runbook §a rekeys (harvest pubkey → `common/keys.nix` → re-encrypt); jay recovery recipients are already included, so offline re-encryption is always possible |
| 13 | The curated shell deny list in the generated config drifts from `home-manager-modules/agent-permissions` | Med | The module comment cites the source and forbids one-sided hand-edits; the follow-up register tickets convergence onto a shared `lib/` rules source; V2 deny rules additionally fail unanalysable commands safe (G16) |

## Out of scope (explicitly rejected or deferred)

- **Public exposure of any kind**: `opencode pair --remote`/OpenTunnel, `tailscale serve --funnel`, public firewall/DNS fronts — violates R2.
- Case B (filtered-egress + `--publish-port`) and Case C (direct tailscale-IP bind) implementations — Case B preserved as a config flip (Step 4.4 + follow-up), Case C rejected for iOS ATS reasons.
- Case D (microVM-isolated stack) — stretch option, untouched.
- `modules/tailscale` redesign (additive nameservers) — ticketed, not patched here.
- Rebinding the halogen provider itself (TODO.md #8 proper) — cross-referenced only.
- darwin/macOS hosts — ai-jail serve pattern is Linux-first here (`--publish-port` is refused on macOS anyway).
- Executing the deferred runbook (`docs/runbooks/opencode-serve-jail-deploy.md`, §§a–i) — an operator task requiring target access; this branch ships code, secrets, tests and docs only.

## References

- opencode docs: `https://opencode.ai/docs/cli/web/` (pair, standalone serve, OPENCODE_PASSWORD, Docker/bind guidance), `https://opencode.ai/docs/network/` (foreground `opencode serve` + env), `https://opencode.ai/docs/build/api/` (`/api/info`, `/api/pair`), mobile FAQ: `https://getopencode.app/docs/connections/`, `https://getopencode.app/docs/guides/troubleshooting/`
- Upstream issues: anomalyco/opencode#66520 (path-prefix pairing breakage), #68912 (iOS ATS rejects http/loopback pairing links), #66533 (iOS pair flow quirks)
- ai-jail (flake-pinned `github:akitaonrails/ai-jail`, reviewed at `363561c86f07`): README sections "Host loopback services: --forward-port", "Sandbox web UIs from the host: --publish-port", FAQ "opencode hangs at Starting background server…" (serve --service + pair pattern), docs/SECURITY.md (threat model)
- Repo: `options/modules/headscale/default.nix`, `modules/headscale/default.nix`, `modules/tailscale/default.nix`, `options/home-manager-modules/ai-jail/default.nix`, `home-manager-modules/opencode/default.nix:61-114`, `options/modules/dragonwilds-server/default.nix`, `tests/headscale-declarative.nix`, `NIX-TODO.md` (binding policies 1–2, ordering contract), `TODO.md` #8

## Spike outcomes

*(Completed during Task 0 — the local-spike implementer fills this in; Task 4 must not start before the table is done. DEFERRED entries are legitimate where the guest environment blocks a probe; the textual basis and the matching runbook section then carry the assumption.)*

| Item | Result | Notes |
|------|--------|-------|
| DP1 loopback shared under `--network` | ☒ DEFERRED (G4 basis, runbook §h) — strongly corroborated locally | Live probe NOT run: bwrap cannot launch in this guest — minimal smoke `bwrap --ro-bind / / true` dies verbatim `bwrap: Failed to make / slave: Operation not permitted`, although `max_user_namespaces=2147483647` (suspect guest seccomp/LSM/container policy, not the sysctl). Dry-run corroboration: the `--network` mount table carries no `--unshare-net` (only pid/uts/ipc) → host netns and loopback shared; upstream help also marks `--forward-port`/`--publish-port` "cannot combine with --network" (mirrors G4's refusal logic). Variant B stays armed, not adopted. |
| DP2 opencode config visible in jail | ☒ defaults suffice | Against a populated scratch home the dry-run shows rw `--bind`s for BOTH `~/.config/opencode` and `~/.local/share/opencode`, applied after the `--private-home` tmpfs mask (so they survive the mask). Binding is conditional on host-side existence — Task 4's `initialiseLayout` already provisions `${dataDir}/.config/opencode` before first start; `--no-agent-state` suppresses both (hence mandatory for the probe). Persistence confirmed on-host via runbook §g. |
| DP3 flag order | ☒ drop `--auto` | Plan's third branch: mobile approvals are the yolo surface; Task 4 assembles `serve --service --hostname … --port …` without `--auto` (ticketed follow-up: revisit auto-approve parity via config-level permissions). Verified on installed v2.4.4 with parse-failure probes that never reach server execution: `opencode serve --auto …` → `Unrecognized flag: --auto in command opencode serve`, and the fallback order (`--auto serve …`) is rejected identically ("a command's own flags do not pass to its subcommands"). v2.4.4's grammar (`packages/cli-rs` args table) declares `--auto` only as a root/`run` param; `--service`/`--hostname`/`--port` parse fine under `serve`. ai-jail forwards argv verbatim in both orders. |
| Token-key round-trip provable locally | ☒ no (deferred verification, runbook §a) | UNPROVEN locally — recipients+idiom verified byte-identical against shipping secrets/git precedent; first-deploy loud activation failure is the detector; runbook §a carries rekey contingency. |
| Packaged opencode version | ☒ 2.4.4 | `nix eval` against the flake pin returns `"2.4.4"` — R1's ≥2 prerequisite met; no `opencodePackage` override and no nixpkgs-bump ticket needed. Identical to the per-user profile binary used for the probes (consistent flag surface). |
| ai-jail + bubblewrap built from pin | ☒ yes | Both resolved from substitutes in seconds (far inside budget): `.tmp/ai-jail` → pinned ai-jail `dd164638` with `doCheck = false`; `.tmp/bubblewrap` → bubblewrap 0.13.1 — the same derivation the ai-jail wrapper references via `BWRAP_BIN`. Symlinks retained until Task 4 completes (retired at the final gate). |
| userns/bwrap usable in guest | ☒ no | Kernel allows user namespaces (`max_user_namespaces=2147483647`) but bwrap cannot launch: aborted at `make / slave` with EPERM (verbatim in the DP1 row). Likely guest-level seccomp/LSM containment; governs the DP1 probe → DEFERRED-ON-HOST, with runbook §h carrying the confirmation. |
| KVM / VM boot usable in guest | ☒ no (probed 2026-12-14: `/dev/kvm` absent; re-verified at task start) | governs Task 5 execution vs build-only — build-only locally; execution rides with runbook §c on KVM-capable hardware. |

# opencode-serve-jail — operator deploy runbook

Deploys and verifies `services.opencode-serve-jail` on **missingno**: a headless
`opencode serve` daemon sandboxed by ai-jail (`--network` posture), bound to host
loopback (`127.0.0.1:4096`) and fronted **tailnet-only** via `tailscale serve`
(HTTPS 443 at the node root, funnel never enabled). The node joins the headscale
control server on **magikarp** (`https://headscale.rovacsek.com`) as a persistent
tagged node (`tag:ai`, `ephemeral = false`) using a pre-auth key from agenix.
The official OpenCode mobile app (publisher *Anomaly Innovations, Inc.*) pairs
against `https://missingno.<tailnet suffix>.ts.net` and steers sessions.

Everything in this document has been verified against the shipped tree:
`modules/opencode-serve-jail/default.nix`,
`options/modules/opencode-serve-jail/default.nix`,
`modules/tailscale/default.nix`, `modules/headscale/`,
`options/modules/headscale/default.nix`, `hosts/missingno/default.nix`,
`secrets/opencode-serve/`, `secrets/tailscale/`, `common/keys.nix`,
`tests/opencode-serve-jail.nix`, `flake.nix`.

You are expected to be at the keyboard of the target machines (or able to reach
them over SSH as root). Nothing here runs itself; every check below is a
deliberate step.

Contents:

- §a — pre-deploy: recipient hypothesis and rekey contingency (watch agenix activation).
- §b — magikarp: headscale registration and pre-auth regeneration (agenix CLI quirk included).
- §c — missingno: deploy and daemon health (layout-helper note, journal sensitivity, shim retirement).
- §d–§e — tailnet join and serve front (with syntax verification), then the negative LAN-exposure checks.
- §f–§i — DNS window; persistence and rotation; loopback-share confirmation; mobile pairing.
- Appendices A–D — security posture; maintenance pointers; validation recipes; failure-signature triage.

## Deploy map

| Thing | Value / location |
|---|---|
| Daemon unit | `opencode-serve-jail.service` (missingno) |
| Layout helper unit | `opencode-serve-jail-layout.service` (missingno, root oneshot — runs once and exits) |
| Tailnet front unit | `opencode-serve-jail-tailscale-serve.service` (missingno, oneshot) |
| Service user/group | `opencode-serve` / `opencode-serve` |
| Data directory | `/var/lib/opencode-serve` (systemd `StateDirectory`; option `dataDir`) |
| Generated config | `/var/lib/opencode-serve/.config/opencode/opencode.jsonc` |
| Workspace (blast radius) | `/var/lib/opencode-serve/workspace` (option `workspaceDir` default) |
| Listen bind | `127.0.0.1:4096` (options `hostnameBind`, `port`) — loopback-only, enforced by an eval assertion |
| Server password secret | `secrets/opencode-serve/password.age` → `age.secrets.opencode-serve-password`, decrypted to `/run/agenix/opencode-serve-password` (owner/group `opencode-serve`, mode `0400`) |
| Tailnet join key | `secrets/tailscale/preauth-ai.age` → `age.secrets.tailnet-preauth`, wired to `services.tailscale.authKeyFile` by `modules/tailscale` |
| Inference endpoint | `http://127.0.0.1:11435/v1`, model `halogen-qwen4-35b-a3b` (options `inferenceBaseUrl`, `inferenceModelId`) |
| Headscale seeding unit | `headscale-preauth-setup.service` (magikarp; defined in `options/modules/headscale/default.nix`) |
| Hermetic wiring check | `nix build --no-link .#checks.x86_64-linux.opencode-serve-jail` |

Secret recipients (canonical set, `common/keys.nix` + the per-folder
`default.nix` files):

- `secrets/opencode-serve/password.age`: `hardware-token-primary-key`,
  `hardware-token-secondary-key`, `jay-primary-key`, `jay-secondary-key` —
  documented in `secrets/opencode-serve/default.nix`. Jay's keys ride along
  specifically as offline recovery recipients.
- `secrets/tailscale/preauth-ai.age`: the `ai-keys` group
  (`magikarp-keys ++ hardware-token-keys`) — documented in
  `secrets/tailscale/default.nix`. Personal keys deliberately stay out of the
  tailscale groups; recovery capacity for this secret lives on magikarp and the
  hardware tokens.

Preconditions checklist before you start:

- [ ] Access to missingno and to magikarp as an operator who can `sudo`.
- [ ] The tree at `.#nixosConfigurations.missingno` (and `.#nixosConfigurations.magikarp`) evaluates on the deploy host: `nix eval --raw .#nixosConfigurations.missingno.config.system.build.toplevel.drvPath`.
- [ ] Hardware tokens (either identity) available if a re-encryption is ever needed.
- [ ] A tailnet-attached peer device (phone or laptop) with the OpenCode app option in §i.

---

## §a Pre-deploy: recipient hypothesis and rekey contingency

The missingno secrets are addressed to the two hardware-token identities in
`common/keys.nix` (`hardware-token-primary-key`, `hardware-token-secondary-key`),
because missingno demonstrably decrypts secrets addressed to them today
(`secrets/ssh/builder-id-ed25519.age` via `modules/remote-builds`, which the
host imports), while its own host key has never been harvested. Jay's personal
keys are recovery recipients on the password secret only.

During the first switch, **watch agenix activation**: a loud
"could not decrypt" failure is the detector for a wrong recipient hypothesis.
It never fails silently.

If activation reports an undecryptable secret on missingno:

1. On missingno, harvest the host's agenix identity:
   `ssh-keygen -yf /agenix/id-ed25519-missingno-primary`
   (path per `age.identityPaths` in `hosts/missingno/default.nix`).
2. Add the printed public key as `missingno-primary-key` in `common/keys.nix`
   (lexicographic slot beside the other host keys).
3. Re-encrypt `secrets/opencode-serve/password.age` **and**
   `secrets/tailscale/preauth-ai.age` (missingno decrypts the latter as its
   `authKeyFile`) to include the new key, keeping the existing recipient sets —
   see §b for the agenix CLI mechanics and their invocation quirk. Offline
   recovery is always possible: decrypt with whichever identity already works
   (a hardware token or, for the password secret, one of Jay's keys).
4. Never hand-edit ciphertext. Regenerate the plaintext value only via the
   rotation procedure in §g (a fresh random password signs out all paired
   devices — acceptable only as part of a deliberate rotation).
5. Commit and redeploy.

If activation succeeds quietly, this section needs nothing further.

---

## §b magikarp: headscale registration (and pre-auth key regeneration)

Deploy the headscale side via the usual rebuild path for magikarp
(`services.headscale`, importing `modules/headscale`). Then verify:

- [ ] `systemctl status headscale-preauth-setup.service` — oneshot completed;
      `journalctl -u headscale-preauth-setup.service -e` is clean. The unit
      inserts every `secrets/tailscale/*.age` key directly into the headscale
      sqlite database and fails loudly on unreadable keys or character sets
      outside `^[A-Za-z0-9_-]+$` / `^tag:[A-Za-z0-9._-]+$`.
- [ ] `headscale preauthkeys list` shows the `ai` key (label `ai`; consult
      `headscale preauthkeys list --help` if the deployed version's flag shape
      differs — subcommand shapes have changed across headscale releases).
- [ ] Inspect the policy file headscale generated for this deployment:
      `tagOwners` contains `tag:ai` — the module folds it in automatically
      from the `preauthKeys` entry (`name = "ai"`, `ephemeral = false`, path
      from `age.secrets.preauth-ai`), and policy v2 refuses to start without
      every ACL tag declared there.
- [ ] No ACL change was required: `tag:admin → *:*` already admits your
      admin-tagged devices to `tag:ai`.

Because the entry is `ephemeral = false`, the global
`node.ephemeral.inactivity_timeout = "5m"` will **not** unregister an idle
missingno. Do not flip that field.

### Regeneration if the pre-auth key is rejected at join time

The shipped `secrets/tailscale/preauth-ai.age` value was fabricated locally in
the canonical `tskey-auth-<64 hex>` shape under a charset guard; headscale
treats keys as opaque strings, so it should join unchanged. **If** the node
join on missingno is rejected (tailscaled journal complains the auth key is
invalid/expired), regenerate on-host:

1. On magikarp, mint a fresh key with the deployed headscale CLI:
   `headscale preauthkeys create --expiration 0s` (or the current equivalent —
   the headscale web admin UI is the sanctioned alternative; **adapt every flag to
   `--help` on the deployed version**). Tag the new key `ai`. Record the
   placeholder-shaped value internally; never paste it into a ticket, journal or
   chat.
2. Revoke the stray fabricated key
   (`headscale preauthkeys expire --id <ID>` — the seeding unit only inserts,
   it never revokes).
3. Write the fresh value into `secrets/tailscale/preauth-ai.age`'s plaintext
   and re-encrypt to the same `ai-keys` recipient set.
4. Redeploy magikarp, re-run the checks above, and re-verify missingno.

### agenix CLI invocation quirk (read before scripting any re-encryption)

The pinned agenix CLI (0.18.0 — behaviour verified against the wrapper shipped
by the flake-pinned `github:ryantm/agenix` input, and matching the upstream
release) has a **rules-discovery and path-resolution quirk** that has
bitten scripted invocations before:

- Rules discovery looks for `agenix-rules.nix`, then `secrets.nix`, **in the
  current working directory**; parent directories are searched for
  `agenix-rules.nix` only. This repo ships a `secrets.nix` shim
  (`let secrets = import ./default.nix; in secrets`) in most `secrets/*`
  folders for exactly this purpose.
- Once a rules file is found, the CLI `cd`s into its directory and resolves
  any relative `FILE` argument **from that directory** — not from where you
  invoked it. "Relative to the rules file", per its own `--help` text.
- Practical consequence: run the CLI **from inside the secret's folder** (for
  example `cd secrets/tailscale && agenix -e preauth-ai.age`), or set
  `AGENIX_RULES` explicitly and give `FILE` relative to the rules directory.
  Invoking from the repo root with a folder-relative path like
  `secrets/tailscale/preauth-ai.age` resolves against the wrong directory and
  fails confusingly.
- Expect a deprecation **notice** on the first auto-discovered invocation: the
  CLI warns that automatic discovery of `secrets.nix` is deprecated in favour
  of `AGENIX_RULES` and `agenix-rules.nix`. Informational only — the rules
  still resolve and the edit/rekey proceeds as normal.
- **Gap to know about:** unlike every other `secrets/*` folder,
  `secrets/opencode-serve/` currently ships **no** `secrets.nix` shim. Until one
  is added (tracked as documentation/secrets hygiene), encrypt or edit
  `password.age` by setting `AGENIX_RULES` to a rules file that imports the
  folder's `default.nix` — for example a shim containing
  `let secrets = import ./default.nix; in secrets` placed in
  `secrets/opencode-serve/`, mirroring its siblings — or fall back to the raw
  `age` CLI with the recipient public keys read out of
  `common/keys.nix` and `secrets/opencode-serve/default.nix`.

---

## §c missingno: deploy and daemon health

Rebuild missingno with the tree (`nixos-rebuild switch --flake .#missingno` or
your usual path). A bad switch is recoverable: `nixos-rebuild switch --rollback`
restores the previous generation. Then work through:

- [ ] Activation decrypted both secrets without complaint (§a).
- [ ] `systemctl status opencode-serve-jail.service` — active (running).
- [ ] `journalctl -u opencode-serve-jail.service -e` shows the server bound to
      `http://127.0.0.1:4096`. The expected signal is that literal bind URL
      appearing in the journal; the wording varies by opencode release, so
      presence of the bind line is the signal (failure triage: Appendix D).
- [ ] Liveness without touching the password — an **unauthenticated** probe
      must come back **401** with an `UnauthorizedError` JSON body (that 401
      is the healthy signal, not a fault — triage: Appendix D):
      `curl -sS -o /dev/null -w '%{http_code}\n' http://127.0.0.1:4096/api/info`
- [ ] Authenticated health (password read via sudo; see the journal caveat
      below before sharing any transcript):
      `sudo sh -c 'curl -fsS -u "opencode:$(cat /run/agenix/opencode-serve-password | cut -d= -f2-)" http://127.0.0.1:4096/api/info'`
      → HTTP 200 JSON. The Basic-auth username is always `opencode`; the
      secret file is a single dotenv line `OPENCODE_PASSWORD=<secret>`.
- [ ] `ls /var/lib/opencode-serve/.config/opencode/opencode.jsonc` exists and
      carries the `halogen-server` provider block and the deny rules
      (`grep -c '"effect": *"deny"'` — a healthy count is in the dozens).
- [ ] The service user's trusted ai-jail store is **absent by design**: there
      must be no `~/.config/ai-jail` under `/var/lib/opencode-serve`. All grants
      ride explicit CLI flags, and the upstream ai-jail documentation describes
      this fail-closed behaviour: ai-jail refuses to start if a trusted store
      ever appears with lax permissions — loud, never silent.
- [ ] Optional, on KVM-capable hardware: re-run the hermetic wiring check
      `nix build --no-link .#checks.x86_64-linux.opencode-serve-jail` (it was
      last attested green build-only; its assertions pin flag assembly and
      order, env-file plumbing, layout initialisation, user creation and the
      no-firewall-exposure invariant).

### Layout helper operator note

`opencode-serve-jail-layout.service` is a root oneshot that creates the data
directory tree **before** the daemon starts. Two properties surprise people:

- It is **pull-only**: it has no `wantedBy` of its own. The daemon unit pulls it
  in via `after = [... "opencode-serve-jail-layout.service"]` and
  `wants = ["opencode-serve-jail-layout.service"]`, so multi-user.target still
  enters through exactly one door. Manually stopping or restarting the helper
  **alone does nothing useful** — it does not "prepare" the layout for a later
  daemon start out of band; the daemon's own start (or restart) is what drags
  the layout in.
- **Stopping the daemon loses nothing**: `Restart=always` brings it back, and the
  daemon re-installs its declared config state on every start (declared state
  wins over drift; the sessions database lives under
  `/var/lib/opencode-serve/.local/share/opencode` and is never touched by the
  reinstall). But any manual recreation of the service topology — splitting the
  units, reordering, disabling — **must remember the interlock**.
- The interlock's failure mode is deliberate and loud: if the layout helper
  ever stops running before the daemon, the daemon's `WorkingDirectory`
  chdir fails and the unit crash-loops with
  `status=200/CHDIR` repeating every `RestartSec` until the tree exists by
  other means. That is the legacy first-boot crash-loop; by design it is never
  silent. Seeing it means the `wants=`/`after=` pairing broke.

### Journal sensitivity

The journal **may leak the startup password env line** despite the `--env-from-file`
delivery design (journald can capture supervisor-spawned children's stdout).
Sanitisation is registered as a follow-up; **until it lands, treat missingno's
journals as sensitive** — redact before sharing transcripts, and prefer the
unauthenticated 401 probe above over dumping journal output.

### Maintenance note: the ai-jail mainProgram shim

`hosts/missingno/default.nix` currently stamps `meta.mainProgram = "ai-jail"`
onto the pinned ai-jail derivation via `overrideAttrs` (the upstream Rust
package predates the attribute, and `lib.getExe` — used by
`modules/opencode-serve-jail/default.nix` to resolve the sandbox binary —
requires it). **Retirement condition:** drop the host-level override once the
module adopts `lib.getExe' cfg.aiJailPackage "ai-jail"` or upstream carries the
stamp itself. Until then the override is load-bearing; removing it breaks
evaluation.

---

## §d Tailnet join and the serve front

- [ ] Wait for registration: `tailscale status` must show the node **joined and
      online** (entry tagged `[ai]`, DNS name `missingno.<tailnet suffix>.ts.net`
      — record the suffix from this output; do not trust tailnet names before
      this point, see §f). The join is automatic via the pre-auth key
      (`services.tailscale.authKeyFile`), and `tailscaled.service` is pinned to
      `multi-user.target` upstream.
- [ ] `journalctl -u tailscaled.service -e` — no key rejection, no expiry
      complaints (a rejected key is §b's trigger).
- [ ] **Verify the serve CLI syntax against the deployed tailscale version
      before trusting it.** The unit runs
      `tailscale serve --bg --https=443 127.0.0.1:4096`
      (constructed in `modules/opencode-serve-jail/default.nix` from
      `tailscaleServe.httpsPort`, `hostnameBind` and `port`). The serve CLI's
      flag shape has shifted across tailscale releases — check
      `tailscale serve --help` on the host and the unit's journal on first
      switch:
      `journalctl -u opencode-serve-jail-tailscale-serve.service -e`.
      If the syntax drifted, correct the `ExecStart` string in
      `modules/opencode-serve-jail/default.nix` (`fix(modules):` commit) and
      rebuild. The unit is `Restart=on-failure` with
      `RemainAfterExit=true`, and re-running `tailscale serve` is idempotent,
      so first-boot registration delays are absorbed.
- [ ] `tailscale serve status` shows the HTTPS handler :443 → `127.0.0.1:4096`
      at the root path with **funnel off**. Root path matters: path prefixes
      break mobile pairing (reported upstream, opencode issue #66520).
- [ ] Certificate + reachability check **from a peer tailnet device** (a
      `tag:admin` device reaches `tag:ai` with no ACL change):
      `curl -fsS -u "opencode:<password>" https://missingno.<tailnet suffix>.ts.net/api/info`
      → 200 with a valid Tailscale-issued certificate — **no `-k`**. This is
      also the peer-reachability check: if the TLS handshake fails but
      `tailscale status` shows the node online, escalate per below.
- [ ] Escalation ladder if cert issuance fails: Manual-connection semantics
      (§i) first; then a plain tailnet-IP bind as a diagnostic only (rejected
      for in-app ATS reasons — Apple's transport-security policy that forbids
      plain-HTTP server URLs — so never the resting state); finally a ticketed
      Caddy/internal-CA option. Do not hand-roll certificate material on the
      host.

---

## §e Negative checks: tailnet-only exposure

These verify the no-public-exposure constraint. Run from a device that is
**not** on the tailnet:

- [ ] `curl --max-time 5 http://<missingno lan ip>:4096/api/info` must refuse
      or time out — nothing listens on the LAN at 4096.
- [ ] On missingno: `ss -ltnp | grep 4096` shows the listener on
      **`127.0.0.1:4096` only**, owned by the jailed opencode process; there is
      no LAN TCP listener. tailscaled carries the tailnet transport itself
      (outbound WireGuard, with DERP — Tailscale's relay fallback — and UDP
      4164 where a direct path exists) and never publishes a TCP service.
- [ ] Review `networking.firewall` (host config or an eval dump): the module
      creates **no firewall rules** — the loopback bind plus tailscaled carry
      everything. The nixpkgs knob `services.tailscale.openFirewall` is
      **deliberately left unset** on this host: inbound direct-connection
      plumbing is not needed for a serve-fronted node (ingress travels the
      outbound-initiated tailnet tunnel with DERP fallback), and opening it
      would punch inbound holes this design does not want. Do not "helpfully"
      enable it.
- [ ] `tailscale serve status` on missingno: funnel disabled for every handler.

---

## §f First-boot DNS window and resolver regression

`modules/tailscale` appends `100.100.100.100` (MagicDNS) to
`networking.nameservers`; on missingno the merge yields
`[127.0.0.1, 100.100.100.100]`. **Resolution through 100.100.100.100 only
works once tailscaled is up and the node has joined**, so between activation
and the pre-auth join landing there is a window where tailnet names stall.

- [ ] Immediately after first switch, expect slow or failing resolution of
      `*.ts.net` names until `tailscale status` shows the node joined — this
      is the accepted transient window, not a malfunction.
- [ ] Regression check in **both** tailscale states (`systemctl stop
      tailscaled`, then `start`): ordinary name resolution still works, e.g.
      `dig +short github.com` in each state.
- [ ] If the module's global nameserver entry degrades the host's desktop
      DNS: override at host level in `hosts/missingno/default.nix`, or ticket
      an additive-redesign of `modules/tailscale` — **never** patch the shared
      module ad hoc for one host.

---

## §g Persistence, kill-switch and password rotation

- [ ] Restart drill: `systemctl restart opencode-serve-jail.service` → API
      healthy again (§c probes).
- [ ] Persistence drill: create a scratch session via the API or the paired
      app → `reboot` missingno → the session survives under
      `/var/lib/opencode-serve/.local/share/opencode` (missingno has no
      impermanence; the directory is persistent `StateDirectory` material).
- [ ] Kill-switch drill (**rotating the password signs out ALL paired mobile
      sessions** — the password doubles as opencode's session-authentication
      secret upstream, so rotation invalidates every issued session; pairing
      must be redone after any rotation):
      1. Generate a fresh 64-char lowercase-hex value (any CSPRNG source;
         plaintext lives only transiently, `umask 077`, project-local scratch,
         shredded afterwards — never printed, pasted or committed).
      2. Write it as the single dotenv line `OPENCODE_PASSWORD=<secret>` and
         re-encrypt to the recipients documented in
         `secrets/opencode-serve/default.nix` (mind the §b agenix CLI quirk).
      3. Commit the regenerated `secrets/opencode-serve/password.age` (or let
         the deploy tooling carry it) and rebuild missingno.
      4. Verify old credentials now fail (401) and new ones succeed (200).
      5. Record the rotation date where you keep operational notes: rotation
         means re-pair (§i).
- [ ] Backup pointer (follow-up, not yet landed): restic scope for
      `/var/lib/opencode-serve` (the sessions database) is tracked separately.

---

## §h On-host confirmation: the jail shares host loopback

The `--network` posture is built on ai-jail sharing the host network namespace,
so the jailed listener is reachable on the host's loopback without any relay
(upstream refuses `--publish-port`/`--forward-port` alongside `--network`
precisely because loopback is already shared). Confirm on the host:

- [ ] `ss -ltnp | grep 4096` on missingno shows the opencode listener bound to
      `127.0.0.1:4096` **while the daemon runs inside ai-jail** — i.e. the
      jailed process's socket is visible on the HOST loopback. Combined with
      §c's unauthenticated 401 from the host shell, loopback sharing is
      confirmed end-to-end.
- [ ] If the listener is NOT visible on the host loopback (contrary to
      upstream documentation): the sandbox needs the filtered-egress variant.
      Adjust `jailArgs` in `modules/opencode-serve-jail/default.nix` to
      `--no-network --allow-host 127.0.0.1 --forward-port 11435 --publish-port 4096`
      (publish and forward on different ports is legal; same port is not; both
      must be ≥1024), refresh the option descriptions' prose accordingly,
      commit as `fix(modules):`, rebuild and re-verify. Note the trade-off:
      filtered egress closes general outbound access until `--allow-host`
      entries are added — websearch and similar tools fail closed.

---

## §i Mobile pairing (OpenCode app, tailnet-only)

- [ ] Obtain the node's HTTPS root URL from `tailscale status`
      (`https://missingno.<tailnet suffix>.ts.net`) — not from memory or
      documentation.
- [ ] Mint a one-time pairing link on missingno as the service user:
      `sudo systemd-run --quiet --wait --pipe --uid=opencode-serve \
        ai-jail --network opencode pair --url "https://missingno.<tailnet suffix>.ts.net"`
      (`ai-jail` is in the system packages on missingno and resolves via
      sudo's `secure_path`; the shared background service must exist for QR
      pairing, which the daemon's `--service` flag guarantees; ai-jail shares
      opencode's state directory — including the service socket — between
      jails by default).
      If the runner environment bites, fall back to
      `sudo -u opencode-serve` with an `XDG_RUNTIME_DIR` under a
      service-owned tmp directory. The link is single-use with a short expiry
      (about five minutes) — mint immediately before pairing.
- [ ] Install the OpenCode app verifying the publisher is
      ***Anomaly Innovations, Inc.*** — lookalikes abound.
- [ ] Scan the QR, or use **Manual** connection (URL + username `opencode` +
      the server password) — the Manual path is the sanctioned workaround for
      the iOS pairing-flow quirks (upstream issues #66533/#68912). Plain-HTTP
      server URLs are rejected in-app by ATS rules, which is why the HTTPS
      serve front exists at all.
- [ ] Functional check: drive a session from the phone against
      `halogen-qwen4-35b-a3b`; confirm streaming works and that non-denied
      permission prompts are handled per the generated config's permission base
      (Appendix A — approvals come from the config's default-allow base
      bounded by the curated deny list, not from any CLI approval flag).
- [ ] Pairings expire (upstream documents roughly a 30-day lifetime): re-pair
      after expiry, or after any §g rotation.

---

## Appendix A — Security posture summary

Read this before changing anything under `modules/opencode-serve-jail/`.

- **No `--auto` anywhere.** opencode 2.4.4 **rejects** `--auto` under `serve`
  in either argument position (`Unrecognized flag: --auto in command opencode
  serve`). Any documentation or commit message claiming an approval flag
  "auto-approves" under `serve` is wrong; the canonical argv is
  `opencode serve --service --hostname 127.0.0.1 --port 4096` (pinned by the
  hermetic wiring check in `tests/opencode-serve-jail.nix`).
- **Yolo-parity is a config property, not a flag property.** The generated
  config at `/var/lib/opencode-serve/.config/opencode/opencode.jsonc` carries a
  **default-allow permission base intersected with a 93-pattern curated shell
  deny list** (V2 `permissions` shape, last-match-wins): anything not
  explicitly denied proceeds without prompting; denied patterns surface to the
  mobile client instead of the shell, and deny rules additionally make
  unanalysable commands fail safe. The list mirrors the deny subset of
  `home-manager-modules/agent-permissions`; converge both onto a single shared
  source before editing one side alone.
- **Tailnet-only constraint chain.** Ingress is constrained by three independent
  links, all of which must hold: (1) the daemon binds loopback only
  (`hostnameBind`, eval-asserted to `127.x/::1/localhost` — widening it fails
  evaluation with the module's assertion message); (2) ai-jail's sandboxing
  backs the process with the deny-listed permission base and its own
  filesystem/netns containment; (3) `tailscale serve` fronts the port with
  funnel permanently off — no OpenTunnel, no public firewall hole, no public
  DNS front. Breaking any one link re-opens exposure; §e is the check that
  detects it.
- **Disclosed limitation — StateDirectory parent mode.** systemd's
  `StateDirectory` machinery creates the parent `/var/lib/opencode-serve` at
  its default **0755** (world-traerable: any local user can traverse into it),
  while the subdirectories the layout helper installs (`.config/opencode`,
  `workspace`) carry **0750**. Confidentiality of the sessions material
  therefore rests on those declared subdir modes **plus** the umask-derived
  mode of `/var/lib/opencode-serve/.local/share/opencode`, which opencode
  creates at runtime — a property the module neither declares nor verifies
  (check it with `stat` if your threat model depends on it), not on the 0755
  parent. Related coupling: `StateDirectory = "opencode-serve"` is a
  literal matched to `users.users.opencode-serve.home = cfg.dataDir`; an
  override of `dataDir` naming would require revisiting that pairing (the
  module comment tracks it as a known limitation).

## Appendix B — Maintenance pointers

- Retire the `meta.mainProgram` override in `hosts/missingno/default.nix` per
  §c's retirement condition.
- Close the uniformity gap: `secrets/opencode-serve/` ships no `secrets.nix`
  shim, unlike every sibling folder; remedy mechanics and alternatives are
  covered in §b — tracked as secrets hygiene.
- Journald sanitisation of the startup password line (§c) — follow-up
  registered; until it lands, journals are sensitive.
- Restic backup scope for `/var/lib/opencode-serve` — follow-up registered.
- headscale version bumps require re-validating the `headscale-preauth-setup`
  seeding unit against the new `pre_auth_keys` schema before trusting
  magikarp (see `modules/headscale/README.md`).

## Appendix C — Validation recipes

Negative-assertion gate (loopback bind), working verbatim shape for
Lix/NixOS 2.96 — run from the repo root; expect a **non-zero rc** whose stderr
quotes the module's loopback assertion text verbatim:

```console
nix eval --impure --expr '
  let
    f = builtins.getFlake "git+file:///absolute/path/to/nix-config";
  in
  (f.nixosConfigurations.missingno.extendModules {
    modules = [ (_: { services.opencode-serve-jail.hostnameBind = "0.0.0.0"; }) ];
  }).config.system.build.toplevel.drvPath
'
```

Notes for whoever hardens this into a check:

- Replace the template URI `git+file:///absolute/path/to/nix-config` with your
  checkout's flake URI.
- `extendModules` requires an **attrset**: `{ modules = [ … ] }`. Passing a
  bare list fails with "expected a set but found a list".
- `--impure` is needed **only** because the expression embeds
  `builtins.getFlake` on a filesystem path; the ordinary `.#` selector
  (e.g. `nix eval --raw .#nixosConfigurations.missingno.config.…`) needs no
  impurity flag.
- Positive control: the same evaluation without the `extendModules` override
  exits rc=0 and prints the toplevel drv path.

Hermetic wiring check (Linux-gated, stubbed packages):

```console
nix build --no-link .#checks.x86_64-linux.opencode-serve-jail
```

Full-host evaluation gate after any change:

```console
nix eval --raw .#nixosConfigurations.missingno.config.system.build.toplevel.drvPath
```

## Appendix D — Failure-signature triage

Every signature below is grounded in this document, the shipped module, or the
pinned agenix wrapper — no illustrative console output is offered. Where exact
text is release-dependent, the meaning column names the invariant to look for.

| Signature | Meaning | Action |
|---|---|---|
| `status=200/CHDIR` looping on `opencode-serve-jail.service` | Layout-helper interlock (`wants=`/`after=`) broken; data tree absent at daemon start | §c — restore the pairing, rebuild; loud by design |
| Undecryptable-secret failure at agenix activation ("could not decrypt" shape; CLI: `No identity found to decrypt …`) | Recipient roster in `common/keys.nix` misses an identity available at activation | §a — harvest host key, re-encrypt both secrets, redeploy |
| §c liveness probe returns 401 with the correct password | Password (session-auth secret) rotated; issued sessions invalid | §g — confirm rotation deliberate, complete drill, re-pair (§i) |
| `*.ts.net` names stall right after the first switch | First-boot DNS window — tailscaled not yet joined, MagicDNS unreachable | §f — wait for the §d join check before trusting tailnet names |
| `Unrecognized flag`-style parse complaint in a unit journal at start | Flag-shape drift vs the deployed tailscale/opencode versions | §d — verify on-host `--help`; correct `ExecStart` if drifted |


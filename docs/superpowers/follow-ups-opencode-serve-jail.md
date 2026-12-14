# opencode-serve-jail — follow-ups register

Self-contained register of loose threads accrued during the December 2026
design-and-implementation cycle for `services.opencode-serve-jail` (an
ai-jail-sandboxed OpenCode server on **missingno**, tailnet-only via
`tailscale serve`). Each entry states an area (with file:line anchors where
useful), a description, a status — `open`, `informational` or `contingency`,
plus the rare `resolved-with-pointer` — and an action/owner hint. Close or
demote entries as conditions change; nothing here gates the shipped
configuration. Its companion is the operator runbook at
`docs/runbooks/opencode-serve-jail-deploy.md`.

### 1. env-file-mode-leniency

- **AREA:** `hosts/missingno/default.nix:92-97` (age.secrets block); the jail
  module's `--env-from-file` hand-off.
- **STATUS:** contingency
- **DESCRIPTION:** the shipped `opencode-serve-password` secret is declared
  `mode = "0400"`, service-owned, while `ai-jail --env-from-file` help text
  asks for a "user-owned, mode 0600" file. The lenient reading is probable
  (nothing grants group/other bits, and the daemon uid owns the file), and
  runbook §c's health ladder would catch a strict refusal loudly on the
  first switch — nothing fails silently.
- **ACTION:** if a strict refusal is ever observed, bump the mode in the
  age.secrets declaration above and redeploy. Owner: whoever executes the
  first missingno switch.

### 2. discovery-shim-gap

- **AREA:** `secrets/opencode-serve/` (was missing the in-folder
  `secrets.nix` every sibling folder ships).
- **STATUS:** resolved-with-pointer
- **DESCRIPTION:** closed by landing `secrets/opencode-serve/secrets.nix`,
  byte-identical to the sibling pattern (`secrets/acme/`, `secrets/ssh/`,
  `secrets/git/`). The agenix CLI can now discover the rules in-folder. The
  flake's fold imports each folder's `default.nix` explicitly, so the shim is
  eval-neutral; note the residual deprecation-warning topic in entry 3.
- **ACTION:** none; revisit only if agenix turns its deprecation notice
  into a hard error (then migrate the naming fleet-wide).

### 3. shim-vs-rules-naming

- **AREA:** every `secrets/*/` folder; agenix wrapper auto-discovery.
- **STATUS:** informational
- **DESCRIPTION:** future secret folders face a naming choice: the house
  `secrets.nix` shim (uniform today, prints an auto-discovery deprecation
  warning) versus `agenix-rules.nix` (avoids the warning). House uniformity
  currently favours the shim.
- **ACTION:** revisit when an agenix release escalates the deprecation
  warning to an error; convert folders deliberately, not piecemeal.

### 4. numeric-gid-placeholder

- **AREA:** `modules/tailscale/default.nix:10-12`.
- **STATUS:** open
- **DESCRIPTION:** with no local headscale, the preauth secret's group
  renders as the literal string `"0"` (a numeric-gid stand-in); missingno's
  consumer comment at `hosts/missingno/default.nix` now says so honestly.
  Harmonising to a coherent name/uid vocabulary would touch a cross-host
  reviewed module.
- **ACTION:** schedule deliberately as its own change with host-wide eval
  proof; do not patch ad hoc.

### 5. mainprogram-exe-shim-retirement

- **AREA:** `hosts/missingno/default.nix:186-202`.
- **STATUS:** open
- **DESCRIPTION:** the ai-jail override stamps `meta.mainProgram =
  "ai-jail"` purely so `lib.getExe` can resolve the sandbox binary. The
  operator-facing pointer lives in the runbook (§c and Appendix B).
- **ACTION:** retire once the jail module adopts a `getExe'`-style
  resolution against its package option, or upstream ai-jail carries the
  stamp; either way, remove the host-side override in favour of the proper
  long-term home.

### 6. statedir-name-coupling

- **AREA:** `modules/opencode-serve-jail/default.nix:312-315` (daemon unit)
  and `:327-330` (layout unit); `users.users.opencode-serve.home` derives
  from `cfg.dataDir`.
- **STATUS:** open — implement-or-close decision pending
- **DESCRIPTION:** `StateDirectory = "opencode-serve"` is a literal paired
  with the dataDir default. Today it is mitigated by in-file comments plus
  the runbook Appendix A disclosure. An eval-time guard asserting the names
  match when `dataDir` is overridden was proposed during review.
- **ACTION:** decide between adding the assertion and formalising the
  documented-limitation stance; whichever way, keep runbook Appendix A
  truthful.

### 7. journal-password-sanitisation

- **AREA:** the jail module's startup path; host journald on missingno.
- **STATUS:** open
- **DESCRIPTION:** startup may log the password environment line into the
  journal. A redaction/mitigation ticket is outstanding; until it lands,
  treat missingno's journals as sensitive. Runbook §c ("Journal
  sensitivity") and §h already disclose this.
- **ACTION:** suppress or redact the env line at the wrapper/unit layer,
  then verify with a `journalctl -u opencode-serve-jail` inspection and close
  the runbook disclosure only once the module prevents recurrence.

### 8. serve-flag-syntax-drift

- **AREA:** `modules/opencode-serve-jail/default.nix:353` (the serve unit's
  ExecStart composes `tailscale serve --bg --https=<port> <bind>:<port>`);
  runbook §d carries the on-host verification.
- **STATUS:** contingency
- **DESCRIPTION:** the `tailscale serve` CLI flag syntax is volatile across
  releases; what evaluates today may not parse on a newer tailscaled.
- **ACTION:** at the first switch, verify the exact invocation against the
  deployed version on-host (runbook §d) and, on drift, correct ExecStart
  under a `fix(modules):` commit.

### 9. firstboot-dns-window

- **AREA:** runbook §f; `modules/tailscale/default.nix` global nameservers
  behaviour.
- **STATUS:** informational
- **DESCRIPTION:** on first boot the nameserver list merges
  `[127.0.0.1, 100.100.100.100]`; MagicDNS-dependent resolution stalls
  until the node registers with the tailnet. Expected — do not patch. The
  related open question, whether the shared module's global `nameservers`
  behaves additively or replaces, deserves a deliberate review, never an
  ad-hoc edit of the cross-host module.
- **ACTION:** observe during the first switch; if the stall bothers, raise
  the module review as its own change.

### 10. preauth-join-regeneration

- **AREA:** `secrets/tailscale/preauth-ai.age`; headscale control plane on
  magikarp; runbook §b.
- **STATUS:** contingency
- **DESCRIPTION:** the preauth key value was fabricated locally and may be
  rejected at join time; tailscaled's journal complaint is the detector.
- **ACTION:** on rejection, regenerate on-host per runbook §b, revoke the
  stray key in the control plane, and re-encrypt `preauth-ai.age` to the
  ai-keys group. Owner: magikarp side.

### 11. filtered-egress-pivot

- **AREA:** `modules/opencode-serve-jail/default.nix` (jailArgs assembly);
  runbook §h carries the pivot recipe.
- **STATUS:** contingency
- **DESCRIPTION:** the filtered-egress variant (`--no-network` with
  explicit `--allow-host` entries plus forward/publish ports, each ≥1024)
  is armed but unapplied; the `--network` posture stayed primary because
  the build guest's bwrap could not run (kernel/userns allowed, container
  policy blocked it).
- **ACTION:** pivot only if runbook §h's on-host loopback check fails; swap
  jailArgs, refresh the affected option descriptions, commit as
  `fix(modules):`, and expect general outbound traffic to fail closed until
  allow-list entries grow.

### 12. cgnat-open-firewall-knob

- **AREA:** runbook §e; the tailscale client wiring on missingno.
- **STATUS:** informational
- **DESCRIPTION:** `services.tailscale.openFirewall` is deliberately left
  unset — the host sits behind CGNAT and the serve front needs no inbound
  hole. §e's negative checks confirm no LAN/public exposure today.
- **ACTION:** revisit only on peer-reachability anomalies; do not pre-empt
  with firewall openings.

### 13. ditto-key-trailing-space

- **AREA:** `common/keys.nix:12` (`ditto-primary-key`).
- **STATUS:** open — cosmetic, proceed with care
- **DESCRIPTION:** the ditto primary key value carries a trailing space
  inside the quotes. Pre-existing and harmless to current consumers, but
  sloppy; note that stripping it changes the recipient string, so any agent
  data encrypted against the untrimmed value could behave differently
  depending on how agenix/openssh normalise recipients.
- **ACTION:** when next touching `common/keys.nix` for other reasons, first
  establish whether trimming is normalised somewhere in the tooling; only
  then strip, and never bundle the fix with unrelated key churn.

### 14. key-group-consolidation

- **AREA:** `secrets/tailscale/default.nix:85-106` (function groups), most
  visibly `general-keys` at :105, which lists `magikarp-keys` twice.
- **STATUS:** open — opportunistic hygiene
- **DESCRIPTION:** many groups redraw the same host key sets; consolidation
  onto shared bases would slim the file and remove the duplicate membership.
- **ACTION:** fold into the next deliberate edit of the file; prove with an
  eval gate that projections are byte-equivalent afterwards.

### 15. headscale-option-descriptions

- **AREA:** `options/modules/headscale/default.nix`.
- **STATUS:** open
- **DESCRIPTION:** several headscale options lack the description richness
  (constraints, interactions, defaults commentary) the newer
  opencode-serve-jail declarations carry.
- **ACTION:** polish when next touching headscale options; batch the doc
  pass rather than dribbling edits.

### 16. lix-guest-toolchain-notes

- **AREA:** the implementation guest's Lix 2.96 environment (evaluation
  workflows, not shipped code).
- **STATUS:** informational
- **DESCRIPTION:** recorded quirks observed there: the parser rejects commas
  as list-element/flat-binding separators outside record and parameter
  patterns; `builtins.stringMatch` is absent; multi-line `''`-strings wrap
  so phrase-greps need flattening; and git+file flake evaluations hide
  untracked files — commit new artefacts before any eval gate that must see
  them.
- **ACTION:** consult before scripting odd Nix in this guest; prefer plain
  idioms that evaluate everywhere.

### 17. statix-unused-let-flake

- **AREA:** statix 0.5.8 against the jail module.
- **STATUS:** informational
- **DESCRIPTION:** an unused-`let` warning observed once mid-implementation
  never reproduced thereafter; no offending binding exists in the current
  tree.
- **ACTION:** treat any reappearance as suspect; re-check with the upgraded
  statix before acting rather than chasing ghosts.

### 18. age-post-quantum-noise

- **AREA:** agenix/age invocations in this environment.
- **STATUS:** informational
- **DESCRIPTION:** age emits advisory stderr noise about post-quantum
  hybrid keys. Purely cosmetic; encryption/decryption outcomes are
  unaffected.
- **ACTION:** ignore unless an operation actually fails, in which case read
  the exit status, not the noise.

### 19. deploy-map-row-width

- **AREA:** the runbook's deploy-map table (rows run wide, ≤267 columns).
- **STATUS:** informational
- **DESCRIPTION:** wide table rows render acceptably in markdown viewers;
  the width is a nuisance only to editors.
- **ACTION:** restructure (column split or prose conversion) only if the
  table grows materially.

### 20. host-banner-convention

- **AREA:** runbook §§b/c/e/g/h banners.
- **STATUS:** open
- **DESCRIPTION:** the host banner lead-ins are inconsistent across
  sections (bold "on missingno:" style in places, bare headings elsewhere).
- **ACTION:** unify in a later docs pass — bold `on <host>:` lead-ins or an
  as/where column — and apply the same convention repo-wide thereafter.

### 21. runtime-subdir-mode-unverified

- **AREA:** `/var/lib/opencode-serve/.local/share/opencode` on missingno
  post-first-run; runbook Appendix A discloses it.
- **STATUS:** informational
- **DESCRIPTION:** the sessions-material directory is created at runtime by
  opencode, so its mode is umask-derived and unverified by the module. The
  0755 StateDirectory parent is world-traversable by design; confidentiality
  leans on the declared 0750 subdirs and the 0400 secret.
- **ACTION:** `stat` the directory after first start if the threat model
  depends on sessions-material confidentiality; otherwise leave alone.

### 22. commit-body-verbosity-calibration

- **AREA:** commit hygiene for this feature's history.
- **STATUS:** informational
- **DESCRIPTION:** the house norm is terse bodies; the longer
  verification-rich bodies used late in the cycle exceed it. Receipts of
  that kind belong in reports and runbooks, not in git history.
- **ACTION:** keep future bodies lean; link outward instead of embedding.

### 23. permissions-single-source

- **AREA:** `modules/opencode-serve-jail/default.nix` (the generated
  opencode config's curated deny subset) and
  `home-manager-modules/agent-permissions`.
- **STATUS:** open
- **DESCRIPTION:** the deny-list mirrored by hand in the jail module tracks
  the agent-permissions rules; the upstream permission-docs rename history
  (V1→V2 field/action shapes) makes a naive textual share fragile. Drift
  between the two surfaces would silently weaken one of them.
- **ACTION:** factor the translation into one shared `lib/` source consumed
  by both the service-user config and the per-user home-manager config.
  Owner: whoever next edits either side.

### 24. dedicated-device-tag

- **AREA:** headscale ACLs on magikarp.
- **STATUS:** open
- **DESCRIPTION:** personal devices currently reach tagged nodes through
  the broad `tag:admin` grant. A dedicated tag for personal devices would
  narrow `tag:ai` exposure to the minimum needed ports.
- **ACTION:** design alongside any future ACL review; keep the current
  reachability working until then.

### 25. tailnet-suffix-variable

- **AREA:** `lib/hostnames` (`generate-tailscale-address` helper, currently
  orphaned); per-host tailscale wiring.
- **STATUS:** open
- **DESCRIPTION:** the helper sits dead because the per-host tailnet-suffix
  variable (`self.common.tailscale.tailnet`) is never populated. Populating
  it would revive the generator and let tailscale addresses be derived
  declaratively instead of remembered.
- **ACTION:** populate the variable where hosts already configure tailscale,
  then re-point the helper's consumers.

### 26. api-info-health-probe

- **AREA:** the serve front on missingno; monitoring stack (if one grows).
- **STATUS:** open — optional
- **DESCRIPTION:** `/api/info` behind the serve front could feed a
  Prometheus/blackbox probe for liveness and certificate freshness, turning
  the runbook's manual curls into continuous checks.
- **ACTION:** defer until a monitoring exporter exists to receive it; the
  security posture does not depend on it.

### 27. restic-backup-scope

- **AREA:** `/var/lib/opencode-serve` (sessions database and config);
  restic coverage decisions.
- **STATUS:** open
- **DESCRIPTION:** the state lives outside the declared backup scope today.
  Decide whether sessions survive host rebuilds via restic, weighing the
  password-age recreation cost against restore fidelity.
- **ACTION:** fold into the next backup-scope review rather than rushing a
  partial snapshot of jail internals.

### 28. deferred-runbook-execution

- **AREA:** `docs/runbooks/opencode-serve-jail-deploy.md` §§a–i.
- **STATUS:** contingency — awaits target access
- **DESCRIPTION:** the full operator sequence (deploy, join, verify, pair,
  rotate) executes only with keyboard access to missingno and magikarp; the
  build cycle shipped code, secrets, tests and docs only. Runbook §a
  carries the recipient rekey contingency and Appendix D the failure
  triage.
- **ACTION:** execute §§a–i in order on target access; the first switch
  doubles as the verification for entries 1, 8, 9, 10 and 21.

### 29. vm-test-kvm-execution

- **AREA:** `tests/opencode-serve-jail.nix` / the flake's
  `checks.x86_64-linux.opencode-serve-jail`.
- **STATUS:** open
- **DESCRIPTION:** the hermetic wiring test builds green locally but was
  never booted there — the guest lacks `/dev/kvm`. Execution-grade
  confidence (unit sequencing under the stub packages) rides with runbook
  §c on KVM-capable hardware.
- **ACTION:** re-run the VM test where KVM exists (local `nix run` of the
  check derivation, or CI), and record any boot-only surprises as new
  entries here.

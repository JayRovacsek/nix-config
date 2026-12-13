{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.headscale;
  inherit (lib) mkOption types;

  bool-to-int = b: if b then "1" else "0";

  # Headscale 0.28+ requires every pre-auth key to be either user-owned or
  # tagged (never neither). These keys are tagged, so nodes registered with
  # them become tagged devices: their database row carries a NULL user_id
  # (tags provide ownership) and no users-table row is involved. The
  # "tagged-devices" sentinel (id 2147455555) exists purely for
  # MapResponse/API presentation and never corresponds to a real user.
  key-tags = key: if key.tags != null then key.tags else [ "tag:${key.name}" ];

  preauth-key = {
    options = with types; {
      name = mkOption {
        type = str;
        description = "Label for the key; used to derive the default tag.";
      };

      path = mkOption {
        type = path;
        description = "Path to the decrypted plaintext pre-auth key.";
      };

      tags = mkOption {
        type = nullOr (listOf str);
        default = null;
        description = "Tags applied to nodes registered with this key. Defaults to [\"tag:<name>\"].";
      };

      ephemeral = mkOption {
        type = bool;
        default = true;
      };

      reusable = mkOption {
        type = bool;
        default = true;
      };
    };
  };

  aclRule = {
    options = with types; {
      action = mkOption {
        type = enum [ "accept" ];
        default = "accept";
      };
      src = mkOption {
        type = listOf str;
      };
      proto = mkOption {
        type = nullOr (enum [
          "ah"
          "egp"
          "esp"
          "gre"
          "icmp"
          "igmp"
          "igp"
          "ip-in-ip"
          "ipv4"
          "sctp"
          "tcp"
          "udp"
        ]);
        default = null;
      };
      dst = mkOption {
        type = listOf str;
      };
    };
  };

  # Null-safe accessor for the sqlite path: with a null override the script
  # interpolation would otherwise die with an opaque coercion error before
  # assertions get a chance to report the misconfiguration politely.
  db-path =
    if cfg.settings.database.sqlite.path == null then
      "<null-sqlite-path>"
    else
      cfg.settings.database.sqlite.path;

  # Build the tags column value with SQLite's json_array() rather than
  # embedding a JSON literal. The whole statement is wrapped in double quotes
  # (so $KEY_CONTENT expands), and a literal '["tag:x"]' would carry double
  # quotes that terminate that wrapper early — the shell then strips them and
  # stores '[tag:x]', which headscale's GORM serializer:json cannot parse
  # ("invalid character 'a' in literal true"). json_array uses only single
  # quotes, so it survives the shell quoting and yields valid JSON.
  tags-sql =
    key: "json_array(" + builtins.concatStringsSep "," (map (t: "'${t}'") (key-tags key)) + ")";

  # The 'key' column no longer has a UNIQUE constraint (only 'prefix' does),
  # so INSERT OR IGNORE cannot deduplicate. Guard with WHERE NOT EXISTS to
  # keep the insert idempotent across reactivations.
  # Hardened against malformed secrets: the decrypted key and every tag are
  # validated against a conservative charset before they are interpolated
  # into SQL, so unusual characters fail loudly instead of corrupting or
  # injecting into the statement.
  insert-key =
    key:
    let
      quotedTags = builtins.concatStringsSep " " (map (t: "\"${t}\"") (key-tags key));
    in
    ''
      # Precondition: the decrypted key file must exist and be readable by
      # this unit (owner = services.headscale.user). See the unit comments
      # for why no ordering dependency on agenix is declared.
      KEY_FILE="${key.path}"
      if [ ! -r "$KEY_FILE" ]; then
        echo "headscale-preauth-setup: cannot read decrypted pre-auth key $KEY_FILE - agenix activation may not have run; rebuild the system (e.g. just switch) and retry." >&2
        exit 1
      fi

      KEY_CONTENT=$(tr -d '\r\n' < "$KEY_FILE")

      # Tailscale pre-auth keys are drawn from a safe alphanumeric/-/_
      # alphabet; reject anything else rather than interpolating it into SQL.
      if [[ ! $KEY_CONTENT =~ ^[A-Za-z0-9_-]+$ ]]; then
        echo "headscale-preauth-setup: refusing pre-auth key $KEY_FILE: unsupported characters (expected ^[A-Za-z0-9_-]+$)." >&2
        exit 1
      fi

      for TAG in ${quotedTags}; do
        if [[ ! $TAG =~ ^tag:[A-Za-z0-9._-]+$ ]]; then
          echo "headscale-preauth-setup: refusing tag $TAG: unsupported characters (expected ^tag:[A-Za-z0-9._-]+$)." >&2
          exit 1
        fi
      done

      ${pkgs.sqlite-interactive}/bin/sqlite3 -cmd ".timeout 5000" ${db-path} "INSERT INTO pre_auth_keys (key, tags, reusable, ephemeral) SELECT '$KEY_CONTENT', ${tags-sql key}, ${bool-to-int key.reusable}, ${bool-to-int key.ephemeral} WHERE NOT EXISTS (SELECT 1 FROM pre_auth_keys WHERE key = '$KEY_CONTENT');"
    '';

  # Each wait phase polls at most POLL_LIMIT times, one second apart, so a
  # headscale that fails to start surfaces as an actionable unit failure
  # instead of a perpetual spinner masking the real error. The unit sets
  # TimeoutStartSec to cover both phases with headroom.
  POLL_LIMIT = 120;

  script = ''
    wait_limit=${builtins.toString POLL_LIMIT}

    # Phase 1: wait (bounded) for the database file to be created
    tries=0
    while [ ! -f ${db-path} ]; do
      tries=$((tries + 1))
      if [ "$tries" -ge "$wait_limit" ]; then
        echo "headscale failed to initialise its database within $((wait_limit))s: ${db-path} never appeared. Check journalctl -u headscale.service for the cause." >&2
        exit 1
      fi
      echo "Waiting for database file to be created... ($tries/$wait_limit)"
      sleep 1
    done

    # Phase 2: wait (bounded) for tables to be created (simple check for the 'pre_auth_keys' table)
    tries=0
    until ${pkgs.sqlite-interactive}/bin/sqlite3 ${db-path} "SELECT count(*) FROM pre_auth_keys;" >/dev/null 2>&1; do
      tries=$((tries + 1))
      if [ "$tries" -ge "$wait_limit" ]; then
        echo "headscale failed to initialise its database schema within $((wait_limit))s: pre_auth_keys is unreadable. Check journalctl -u headscale.service for the cause." >&2
        exit 1
      fi
      echo "Waiting for tables to be initialised... ($tries/$wait_limit)"
      sleep 1
    done

    ${builtins.concatStringsSep "\n" (map insert-key cfg.preauthKeys)}
  '';

  # The universe of tags derivable from the configured pre-auth keys
  # (honouring explicit key.tags overrides); this is exactly what the
  # generated policy's tagOwners will cover.
  tag-universe = builtins.listToAttrs (
    builtins.map (tag: {
      name = tag;
      value = true;
    }) (builtins.concatLists (map key-tags cfg.preauthKeys))
  );

  # Illegal tags (charset-wise) among everything this module will seed into
  # SQL; caught here so failures happen at eval time, not mid-reactivation.
  illegal-tags = lib.filter (t: builtins.match "tag:[A-Za-z0-9._-]+" t == null) (
    builtins.attrNames tag-universe
  );

  # Every "tag:<name>" token referenced by an ACL src/dst string. Atoms may
  # carry an appended port spec (e.g. "tag:dns:53,8053"); tag names never
  # contain ":", so the capture group before the optional ":..." suffix
  # isolates the name. Anchored patterns leave CIDRs, "*:*", autogroups and
  # user tokens unmatched.
  acl-tag-tokens =
    atom:
    let
      m = builtins.match "tag:([A-Za-z0-9._-]+)(:.*)?" atom;
    in
    if m == null then [ ] else [ "tag:${builtins.elemAt m 0}" ];

  # ACL-referenced tags that no pre-auth key declares. These would be missing
  # from tagOwners and headscale would refuse to start; the config block
  # below asserts this list is empty (the invariant formerly described only
  # in prose).
  undeclared-acl-tags = lib.subtractLists (builtins.attrNames tag-universe) (
    lib.unique (
      lib.flatten (
        builtins.map (rule: builtins.concatLists (map acl-tag-tokens (rule.src ++ rule.dst))) cfg.acl.acls
      )
    )
  );

  # Loose companion to acl-tag-tokens: the canonical extractor ignores atoms
  # that merely LOOK like tag references but break the charset (e.g.
  # "tag:f@o", "tag:foo bar"). Collect every whitespace-delimited token that
  # starts with literal "tag:", plus whole atoms containing whitespace, so a
  # malformed compound cannot hide behind a well-formed prefix fragment.
  # Star/CIDR/autogroup/user atoms are ignored, exactly as today.
  suspicious-acl-tokens = lib.unique (
    lib.flatten (
      builtins.map (
        rule:
        builtins.concatLists (
          builtins.map (
            atom:
            let
              pieces = lib.splitString " " atom;
            in
            (if lib.strings.hasPrefix "tag:" atom then [ atom ] else [ ])
            ++ builtins.filter (piece: lib.strings.hasPrefix "tag:" piece) pieces
          ) (rule.src ++ rule.dst)
        )
      ) cfg.acl.acls
    )
  );

  # Suspect tokens failing the canonical charset (with the same optional
  # ":port-spec" suffix allowance as acl-tag-tokens, e.g. "tag:dns:53,8053").
  # The config block asserts this list is empty, naming each offender.
  illegal-suspect-tags = lib.filter (
    t: builtins.match "tag:[A-Za-z0-9._-]+(:.*)?" t == null
  ) suspicious-acl-tokens;

  # Pre-auth keys carrying an explicit but EMPTY tags override: headscale
  # 0.28+ requires every key to be tagged or user-owned, and seeding
  # json_array() with zero tags would produce a key that is neither.
  empty-tag-keys = builtins.filter (key: key.tags != null && key.tags == [ ]) cfg.preauthKeys;

  # Headscale 0.28+ (policy v2) rejects a policy at startup when a tag used
  # in the acls is not declared in tagOwners. Every tag here originates from
  # a pre-auth key, so declare those, each owned by the placeholder admin user.
  # Merging attrsets (//) deduplicates tags shared across keys.
  tag-owners = builtins.foldl' (
    acc: key:
    acc
    // builtins.listToAttrs (
      builtins.map (tag: {
        name = tag;
        value = [ cfg.acl.tagOwner ];
      }) (key-tags key)
    )
  ) { } cfg.preauthKeys;

in
{
  options.services.headscale = {
    preauthKeys = mkOption {
      type = with types; listOf (submodule preauth-key);
      default = [ ];
      description = "Declarative pre-auth keys inserted directly into the Headscale database.";
    };

    acl = {
      acls = mkOption {
        type = with types; listOf (submodule aclRule);
        default = [ ];
        description = "Defines the ACL rules.";
      };

      tagOwner = mkOption {
        type = types.str;
        default = "admin@";
        description = ''
          Owner recorded for every tag in the generated policy's tagOwners.
          Headscale 0.28+ (policy v2) rejects a policy at startup when a tag
          used in the acls is not declared in tagOwners. Since these keys are
          userless, a placeholder admin user is used; the v2 parser accepts a
          user token that has not registered yet (it resolves to an empty set).
        '';
      };
    };
  };

  config = lib.mkIf (cfg.preauthKeys != [ ]) {
    # Eval-time guards for the invariants this module previously documented
    # only in prose. Failing here beats a broken policy at runtime or an
    # opaque eval crash deeper in the tree.
    assertions = [
      {
        assertion = undeclared-acl-tags == [ ];
        message = "services.headscale.acl.acls reference tag(s) ${lib.concatStringsSep ", " (map builtins.toString undeclared-acl-tags)} that no pre-auth key declares. Policy v2 requires every tag used in acls to appear in tagOwners (folded from services.headscale.preauthKeys, honouring key.tags), or headscale refuses to start. Add a matching preauthKeys entry or a key.tags override.";
      }
      {
        assertion = illegal-tags == [ ];
        message = "services.headscale.preauthKeys declare tag(s) ${lib.concatStringsSep ", " (map builtins.toString illegal-tags)} with characters outside ^tag:[A-Za-z0-9._-]+$. Tags are interpolated into SQL by headscale-preauth-setup; only the conservative charset above is accepted.";
      }
      {
        assertion = cfg.settings.database.sqlite.path != null;
        message = "services.headscale.settings.database.sqlite.path must be non-null while services.headscale.preauthKeys is non-empty: headscale-preauth-setup seeds keys directly into the sqlite database.";
      }
      {
        assertion = illegal-suspect-tags == [ ];
        message = "services.headscale.acl.acls contain malformed tag reference(s) ${lib.concatStringsSep ", " (map builtins.toString illegal-suspect-tags)}. A tag reference must match ^tag:[A-Za-z0-9._-]+ with at most an optional :port-spec suffix (e.g. :53,8053 or :*); embedded whitespace or other characters make it unparsable by headscale policy v2.";
      }
      {
        assertion = empty-tag-keys == [ ];
        message = "services.headscale.preauthKeys entries with an explicit empty tags list: ${
          lib.concatStringsSep ", " (map (key: key.name) empty-tag-keys)
        }. Headscale 0.28+ requires every key to be tagged or user-owned; an empty override would seed json_array() with zero tags, producing a key that is neither. Drop the override (falls back to tag:<name>) or supply at least one tag.";
      }
    ];

    # Policy v2 (v1 support was removed upstream in 0.27): acls referencing
    # tags, plus a tagOwners entry for each tag (required since 0.28). Unknown
    # fields are rejected at load time, so the old lowercase "groups" key must
    # not be emitted.
    services.headscale.settings.policy.path = pkgs.writeText "acl.json" (
      builtins.toJSON {
        tagOwners = tag-owners;
        acls = builtins.map (rule: lib.filterAttrs (_n: v: v != null) rule) cfg.acl.acls;
      }
    );

    systemd.services.headscale-preauth-setup = {
      inherit script;

      description = "Declarative configuration of Headscale pre-auth keys";

      # Ordered against headscale.service alone: its database is what this
      # unit seeds. No dependency on agenix is declared on purpose — the
      # pinned agenix revision provides no unit named "agenix.service"
      # (decryption happens in activation scripts, or via
      # agenix-install-secrets.service when sysusers/userborn is enabled), so
      # referring to it would be a phantom ordering promise. On normal boots,
      # stage-2 activation has already decrypted the secret paths before
      # multi-user.target units start; the per-key readability precondition
      # in the script turns that assumption into a loud failure if it ever
      # does not hold.
      after = [ "headscale.service" ];
      wants = [ "headscale.service" ];
      wantedBy = [ "multi-user.target" ];

      path = with pkgs; [
        bash
        coreutils
        sqlite-interactive
      ];

      serviceConfig = {
        User = cfg.user;
        Group = cfg.group;
        Type = "oneshot";
        RemainAfterExit = true;
        StateDirectory = "headscale";
        # Covers both bounded 120s wait phases plus the inserts, with headroom.
        TimeoutStartSec = 300;
      };
    };
  };
}

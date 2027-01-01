# Canonical glue options for the Wazuh server bundle (modules/wazuh-server).
#
# Pattern notes (minimax-h3 / tdarr precedent): the SERVICE'S identity lives
# ONCE in common/config.nix services.wazuh and is consumed here as option
# defaults — no competing literals on the service path. Per-host POLICY
# (certificate material, distinguished names, enablement choices) stays with
# the consuming module/host, never in the inventory record.
#
# Namespace note: this option set is deliberately rooted at services.wazuh —
# DISTINCT from services.wazuh-server / -indexer / -dashboard / -agent,
# which are declared by the upstream wazuh-nixos modules imported alongside
# this one. Redeclaring those upstream paths here would be a
# duplicate-definition eval failure at this pin.
#
# Imported ONLY by modules/wazuh-server (it owns the server-family wiring).
# modules/wazuh-agent deliberately does NOT import this module: the agent
# needs nothing from the bundle glue — it pulls its manager address/ports
# straight from the same inventory record.
{
  config,
  lib,
  self,
  ...
}:
let
  # Canonical identity record (shared inventory): sourced from HERE, never
  # retyped per host.
  inv = self.common.config.services.wazuh;
in
{
  options.services.wazuh = {
    eventStorageDir = lib.mkOption {
      type = lib.types.str;
      default = inv.eventStorageDir;
      description = ''
        Canonical directory (on the HOST side of the guest's shared /srv/logs
        pass-through) where the Wazuh indexer parks its event store. The guest
        root filesystem is ephemeral tmpfs (decision D5), so modules/wazuh-server
        persists events by bind-mounting this directory onto the indexer's
        module-owned state path (/var/lib/wazuh-indexer). Must lie under a
        hostPath declared in the guest's inventory shares — asserted at eval by
        modules/wazuh-server.
      '';
    };

    ossecStateDir = lib.mkOption {
      type = lib.types.str;
      default = inv.ossecStateDir;
      description = ''
        Canonical HOST-side counterpart of the manager's /var/ossec state tree
        (enrolment database client.keys, queue, var/db, backups, stats). Like
        {option}`eventStorageDir`, it is bind-mounted into the ephemeral guest
        root by modules/wazuh-server; the upstream setup script's
        copy-if-absent semantics leave the mounted contents alone across
        activations, so ENROLMENTS SURVIVE REBOOT. Sibling of
        {option}`eventStorageDir` under /srv/logs by owner decision — keeping
        them apart avoids any stray directory inside OpenSearch's path.data.
        Must lie under a declared inventory share (asserted at eval).
      '';
    };

    persistEvents = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Whether the indexer's event store persists onto the shared /srv/logs
        space via a bind mount of {option}`services.wazuh.eventStorageDir`.
        False keeps the indexer on its stock StateDirectory (ephemeral — alerts
        are lost on every reboot); only flip for emergency bring-up.
      '';
    };

    persistOssecState = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Whether the manager's /var/ossec state tree persists onto the shared
        /srv/logs space via a bind mount of
        {option}`services.wazuh.ossecStateDir`. False resets enrolments,
        queues and backups on every reboot (upstream skeleton behaviour); only
        flip for emergency bring-up.
      '';
    };

    indexerDistinguishedNames = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "CN=${config.networking.hostName}-wazuh-indexer" ];
      description = ''
        Trusted certificate subject DNs for indexer cluster nodes
        (wazuh-indexer.nodeDistinguishedNames). PLACEHOLDER defaults derived
        from the guest hostname so evaluation succeeds ahead of PKI issuance;
        the deployment follow-up must replace them with the real subjects of
        the certificates that will be provisioned.
      '';
    };

    indexerAdminDistinguishedNames = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "CN=admin" ];
      description = ''
        Trusted certificate subject DNs for the securityadmin client
        (wazuh-indexer.admin.distinguishedNames). PLACEHOLDER default — same
        deployment follow-up as {option}`indexerDistinguishedNames`.
      '';
    };
  };
}

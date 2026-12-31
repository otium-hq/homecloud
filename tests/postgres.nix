# Why a home gets Postgres's setting for wger's sync one release before the sync itself: a release without it can't start
# Postgres any more once the sync has its place in the log, so undoing that update would leave the home without any app.
{ lib, ... }:
{
  name = "postgres";
  nodes.home = {
    imports = [ ../server/postgres.nix ];
    specialisation.before.configuration.services.postgresql.settings.wal_level = lib.mkForce "replica";
  };

  testScript = ''
    def sql(query: str) -> str:
        return home.succeed(f"runuser -u postgres -- psql -Atc \"{query}\"").strip()

    home.wait_for_unit("postgresql.target")

    with subtest("a service can keep its place in the log, which can't fill the drive"):
        sql("select pg_create_logical_replication_slot('sync', 'pgoutput')")
        assert sql("show max_slot_wal_keep_size") == "1GB"

    with subtest("with that place, Postgres doesn't start in a release from before the setting, and does in this one"):
        home.fail("/run/booted-system/specialisation/before/bin/switch-to-configuration test")
        home.succeed("journalctl -u postgresql.service | grep 'logical replication slot \"sync\" exists, but \"wal_level\" < \"logical\"'")
        home.succeed("/run/booted-system/bin/switch-to-configuration test")
        assert sql("select slot_name from pg_replication_slots") == "sync"
  '';
}

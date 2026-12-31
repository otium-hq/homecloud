# Postgres, which the apps share. Each app's file adds its own database and user.
{ ... }:
{
  services.postgresql = {
    enable = true;
    settings = {
      # Reason: wger's sync service keeps its place in Postgres's log, and with that place in it Postgres only starts with this
      # setting. Never take it out again: a home would have no app left (wger-sync.nix)
      wal_level = "logical";
      max_slot_wal_keep_size = "1GB"; # and a service that's off can't fill the drive with that log
    };
  };
}

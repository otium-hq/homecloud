# Postgres, which the apps share. Each app's file adds its own database and user.
{ ... }:
{
  services.postgresql = {
    enable = true;
    settings = {
      # Reason: wger's sync service keeps its place in Postgres's log, and with that place in it Postgres only starts with this
      # setting. So a home must have it one release before the service: otherwise an update that's undone ends in a release
      # whose Postgres can't start, and with it no app
      wal_level = "logical";
      max_slot_wal_keep_size = "1GB"; # and a service that's off can't fill the drive with that log
    };
  };
}

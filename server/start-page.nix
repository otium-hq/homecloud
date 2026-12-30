# The start page, at the bare domain: links to the apps that work in a browser. Static files from start-page/, which also
# holds the fonts and icons, so a visitor's browser asks nobody but the home.
{ ... }:
{
  imports = [ ./caddy.nix ];

  services.caddy.virtualHosts."{$DOMAIN}".extraConfig = ''
    handle {
      # Reason: a browser lists its languages best first. Spanish wins unless English comes before it
      @spanish {
        path /
        header_regexp Accept-Language (?i)(^|,)\s*es\b
        not header_regexp Accept-Language (?i)(^|,)\s*en\b.*,\s*es\b
      }
      header / Vary Accept-Language
      rewrite @spanish /es.html
      root ${./start-page}
      templates # fills in the home's domain
      file_server
    }
  '';
}

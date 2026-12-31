# Element's web page at element.<domain>: chat in a browser, without app.element.io. Plain files behind Caddy.
{ pkgs, ... }:
let
  # Reason: each is a service of somebody else's, or a page that goes nowhere in a home
  off = [ "feedback" "identityServer" "locationSharing" "passwordReset" "registration" "shareSocial" "voip" "widgets" ];
  settings = builtins.toJSON {
    # Caddy fills in the domain
    default_server_config."m.homeserver" = { base_url = "https://matrix.{$DOMAIN}"; server_name = "{$DOMAIN}"; };
    disable_custom_urls = true;
    disable_guests = true;
    disable_3pid_login = true;
    # Reason: there are no keys to verify with, see synapse.nix. Element still shows a card about it, which can be dismissed
    force_verification = false;
    integrations_ui_url = "";
    integrations_rest_url = "";
    element_call.disable = true;
    desktop_builds.available = false;
    mobile_guide_toast = false;
    embedded_pages.login_for_welcome = true;
    permalink_prefix = "https://element.{$DOMAIN}";
    setting_defaults = pkgs.lib.genAttrs (map (name: "UIFeature.${name}") off) (_: false);
  };
in
{
  imports = [ ./caddy.nix ./synapse.nix ];

  services.caddy.virtualHosts."element.{$DOMAIN}".extraConfig = ''
    root ${pkgs.element-web}
    encode
    header {
      X-Frame-Options SAMEORIGIN
      X-Content-Type-Options nosniff
      X-XSS-Protection "1; mode=block"
      Content-Security-Policy "frame-ancestors 'self'"
      Cache-Control no-cache
    }
    # Reason: files from Nix carry no date, so without this a browser loads all of Element again each time
    header /bundles/* Cache-Control "public, max-age=31536000, immutable"
    handle /config.json {
      header Content-Type application/json
      respond `${settings}`
    }
    handle {
      file_server
    }
  '';
}

# The agents' web search: SearXNG.
{ lib, pkgs, ... }:
{
  options.otium.searxng.settings = lib.mkOption {
    type = (pkgs.formats.yaml { }).type;
    default = { };
    description = "SearXNG's settings.yml, over its own defaults.";
  };
}

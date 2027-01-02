# For the home in a test: the search engine of search-engine.nix is the only one its SearXNG asks.
{ nodes, lib, ... }:
{
  otium.searxng.settings = {
    use_default_settings.engines.keep_only = lib.mkForce [ "made-up" ];
    engines = lib.mkForce [ {
      name = "made-up";
      engine = "json_engine";
      enable_http = true; # SearXNG takes only https otherwise
      shortcut = "mu";
      categories = "general";
      search_url = "http://${nodes.phone.networking.primaryIPAddress}:9003/search?q={query}";
      results_query = "results";
      url_query = "url";
      title_query = "title";
      content_query = "content";
    } ];
  };
}

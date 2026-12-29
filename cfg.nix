# Pinned images and ports. None are secret, and none belong to one home: those are in otium-home.json.
{
  ntfy = {
    port = 2586; # loopback; Caddy fronts it as ntfy.<domain>
    image = {
      imageName = "binwiederhier/ntfy";
      finalImageTag = "v2.38.4";
      imageDigest = "sha256:921f9adcb8687d2e72904519b572f7dafdcba51fc37984d0df5466c88ec15559";
      hash = "sha256-6MhQAf0taucAg+0FpE81G1sH7SbKDdjuDNlMlO4nBXE=";
    };
  };
  openclaw = {
    port = 18789; # loopback; Caddy fronts it as openclaw.<domain>
    image = {
      imageName = "openclaw/openclaw";
      finalImageTag = "2026.12.10";
      imageDigest = "sha256:83932ec7d86b351263a7670bc2bb15614afbbefcfde7d77dc8189e481ab73e22";
      hash = "sha256-ZGtKVhCf8ACyRdiXvT+MZoc4uQ8t2F9VaEYsvyF4xnk=";
    };
  };
  modelRouter = {
    port = 8786; # docker's own network only, for OpenClaw
    image = {
      imageName = "registry.gitlab.com/otium-hq/model-router";
      finalImageTag = "190bd527";
      imageDigest = "sha256:62b0bb0161c027c46d4c90a8afbab830430144527766d1c7af61e823f88adac9";
      hash = "sha256-K7U6iJ8hqz+cos1XNVdWlDWIzYzvDzUTOOjWRtjtjIg=";
    };
  };
  synapse = {
    port = 8008; # loopback; Caddy fronts it as matrix.<domain>
    image = {
      imageName = "ghcr.io/element-hq/synapse";
      finalImageTag = "v1.167.1";
      imageDigest = "sha256:7349ce7195d8154b9aa1ba683cbae695d94b8eae172819bd3b372b94f2eb0550";
      hash = "sha256-ouKiOpnIVsIrgdSuzOGg639h6tnnDg1oi9VQi8ACAAY=";
    };
  };
  paperless = {
    port = 8010; # loopback; Caddy fronts it as paperless.<domain>
    image = {
      imageName = "ghcr.io/paperless-ngx/paperless-ngx";
      finalImageTag = "3.6.3";
      imageDigest = "sha256:51992fd0d2b070a52c55b389025ee13d80991f05828f3c07b360e15d6a58b517";
      hash = "sha256-qxgY5I0RNgrx/xX5AjuKhPfmGcW9M8wfSEEeq/0iTWg=";
    };
  };
  radicale = {
    port = 5232; # loopback; Caddy fronts it as radicale.<domain>
    image = {
      imageName = "ghcr.io/kozea/radicale";
      finalImageTag = "3.9.3";
      imageDigest = "sha256:93f3677e53cab716562b33fa377457ffc994f684ef7df3764ec391bc51b42797";
      hash = "sha256-sW1aQQNi2r4QARz4qxqc7vpHatNixVTpBkgkp6qixqI=";
    };
  };
  signup = {
    port = 8787; # loopback; Caddy fronts it as signup.<domain>
    codePort = 8788; # the home's own network only; routers must never forward it
  };
}

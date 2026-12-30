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
    pagePort = 8789; # loopback too, for /take-control there
    image = {
      imageName = "openclaw/openclaw";
      finalImageTag = "2026.12.10-browser"; # with Chromium inside
      imageDigest = "sha256:ef5b9c7f7fd52d93f7f72718cde5e51fb20b4c13cf8f2430380c6e367b30183d";
      hash = "sha256-ZK8YYYlOVOPqJPXMhDu/TZymyAAA+/vgrWXdWkJ8fxk=";
    };
  };
  modelRouter = {
    port = 8786; # docker's own network only, for OpenClaw
    image = {
      imageName = "registry.gitlab.com/otium-hq/model-router";
      finalImageTag = "9a11a5f3";
      imageDigest = "sha256:a155afa2bd59a8ac63431eda5dbe501aa71d1599afa546eafda5a128bc6c6f05";
      hash = "sha256-nsNDaLQ+lHCXtPGYtxKAPj+TgBOEEO1kBgltJiAEKvo=";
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
  wger = {
    port = 8011; # loopback; Caddy fronts it as wger.<domain>
    image = {
      imageName = "registry.gitlab.com/otium-hq/wger";
      finalImageTag = "2.7.0-15-eb98a117";
      imageDigest = "sha256:1f37f1bf815a7a0068f031dce815cdbe6c005bade21b82c24841c6868d88d0f8";
      hash = "sha256-Un7MirO+p4EjtqKlqju3rKWTIUqz2UJEa9JGAHZ8pHU=";
    };
  };
  wgerMcp = {
    port = 8765; # docker's own network only, for OpenClaw
    image = {
      imageName = "ghcr.io/wger-project/mcp-server";
      finalImageTag = "2.7.1";
      imageDigest = "sha256:bc8622e3f7a07fe4ba27236d3e2d843f231083be673b41a562b229fdca211a63";
      hash = "sha256-YMxycY3wOgUHXEGJij+BhZhgKFCXidg506OkVqreahI=";
    };
  };
  calendarMcp = {
    port = 8766; # docker's own network only, for OpenClaw
    image = {
      imageName = "ghcr.io/langmail/caldav-mcp";
      finalImageTag = "3.1.1";
      imageDigest = "sha256:7d7f93196c8a5979d61ddad1cec3594aed55d925946c92e86760ea443f04f1f1";
      hash = "sha256-NUnH2cmPm2hXqsJvBX7PGaAcIwwxQcGx9VHfZppA/Lw=";
    };
  };
  immich = {
    port = 2283; # loopback; Caddy fronts it as immich.<domain>
    image = {
      imageName = "ghcr.io/immich-app/immich-server";
      finalImageTag = "v4.0.1";
      imageDigest = "sha256:f77527b0defb6cb2a031913d654664096258383d80888cae77c15661b9593907";
      hash = "sha256-o/qwFkRDfgdVwLwQtqvO7KvAGdpFVYT1BntzWGi3XXs=";
    };
  };
  mailMcp = {
    port = 8767; # inside OpenClaw's container only
    image = {
      imageName = "ghcr.io/wh1isper/mcp-email-server";
      finalImageTag = "1.24.0";
      imageDigest = "sha256:fca192a403f09751b60f45e3aceffe47df74fa1b86eda7f2a6e3392170ebf723";
      hash = "sha256-mi/auiF4OU0yrzaerwrZkp0DXmzJkCUrxv0yW0QTRhI=";
    };
  };
  vaultwarden = {
    port = 8012; # loopback; Caddy fronts it as vault.<domain>
    image = {
      imageName = "vaultwarden/server";
      finalImageTag = "1.38.0-alpine";
      imageDigest = "sha256:2a74f1a9c84a5c51a516e506628b0ceadc4b86d59612857a724f4a0f91aa9707";
      hash = "sha256-WwPR1cRTi8AcOCjsOyeCmSpfuM9BgIZMYwptCQeZuWw=";
    };
  };
  signup = {
    port = 8787; # loopback; Caddy fronts it as signup.<domain>
    codePort = 8788; # the home's own network only; routers must never forward it
  };
}

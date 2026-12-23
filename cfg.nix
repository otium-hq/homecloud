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
      finalImageTag = "2026.12.4";
      imageDigest = "sha256:390647b005178da03112c382fcfc93a8fac82b3f08603ba13de32b717bdb4cf9";
      hash = "sha256-cb0Tsvn07aYjz7fOblGvNF9Iv4geAiA/9imobTTFvx8=";
    };
  };
  signup.port = 8787; # loopback; Caddy fronts it as signup.<domain>
}

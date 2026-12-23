# Pinned images and ports. None are secret, and none belong to one home: those are in otium-home.json.
{
  ntfy = {
    port = 2586; # loopback; Caddy fronts it as ntfy.<domain>
    image = {
      imageName = "binwiederhier/ntfy";
      finalImageTag = "v2.38.4";
      imageDigest = "sha256:921f9adcb8687d2e72904519b572f7dafdcba51fc37984d0df5466c88ec15559";
      hash = "sha256-lixji4pbHEOOgtCxyAjcVmvoM9grEL7qUlXUEtg3FiQ=";
    };
  };
  openclaw = {
    port = 18789; # loopback; Caddy fronts it as openclaw.<domain>
    image = {
      imageName = "openclaw/openclaw";
      finalImageTag = "2026.12.4";
      imageDigest = "sha256:390647b005178da03112c382fcfc93a8fac82b3f08603ba13de32b717bdb4cf9";
      hash = "sha256-qFvp8zFIBkzmCz4v3x90v6q2xB2UyfhEx8kqIw2CJsM=";
    };
  };
}

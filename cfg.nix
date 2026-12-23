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
}

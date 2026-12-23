# The image loader loads an image once, and loads a changed one even when its version tag stayed the same.
{ pkgs, ... }:
let
  image = imageDigest: hash: import ../server/load-image.nix {
    inherit pkgs;
    image = { imageName = "busybox"; finalImageTag = "test"; inherit imageDigest hash; };
  };
  old = image "sha256:73aaf090f3d85aa34ee199857f03fa3a95c8ede2ffd4cc2cdb5b94e566b11662" "sha256-9j5Mb6WJM3WP9WWj8IVIHmh2wAi1hQj8rXU+U+fim1A=";
  new = image "sha256:5b0da975d434fb4475a57a353c505122dffbe8b066b7414a3a4391e20bc41028" "sha256-iOe4rapoPYhkX7+rudfbNxbRucfiCbQlZOeoc8wAue8=";
in
{
  name = "load-image";
  nodes.home.imports = [ ../server/docker.nix ];

  testScript = ''
    home.wait_for_unit("docker.service")
    RUN = "docker run --rm --pull never"

    with subtest("an image is loaded once"):
        assert "Loaded image" in home.succeed("${old.load}")
        assert home.succeed("${old.load}") == ""
        assert "v1.36.1" in home.succeed(f"{RUN} ${old.ref} busybox")

    with subtest("a changed image is loaded, and the old one stays for a rollback"):
        assert "Loaded image" in home.succeed("${new.load}")
        assert "v1.37.0" in home.succeed(f"{RUN} ${new.ref} busybox")
        assert "v1.36.1" in home.succeed(f"{RUN} ${old.ref} busybox")
  '';
}

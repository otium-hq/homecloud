# The routers' OpenWrt images: upstream's packages plus files/, put together by upstream's Image Builder. Generic: a home's
# own settings come from its home server (claim.nix). release changes only on purpose.
{ pkgs, imagebuilder }:
let
  release = "25.12.7";
  # Reason: our own copy of the package lists, so they change when we say so (openwrt/refresh.sh)
  cachePath = ./openwrt;
  profiles = imagebuilder.lib.profiles { inherit pkgs release cachePath; };
  # Reason: the home server signs in only to a router that says it's ours, so every image carries this page
  files = model: pkgs.runCommand "router-files" { } ''
    cp -r --no-preserve=mode ${./files} $out
    mkdir $out/www
    echo '${builtins.toJSON { name = "otium-router"; inherit model release; }}' > $out/www/otium-router.json
  '';
  build = target: model: packages: imagebuilder.lib.build (target // {
    packages = [ "luci" ] ++ packages;
    files = files model;
  });
  virtual = { inherit pkgs release cachePath; target = "x86"; variant = "64"; profile = "generic"; };
in
pkgs.lib.genAttrs [ "asus_zenwifi-bt8" "glinet_gl-mt6000" "openwrt_one" "linksys_e8450-ubi" ] (model: build (profiles.identifyProfile model) model [ ])
// {
  # For the test only: a virtual router with simulated radios, and somebody else's plain OpenWrt router
  virtual = build virtual "virtual" [ "kmod-mac80211-hwsim" "wpad-basic-mbedtls" ];
  foreign = imagebuilder.lib.build (virtual // { packages = [ "luci" ]; });
}

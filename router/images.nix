# The routers' OpenWrt images: upstream's packages plus files/, put together by upstream's Image Builder. Generic: a home's
# own settings come from its home server (claim.nix). release changes only on purpose.
{ pkgs, imagebuilder }:
let
  release = "25.12.7";
  number = 1; # one more with every image we publish: a home server only puts a higher one on its router
  # Reason: our own copy of the package lists, so they change when we say so (openwrt/refresh.sh)
  cachePath = ./openwrt;
  profiles = imagebuilder.lib.profiles { inherit pkgs release cachePath; };
  # Reason: the home server signs in only to a router that says it's ours, so every image carries this page
  files = model: build: more: pkgs.runCommand "router-files" { } ''
    cp -r --no-preserve=mode ${./files} $out
    mkdir $out/www
    echo '${builtins.toJSON { name = "otium-router"; inherit model release build; }}' > $out/www/otium-router.json
    ${more}
  '';
  image = target: files: packages: (imagebuilder.lib.build (target // { packages = [ "luci" ] ++ packages; inherit files; })).overrideAttrs {
    postConfigure = "chmod +x files/etc/init.d/*"; # Reason: the builder's copy drops it
  };
  # For the tests only: virtual routers with simulated radios
  x86 = { inherit pkgs release cachePath; target = "x86"; variant = "64"; profile = "generic"; };
  radios = [ "kmod-mac80211-hwsim" "wpad-basic-mbedtls" ];
  virtual = build: more: packages: (image x86 (files "virtual" build more) packages).overrideAttrs (old: {
    # Reason: this one carries its settings through an update in the boot partition, and the old image has to fit in there too
    postConfigure = old.postConfigure + "\nsed -i 's/^CONFIG_TARGET_KERNEL_PARTSIZE=.*/CONFIG_TARGET_KERNEL_PARTSIZE=64/' .config";
  });
in
pkgs.lib.genAttrs [ "asus_zenwifi-bt8" "glinet_gl-mt6000" "openwrt_one" ] (model: image (profiles.identifyProfile model) (files model number "") [ ])
// {
  virtual = virtual number "" radios;
  # The next image, once good and three times bad
  virtual-next = virtual (number + 1) "" radios;
  virtual-no-wifi = virtual (number + 1) "" [ ];
  virtual-silent = virtual (number + 1) "echo 'uci delete network.lan; uci commit network' > $out/etc/uci-defaults/99-silent" radios;
  virtual-restarts = virtual (number + 1) "printf '#!/bin/sh /etc/rc.common\\nSTART=99\\nstart() { (sleep 15; echo b > /proc/sysrq-trigger) & }\\n' > $out/etc/init.d/crash" radios;
  # Somebody else's plain OpenWrt router
  foreign = imagebuilder.lib.build (x86 // { packages = [ "luci" ]; });
}

# 25.12.7 package feeds for aarch64_cortex-a53
{
  sha256sums = {
    hash = "sha256-762igsFHB0nNc6QNrH+noAbJEYjsJu2DiSnraR2T2kI=";
    name = "aarch64_cortex-a53-sha256sums";
    url = "https://downloads.openwrt.org/releases/25.12.7/packages/aarch64_cortex-a53/sha256sums";
  };
  feeds."base" = {
    baseUrl = "https://downloads.openwrt.org/releases/25.12.7/packages/aarch64_cortex-a53/base/";
    sourceInfo = {
      hash = "sha256-5dnZB2pX5Zu8FxDngQZHgDAcu5NQDsYWraTCfV/jy8s=";
      name = "aarch64_cortex-a53-base-packages.adb";
      url = "https://downloads.openwrt.org/releases/25.12.7/packages/aarch64_cortex-a53/base/packages.adb";
    };
    packages =
      let
        p = ./aarch64_cortex-a53/base.nix;
      in
      if builtins.pathExists p then import p else null;
  };
  feeds."luci" = {
    baseUrl = "https://downloads.openwrt.org/releases/25.12.7/packages/aarch64_cortex-a53/luci/";
    sourceInfo = {
      hash = "sha256-QCIu0fNhv5jqwvc77H4dyeVbz1OvLQfj7QrbyT5/hfY=";
      name = "aarch64_cortex-a53-luci-packages.adb";
      url = "https://downloads.openwrt.org/releases/25.12.7/packages/aarch64_cortex-a53/luci/packages.adb";
    };
    packages =
      let
        p = ./aarch64_cortex-a53/luci.nix;
      in
      if builtins.pathExists p then import p else null;
  };
  feeds."packages" = {
    baseUrl = "https://downloads.openwrt.org/releases/25.12.7/packages/aarch64_cortex-a53/packages/";
    sourceInfo = {
      hash = "sha256-6Rkd4j92sS8HG02HDkMK7Lzfo/WSmhaOCVe2e+Ki61w=";
      name = "aarch64_cortex-a53-packages-packages.adb";
      url = "https://downloads.openwrt.org/releases/25.12.7/packages/aarch64_cortex-a53/packages/packages.adb";
    };
    packages =
      let
        p = ./aarch64_cortex-a53/packages.nix;
      in
      if builtins.pathExists p then import p else null;
  };
  feeds."routing" = {
    baseUrl = "https://downloads.openwrt.org/releases/25.12.7/packages/aarch64_cortex-a53/routing/";
    sourceInfo = {
      hash = "sha256-p4+16x6rn1R5xqX3mkpzfO6nk4XwecGVbVdKdcBTv/E=";
      name = "aarch64_cortex-a53-routing-packages.adb";
      url = "https://downloads.openwrt.org/releases/25.12.7/packages/aarch64_cortex-a53/routing/packages.adb";
    };
    packages =
      let
        p = ./aarch64_cortex-a53/routing.nix;
      in
      if builtins.pathExists p then import p else null;
  };
  feeds."telephony" = {
    baseUrl = "https://downloads.openwrt.org/releases/25.12.7/packages/aarch64_cortex-a53/telephony/";
    sourceInfo = {
      hash = "sha256-P68ud2g9s4SxlNpiPqZVETyCxyIhgtAUPzVb1gIrh5Q=";
      name = "aarch64_cortex-a53-telephony-packages.adb";
      url = "https://downloads.openwrt.org/releases/25.12.7/packages/aarch64_cortex-a53/telephony/packages.adb";
    };
    packages =
      let
        p = ./aarch64_cortex-a53/telephony.nix;
      in
      if builtins.pathExists p then import p else null;
  };
}

# 25.12.7 package feeds for x86_64
{
  sha256sums = {
    hash = "sha256-JLwLPMbxsR9PRNHhIqflsued3elAJkW72dsY/MdPPyY=";
    name = "x86_64-sha256sums";
    url = "https://downloads.openwrt.org/releases/25.12.7/packages/x86_64/sha256sums";
  };
  feeds."base" = {
    baseUrl = "https://downloads.openwrt.org/releases/25.12.7/packages/x86_64/base/";
    sourceInfo = {
      hash = "sha256-07L9jIK/akk0Mgh2X66nW4ZC+NiGD1iOHDyaFkNAIKk=";
      name = "x86_64-base-packages.adb";
      url = "https://downloads.openwrt.org/releases/25.12.7/packages/x86_64/base/packages.adb";
    };
    packages =
      let
        p = ./x86_64/base.nix;
      in
      if builtins.pathExists p then import p else null;
  };
  feeds."luci" = {
    baseUrl = "https://downloads.openwrt.org/releases/25.12.7/packages/x86_64/luci/";
    sourceInfo = {
      hash = "sha256-8vjso1ZFsZcR3wFhT9dfLuDTY1Xe9itYLDH6JllXlNc=";
      name = "x86_64-luci-packages.adb";
      url = "https://downloads.openwrt.org/releases/25.12.7/packages/x86_64/luci/packages.adb";
    };
    packages =
      let
        p = ./x86_64/luci.nix;
      in
      if builtins.pathExists p then import p else null;
  };
  feeds."packages" = {
    baseUrl = "https://downloads.openwrt.org/releases/25.12.7/packages/x86_64/packages/";
    sourceInfo = {
      hash = "sha256-ZNiM8kPHtKj3NaAFcBRD1uFhrk6+xtAT9S++nWtMO1Q=";
      name = "x86_64-packages-packages.adb";
      url = "https://downloads.openwrt.org/releases/25.12.7/packages/x86_64/packages/packages.adb";
    };
    packages =
      let
        p = ./x86_64/packages.nix;
      in
      if builtins.pathExists p then import p else null;
  };
  feeds."routing" = {
    baseUrl = "https://downloads.openwrt.org/releases/25.12.7/packages/x86_64/routing/";
    sourceInfo = {
      hash = "sha256-VerXCOxmUg8JSIL19SfzXsCjgVKZUvh0BqWS3ELQ1DA=";
      name = "x86_64-routing-packages.adb";
      url = "https://downloads.openwrt.org/releases/25.12.7/packages/x86_64/routing/packages.adb";
    };
    packages =
      let
        p = ./x86_64/routing.nix;
      in
      if builtins.pathExists p then import p else null;
  };
  feeds."telephony" = {
    baseUrl = "https://downloads.openwrt.org/releases/25.12.7/packages/x86_64/telephony/";
    sourceInfo = {
      hash = "sha256-dBdCJGUzWgDFvUMxUJpiL5Ee4RN+lOztpkbdLj27aG8=";
      name = "x86_64-telephony-packages.adb";
      url = "https://downloads.openwrt.org/releases/25.12.7/packages/x86_64/telephony/packages.adb";
    };
    packages =
      let
        p = ./x86_64/telephony.nix;
      in
      if builtins.pathExists p then import p else null;
  };
}

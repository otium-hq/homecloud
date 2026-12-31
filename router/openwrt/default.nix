# The package lists we build from, in nix-openwrt-imagebuilder's own layout. refresh.sh updates their checksums
{
  targets.mediatek.filogic = import ./targets/mediatek/filogic;
  targets.mediatek.mt7622 = import ./targets/mediatek/mt7622;
  targets.x86."64" = import ./targets/x86/64;
}

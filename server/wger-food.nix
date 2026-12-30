# The basic foods wger knows from the first day, like apples, rice and chicken: the US Department of Agriculture's "SR Legacy"
# list, its last edition, April 2018, in the public domain. A packaged food comes by its barcode, one at a time, from Open Food Facts.
# wger searches one language at a time, so the everyday foods are in it a second time under their Spanish name, with the same
# values. foods-es.tsv has them: the list's number, the Spanish name, the English one.
{ pkgs, ... }:
let
  list = "FoodData_Central_sr_legacy_food_json_2018-04.zip";
  foods = pkgs.fetchurl {
    url = "https://fdc.nal.usda.gov/fdc-datasets/${list}";
    hash = "sha256-D+iuSGosjrQsuWQT8FjetRhjpGyPuO60sftFAG3TOO8=";
  };
  spanish = ./foods-es.tsv;
in
{
  imports = [ ./wger.nix ];

  virtualisation.oci-containers.containers.wger.volumes = [ "${foods}:/foods/${list}:ro" "${spanish}:/foods/es.tsv:ro" ];
  systemd.services.wger-foods = {
    wantedBy = [ "multi-user.target" ];
    requires = [ "docker-wger.service" ];
    after = [ "docker-wger.service" ];
    path = [ pkgs.docker ];
    # Reason: the list's name is kept next to wger's pictures, so a home reads each list once. Reading it again does no harm:
    # the importer looks every food up by its number. It leaves a food out on an error and still says it worked, hence the count
    script = ''
      done=/var/lib/wger/foods
      if [[ ! -e $done || $(< $done) != "${list}" ]]; then
        docker exec wger sh -c '
          set -e
          mkdir -p /tmp/foods
          ln -sf /foods/${list} /tmp/foods/
          python3 manage.py import-usda-products --dataset ${list} --folder /tmp/foods > /tmp/foods.log
          rm -r /tmp/foods'
        docker exec wger tail -n 2 /tmp/foods.log
        docker exec wger python3 manage.py shell -v 0 -c "from wger.nutrition.models import Ingredient
      assert Ingredient.objects.filter(source_name='USDA').count() > 7000"
        echo "${list}" > $done
      fi
      if [[ ! -e $done-es || $(< $done-es) != "${spanish}" ]]; then
        docker exec wger python3 manage.py shell -v 0 -c "$(< ${./foods-es.py})"
        echo "${spanish}" > $done-es
      fi
    '';
    serviceConfig = { Type = "oneshot"; Restart = "on-failure"; RestartSec = 30; };
  };
}

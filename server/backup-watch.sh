# Tells the owner once when backups stop, once when they work again, and once if there were never any. Also once when the
# drive is nearly full, and when the originals of their photos can go. The server says it itself, in chat, so it works when
# no agent does. Runs every hour.
dir=/var/lib/otium-backup
login=$(jq -r .owner_login /var/lib/otium/home.json)
now=$(date +%s)
day=86400

tell() { # an id, which Synapse sends only once if we ask again right away; the text in English and in Spanish
  otium-matrix-account notice "$login" "$@"
}
age() { echo $((now - $(stat -c %Y "$1"))); }

# First, because a home without a backup stops below
free=$(($(df --output=avail -B 1G /var/lib | tail -n 1)))
if [[ $free -lt 20 && ! -e $dir/full-told ]]; then
  tell "full-$now" "Your home's drive is almost full: $free GB is left. When it's full, your chats, documents, photos and calendar stop working. To make room, delete videos and photos you don't need in Immich or documents in Paperless, then empty the trash there." \
    "El disco de tu casa está casi lleno: quedan $free GB. Cuando se llene, tus chats, documentos, fotos y calendario dejarán de funcionar. Para liberar espacio, elimina los vídeos y fotos que no necesites en Immich o los documentos en Paperless, y vacía después la papelera."
  touch $dir/full-told
elif [[ $free -ge 30 ]]; then # Reason: well above 20, or a drive that hovers there would warn again and again
  rm -f $dir/full-told
fi

if [[ ! -e $dir/sheet ]]; then
  if [[ ! -e $dir/reminded && $(age /var/lib/otium/home.json) -gt $((7 * day)) ]]; then
    tell no-backup "Your home has no backup. If its drive dies, your photos, documents, chats and calendar are gone. Ask Mercury to set one up. I won't remind you again." \
      "Tu casa no tiene copia de seguridad. Si su disco falla, perderás tus fotos, documentos, chats y calendario. Pídele a Mercury que configure una. No te lo volveré a recordar."
    touch $dir/reminded
  fi
  exit
fi

# A drive that travels is away for weeks; a storage service never is
limit=3 reason="it never ran"
if grep -q "^RESTIC_REPOSITORY=/run/otium-drive" $dir/sheet; then limit=30 reason="its drive wasn't plugged in"; fi
if [[ -e $dir/problem ]]; then reason=$(cat $dir/problem); fi
good=$dir/last-good
[[ -e $good ]] || good=$dir/sheet # never worked yet, so count from its setup

if [[ $(age $good) -gt $((limit * day)) ]]; then
  if [[ ! -e $dir/warned ]]; then
    tell "stopped-$(stat -c %Y $good)" "Your home hasn't been backed up since $(date -r $good '+%A, %B %-d'). Reason: $reason. I'll tell you when it works again." \
      "Tu casa no se ha podido copiar desde el $(spanish_day $good). Motivo: $(in_spanish "$reason"). Te avisaré cuando vuelva a funcionar."
    touch $dir/warned
  fi
elif [[ -e $dir/warned ]]; then
  tell "again-$(stat -c %Y $dir/warned)" "Your home is being backed up again." "Las copias de seguridad de tu casa vuelven a funcionar."
  rm $dir/warned
fi

# The photos have a backup of their own (photo-backup.sh), and a first one can take days. photos-behind: some may be missing there
behind=$dir/photos-behind
if [[ ! -e $behind && -e $dir/photos-told ]]; then
  tell "photos-in-$(stat -c %Y $dir/photos-told)" "All the photos in Immich are in your backup now." "Todas las fotos de Immich están ya en tu copia de seguridad."
  rm -f "${dir:?}"/photos-{told,warned}
elif [[ -e $behind && ! -e $dir/photos-told && ! -e $dir/photos-problem && $(age $behind) -gt 3600 ]]; then
  tell "photos-$(stat -c %Y $behind)" "The photos in Immich are being copied to your backup. With many photos this can take days. Keep the originals until I tell you that all of them are there." \
    "Las fotos de Immich se están copiando a tu copia de seguridad. Si son muchas, puede tardar días. Guarda los originales hasta que te avise de que están todas."
  touch $dir/photos-told
fi
last=$behind
if [[ -e $dir/photos-most ]]; then last=$dir/photos-most; fi # when the upload last got further
if [[ -e $behind && ! -e $dir/photos-warned && ! -e $dir/warned && $(age $last) -gt $((limit * day)) ]]; then
  reason=$(cat $dir/photos-problem 2> /dev/null || echo "it doesn't get any further")
  tell "photos-stopped-$(stat -c %Y $last)" "Your newest photos haven't been backed up since $(date -r $last '+%A, %B %-d'). Reason: $reason. The rest of your home is fine. I'll tell you when they're all there." \
    "Tus fotos más nuevas no se han podido copiar desde el $(spanish_day $last). Motivo: $(in_spanish "$reason"). El resto de tu casa está bien. Te avisaré cuando estén todas."
  touch $dir/photos-{warned,told}
fi

# Photos on their way back to a new server (restore-photos.sh). Immich is off until then, and so are updates
coming=$dir/photos-coming
if [[ -e $coming ]]; then
  # Reason: a try that fails starts over every 30 seconds, so only what's here says whether it gets any further
  here=$(du -s /var/lib/otium-restore-photos 2> /dev/null | cut -f 1) || true
  most=$(cat $dir/photos-most 2> /dev/null) || true
  if ((${here:-0} > ${most:-0})); then
    echo "$here" > $dir/photos-most
    rm -f "${dir:?}"/photos-{problem,warned}
  fi
  if [[ ! -e $dir/coming-told ]] && [[ -e $dir/drive-busy || $(age $coming) -gt 3600 ]]; then
    then="I'll tell you." luego="Te avisaré."
    if [[ -e $dir/drive-busy ]]; then then="Leave the drive plugged in until I tell you." luego="Deja el disco conectado hasta que te avise."; fi
    tell "coming-$(stat -c %Y $coming)" "Your home is back. Your photos are still on their way, and Immich opens when they're all here. $then" \
      "Tu casa ha vuelto. Tus fotos todavía están en camino, e Immich se abre cuando estén todas. $luego"
    touch $dir/coming-told
  fi
  last=$coming
  if [[ -e $dir/photos-most ]]; then last=$dir/photos-most; fi
  if [[ ! -e $dir/photos-warned && $(age $last) -gt $day ]]; then
    reason=$(cat $dir/photos-problem 2> /dev/null || echo "it doesn't get any further")
    also="" ademas=""
    if [[ -e $dir/drive-busy ]]; then also=", and nothing new is backed up" ademas=" y no se copia nada nuevo"; fi
    tell "coming-stopped-$(stat -c %Y $last)" "Your photos can't come back from your backup. Reason: $reason. Until they do, Immich stays closed, your home doesn't update itself$also. I keep trying. If that backup can't be saved, ask Mercury to open Immich without it." \
      "Tus fotos no se pueden recuperar de tu copia de seguridad. Motivo: $(in_spanish "$reason"). Mientras tanto, Immich sigue cerrado, tu casa no se actualiza$ademas. Lo sigo intentando. Si esa copia no tiene arreglo, pídele a Mercury que abra Immich sin ella."
    touch $dir/photos-warned
  fi
elif [[ -e $dir/photos-back ]]; then
  # Reason: Immich's app (4.0.1) only asks for a sign-in after it was closed completely, and sends nothing until it's opened
  # once more after that
  id=back-$(stat -c %Y $dir/photos-back)
  if [[ $(cat $dir/photos-back) == all ]]; then
    tell "$id" "Your photos are back. So that your phone sends what the backup didn't have yet, close Immich on it completely and open it again. If it asks you to sign in, use your home's password, leave it, and open it once more. Check that its backup is on." \
      "Tus fotos han vuelto. Para que tu teléfono envíe lo que faltaba en la copia de seguridad, cierra Immich del todo y vuelve a abrirlo. Si te pide que inicies sesión, usa la contraseña de tu casa, sal y ábrelo otra vez. Comprueba que su copia está activada."
  elif [[ $(cat $dir/photos-back) == left ]]; then
    tell "$id" "Immich is open again. The photos in your old backup stay there untouched, and your phone sends again what it still has: close Immich on it completely, open it, sign in with your home's password, leave it, and open it once more. Check that its backup is on. Your photos aren't backed up until you pick a new place. Ask Mercury to set one up." \
      "Immich vuelve a estar abierto. Las fotos de tu copia antigua se quedan ahí intactas, y tu teléfono vuelve a enviar las que todavía tiene: cierra Immich del todo, ábrelo, inicia sesión con la contraseña de tu casa, sal y ábrelo otra vez. Comprueba que su copia está activada. Tus fotos no tendrán copia de seguridad hasta que elijas otro sitio. Pídele a Mercury que configure una."
  else
    tell "$id" "Your home is back, but its backup had no photos yet. Your phone sends them again: close Immich on it completely, open it, sign in with your home's password, leave it, and open it once more. Check that its backup is on." \
      "Tu casa ha vuelto, pero su copia de seguridad todavía no tenía fotos. Tu teléfono las vuelve a enviar: cierra Immich del todo, ábrelo, inicia sesión con la contraseña de tu casa, sal y ábrelo otra vez. Comprueba que su copia está activada."
  fi
  rm -f "${dir:?}"/{photos-back,coming-told,photos-warned}
fi

if [[ -e $dir/lost ]]; then # files that didn't come back in a restore (restore.sh)
  files=$(sort -u $dir/lost | head -n 10 | sed 's|^/var/lib/||' | paste -sd ' ')
  more=$(($(sort -u $dir/lost | wc -l) - 10)) and='' y=''
  if [[ $more -gt 0 ]]; then and=" and $more more" y=" y $more más"; fi
  tell "lost-$(stat -c %Y $dir/lost)" "Your home is back, but its backup was damaged and these files are missing: $files$and." \
    "Tu casa ha vuelto, pero su copia de seguridad estaba dañada y faltan estos archivos: $files$y."
  rm $dir/lost
fi

if [[ -e $dir/damaged && ! -e $dir/damage-told ]]; then
  tell "damaged-$(stat -c %Y $dir/damaged)" "Part of your home's backup is damaged and may not come back in a restore. Ask Mercury to set up a backup somewhere new." \
    "Una parte de la copia de seguridad de tu casa está dañada y puede que no se recupere al restaurarla. Pídele a Mercury que configure una copia en otro sitio."
  touch $dir/damage-told
fi

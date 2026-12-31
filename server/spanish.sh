# The reasons and app names our scripts put into a message, in Spanish. What another program says itself stays as it is.
spanish_day() { # a file, for the day it was last changed. Reason: 3/1 is another day in the US than in Spain
  local months=(enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre)
  echo "$(date -r "$1" +%-d) de ${months[$(date -r "$1" +%-m) - 1]}"
}

in_spanish() { # a reason, an answer of otium-backup without its "yes:" or "no:", or a list of apps
  case $1 in
    *". Photos: "*) echo "$(in_spanish "${1%%. Photos: *}"). Fotos: $(in_spanish "${1#*. Photos: }")" ;;
    "still coming back, but "*) echo "todavía se están recuperando, pero $(in_spanish "${1#*, but }")" ;;
    "still coming back") echo "todavía se están recuperando" ;;
    *"% copied so far"*) echo "${1%%%*} % copiado; guarda los originales hasta que estén todas" ;;
    "all backed up "*) echo "todas copiadas: ${1#all backed up }" ;;
    *". Last backed up: never") echo "$(in_spanish "${1%. Last backed up: never}"). Última copia: nunca" ;;
    *". Last backed up: "*) echo "$(in_spanish "${1%. Last backed up: *}"). Última copia: ${1##*. Last backed up: }" ;;
    "last backed up "*) echo "última copia: ${1#last backed up }" ;;
    "nothing is backed up yet") echo "todavía no hay ninguna copia" ;;
    "no backup is set up") echo "no hay ninguna copia configurada" ;;
    "no backup is set up. If"*) echo "no hay ninguna copia configurada. Si este disco falla, se pierde todo." ;;
    "it can write there and read it back. The first"*) echo "puede escribir ahí y volver a leerlo. La primera copia está en marcha." ;;
    "it needs a key id and a secret, a line each") echo "necesita un ID de clave y una clave secreta, cada uno en su línea" ;;
    "that isn't an address of a storage service") echo "esa no es la dirección de un servicio de almacenamiento" ;;
    "that isn't a public address of a storage service") echo "esa no es la dirección pública de un servicio de almacenamiento" ;;
    "that isn't a bucket's name") echo "ese no es el nombre de un bucket" ;;
    "no agent has suggested a place in the last day") echo "ningún asistente ha propuesto un sitio en el último día" ;;
    "nothing changed") echo "no ha cambiado nada" ;;
    "proposed. The owner has a day to agree.") echo "propuesto. El dueño tiene un día para aceptarlo." ;;
    "more than one drive is plugged in") echo "hay más de un disco conectado" ;;
    "no backup drive is plugged in, or"*) echo "no hay ningún disco de copias conectado, o este servidor no puede leerlo" ;;
    "first press the power button on the server") echo "pulsa primero el botón de encendido del servidor" ;;
    *" has a character it can't have") echo "${1%% *} tiene un carácter que no puede tener" ;;
    "the sheet needs RESTIC_REPOSITORY and RESTIC_PASSWORD") echo "a la hoja le falta RESTIC_REPOSITORY o RESTIC_PASSWORD" ;;
    "this server already has a home") echo "este servidor ya tiene una casa" ;;
    "the backup is from a newer release"*) echo "la copia es de una versión más nueva que la de este servidor; actualiza primero el servidor" ;;
    "the home is coming back; it stopped"*) echo "tu casa se está recuperando; se interrumpió a medias y lo vuelve a intentar sola. Motivo: $(in_spanish "${1#*. Reason: }")" ;;
    "it's being set up right now") echo "se está configurando ahora mismo" ;;
    "the home is coming back. This"*) echo "tu casa se está recuperando. Puede tardar horas." ;;
    "the home is coming back; otium-backup"*) echo "tu casa se está recuperando. Puede tardar horas." ;;
    "your home is back. Its apps are starting.") echo "tu casa ha vuelto. Sus aplicaciones están arrancando." ;;
    "the photos from before are still there"*) echo "las fotos de antes siguen ahí, así que las tuyas necesitan otro sitio" ;;
    "it doesn't get any further") echo "no avanza" ;;
    "it never ran") echo "la copia no se ha ejecutado" ;;
    "its drive wasn't plugged in") echo "su disco no estaba conectado" ;;
    "its drive was unplugged halfway") echo "su disco se desconectó a medias" ;;
    "the storage service refused the key") echo "el servicio de almacenamiento rechazó la clave" ;;
    "the storage service has no bucket with that name") echo "el servicio de almacenamiento no tiene ningún bucket con ese nombre" ;;
    "the backup's storage is full") echo "el almacenamiento de la copia está lleno" ;;
    "part of the backup is damaged") echo "una parte de la copia está dañada" ;;
    "this home lives on another server now"*) echo "esta casa funciona ahora en otro servidor, así que este ya no hace copias; apágalo" ;;
    "a backup is running there"*) echo "ya hay una copia en marcha" ;;
    "the password doesn't open that backup") echo "la contraseña no abre esa copia" ;;
    "the storage service doesn't answer") echo "el servicio de almacenamiento no responde" ;;
    "there's no backup there") echo "ahí no hay ninguna copia" ;;
    "it couldn't copy: "*) echo "no pudo copiar: $(in_spanish "${1#*: }")" ;;
    "the new release couldn't be downloaded") echo "no se pudo descargar la versión nueva" ;;
    "its apps couldn't be checked") echo "no se pudieron comprobar sus aplicaciones" ;;
    "less than 20 GB is free on its drive") echo "quedan menos de 20 GB libres en su disco" ;;
    "the new release couldn't be prepared") echo "no se pudo preparar la versión nueva" ;;
    "restic says: "*) echo "$1" ;;
    *)
      sed -e "s/Mercury's browser/el navegador de Mercury/" -e 's/notifications/notificaciones/; s/documents/documentos/; s/calendar/calendario/; s/health/salud/; s/photos/fotos/; s/vault/caja fuerte/; s/agents/asistentes/' \
        -e 's/sign-up/alta de teléfonos/; s/everything (it stopped halfway)/todo (se interrumpió a medias)/; s/passwords (they kept changing)/contraseñas (cambiaban sin parar)/' <<< "$1"
      ;;
  esac
}

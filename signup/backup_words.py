"""What the backup pages say (backup_page.py), in English and in Spanish. The server's own answers get theirs in server/spanish.sh."""

from typing import NamedTuple


class Words(NamedTuple):
    """Every page, in one language."""

    head: str
    setup: str
    now: str
    proposed: str
    sheet: str
    restore: str
    restoring: str
    usb_drive: str


ENGLISH = Words(
    head="""<!doctype html><html lang="en"><meta name="viewport" content="width=device-width"><title>Backup</title>
<style>label{display:block;margin:.5em 0}input,textarea{width:100%;max-width:30em}code{word-break:break-word}
@media print{.screen{display:none}}</style>""",
    setup="""<h1>Backup</h1><p><strong>{message}</strong></p>
<p>Your home is copied every hour, encrypted before it leaves this server.</p>
{plan}
<h2>To a storage service</h2>
<p>Make a key there that can open this one bucket and nothing else.</p>
<form method="post" action="/backup/use">{token}
<label>Address <input name="endpoint" value="{endpoint}" placeholder="s3.example.com" required></label>
<label>Bucket <input name="bucket" value="{bucket}" required></label>
<label>Key ID <input name="key_id" value="{key_id}" autocomplete="off" required></label>
<label>Secret key <input name="secret" value="{secret}" autocomplete="off" required></label>
<button>Back up here</button></form>
<h2>To a USB drive</h2>
<p>Plug it in first. What's on it stays.</p>
<form method="post" action="/backup/use-drive">{token}<button>Back up to this drive</button></form>
<h2>Recovery sheet</h2>
<p>It brings your home back if this server dies.</p>
<form method="post" action="/backup/sheet">{token}<button>Show it</button></form>""",
    now="""<p>Now it goes to <code>{}</code>. If you choose another place, a new backup starts there, and the old one stays where
it is.</p>""",
    proposed="""<p>One of your agents suggests <code>https://{}/{}</code>. Is that your own account? Then fill in its key.</p>""",
    sheet="""<h1>Recovery sheet</h1><p class="screen"><strong>{message}</strong></p>
<p>Print this and keep it somewhere else than your home. Anyone who has it can read your backup.</p>
<p>Lost this sheet? Print it again from your home server while it still works. If the server and the sheet are both gone,
nobody can open the backup, not even us.</p>
{qr}<p translate="no">{lines}</p>
<p>To bring your home back: plug in a new server, press its power button, and open http://otium.local:8788. Type the text
above, or scan the picture and paste what it says. Spaces don't matter.</p>
<button class="screen" onclick="print()">Print</button>""",
    restore="""<h1>Bring a home back</h1><p><strong>{message}</strong></p>
<p>This server has no home yet. Scan the picture on your recovery sheet and paste what it says, or type the text.
If your backup is on a USB drive, plug it in first.</p>
<p>Keep your old server switched off from now on.</p>
<form method="post" action="/backup/restore">{token}
<textarea name="sheet" rows="8" required>{sheet}</textarea><button>Bring it back</button></form>""",
    restoring="""<meta http-equiv="refresh" content="10;url=/backup"><h1>Bring a home back</h1><p><strong>{message}</strong></p>""",
    usb_drive="a USB drive",
)

SPANISH = Words(
    head="""<!doctype html><html lang="es"><meta name="viewport" content="width=device-width"><title>Copia de seguridad</title>
<style>label{display:block;margin:.5em 0}input,textarea{width:100%;max-width:30em}code{word-break:break-word}
@media print{.screen{display:none}}</style>""",
    setup="""<h1>Copia de seguridad</h1><p><strong>{message}</strong></p>
<p>Tu casa se copia cada hora, cifrada antes de salir de este servidor.</p>
{plan}
<h2>En un servicio de almacenamiento</h2>
<p>Crea allí una clave que solo pueda abrir este bucket y nada más.</p>
<form method="post" action="/backup/use">{token}
<label>Dirección <input name="endpoint" value="{endpoint}" placeholder="s3.example.com" required></label>
<label>Bucket <input name="bucket" value="{bucket}" required></label>
<label>ID de clave <input name="key_id" value="{key_id}" autocomplete="off" required></label>
<label>Clave secreta <input name="secret" value="{secret}" autocomplete="off" required></label>
<button>Hacer la copia aquí</button></form>
<h2>En un disco USB</h2>
<p>Conéctalo primero. Lo que ya tiene no se borra.</p>
<form method="post" action="/backup/use-drive">{token}<button>Hacer la copia en este disco</button></form>
<h2>Hoja de recuperación</h2>
<p>Sirve para recuperar tu casa si este servidor deja de funcionar.</p>
<form method="post" action="/backup/sheet">{token}<button>Mostrarla</button></form>""",
    now="""<p>Ahora se guarda en <code>{}</code>. Si eliges otro sitio, allí empieza una copia nueva y la anterior se queda donde está.</p>""",
    proposed="""<p>Uno de tus asistentes propone <code>https://{}/{}</code>. ¿Es una cuenta tuya? Entonces escribe su clave.</p>""",
    sheet="""<h1>Hoja de recuperación</h1><p class="screen"><strong>{message}</strong></p>
<p>Imprime esta hoja y guárdala fuera de casa. Quien la tenga puede leer tu copia de seguridad.</p>
<p>¿Has perdido la hoja? Imprímela otra vez desde el servidor de tu casa mientras funcione. Si pierdes el servidor y la hoja,
nadie podrá abrir la copia, ni siquiera nosotros.</p>
{qr}<p translate="no">{lines}</p>
<p>Para recuperar tu casa: conecta un servidor nuevo, pulsa su botón de encendido y abre http://otium.local:8788. Escribe el
texto de arriba, o escanea la imagen y pega el texto que aparece. Los espacios no importan.</p>
<button class="screen" onclick="print()">Imprimir</button>""",
    restore="""<h1>Recuperar una casa</h1><p><strong>{message}</strong></p>
<p>Este servidor todavía no tiene una casa. Escanea la imagen de tu hoja de recuperación y pega el texto que aparece, o escribe el texto.
Si tu copia está en un disco USB, conéctalo primero.</p>
<p>A partir de ahora, deja apagado el servidor anterior.</p>
<form method="post" action="/backup/restore">{token}
<textarea name="sheet" rows="8" required>{sheet}</textarea><button>Recuperarla</button></form>""",
    restoring="""<meta http-equiv="refresh" content="10;url=/backup"><h1>Recuperar una casa</h1><p><strong>{message}</strong></p>""",
    usb_drive="un disco USB",
)

"""What the backup pages say (backup_page.py), in English and in Spanish. The server's own answers get theirs in server/spanish.sh."""

from typing import NamedTuple

STYLE = """<style>body{max-width:30em;margin:2em auto;padding:0 1em;font:1.1em system-ui}label{display:block}
input,textarea,button,a[download]{width:100%;box-sizing:border-box;padding:.7em;margin:.4em 0;font:inherit}
a[download]{display:block;border:1px solid;text-align:center}code{word-break:break-word}svg{max-width:100%;height:auto}@media print{.screen{display:none}}</style>"""


class Words(NamedTuple):
    """Every page, in one language."""

    title: str
    head: str
    setup: str
    now: str
    proposed: str
    sheet: str
    paper: str
    restore: str
    restoring: str
    usb_drive: str


ENGLISH = Words(
    title="Backup",
    head=f"""<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>Backup</title>{STYLE}""",
    setup="""<h1>Backup</h1><p><strong>{message}</strong></p>
<p>Your home is copied every hour, encrypted before it leaves this server.</p>
{plan}
<h2>Online, at Backblaze</h2>
<p>1. <a href="https://www.backblaze.com/sign-up/cloud-storage" target="_blank">Make an account</a> there.<br>
2. Open its <a href="https://secure.backblaze.com/app_keys.htm" target="_blank">Application Keys</a> and press "Generate New Master Application Key".
If you already use a master key somewhere else, that one stops working.<br>
3. Copy the two values it shows into the fields here.</p>
<form method="post" action="/backup/backblaze">{token}
<label>keyID <input name="master_id" value="{master_id}" autocomplete="off" autocapitalize="off" required></label>
<label>applicationKey <input name="master_key" autocomplete="off" autocapitalize="off" required></label>
<button>Back up here</button></form>
<p>Your home uses this key once, to make its own storage there, and then forgets it. What's deleted there can still be brought back for 30 days,
even if someone breaks into your home server.</p>
<h2>To a USB drive</h2>
<p>Plug it in first. What's on it stays.</p>
<form method="post" action="/backup/use-drive">{token}<button>Back up to this drive</button></form>
<details {other}><summary>To another storage service</summary>
<p>Make a key there that can open this one bucket and nothing else.</p>
<form method="post" action="/backup/use">{token}
<label>Address <input name="endpoint" value="{endpoint}" placeholder="s3.example.com" required></label>
<label>Bucket <input name="bucket" value="{bucket}" required></label>
<label>Key ID <input name="key_id" value="{key_id}" autocomplete="off" required></label>
<label>Secret key <input name="secret" value="{secret}" autocomplete="off" required></label>
<button>Back up here</button></form></details>
<h2>Recovery sheet</h2>
<p>It brings your home back if this server dies.</p>
<form method="post" action="/backup/sheet">{token}<button>Show it</button></form>""",
    now="""<p>Now it goes to <code>{}</code>. If you choose another place, a new backup starts there, and the old one stays where
it is.</p>""",
    proposed="""<p>One of your agents suggests <code>https://{}/{}</code>. Is that your own account? Then fill in its key.</p>""",
    sheet="""<p class="screen"><strong>{message}</strong></p>{paper}
<a class="screen" download="otium-recovery-sheet.html" href="data:text/html;base64,{file}">Save it on this device</a>
<button class="screen" onclick="print()">Print</button>""",
    paper="""<h1>Recovery sheet</h1>
<p>Keep this on your phone, and a second copy outside your home: on paper, or with someone you trust. Anyone who has it can read your backup.</p>
<p>Lost it? Get it again from your home server while that still works. If the server and the sheet are both gone,
nobody can open the backup, not even us.</p>
{qr}<p translate="no">{lines}</p>
<p>To bring your home back: plug in a new server, press its power button, and open http://otium.local:8788. Type the text
above, or scan the picture and paste what it says. Spaces don't matter.</p>""",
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
    title="Copia de seguridad",
    head=f"""<!doctype html><html lang="es"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>Copia de seguridad</title>{STYLE}""",
    setup="""<h1>Copia de seguridad</h1><p><strong>{message}</strong></p>
<p>Tu casa se copia cada hora, cifrada antes de salir de este servidor.</p>
{plan}
<h2>En línea, en Backblaze</h2>
<p>1. <a href="https://www.backblaze.com/sign-up/cloud-storage" target="_blank">Crea una cuenta</a> allí.<br>
2. Abre sus <a href="https://secure.backblaze.com/app_keys.htm" target="_blank">Application Keys</a> y pulsa «Generate New Master Application Key».
Si ya usas una clave maestra en otro sitio, esa dejará de funcionar.<br>
3. Copia en estos campos los dos valores que muestra.</p>
<form method="post" action="/backup/backblaze">{token}
<label>keyID <input name="master_id" value="{master_id}" autocomplete="off" autocapitalize="off" required></label>
<label>applicationKey <input name="master_key" autocomplete="off" autocapitalize="off" required></label>
<button>Hacer la copia aquí</button></form>
<p>Tu casa usa esta clave una sola vez, para crear allí su propio almacenamiento, y después la olvida. Lo que se borre allí se puede recuperar
durante 30 días, aunque alguien entre en el servidor de tu casa.</p>
<h2>En un disco USB</h2>
<p>Conéctalo primero. Lo que ya tiene no se borra.</p>
<form method="post" action="/backup/use-drive">{token}<button>Hacer la copia en este disco</button></form>
<details {other}><summary>En otro servicio de almacenamiento</summary>
<p>Crea allí una clave que solo pueda abrir este bucket y nada más.</p>
<form method="post" action="/backup/use">{token}
<label>Dirección <input name="endpoint" value="{endpoint}" placeholder="s3.example.com" required></label>
<label>Bucket <input name="bucket" value="{bucket}" required></label>
<label>ID de clave <input name="key_id" value="{key_id}" autocomplete="off" required></label>
<label>Clave secreta <input name="secret" value="{secret}" autocomplete="off" required></label>
<button>Hacer la copia aquí</button></form></details>
<h2>Hoja de recuperación</h2>
<p>Sirve para recuperar tu casa si este servidor deja de funcionar.</p>
<form method="post" action="/backup/sheet">{token}<button>Mostrarla</button></form>""",
    now="""<p>Ahora se guarda en <code>{}</code>. Si eliges otro sitio, allí empieza una copia nueva y la anterior se queda donde está.</p>""",
    proposed="""<p>Uno de tus asistentes propone <code>https://{}/{}</code>. ¿Es una cuenta tuya? Entonces escribe su clave.</p>""",
    sheet="""<p class="screen"><strong>{message}</strong></p>{paper}
<a class="screen" download="hoja-de-recuperacion.html" href="data:text/html;base64,{file}">Guardarla en este dispositivo</a>
<button class="screen" onclick="print()">Imprimir</button>""",
    paper="""<h1>Hoja de recuperación</h1>
<p>Guárdala en tu teléfono, y otra copia fuera de casa: en papel o con alguien de confianza. Quien la tenga puede leer tu copia de seguridad.</p>
<p>¿La has perdido? Pídela otra vez al servidor de tu casa mientras funcione. Si pierdes el servidor y la hoja,
nadie podrá abrir la copia, ni siquiera nosotros.</p>
{qr}<p translate="no">{lines}</p>
<p>Para recuperar tu casa: conecta un servidor nuevo, pulsa su botón de encendido y abre http://otium.local:8788. Escribe el
texto de arriba, o escanea la imagen y pega el texto que aparece. Los espacios no importan.</p>""",
    restore="""<h1>Recuperar una casa</h1><p><strong>{message}</strong></p>
<p>Este servidor todavía no tiene una casa. Escanea la imagen de tu hoja de recuperación y pega el texto que aparece, o escribe el texto.
Si tu copia está en un disco USB, conéctalo primero.</p>
<p>A partir de ahora, deja apagado el servidor anterior.</p>
<form method="post" action="/backup/restore">{token}
<textarea name="sheet" rows="8" required>{sheet}</textarea><button>Recuperarla</button></form>""",
    restoring="""<meta http-equiv="refresh" content="10;url=/backup"><h1>Recuperar una casa</h1><p><strong>{message}</strong></p>""",
    usb_drive="un disco USB",
)

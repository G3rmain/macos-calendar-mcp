# macOS Calendar MCP

Servidor [MCP](https://modelcontextprotocol.io) local que permite a Claude (o a cualquier cliente MCP)
leer y administrar el **Calendario de macOS**: todas las cuentas que tengas en Calendario.app (iCloud,
Exchange/Microsoft 365, Google, CalDAV, calendarios locales y suscritos), mediante EventKit de Apple.

- Swift nativo, sin dependencias, un solo binario universal (Apple Silicon + Intel).
- Corre por completo en tu Mac y no hace peticiones de red. Los datos de tus eventos solo van al
  cliente MCP que lo llama (y de ahí a tu proveedor de modelos, como cualquier resultado de herramienta).
- Resuelve el problema de permisos de macOS que rompe a casi todos los servidores MCP de calendario
  (ver [Cómo funciona el permiso](#cómo-funciona-el-permiso)).

[Read in English](README.md)

## Herramientas

| Herramienta | Qué hace |
|---|---|
| `list_calendars` | Calendarios con id, cuenta y si son editables; también la hora actual y la zona horaria |
| `list_events` | Eventos en un rango de fechas, filtrados por calendario o texto; `details` agrega notas, asistentes, alertas |
| `get_event` | Detalle completo de un evento u ocurrencia |
| `find_free_slots` | Huecos libres en horario laboral, sin contar eventos rechazados ni cancelados |
| `create_event` | Eventos con horario o de día completo, con ubicación, notas, URL, alertas y repetición |
| `update_event` | Cambia solo los campos enviados; en recurrentes pide `occurrence` o `span: "all"` |
| `delete_event` | Borra un evento, una ocurrencia, las siguientes o toda la serie |

Con `CALENDAR_MCP_READ_ONLY=1` solo se exponen las cuatro primeras.

Conviene saber:

- Las fechas van en ISO 8601. Sin zona horaria son hora local; una fecha sola (`2026-12-02`) es un día completo.
- Todas las ocurrencias de un evento recurrente comparten el mismo `id`; para actuar sobre una, pasa su `start` como `occurrence`.
- Los calendarios con el mismo nombre (varios "Calendario" o "Trabajo", uno por cuenta) se indican como `Trabajo [iCloud]` o por id.
- Google marca como *libres* los eventos que crea desde Gmail (vuelos, reservas). `find_free_slots` no
  los cuenta como ocupados pero los lista aparte; con `count_free_events: true` sí los cuenta.
- EventKit no puede invitar asistentes, así que `create_event` crea eventos sin invitados.

## Requisitos

- macOS 14 Sonoma o posterior
- Xcode o las Command Line Tools (`xcode-select --install`) para compilarlo

## Instalación

```bash
git clone https://github.com/G3rmain/macos-calendar-mcp.git
```

```bash
cd macos-calendar-mcp && ./install.sh
```

`install.sh` compila el binario, instala `~/Applications/Calendar MCP.app`, lo firma y pide acceso al
Calendario: dale **Permitir** en el diálogo *“Calendar MCP” quiere acceso completo a tu calendario*.

Después regístralo en tu cliente.

**Claude Code**

```bash
claude mcp add --scope user calendar -- "$HOME/Applications/Calendar MCP.app/Contents/MacOS/calendar-mcp"
```

O instálalo como plugin (igual hay que correr `install.sh` una vez):

```
/plugin marketplace add G3rmain/macos-calendar-mcp
/plugin install macos-calendar@macos-calendar-mcp
```

**Claude Desktop**: agrega esto a `~/Library/Application Support/Claude/claude_desktop_config.json`
(cambia `TU_USUARIO`) y reinicia la app:

```json
{
  "mcpServers": {
    "calendar": {
      "command": "/Users/TU_USUARIO/Applications/Calendar MCP.app/Contents/MacOS/calendar-mcp"
    }
  }
}
```

**Otros clientes MCP**: es un servidor stdio estándar; apúntalos al mismo ejecutable.

## Cómo funciona el permiso

macOS atribuye los permisos de privacidad al proceso *responsable*. Un binario normal lanzado por
Claude.app se evaluaría como Claude.app, que no declara `NSCalendarsUsageDescription`, así que EventKit
niega el acceso sin mostrar siquiera el diálogo. Por eso muchos servidores MCP de calendario piden abrir
el cliente desde una terminal o darle el permiso al cliente completo.

Este servidor viene como una pequeña app con su propio Info.plist y, al arrancar, se relanza a sí mismo
con `responsibility_spawnattrs_setdisclaim` (ver [`Sources/Launcher.swift`](Sources/Launcher.swift)).
Así macOS evalúa a *Calendar MCP*: aparece en Ajustes del Sistema → Privacidad y seguridad →
Calendarios, y solo esta app recibe acceso, no el cliente MCP.

`responsibility_spawnattrs_setdisclaim` es una API privada, pero estable desde hace años y usada por
Terminal, iTerm2, Chromium y LLDB. Si Apple la quitara, el servidor se comportaría como un binario normal.

## Firma

El permiso del Calendario queda ligado a la firma de la app. `install.sh` usa la primera identidad de
firma válida de tu llavero, o firma ad hoc si no hay ninguna.

- **Con una identidad** (un certificado *Apple Development* gratuito desde Xcode → Ajustes → Cuentas,
  un *Developer ID* o un certificado autofirmado de firma de código creado en Acceso a Llaveros →
  Asistente de Certificados), el permiso sobrevive a las recompilaciones.
- **Ad hoc**, cada recompilación es una app "nueva" para macOS y puede que tengas que dar acceso de nuevo.

Elige una identidad concreta con `CALENDAR_MCP_SIGN_IDENTITY="<nombre o SHA-1>" ./install.sh`.

## Problemas comunes

Ver el permiso:

```bash
"$HOME/Applications/Calendar MCP.app/Contents/MacOS/calendar-mcp" --status
```

Pedirlo de nuevo (el diálogo solo aparece si la app la abre macOS, por eso `open`):

```bash
open -W "$HOME/Applications/Calendar MCP.app" --args --authorize
```

Si dice `denied`, reinícialo y vuelve a pedirlo:

```bash
tccutil reset Calendar io.github.g3rmain.calendar-mcp
```

El cliente no muestra las herramientas: reinícialo después de registrar el servidor y revisa
`claude mcp list` (Claude Code) o Ajustes → Desarrollador (Claude Desktop).

## Desinstalar

Quita el servidor de tu cliente (`claude mcp remove calendar --scope user`, o borra la entrada de
`claude_desktop_config.json`) y luego:

```bash
rm -rf "$HOME/Applications/Calendar MCP.app" && tccutil reset Calendar io.github.g3rmain.calendar-mcp
```

## Desarrollo

- `./install.sh` recompila y reinstala (`--no-authorize` omite la petición de permiso).
- `scripts/mcp-call.py list_events '{"from": "2026-12-01"}'` llama herramientas contra la app instalada.
- `scripts/smoke-test.py <binario>` revisa el protocolo sin tocar tu calendario; lo corre el CI.

## Licencia

[MIT](LICENSE)

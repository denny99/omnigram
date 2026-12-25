# Zuhause – Matrix-Bridge für Home Assistant und Hermes

Go, mautrix-go bridgev2 v0.24.2 (wie `teamspeak` und `matrimail`), Verschlüsselung über goolm (kein libolm).
Gleicher Quelltext wie im ursprünglichen Pi-Setup; dort heißt der Ordner `matrix/zuhause`.

Nach dem Login gibt es drei Chats pro Person (im Messenger unter dem Netz „Zuhause“):

| Chat | Was er tut | Was er von Home Assistant braucht |
|---|---|---|
| **Zuhause** | Text geht an Assist (`POST /api/conversation/process`, Sprache `de`), die Antwort kommt zurück. `status` fasst das Haus zusammen, `hilfe` listet die Befehle | Assist auf Deutsch; Geräte, die Assist steuern soll, für Assist freigegeben |
| **Server** | Meldungen aus HA (Event `zuhause_notice`); `freigaben` und `freigabe <name> an\|aus` schalten Freigabe-Schalter, erst nach `ja` | Token eines **Administrators** (sonst darf die Bridge das Event nicht abonnieren); Freigabe-Schalter optional |
| **Hermes** | Gespräch mit Hermes (KI-Agent), eines je Matrix-Nutzer | nichts von HA; Hermes muss in der Bridge-Config stehen, sonst antwortet der Chat „nicht eingerichtet“ |

Nur Text: Bilder und Sprachnachrichten lehnt die Bridge mit einem Hinweis ab.

## Was Home Assistant haben muss

1. **Erreichbar von der Bridge aus.** Die Bridge (nicht das Handy) spricht mit HA, per REST und WebSocket.
   Läuft HA woanders als die Bridge, braucht es eine Adresse, die der Bridge-Container erreicht (LAN-IP, oder
   von außen per HTTPS über Reverse Proxy, Tunnel oder Nabu Casa). `default_ha_url` in der Config ist die
   Vorgabe, die man beim Login mit `-` übernimmt.
2. **Ein Benutzer mit langlebigem Zugriffstoken.** In HA: Profil → Sicherheit → *Langlebige Zugriffstokens*
   → Token erstellen. Für den Chat **Server** muss der Benutzer **Administrator** sein: HA lässt nur
   Administratoren eigene Events (`zuhause_notice`) abonnieren. Ohne Admin gehen Zuhause und `status`, aber
   keine Meldungen. Was der Benutzer in HA darf, darf er auch über die Bridge (Freigaben schalten, Assist).
3. **Assist auf Deutsch** (Einstellungen → Sprachassistenten): Die Bridge fragt mit `language: de`. Mit dem
   eingebauten Agenten versteht Assist nur, was für Assist freigegeben ist (Einstellungen → Sprachassistenten
   → *Freigeben*); ein LLM-Agent (z. B. Ollama, OpenAI) geht genauso.
4. **Für `status`** nichts Besonderes; die Bridge liest alle Zustände (`GET /api/states`) und zeigt:
   eingeschaltete Lichter (`light`, ohne Lichtgruppen), offene Rollos/Fenster (`cover`), Heizungen mit
   Ist-/Solltemperatur (`climate`), PV-Leistung und Hausspeicher. PV und Speicher sucht sie über den Namen
   (Sensor `device_class: power` mit `pv` in der ID; `device_class: battery` in % mit `soc`, `ladezustand`,
   `speicher` o. ä.); feste Sensoren gehen über `status.pv_power` und `status.battery_soc` in der Config.
   Was fehlt oder `unavailable` ist, fehlt in der Antwort.
5. **Meldungen** (optional): Eine Automation oder ein Skript feuert das Event, die Bridge postet es in den Chat:

   ```yaml
   - event: zuhause_notice
     event_data:
       title: Backup
       message: Restic fertig
       room: server          # server (Vorgabe) | zuhause | hermes
   ```

   Von außen geht dasselbe per REST: `POST /api/events/zuhause_notice` mit dem JSON als Body. Jede Person,
   die mit diesem HA verbunden ist, bekommt die Meldung.
6. **Freigaben** (optional): Schalter (`switch`), die ein Attribut `pangolin_resource_id` haben oder
   `switch.pangolin_…` heißen. Sie kommen von der HA-Integration für Pangolin, einem eigenen Repo:
   [`denny99/ha-pangolin`](https://github.com/denny99/ha-pangolin) (öffentlich, Installation über HACS, siehe README dort). Sie schaltet,
   ob ein Dienst über den Pangolin-Tunnel von außen erreichbar ist; jede andere Integration, die solche
   Schalter anlegt, geht auch. Der Name im Chat ist der Name des Schalters ohne „Freigabe aktiv“. Ohne solche Schalter
   antwortet `freigaben` mit einer leeren Liste.

## Hermes (optional)

Hermes ist ein KI-Agent mit OpenAI-kompatibler Responses-API. Ein minimales Setup (Compose-Dienst, Config,
`.env`-Vorlage) steht in [`server/hermes/`](../../hermes/README.md). Die Bridge schickt `POST <url>/v1/responses` mit `{"input", "conversation", "store": true}`
und, wenn gesetzt, `Authorization: Bearer <key>`. `conversation` ist `zuhause:<Matrix-ID>`, so hat jede Person
ihr eigenes Gespräch. Hermes braucht oft 5–30 s (`timeout_seconds`). Ohne `network.hermes.url` bleibt der Chat da,
antwortet aber nur mit einem Hinweis.

## Einrichten

Wie die anderen Bridges (siehe [server/README.md](../../README.md#3-bridges-einrichten)):

```bash
docker compose exec matrix-postgres createdb -U synapse zuhause
docker compose build zuhause
docker compose run --rm zuhause -e        # legt data/zuhause/config.yaml an
# config.yaml ausfüllen (unten), dann:
docker compose run --rm zuhause -g        # schreibt registration.yaml
cp data/zuhause/registration.yaml data/synapse/appservices/zuhause.yaml
# in homeserver.yaml unter app_service_config_files: - /data/appservices/zuhause.yaml
docker compose restart synapse && docker compose up -d zuhause
docker compose logs -f zuhause
```

`data/zuhause` muss UID 1337 gehören (`sudo chown -R 1337:1337 data/zuhause`).

In `config.yaml`:

| Einstellung | Wert |
|---|---|
| `homeserver.address` / `.domain` | `http://synapse:8008` / deine Domain |
| `appservice.address`, `hostname`, `port` | `http://zuhause:29340`, `0.0.0.0`, `29340` |
| `appservice.bot.username` / `displayname` | `zuhausebot` / `Zuhause` (die App erkennt das Netz daran) |
| `database` | `type: postgres`, `uri: postgres://synapse:<passwort>@matrix-postgres/zuhause?sslmode=disable` |
| `bridge.permissions` | `<domain>: user`, dein Konto `admin` |
| `encryption` | `allow: true`, `default: true`, `pickle_key` auf einen Zufallswert |
| `network.default_ha_url` | Adresse deines HA, wie die Bridge sie erreicht |
| `network.hermes.url` / `.key` | optional: `http://hermes:8642` und `API_SERVER_KEY`, siehe [`server/hermes/`](../../hermes/README.md) |
| `network.status.pv_power` / `.battery_soc` | optional, feste Sensoren für `status` |
| `network.status.widget_event` | Status für die Homescreen-Widgets ablegen, Vorgabe `true` (siehe unten) |

## Anmelden

In der App unter **Einstellungen → Netze verbinden → Zuhause**: Adresse (leer oder `-` = `default_ha_url`)
und das langlebige Token. Oder im Chat mit `@zuhausebot`: `login`, dann Adresse und Token, in einer Zeile
`login ha - <token>`. Die Nachricht mit dem Token löscht die Bridge sofort. Jede Person meldet sich mit
ihrem eigenen HA-Benutzer an; ein Login pro Matrix-Nutzer.

## Status für die Homescreen-Widgets

Alle 5 Minuten liest die Bridge Home Assistant und legt im Chat „Zuhause“ den Raum-State
`com.deltastone.zuhause.status` (state_key leer) ab: `updated` (ms), `pv_watts`, `battery_percent`, `lights_on`,
`covers_open`, `climate` (`name`, `current`, `target`) und `exposed` (eingeschaltete Freigaben). Temperaturen sind Text
(`"21.5"`), weil Matrix keine Kommazahlen in Events erlaubt. Geschrieben wird gerundet und nur bei Änderung: Licht,
Rollos und Freigaben höchstens alle 5 Minuten, der Rest alle 15. `updated` ist also die letzte Änderung, nicht die letzte
Abfrage. **Der State ist unverschlüsselt**, der Matrix-Server kann ihn lesen; `widget_event: false` schaltet ihn ab.

## Prüfen

```bash
go build -tags goolm ./... && go vet -tags goolm ./... && go test -tags goolm ./...
```

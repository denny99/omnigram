# Server für den Messenger aufsetzen

Der Messenger ist ein Matrix-Client. Alles, was er aus WhatsApp, Signal, Telegram, Discord, Google Chat, Steam,
Mail und TeamSpeak zeigt, kommt über **Bridges** auf einem eigenen Matrix-Server; dazu optional **Zuhause**
(Home Assistant und der KI-Agent Hermes) und der **Vorschau-Dienst** (Karten für Forge- und private GitHub-Links).
Diese Anleitung baut den Server dafür auf:
Synapse, Postgres, die Bridges, Push für iPhone und Android. Am Ende meldest du dich in der App an und verbindest die
Netze unter *Einstellungen → Netze verbinden*.

Was du brauchst:

- einen Rechner, der dauernd läuft, mit Docker und Docker Compose (ein Raspberry Pi 4/5 mit 4 GB reicht für
  eine Familie);
- eine eigene Domain, unter der der Server von außen per HTTPS erreichbar ist (Reverse Proxy mit Zertifikat,
  z. B. Caddy, nginx, Traefik oder ein Tunnel wie Pangolin/Cloudflare, wenn du zu Hause keine öffentliche IP hast);
- für Push auf iPhone/Mac: einen Apple-Developer-Account (eigene App-Kennung, App Group, eigene Push-Zertifikate);
- für Push auf Android: die App [ntfy](https://ntfy.sh) auf dem Handy, sonst nichts (siehe [Android](#android-ntfy));
- zum Bauen der App: Flutter, Xcode und für das iPhone **Rust** (siehe [5.](#5-die-app-für-deinen-server-bauen));
- für Zuhause: ein Home Assistant, den der Server erreicht (siehe [bridges/zuhause/README.md](bridges/zuhause/README.md)).

In diesem Ordner:

| Datei | Wofür |
|---|---|
| `docker-compose.example.yml` | Alle Dienste. Nimm nur die Bridges, die du brauchst |
| `doublepuppet.example.yaml` | Registrierung für Double Puppeting (eine für alle Bridges) |
| `sygnal.example.yaml` | Push-Gateway für Apple Push |
| `ntfy.example.yml` | Push-Server für Android (optional) |
| `bridges/<bridge>/` | Eigene Images: Dockerfile plus Patch auf eine gepinnte Upstream-Version, siehe [Patches](#patches) |
| `bridges/provision/nginx.conf` | Kleiner Proxy, über den die App die Bridges von außen erreicht, siehe [Provisioning von außen](#provisioning-von-außen) |
| `bridges/teamspeak/`, `bridges/zuhause/` | Eigene Bridges (Go, Quelltext hier), je mit README |
| `bridges/vorschau/` | Vorschau-Dienst (Go, Quelltext hier): Karten für Links, die nur mit Anmeldung etwas zeigen |
| [omnigram-converter](https://github.com/denny99/omnigram-converter) | Eigenes Repo: wandelt Office-Anhänge in PDF für die Vorschau in der App (optional), siehe [Office-Konverter](#office-konverter-optional) |
| `hermes/` | Minimales Setup für den KI-Agenten Hermes (optional, für den Chat „Hermes“ der Zuhause-Bridge) |

> Die Dockerfiles bauen aus den Upstream-Repos (GitHub) und wenden die Patches an. Kommentare darin nennen
> Pfade des ursprünglichen Setups (`~/IdeaProjects/privat/…`), die du nicht brauchst.

## 1. Synapse und Postgres

```bash
mkdir -p data/synapse/appservices data/postgres
cp docker-compose.example.yml docker-compose.yml
echo "POSTGRES_PASSWORD=$(openssl rand -hex 24)" > data/.env && chmod 600 data/.env
```

`homeserver.yaml` erzeugen (Domain einsetzen, `example.org` steht hier und unten für deine Domain):

```bash
docker run --rm -v "$PWD/data/synapse:/data" -e SYNAPSE_SERVER_NAME=example.org -e SYNAPSE_REPORT_STATS=no \
  matrixdotorg/synapse:v1.167.0 generate
```

In `data/synapse/homeserver.yaml` anpassen:

```yaml
public_baseurl: https://example.org/
database:
  name: psycopg2
  args:
    user: synapse
    password: <POSTGRES_PASSWORD aus data/.env>
    dbname: synapse
    host: matrix-postgres
    cp_min: 5
    cp_max: 10
enable_registration: false          # Konten legst du selbst an (siehe unten)
presence:
  enabled: true                     # Standard; die App zeigt damit „online“/„zuletzt online“
federation_domain_whitelist: []      # Federation aus, wenn nur ihr den Server nutzt (optional)
max_upload_size: 100M
app_service_config_files:            # eine Zeile je Bridge, kommt in Schritt 3 dazu
  - /data/appservices/doublepuppet.yaml
ip_range_whitelist:                  # Synapse darf Sygnal im internen Netz erreichen (IP des Containers)
  - 172.16.0.0/12
refreshable_access_token_lifetime: 7d # die App nutzt Refresh-Tokens; Vorgabe sind 5 Minuten, siehe unten
```

`refreshable_access_token_lifetime` ist wichtig für den Text in Mitteilungen: Die App meldet sich mit
Refresh-Token an, und Synapse lässt solche Zugangstokens nach der Vorgabe nur 5 Minuten leben. Die App erneuert
sie, solange sie läuft; die Mitteilungs-Extension auf dem iPhone hat aber nur das zuletzt gespeicherte Token und
bekommt danach `401`. Mit 7 Tagen klappt es, solange die App in der letzten Woche einmal offen war.

Starten und das erste Konto anlegen:

```bash
docker compose up -d matrix-postgres synapse
docker compose exec synapse register_new_matrix_user -c /data/homeserver.yaml -a http://localhost:8008
```

**Von außen erreichbar machen:** Der Reverse Proxy leitet `https://example.org` mit den Pfaden `/_matrix`,
`/_synapse/client` und `/.well-known/matrix` an `127.0.0.1:8008` weiter; nur `/_matrix/provision` geht an die
Bridges (siehe [Provisioning von außen](#provisioning-von-außen)). Mehr nicht; die Admin-API
(`/_synapse/admin`) bleibt intern. Prüfen: `https://example.org/_matrix/client/versions` liefert JSON.

## 2. Double Puppeting

Damit das, was du auf dem Handy in WhatsApp & Co. schreibst, in Matrix als von dir erscheint, und die Bridges in
deinem Namen Räumen beitreten:

```bash
cp doublepuppet.example.yaml data/synapse/appservices/doublepuppet.yaml
# Tokens und sender_localpart durch Zufallswerte ersetzen (openssl rand -hex 32), Domain einsetzen
```

Den `as_token` daraus trägst du in jeder Bridge-Config unter `double_puppet.secrets` ein (Schritt 3).

## 3. Bridges einrichten

Für jede Bridge dasselbe Muster. Beispiel WhatsApp:

```bash
# Datenbank und Rolle anlegen (Passwort fragt psql nicht ab; nimm einen Zufallswert)
docker compose exec matrix-postgres psql -U synapse -d postgres \
  -c "CREATE ROLE mautrix_whatsapp LOGIN PASSWORD '<zufall>';" -c "CREATE DATABASE mautrix_whatsapp OWNER mautrix_whatsapp;"

# Image bauen und Beispiel-Config erzeugen (der erste Start schreibt config.yaml und beendet sich)
docker compose build mautrix-whatsapp
docker compose run --rm mautrix-whatsapp
```

Dann `data/whatsapp/config.yaml` bearbeiten. Was der Messenger erwartet:

| Einstellung | Wert | Warum |
|---|---|---|
| `homeserver.address` / `.domain` | `http://synapse:8008` / `example.org` | |
| `appservice.address` | `http://mautrix-whatsapp:29318` (Port wie in der Config) | Synapse erreicht die Bridge im Netz `matrix` |
| `appservice.bot.username` | **`whatsappbot`** | Die App erkennt Bots am Namen `@<netz>bot` |
| `appservice.username_template` | **`whatsapp_{{.}}`** | Die App erkennt das Netz einer Person am Präfix `@<netz>_` |
| `network.displayname_template` | ohne Endung wie „(WA)“ | Die App zeigt das Netz als Logo am Avatar |
| `database.uri` | `postgres://mautrix_whatsapp:<zufall>@matrix-postgres/mautrix_whatsapp?sslmode=disable` | |
| `bridge.permissions` | `example.org: user`, dein Konto `admin` | |
| `double_puppet.secrets` | `example.org: "as_token:<as_token aus Schritt 2>"` | |
| `encryption` | `allow: true`, `default: true` (optional) | Ende-zu-Ende in den Bridge-Räumen |
| `backfill.enabled` | `true` | Verlauf beim Verbinden holen |
| `network.enable_status_broadcast` (nur WhatsApp) | `false` | sonst gibt es einen Raum „WhatsApp Status Broadcast“ |
| `provisioning.allow_matrix_auth` | `true` | Die App verbindet Netze und legt Mail-Gruppen über die Provisioning-API an, angemeldet mit ihrem Matrix-Token |

Namen von Bot und Ghosts je Netz:

| Netz | Bot | Ghosts | Bridge |
|---|---|---|---|
| WhatsApp | `@whatsappbot` | `@whatsapp_…` | `mautrix-whatsapp` (mit Patch) |
| Signal | `@signalbot` | `@signal_…` | `mautrix-signal` (mit Patch) |
| Telegram | `@telegrambot` | `@telegram_…` | `mautrix-telegram` (mit Patch, nicht im Beispiel) |
| Discord | `@discordbot` | `@discord_…` | `mautrix-discord` |
| Google Chat | `@googlechatbot` | `@googlechat_…` | `mautrix-googlechat` (mit Fix) |
| Steam | `@steambot` | `@steam_…` | `matrix-steam-bridge` (mit Patch) |
| E-Mail | `@emailbot` | `@email_…` | `matrimail` (mit Patches) |
| TeamSpeak | `@teamspeakbot` | `@teamspeak_<uid hex>` | eigene Bridge `bridges/teamspeak/` (nur Text, SSH-Query) |
| Zuhause | `@zuhausebot` | `@zuhause_…` | eigene Bridge `bridges/zuhause/` (Home Assistant, Hermes) |
| Vorschau | `@vorschau` | – | eigener Dienst `bridges/vorschau/` (Karten für Forge- und GitHub-Links) |
| Claude Code | `@claudecodebot` | `@claudecode_<Sitzungs-ID>` | eigene Bridge [`mautrix-claudecode`](https://github.com/denny99/mautrix-claudecode) (eigenes Repo) |

Registrierung erzeugen und bei Synapse eintragen:

```bash
docker compose run --rm mautrix-whatsapp      # schreibt nach der Config-Änderung registration.yaml
cp data/whatsapp/registration.yaml data/synapse/appservices/whatsapp.yaml
# in homeserver.yaml unter app_service_config_files: - /data/appservices/whatsapp.yaml
docker compose restart synapse && docker compose up -d mautrix-whatsapp
docker compose logs -f mautrix-whatsapp       # „Bridge started“, keine Fehler
```

Besonderheiten:

- **Telegram** (`mautrix-telegram`): Image aus `bridges/telegram` bauen. `network.contact_avatars: true`,
  sonst fehlen die Profilbilder vieler Kontakte (upstream nimmt nur Bilder, die Telegram für alle freigibt).
- **Steam** (`matrix-steam-bridge`): Beispiel-Config mit `docker run --rm --entrypoint /app/steam -v "$PWD/data/steam/config:/w" ghcr.io/jasonlaguidice/matrix-steam-bridge:1.5.0 -e -c /w/config.yaml`,
  Registrierung mit `-g -c … -r …`. `network.steam_bridge_path` muss der **Ordner** `/app` sein (nicht das
  Programm), `network.presence_topic.enabled: true` (das laufende Spiel wird zum Thema des Chats, die App zeigt
  es als Status). Die Dateien gehören UID 1000.
- **Mail** (`matrimail`): eine Bridge für IMAP/SMTP-Postfächer und Gmail (Gmail braucht einen eigenen
  OAuth-Client „Desktop-App“ in der Google Cloud, Client-ID und Secret unter `network: gmail_oauth:` in der
  Config). Die Dateien gehören UID 65532.
- **Google Chat**: Das gepinnte Upstream-Image gibt es nur für arm64. Auf x86 den Tag im Dockerfile tauschen.
  Login per Cookies; die App holt sie über eine Anmeldung im eingebauten Browser.
- **TeamSpeak** (eigene Bridge, Quelltext in `bridges/teamspeak/`, siehe dessen README): nur Text, über die
  SSH-Query (TS3 ab 3.3, TS6 mit `TSSERVER_QUERY_SSH_ENABLED=1`, Port 10022). Ein Raum je Kanal, je Kanal eine
  Query-Verbindung. Der Query-Login steht unter `network.user`, das Passwort nur in der Datei
  `network.password_file`; `network.matrix_user` bekommt die Verbindung beim Start. Die Dateien gehören UID 1337.
- **Zuhause** (eigene Bridge, Quelltext und alles zu Home Assistant in
  [`bridges/zuhause/README.md`](bridges/zuhause/README.md)): drei Chats je Person, *Zuhause* (Assist, `status`),
  *Server* (Meldungen aus HA, Freigaben) und *Hermes* (KI-Agent, optional, Setup in [`hermes/`](hermes/README.md)).
  Die Freigaben kommen von der HA-Integration [`denny99/ha-pangolin`](https://github.com/denny99/ha-pangolin)
  (eigenes Repo, über HACS installierbar, nur nötig mit einem Pangolin-Tunnel). Jede Person meldet sich mit ihrem
  eigenen HA-Benutzer und einem langlebigen Token an; für Meldungen muss der Benutzer in HA Administrator sein.
  Die Dateien gehören UID 1337.
- **Claude Code** (eigene Bridge in eigenem Repo: [denny99/mautrix-claudecode](https://github.com/denny99/mautrix-claudecode),
  Einrichtung mit `setup.sh` dort, README auf Englisch): jede Claude-Code-Sitzung am Rechner ist ein Chat mit eigenem
  Ghost „Claude · <Projekt>“; Antworten dort gehen als Prompt in die Sitzung. Gegenstück ist der Mod
  [`claudecode-bridge`](https://github.com/denny99/claude-plugins/tree/main/plugins/claudecode-bridge), der über eine
  kleine HTTP-API mit geteiltem Token spricht; Port 29343 nur im LAN freigeben. Die App zeigt jede Sitzung als eigenen
  Chat, nie als Person. Die Dateien gehören UID 1337.
- **Vorschau** (eigener Dienst, kein Netz; Quelltext und Einrichtung in
  [`bridges/vorschau/README.md`](bridges/vorschau/README.md)): Forge und private GitHub-Repos zeigen ohne Anmeldung
  nichts. Die App fragt den Dienst für Forge- und GitHub-Links direkt (`/_matrix/provision/vorschau/v3/preview`,
  mit ihrem Matrix-Token über den Proxy `bridge-provision`, siehe unten); er holt Ticket, Pull Request, Issue oder
  Commit mit den Zugängen aus **seiner** Config und liefert eine Karte. Daneben hängt der Bot `@vorschau` Karten an
  Nachrichten in Räumen, in die ihn jemand einlädt. Die App braucht dafür keine Tokens. Zugänge: ein GitHub-Token
  nur mit Lese-Rechten, für Forge OAuth am User Management (einmal `-forge-login`) oder ein deltastone-API-Token
  für den Endpoint `/api/integrations/link-preview` ([Hintergrund](bridges/vorschau/docs/forge-endpoint.md)) oder
  ein Lese-Nutzer. Keine Datenbank in Postgres (SQLite in `data/vorschau`). Die Dateien gehören UID 1337.
- **Discord** (v0.7.x) nutzt noch das alte Config-Format: Bot, Ghosts und Namen stehen unter `appservice` und `bridge` statt unter `network`.

### Provisioning von außen

Bei bridgev2-Bridges (WhatsApp, Signal, Telegram, Steam, Mail, Zuhause, TeamSpeak) spricht „Netze verbinden“ nicht
mit dem Bot, sondern mit der Provisioning-API der Bridge; über sie legt die App auch Mail-Gruppen an. Über denselben
Weg holt sie Karten beim Vorschau-Dienst (`vorschau`, Port 29342). Die App ruft
`https://example.org/_matrix/provision/<netz>/v3/…` auf. Der Proxy `bridge-provision` (in
`docker-compose.example.yml`, Config `bridges/provision/nginx.conf`) reicht das an die Bridge weiter:

1. In jeder Bridge-Config `provisioning.allow_matrix_auth: true` setzen. Die Bridge prüft den Token der App beim
   Homeserver; das shared secret der Bridges bleibt auf dem Server.
2. In `nginx.conf` je Bridge Container und Port eintragen (wie `appservice.address`), fehlende Bridges weglassen.
3. Im Reverse Proxy `/_matrix/provision` an `127.0.0.1:8009` geben, vor der Regel für `/_matrix`.

Prüfen: `https://example.org/_matrix/provision/whatsapp/v3/capabilities` ohne Token antwortet die Bridge mit
`M_MISSING_TOKEN` (401), nicht Synapse mit `M_UNRECOGNIZED` (404).

### Office-Konverter (optional)

Die App zeigt PDF, CSV, xlsx, Text und Markdown selbst an. Word-, Excel- und PowerPoint-Dateien (doc, docx, xls,
ppt, pptx, odt, rtf …) zeigt sie nur als Text, außer es gibt den Dienst
[omnigram-converter](https://github.com/denny99/omnigram-converter): Er nimmt die Datei, lässt Gotenberg (LibreOffice)
ein PDF daraus machen und schickt es zurück. Er speichert nichts. Einrichten steht in seinem README; kurz:

1. Die Dienste `omnigram-converter` und `gotenberg` aus dessen `docker-compose.example.yml` übernehmen. Gotenberg
   gehört in ein internes Netz ohne Weg ins Internet, nach außen geht nur `omnigram-converter`.
2. **Synapse braucht die Ressource `openid`.** Die App schickt kein Zugangs-Token, sondern ein OpenID-Token; der
   Dienst fragt Synapse per `/_matrix/federation/v1/openid/userinfo`, wem es gehört. Ist die Federation aus (wie in
   dieser Anleitung), einen zweiten Listener nur dafür anlegen und **nicht** nach außen geben:

   ```yaml
   listeners:
     - port: 8008
       # … wie bisher, resources: client
     - port: 8009
       tls: false
       type: http
       bind_addresses: ['0.0.0.0']
       resources:
         - names: [openid]
           compress: false
   ```

   Den Port nicht unter `ports:` veröffentlichen (Host-Port 8009 ist oben der Provisioning-Proxy, das ist etwas
   anderes): der Dienst erreicht Synapse im Docker-Netz. Danach Synapse neu starten und im Dienst
   `MATRIX_HOMESERVER_URL: http://synapse:8009` setzen. Die Federation
   bleibt dabei aus: auf 8009 antwortet nur `openid/userinfo`.
3. Im Reverse Proxy einen Pfad an den Dienst geben, z. B. `https://example.org/_omnigram/converter` →
   `omnigram-converter:8080` (der Dienst nimmt jeden Pfad, der auf `/convert` endet).
4. In der App unter *Einstellungen → Chats → Office-Konverter* `https://example.org/_omnigram/converter` eintragen.

Prüfen: `curl -X POST https://example.org/_omnigram/converter/convert` antwortet `401` mit `M_MISSING_TOKEN`.

### D&D-Studio-Bridge (optional)

Für den Präsentationsmodus mit [D&D Studio](https://github.com/denny99/dnd-character-creator): Die Bridge
`mautrix-dndstudio` (privates Repo, Go, bridgev2) hört dem Spieltisch des Studios zu, wie dessen Discord-Bot, und
spiegelt ihn in einen Raum je Kampagne: Bilder mit Titel, Übergang, Wetter und Effekten, Karten, Clips, Rückblick,
die Erzählung als Nachrichten der Spielleitung und der NPCs, Würfe, Werte und Antwortvorschläge. Was man im Raum
schreibt oder antippt, geht als Zug an den Tisch zurück. Claude leitet dabei ganz normal über das MCP des Studios
(Impro-Modus: ohne Stimme), es braucht kein eigenes Werkzeug.

- **Weg:** Die Bridge verbindet sich von sich aus mit dem Remote-Gate des Studios (Einstellungen des Studios → Remote,
  Port 37642, Schlüssel `X-DnD-Key`); im Studio ist nichts einzutragen. Sie braucht keinen veröffentlichten Port.
- **Einrichten** steht im README der Bridge: Compose-Dienst `dndstudio-bridge` im Netz der anderen Bridges, `setup.sh`
  legt Config, Registrierung und Datenbank an (Relay an, damit auch Mitspieler ohne eigenen Login schreiben können),
  Synapse neu starten.
- **Anmelden** in der App unter „Netze verbinden“ → D&D Studio (Provisioning der Bridge): Gate-Adresse und
  Schlüssel. Zur Not im Chat mit `@dndstudiobot` (`login`); die Nachricht mit dem Schlüssel wird gelöscht.
- **Spieler zuordnen:** Jeder schreibt im Raum `held <Name>` (oder `ich bin <Name>`). Die Bridge trägt die Matrix-ID
  im Studio beim Helden ein (`POST /dnd/table/account`, dieselbe Liste wie die Discord-Konten).
- Die Bühne bauen die Events aus `docs/PRESENTATION_EVENTS.md`; die Bühnenwechsel ohne neues Bild sind Raum-State,
  damit sie am iPhone nicht pushen.
- **Ohne Stimme (Impro) oder mit:** Im Impro-Modus kommt der Text sofort und das Bild hinterher; ohne Impro kommen
  Text, Stimme (eine Sprechblase je Antwort) und Bild zusammen. Der State `com.deltastone.presentation.table` sagt mit
  `doing`, woran die Spielleitung gerade ist; die App zeigt es in der Pille über dem Bild.
- **In einer Gruppe einer anderen Bridge spielen** (Signal, WhatsApp, Google Chat …), für Mitspieler ohne Omnigram:
  1. Relay in der anderen Bridge erlauben: `bridge.relay.enabled: true`, Nachrichtenformat mit dem Namen vorne
     (`m.text: "<b>{{ .Sender.DisambiguatedName }}</b>: {{ .Message }}"`, bei `m.image` ohne „sent an image“),
     Bridge neu starten. Bei mautrix-googlechat (Python) steht der Block `relay:` unter `bridge:` mit
     `$sender_displayname` und `$message`.
  2. Gruppe anlegen (in der App „Neue Gruppe“ auf dem Netz, oder Provisioning `POST /v3/create_group/{type}`).
  3. Im Raum der Gruppe `@dndstudiobot` und `@dndstudio_gm` einladen und `!signal set-relay` (bzw. `!wa …`) schreiben.
  4. In der Config der D&D-Bridge `network.tables: {"<Kampagne>": "<Raum-ID>"}`, Bridge neu starten.
  5. Helden zuordnen: jeder schreibt einmal `held <Name>` in die Gruppe.

  Die Gruppe sieht dann „**SL:** …“ als Text, Szenen als Bild mit Titel, Vorschläge als nummerierte Liste (eine
  Zahl als Antwort wählt), Würfe als Text. Einzelheiten im README der Bridge.

## 4. Push

iPhone und Android gehen getrennte Wege. Richte nur ein, was du brauchst.

### iPhone (Sygnal)

Die App schickt Push über ein eigenes Gateway, das Synapse intern aufruft (nie das Gerät):

1. Im Apple-Developer-Account eine App-Kennung mit Push anlegen und je ein APNs-Zertifikat für Produktion und
   Sandbox erzeugen; jeweils Zertifikat und Schlüssel zusammen als `.pem` nach `data/sygnal/`.
2. `cp sygnal.example.yaml sygnal.yaml`, die App-Kennung eintragen, `docker compose up -d sygnal`.
3. Die IP des Sygnal-Containers muss in `ip_range_whitelist` der `homeserver.yaml` liegen (oben: das ganze
   Docker-Netz `172.16.0.0/12`; enger geht mit einer festen IP).

Was in der Mitteilung steht: Der Server schickt nur Raum- und Event-ID (`event_id_only`), nie Inhalt an Apple.
Auf dem iPhone holt die *Notification Service Extension* (`ios/Notification Service Extension/`) das Event mit
den Zugangsdaten der App, entschlüsselt es und zeigt Absender, Chat und Text. Den Schlüssel nimmt sie aus der
Datenbank der App (App Group). Fehlt er dort (neuer Chat, Schlüsselwechsel), holt sie die ausstehenden
Schlüssel selbst vom Server (`/sync` ab dem Stand der App, ohne ihn zu übernehmen) und entschlüsselt sie mit
dem Geräteschlüssel; die App bekommt dieselben Schlüssel danach wie gewohnt. Dafür linkt die Extension eine
kleine Rust-Bibliothek (`ios/NotificationCrypto/`, vodozemac), die Xcode beim Bauen selbst übersetzt.

### Android (ntfy)

Android bekommt Push über [UnifiedPush](https://unifiedpush.org), ohne Firebase und ohne Google-Konto. Auf dem Handy
hält die App **ntfy** die Verbindung und weckt Omnigram. Synapse schickt die Pushes direkt an den ntfy-Server, Sygnal
braucht es dafür nicht. Auch hier gehen nur Raum- und Event-ID hinaus, den Text holt und entschlüsselt die App selbst.

Den ntfy-Server kannst du dir aussuchen:

- **ntfy.sh**, der öffentliche Server: nichts einzurichten, aber mit Tageslimit und nicht in deiner Hand. Zum
  Ausprobieren gut, weiter bei [Auf dem Handy](#auf-dem-handy).
- **Eigener Server**: ein kleiner Container (rund 25 MB Arbeitsspeicher) mit eigener Adresse, zum Beispiel
  `https://ntfy.example.org`.

#### Eigener ntfy-Server

1. `cp ntfy.example.yml ntfy.yml` und `base-url` auf deine Adresse setzen, **ohne Schrägstrich am Ende**.
2. `mkdir -p data/ntfy && docker compose up -d ntfy`.
3. Im Reverse Proxy `https://ntfy.example.org` an `127.0.0.1:8010` geben, mit WebSockets und **ohne vorgeschaltete
   Anmeldung** (bei Pangolin, Authelia und Ähnlichem für diese Adresse ausschalten): Synapse und das Handy können
   sich dort nicht anmelden. Offen sind nur Themen, die mit `up` anfangen; alles andere lehnt ntfy ab.
4. Synapse muss die Adresse auch erreichen. Zeigt sie bei dir zu Hause auf eine interne IP (eigener DNS-Server),
   gehört diese IP in `ip_range_whitelist` der `homeserver.yaml`; danach Synapse neu starten.

Prüfen:

```bash
curl https://ntfy.example.org/_matrix/push/v1/notify
```

Die Antwort muss `{"unifiedpush":{"gateway":"matrix"}}` sein. Kommt eine Anmeldeseite, ist Schritt 3 noch offen. Ohne
diese Antwort nimmt die App das öffentliche Gateway `matrix.gateway.unifiedpush.org`.

#### Auf dem Handy

Die Reihenfolge zählt, weil Omnigram sich beim Start bei ntfy anmeldet:

1. **ntfy** installieren (Play Store oder F-Droid) und Mitteilungen erlauben.
2. Mit eigenem Server: in ntfy unter *Einstellungen → Standard-Server* deine Adresse eintragen. Ein Konto braucht es
   nicht.
3. ntfy vom Akkusparen ausnehmen: *Android-Einstellungen → Apps → ntfy → Akku → Nicht eingeschränkt*. Samsung,
   Xiaomi und andere beenden die App sonst, und Nachrichten kommen spät oder gar nicht. Bei Samsung ntfy zusätzlich
   aus „Apps im Standby“ heraushalten.
4. Omnigram öffnen (beim ersten Mal anmelden). Es fragt nacheinander nach Kontakten und Mitteilungen, die Mitteilungen
   braucht es. War es schon offen: ganz schließen und neu starten.
5. ntfy schlägt dann oben in seiner Liste WebSockets vor (*Switching to WebSockets …*). Mit *Jetzt aktivieren* spart das
   Akku; der Reverse Proxy muss WebSockets durchlassen. Geht danach nichts mehr, in den ntfy-Einstellungen
   zurückstellen.

In ntfy steht danach ein Abo, dessen Name mit `up` anfängt; nicht löschen. In Omnigram nennen die *Einstellungen →
Benachrichtigungen* den Verteiler `io.heckel.ntfy`. Der Hinweis, dieser Build unterstütze kein Firebase, ist normal.

Zum Testen Omnigram schließen und dir von jemand anderem schreiben lassen. Kommt nichts an:

| Was du siehst | Woran es liegt |
|---|---|
| In ntfy fehlt das `up…`-Abo | Omnigram hat sich nicht angemeldet: neu starten, ntfy muss vorher installiert sein |
| Das Abo zeigt auf ntfy.sh statt auf deinen Server | Standard-Server zu spät eingetragen: Abo in ntfy löschen, Omnigram neu starten |
| Nachrichten kommen erst, wenn man das Handy entsperrt | Akkusparen, siehe Punkt 3 |
| Im Abo in ntfy kommen Einträge an, aber Omnigram zeigt nichts | Mitteilungen für Omnigram nicht erlaubt: *Android-Einstellungen → Apps → Omnigram → Benachrichtigungen* |
| Gar nichts, Abo ist richtig | Synapse erreicht ntfy nicht (Schritt 4 oben) oder `base-url` stimmt nicht genau mit der Adresse überein |

Was Synapse eingetragen hat, zeigt:

```bash
docker compose exec matrix-postgres psql -U synapse -d synapse -c "select app_id, pushkey, failing_since from pushers"
```

Beim Android-Gerät steht als `pushkey` die Adresse `https://ntfy.example.org/up…`; `failing_since` ist leer, solange
alles ankommt.

## 5. Die App für deinen Server bauen

In diesem Repo anpassen:

| Wo | Was |
|---|---|
| `lib/config/setting_keys.dart` → `defaultHomeserver` | deine Domain |
| `lib/config/setting_keys.dart` → `pushNotificationsGatewayUrl` | `http://<sygnal-container>:5000/_matrix/push/v1/notify` (so, wie Synapse Sygnal erreicht) |
| `lib/config/app_config.dart` → `pushNotificationsAppId` | deine App-Kennung (wie in `sygnal.yaml`) |
| `ios/` und `macos/` in Xcode | Bundle-ID und Team auf deine ändern (Runner, Share-Extension, Notification Service Extension) |
| App Group `group.com.deltastone.chat-dev` | durch deine ersetzen: die drei `.entitlements` in `ios/`, `ios/Notification Service Extension/NotificationService.swift`, `lib/utils/matrix_sdk_extensions/flutter_matrix_dart_sdk_database/builder.dart` und `cipher.dart`. Ohne gemeinsame App Group sieht die Extension die Datenbank nicht und Mitteilungen bleiben ohne Text |

Fürs iPhone braucht es einmalig Rust mit den iOS-Zielen. Xcode ruft beim Bauen der Notification Service
Extension `ios/NotificationCrypto/build.sh` auf (Schritt „Build NotificationCrypto“); fehlt Rust, schlägt der
iPhone-Build fehl. Für den Mac braucht es kein Rust.

```bash
brew install rustup && rustup default stable && rustup target add aarch64-apple-ios aarch64-apple-ios-sim
```

Bauen mit Flutter (die Versionen stehen in `pubspec.yaml`):

```bash
flutter pub get
flutter run --release            # oder in Xcode/Android Studio bauen und aufs Gerät installieren
```

Für Android reicht eine APK, die du aufs Handy kopierst (braucht Android SDK, JDK 17 oder 21 und Rust über rustup):

```bash
flutter build apk --debug --target-platform android-arm64
```

Sie liegt danach unter `build/app/outputs/flutter-apk/app-debug.apk`. An der Push-Adresse und der App-Kennung musst
du für Android nichts ändern. Für einen Release-Build brauchst du einen eigenen Signaturschlüssel in
`android/key.properties`.

Die Rust-Bibliothek allein prüfen: `cd ios/NotificationCrypto && cargo test`.

Danach in der App anmelden und unter **Einstellungen → Netze verbinden** jedes Netz verbinden: Die App schreibt
den Bot an und zeigt QR-Code bzw. Anmeldung. WhatsApp und Signal hängen am Handy: Öffne beide regelmäßig auf
dem Telefon, sonst trennen sie irgendwann das verknüpfte Gerät (die App erinnert alle 9 Tage daran).

Was die App selbst einrichtet, ohne dass du etwas tun musst:

- **Keine Mitteilungen für Einladungen von Bridges:** Beim ersten Sync legt sie Push-Regeln an
  (`de.deltastone.bridge_invite.*`), die Einladungen von Bots (`@…bot`) und Ghosts (`@whatsapp_…` usw.) stumm
  schalten. Eigene Regeln mit diesem Namen überschreibt sie nicht.
- **Bot-Chats:** Bei Discord und Google Chat (alte Bridges ohne Provisioning-API) legt „Netze verbinden“ den
  Chat mit dem Bot beim Prüfen an, wenn er fehlt.

## Gruppe löschen tritt auch im Netz aus

In den Configs von WhatsApp und Signal steht `bridge_matrix_leave: true` (unter `bridge:`, Standard ist `false`).
Löscht man in der App eine WhatsApp- oder Signal-Gruppe, tritt man so auch im Netz aus; der Dialog sagt das. Einzelchats
lassen beide Connectoren dabei in Ruhe. Google Chat (alte Python-Bridge) kennt die Einstellung nicht, dort bleibt die
Gruppe bestehen. Wer die Einstellung zurücknimmt, passt `groupLeaveNetworks` in
`lib/pages/chat_list/chat_removal.dart` an.

## Patches

Wo Bridges etwas nicht können, das die App braucht, bauen die Dockerfiles in `bridges/` ein eigenes Image:
gepinnte Upstream-Version, Patch drauf. Beim Aktualisieren einer Bridge die Version im Dockerfile anheben und
prüfen, ob der Patch noch passt (`git apply --check`).

| Bridge | Patch | Was er tut |
|---|---|---|
| WhatsApp, Signal | `messenger-chat-zurueck.patch` | **Gelöschter Chat kommt zurück, aber nur mit einer Nachricht:** upstream holt jedes Ereignis des Netzes (Tippen, Lesebestätigung, Reaktion) einen verlassenen Chat zurück. Der Patch gilt für mautrix-go (nach v0.33.0, ab Commit d011494d) und wird in beiden Dockerfiles per `replace` eingebunden; Signal baut dafür libsignal mit |
| WhatsApp | `messenger-presence.patch` | **Online-Status:** Liest oder tippt man in einem Einzelchat, gilt man 90 s als online und abonniert den Status des Kontakts (WhatsApp meldet ihn nur dann). Schon das Öffnen eines Einzelchats zählt: Die App schickt dann (höchstens alle paar Minuten) das unsichtbare Event `com.deltastone.viewing_chat` in den Raum, ohne Push und ohne Eintrag im Verlauf. Die Bridge setzt ihn als Matrix-Presence auf den Ghost: online oder offline mit `last_seen:<Unix-Sekunden>` als Statusnachricht |
| Telegram | `messenger-presence.patch` | **Online-Status:** Die Bridge setzt den Telegram-Status der Kontakte als Matrix-Presence auf den Ghost: online oder offline mit `last_seen:<Unix-Sekunden>` als Statusnachricht (ohne, wenn der Kontakt ihn verbirgt). Liest oder tippt man in einem Einzelchat, gilt man 90 s als online und die Bridge holt den Status des Kontakts. Verbirgt man selbst „zuletzt online“, meldet Telegram ohne Premium von niemandem eine Zeit |
| Steam | `messenger-left-portals.patch` | **Verlassene Chats bleiben verlassen:** upstream tritt man ihnen bei jedem Neustart wieder bei; eine neue Nachricht holt einen weiterhin zurück. Dazu der Befehl `friends` (ganze Freundesliste in einer Antwort, für die Kontakte der App) und der **Online-Status** der Freunde als Presence ihrer Ghosts (online, abwesend, zuletzt online) |
| Steam | `messenger-left-groups.patch` | **Verlassene Gruppen verschwinden:** Gruppen, aus denen man in Steam ausgetreten ist, löscht die Bridge beim nächsten Start samt Kanälen; upstream legt Gruppen nur an, und Steam meldet den Austritt nicht |
| Steam | `messenger-sync-dms.patch` | **Alte Chats holen:** Befehl `sync-dms [Tage]` (Vorgabe 180) legt für jeden Freund, mit dem es in der Zeit Nachrichten gab, einen Chat an; der Backfill holt den Verlauf. Upstream entsteht ein Chat erst mit der nächsten Nachricht. Etwa eine Sekunde je Freund |
| Steam | `messenger-rich-presence.patch` | **Spielstatus lesbar:** Der C#-Dienst (`steamkit-service`) löst Rich-Presence-Vorlagen mit Variablen wie `%game:mode%` auf (Counter-Strike 2: „Competitive - Dust II [ 7 : 12 ]“ statt `{#gamemode_%game:mode%} …`). Bleibt etwas unaufgelöst, zeigt das Thema nur das Spiel oder den fertigen Text, den das Spiel unter `status` mitschickt. Dafür baut das Dockerfile auch den C#-Dienst (.NET SDK 10), nicht nur das Go-Programm |
| Mail | `strato.patch`, `login.patch`, `sentfolder.patch`, `body.patch`, `kontakte.patch` | Strato-Server erkennen, Login in einer Zeile, Gesendet-Ordner suchen, HTML-Mails richtig dekodieren, **ein Chat je Kontakt** statt je Mail-Verlauf (Betreff in jeder Nachricht, Antworten werden Mail-Antworten, gelesen/gelöscht wird per IMAP oder bei Gmail-OAuth-Konten per Gmail-API abgeglichen, Anhänge auch bei Gmail-API-Konten), verlassene Räume wie bei Steam; **Chat verlassen legt alle Mails des Chats in den Papierkorb** (setzt `bridge_matrix_leave` fest an); **Entwürfe**: der getippte, nicht gesendete Text eines Mail-Chats (Event `com.deltastone.mail.draft`) liegt als Entwurf im Postfach; **Sammeladressen** (noreply, notifications …) bekommen je echtem Absender einen eigenen Ghost und Chat, Antworten gehen an Reply-To; **Mail-Gruppen anlegen** über die Provisioning-API (`create_group`, dafür mautrix-go v0.26.1); **Chat leeren** legt die Mails bis zum Leeren in den Papierkorb (Provisioning-API `clear_chat`, Body `room_id` und `before_ts` in ms); **mehrere Dateien mit Text als eine Mail** (die App markiert die Teile mit `com.deltastone.mail.batch`, der Text ist die Bildunterschrift der letzten Datei); **Signatur je Postfach** (Provisioning-API `mail_settings?login_id=…`, Body `signature`, steht unter jeder gesendeten Mail vor dem Zitat); **gelesene Mails in den Papierkorb** als Einstellung je Nutzer (`mail_user_settings`, Body `trash_on_read`, eigene Tabelle `matrimail_user_settings`); Lesebestätigungen setzen `\Seen` wirklich (mautrix v0.26.1 hielt jede Mail für eine eigene); **Verlaufskette der Mail bleibt im Event** (frühere Stufen werden nicht mehr aus Text und HTML gestrippt, die App rendert sie eingeklappt als Zeitleiste) |
| Google Chat | `fix_world_sections.py`, `retry_initial_backfill.py` | Fix für [mautrix/googlechat#119](https://github.com/mautrix/googlechat/issues/119) (keine Räume nach Neustart) und erneuter Versuch, wenn der erste Abruf des Verlaufs scheitert |

## Was die App ohne Server-Patch kann

- Personen-Chats, Kontakte, Zusammenführen, Filter: alles in der App (Kontodaten `com.deltastone.contacts`).
- Telegram: in der App vorbereitet, Bridge `mautrix-telegram` mit Bot `telegrambot` genügt.
- Status: Matrix-Nutzer liefern ihn von selbst, WhatsApp, Telegram und Steam mit Patch; Signal, Discord, Google Chat und Mail gar nicht.

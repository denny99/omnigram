# Homescreen-Widgets: Datenformat (Version 1)

Die App schreibt, Widgets lesen. `lib/home_widgets/` baut aus den Chats eine Datei, SwiftUI
(`ios/Omnigram Widgets/`) und Kotlin (`android/…/widgets/`) zeichnen sie nur. Texte sind fertig übersetzt, Farben
fertig gerechnet, Adressen zum Antippen fertig gebaut.

Beispiel und gemeinsame Testdatei: `test/fixtures/home_widgets/snapshot_v1.json`. Dart-, Swift- und Kotlin-Tests lesen
dieselbe Datei.

## Ablage

| | iOS | Android |
|---|---|---|
| Ordner | `<App Group group.com.deltastone.chat-dev>/widgets/` | `<filesDir>/widgets/` |
| Snapshot | `snapshot.json` | `snapshot.json` |
| Bilder | `avatars/<name>` | `avatars/<name>` |
| Netz-Logos | `logos/<name>` | `logos/<name>` |
| Nachträge aus Pushes | `pushes/<hash>.json` | entfällt, siehe „Nachträge“ |
| Anderswo gelesen | `reads.json`, schreibt das Widget, löscht die App | entfällt, siehe „Gelesen“ |

- Der Snapshot wird daneben geschrieben und umbenannt. Er ist nie halb fertig.
- iOS: Ordner mit Dateischutz `completeUntilFirstUserAuthentication`. Strenger geht nicht, sonst können Extension und
  Sperrbildschirm bei gesperrtem Gerät nicht lesen.
- Bilder sind beliebig groß und nicht rund. Vor dem Anzeigen auf die nötige Größe verkleinern (Widgets haben etwa
  30 MB Speicher) und rund beschneiden.
- Ein Zugriffstoken steht nie in diesen Dateien.

## Regeln für Leser

- Unbekannte Felder und fehlende Abschnitte sind erlaubt. Fehlt die Datei oder ist `version` größer als 1: Zustand
  „nicht angemeldet“ zeigen.
- Alle Zeiten sind Millisekunden seit Epoch (UTC). Relative Angaben („vor 5 min“) rechnet das Widget selbst, mit der
  Sprache aus `locale`.
- Farben sind `#RRGGBB`.
- `null` heißt „gibt es nicht“ oder „darf nicht gezeigt werden“. Das Widget entscheidet nichts über Datenschutz.
- Auf iOS bekommen `title`, `preview` und Bilder `privacySensitive()`.

## Aufbau

```
version        1
generatedAt    Zeit des Schreibens
state          "ready" | "loggedOut"; bei loggedOut fehlen alle Abschnitte außer colors und strings
privacy        "full" | "names" | "counts"
locale         Sprache der App, z. B. "de"
colors         { light: {…}, dark: {…} }
strings        fertige Texte, Schlüssel siehe Fixture
unread         { chats, mentions, rooms, times }  zählt wie der Tab „Chats“ (countsAsUnreadChat), aber je Person einmal;
               rooms: alle Räume dahinter als "<konto>|<raum-id>", ohne Namen, für die Nachträge
               times: { "<konto>|<raum-id>": Zeit | null }, nur die ungelesenen davon, siehe „Gelesen“
filters        [ { id, title } ]    Auswahl für das Chat-Widget, in dieser Reihenfolge
chats          [ Zeile ]            neueste zuerst; enthält die neuesten je Filter
people         [ Zeile ]            Personen zur Auswahl, Favoriten zuerst, dann neueste
spaces         [ Kachel ]           oberste Ebene, Reihenfolge der App
birthdays      [ Geburtstag ]       nächste zuerst
networks       [ Netz ]
reminder       { title, time } | null
gaming         { updatedAt, friends: [ Freund ], voice: [ Kanal ] } | null
tables         [ Spieltisch ]       alle Runden, neueste zuerst
table          Spieltisch | null    der neueste mit kind "stage", nur für die Live-Anzeige
home           Zuhause | null
```

### `privacy`

| Wert | Zeilen, Personen, Spaces, Geburtstage, gaming, tables, table | `preview` | home |
|---|---|---|---|
| `full` | ja | ja | ja |
| `names` | ja | immer `null` | ohne `notice.text` |
| `counts` | leer bzw. `null` | – | `null` |

`unread`, `networks` und `reminder` gibt es immer. `strings.hidden` ist der Hinweis für leere Listen bei `counts`.

### Zeile (`chats`, `people`)

| Feld | |
|---|---|
| `id` | `<konto>\|<schlüssel>`, stabil, für die Auswahl in der Widget-Einstellung |
| `client` | Name des Kontos in der App |
| `roomIds` | alle Räume der Zeile; eine Person hat mehrere, ein Push nennt nur einen |
| `title` | Name |
| `preview` | letzte Nachricht oder `null` |
| `noPreviewRooms` | Räume, aus denen nie eine Vorschau kommen darf, auch nicht per Push (selbstlöschend, „einmal lesen“, noch nicht geladen) |
| `time` | Zeit der letzten Nachricht |
| `unread` | Zahl für das Abzeichen, 0 = gelesen, mindestens 1 bei „als ungelesen markiert“ |
| `mention`, `muted`, `favourite` | bool |
| `network` | Logo am Bild (`logos/<network>.png`) oder `null` |
| `filters` | IDs aus `filters`, zu denen die Zeile gehört (ohne `all` und `unread`) |
| `avatar` | Dateiname unter `avatars/` oder `null` |
| `initials`, `tint` | Ersatz ohne Bild: Buchstaben, `{ background, foreground }`; `tint` `null`: `primaryContainer`/`onPrimaryContainer` |
| `url` | Ziel beim Antippen |

Filter: `all`, `unread` (= `unread > 0`), `mail`, `mail:<adresse>`, `claude`, `space:<konto>|<raum-id>`. Ist ein
gewählter Filter nicht mehr in `filters`, gilt `all`.

### Kachel (`spaces`)

`id` (`<konto>|<raum-id>`), `client`, `title`, `unread` (ungelesene Chats darin), `avatar`, `initials`, `tint`, `url`.

### Geburtstag

`title`, `month`, `day`, `year` oder `null`, `avatar`, `initials`, `tint`, `url`. Wer am 29. Februar geboren ist,
feiert ohne Schaltjahr am 28.

### Netz

`id`, `title`, `logo`, `client`, `state` (`connected`, `disconnected`, `unknown`), `checkedAt` oder `null`, `slug` für
die Provisioning-API oder `null` (Discord, Google Chat: nur gespeicherter Stand, nie selbst nachfragen).

### Freund und Kanal (`gaming`)

- Freund: `title`, `game` oder `null` (spielt nicht), `client`, `roomId`, `avatar`, `initials`, `tint`, `url`. Alle
  Steam-Chats stehen drin, damit das Widget ihr Raum-Thema selbst nachladen kann; gezeigt werden nur die mit `game`.
- Kanal: `title`, `people` (Namen), `client`, `roomId`, `url`, `joinUrl` (`ts3server://…`) oder `null`.
  Unter Android öffnet das Widget TeamSpeak direkt. Auf dem iPhone geht ein `Link` immer an Omnigram, dort öffnet die
  Zeile den Chat mit dem Beitreten-Knopf.

### Spieltisch (`tables`, `table`)

| Feld | |
|---|---|
| `kind` | `stage`: eigener Raum der D&D-Bridge, mit Werten. `chat`: Runde in der Gruppe eines anderen Netzes (Signal, WhatsApp …), dort gibt es nur, was geschrieben steht |
| `title`, `client`, `roomId`, `url` | wie bei einer Zeile |
| `updatedAt` | letzte Nachricht im Raum |
| `unread` | ungelesene Nachrichten, 0 = gelesen |
| `paused`, `doing` | wie in `PRESENTATION_EVENTS.md`, Text zu `doing` in `strings["doing.<wert>"]`; bei `chat` immer `false`, `""` |
| `spotlight` | `{ who, ask }` oder `null`; bei `chat` immer `null` |
| `heroes` | `[ { name, foe, values: [ { label, value, low } ], conditions } ]`; bei `chat` leer |
| `scene` | Titel des letzten Szenenbilds oder `null`; bei `stage` immer `null` |
| `line` | das Letzte, was die Spielleitung schrieb, eine Zeile, oder `null`; bei einem Angebot die Frage. Nennt die nur, wer wählt („Eli:“), der Text davor |
| `offer` | `{ options }`: Die Spielleitung wartet auf eine Wahl (`strings.offer`), noch hat niemand geantwortet. Bei `names` und nach einem Push sind `options` leer |

Das Widget zeigt alle Runden als Übersicht oder eine fest gewählte. Gibt es nur eine, zeigt es sie im Detail.

Woran die App eine Runde in einer fremden Gruppe erkennt, steht in `lib/presentation/foreign_table.dart`.

**Live-Anzeige:** Aus `table` entsteht auf dem iPhone eine Live Activity (`TableActivities.swift`, Regeln in
`TableActivityState.swift`), unter Android eine laufende Mitteilung (`HomeWidgetTableNotification.kt`, Regeln in
`HomeWidgetTableLive.kt`), ab Android 16 QPR1 als „Live Update“. Dieselben Regeln auf beiden:

- Sie beginnt nur bei offener App, wenn der Nutzer sie erlaubt, `privacy` nicht `counts` ist und `updatedAt` höchstens
  15 min alt ist.
- Jeder `reload` zieht sie nach. Auf dem iPhone heißt das: nur, solange die App läuft; einen Push dafür gibt es nicht.
- Sie endet 60 min nach `updatedAt`, ohne Tisch, bei `counts` und abgemeldet.
- Weggewischt kommt sie erst wieder, wenn der Tisch 3 h ruhte.

### Zuhause (`home`)

`url`, `notice` `{ text, time, url }` oder `null`, `status` oder `null`:
`{ updatedAt, pvWatts, batteryPercent, lightsOn, coversOpen, climate: [ { name, current, target } ], exposed }`. Zahlen
können `null` sein.

## Antippen

`com.deltastone.chat-dev://widget/<ziel>?…`, aufgelöst von `homeWidgetRoute` (`lib/home_widgets/home_widget_link.dart`):

| Ziel | Parameter | Öffnet |
|---|---|---|
| `room` | `id`, `client` | den Chat, bei Personen den Personen-Chat |
| `person` | `key`, `client` | eine Person ohne Chat (Schlüssel aus `newChatKey`) |
| `space` | `id`, `client` | die Chatliste im Space |
| `chats` | | die Chatliste |
| `new` | | „Neuer Chat“ |
| `networks` | | Einstellungen → Netze |

`…://chat/` ist für Einladungslinks vergeben, `matrix:` verliert das Konto.

iOS reicht die Adresse in der laufenden App selbst an den Router; beim Start der beendeten App hebt `HomeWidgetsPlugin`
(`AppDelegate.swift`) sie auf, bis die App sie mit `takePending` abholt. Android: ausdrücklicher Intent an `MainActivity` mit `ACTION_VIEW`. Läuft
die Engine schon ohne Activity (nach „Zurück“ oder einem Push), hebt die native Seite die Adresse auf, bis die App sie
mit `takePending` abholt.

## Kanal `com.deltastone.chat/home_widgets`

| Richtung | Methode | |
|---|---|---|
| Dart → nativ | `directory` | legt den Ordner an, liefert den Pfad |
| Dart → nativ | `reload` | alle Widgets neu zeichnen, dazu Live-Anzeige und (iPhone) das Steuerelement „Chat mit …“ |
| Dart → nativ | `takePending` | aufgehobene Adresse oder `null`, nur einmal |
| nativ → Dart | `open` | Adresse, während die App läuft (Android ohne Activity, iPhone aus dem Control Center) |

Android registriert den Kanal an der Engine, nicht an der Activity, sonst fehlt er nach einem Push.

## Nachträge

Zwischen zwei Starts der App halten Pushes die Liste frisch.

**iOS:** Die Notification Service Extension schreibt je Nachricht eine Datei `pushes/<hash>.json` (daneben schreiben,
umbenennen) und ruft `WidgetCenter.reloadAllTimelines()`. Eine Datei je Nachricht, damit sich App und Extension nie
überschreiben.

```json
{"version": 1, "client": "…", "roomId": "!…", "eventId": "$…", "time": 1766692800000, "title": "…", "preview": "…", "text": true, "offer": false}
```

`preview` setzt sie nur, wenn der Snapshot `privacy: "full"` sagt und der Raum nicht in `noPreviewRooms` steht; `title` nur bei
`full` und `names`. Fehlt der Snapshot oder die Zeile, gibt es keine Vorschau, ebenso
bei einer Nachricht mit `com.deltastone.delete_on_read: true` im Inhalt. Bearbeitungen (`m.replace`) sind
keine neue Nachricht und bekommen keinen Nachtrag. Bei `counts` steht nur Raum, Event und
Zeit darin.

**Zusammenführen** (Swift im Widget, Dart für Android):

1. Zeile suchen: gleiches `client`, `roomId` in `roomIds`.
2. Zählt nur, wenn `time` größer ist als die der Zeile im Snapshot. Sonst kennt die App die Nachricht schon.
3. Je zählender Nachricht `unread + 1`. War die Zeile gelesen und nicht `muted`, steigt `unread.chats` um 1.
   Steht die Zeile nur in `people`, kommt sie damit auch in `chats` dazu. War sie gelesen, steigt auch `unread` der
   Spaces aus ihren `filters`.
4. `time` und `preview` kommen von der neuesten zählenden Nachricht; ist deren `preview` `null`, wird die Vorschau
   `null`, nie bleibt die alte stehen.
5. Ohne passende Zeile zählt der Nachtrag nur, wenn `time` größer als `generatedAt` ist. Mit `title` kommt eine neue
   Zeile dazu (Schlüssel `<client>|<roomId>`, ohne Bild, ohne Filter). `unread.chats` steigt um 1, wenn der Raum weder
   in `unread.rooms` steht noch schon durch einen anderen Nachtrag zählt.
6. `chats` danach neu sortieren, neueste zuerst. `people` bekommt dieselben Werte, behält aber seine Reihenfolge.
7. Kommt eine Nachricht aus dem Raum eines Spieltischs (`tables` und `table`) und ist sie neuer als `updatedAt`: Ihre
   Zeit wird `updatedAt`, `unread + 1` je Nachricht. Für den Rest zählen nur Nachrichten mit `text`, denn Stimme und
   Bild der Spielleitung gehören zu dem, was sie davor schrieb:
   - Die neueste entscheidet über `offer`: mit `offer` `{ options: [] }`, sonst `null` (sie beantwortet das Angebot
     oder löst es ab).
   - Beginnt `preview` mit `SL: `, wird der Rest zu `line`, bei einem Angebot nur bis vor ` 1. `; es gilt die neueste.
     Bleibt beim Angebot nur ein Name übrig (höchstens 40 Zeichen, am Ende `:`), bleibt `line`, wie es war.

   Danach `tables` neu sortieren.

`text` heißt `m.text` oder `m.notice`; `offer` heißt, der Text endet mit `(Zahl oder eigene Worte)`
(`ForeignTable.offerEnd`).

Die App löscht beim Schreiben jeden Nachtrag, dessen Raum sie mit mindestens dieser Zeit kennt, und alles, was älter
als einen Tag ist.

**Android:** Dort läuft bei einem Push ohnehin Dart. `applyPushEntry` führt den Eintrag nach denselben Regeln direkt in
`snapshot.json` zusammen. Meldet der Server, dass anderswo gelesen wurde, setzt `applyHomeWidgetRead` die Zeilen zurück,
deren Räume alle gelesen sind. Das iPhone erfährt davon erst, wenn die App wieder läuft.

## Selbst nachladen (nur iOS)

Das Widget darf mit den Zugangsdaten aus dem Schlüsselbund (`client_data_<konto>`, Gruppe
`group.com.deltastone.chat-dev`) lesen, nie schreiben und nie das Token erneuern. Schlägt etwas fehl, bleibt der Stand
aus dem Snapshot mit `strings.updated`.

- Steam: `GET /_matrix/client/v3/rooms/<raum>/state/m.room.topic`, höchstens 20 Räume.
- TeamSpeak und Zuhause: die State-Events unten, Spieltische mit `kind` `stage`: `com.deltastone.presentation.status`, `.spotlight`,
  `.table`. Mit `?format=event`, denn der Absender muss stimmen: der Bot der Bridge, am Spieltisch der Absender des
  Raum-Markers `com.deltastone.presentation`.
- Netze: `GET /_matrix/provision/<slug>/v3/whoami?user_id=…`, nur mit `slug`.
- Gelesen: `GET /_matrix/client/v3/notifications?limit=200`, eine Anfrage je Konto, nur wenn etwas ungelesen ist.
- 404 heißt nur mit `M_NOT_FOUND` „nicht gesetzt“, Weiterleitungen werden abgelehnt (das Token bleibt beim Homeserver).

### Gelesen (nur iOS)

Liest man auf einem anderen Gerät, schickt Sygnal nur die Zahl fürs App-Symbol. Weder die App noch die Extension wachen
davon auf. Darum fragen Chats, Personen, Spaces, Ungelesen und Spieltisch vor dem Zeichnen selbst nach
(`HomeWidgetReads.swift`), 10 min später wieder, wenn die neueste ungelesene Nachricht höchstens eine Stunde alt ist,
sonst nach 30 min.

- Belegt ist „gelesen“ nur durch eine Nachricht, die das Widget kennt (Zeit aus `times` oder einem Nachtrag) und die der
  Server nicht mehr als ungelesen führt. Dann ist auch alles davor gelesen, übrig bleiben die Nachträge danach.
- Synapse wirft Einträge nach einem Tag weg, auch ungelesene. Ältere Nachrichten als 23 h belegen darum nichts.
- Hat ein Raum Lesebestätigungen mit und ohne `thread_id`, stimmt `read` nicht. Synapse löscht gelesene Einträge aber
  binnen 30 s, dann fehlen sie.
- `times` ist `null`, wenn die letzte Nachricht nichts belegt: von Hand als ungelesen markiert oder ohne Mitteilung.
- Eine Zeile ändert sich erst, wenn alle ihre ungelesenen Räume belegt sind. Gezählt wird nur nach unten.
- Das Ergebnis steht in `reads.json` (`{ "<konto>|<raum-id>": { upTo, at } }`), sonst käme ohne Netz die alte Zahl
  zurück. Es gilt, solange `at` neuer als `generatedAt` ist.
- Nicht `/sync`: Synapse rechnet dafür alle Räume durch (400 Räume: 400 ms statt 3 ms) und hält die Antwort zwei
  Minuten im Cache. Mit `since` bestätigte es zudem Schlüssel, die die App noch nicht hat.

## Neue State-Events der Bridges

Beide unverschlüsselt, `state_key` `""`, vom Bot der Bridge gesetzt. Die App glaubt ihnen nur dann.

- `com.deltastone.zuhause.status` im Chat „Zuhause“:
  `{ updated, pv_watts, battery_percent, lights_on: [], covers_open: [], climate: [ { name, current, target } ], exposed: [] }`.
  Matrix verbietet Kommazahlen in Events: Temperaturen stehen als Text (`"21.5"`), alles andere ganzzahlig.
  `updated` ist die letzte Änderung, nicht die letzte Abfrage: Ein ruhiges Haus darf Stunden alt sein.
- `com.deltastone.teamspeak.clients` im Raum des Kanals: `{ updated, clients: [ "Name" ] }`

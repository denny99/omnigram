# mautrix-googlechat mit Fix für mautrix/googlechat#119 (Stand 14.12.2026 noch nicht gemergt).
# Ohne Fix fragt die Bridge nach Login und Neustart Google ohne Chat-Bereiche ab, bekommt eine
# leere Liste und legt keine Räume an. Der Fix schickt wie im Pull Request immer eine
# Seitengröße mit. Sobald upstream ein Image mit dem Fix hat, kann dieser Ordner weg.
# retry_initial_backfill.py holt einen gescheiterten ersten Abruf des Verlaufs beim Start nach.
# fix_custom_emoji.py zeigt eigene Emojis aus Google Chat als Bild statt als „?“.
# fix_group_names.py übernimmt die Namen umbenannter Gruppenunterhaltungen.
# fix_notices_and_read.py schickt Meldungen (abgemeldet) in den Bot-Chat, in dem man ist, und setzt
# „gelesen“ auch in Chats mit Google-Chat-Apps.
FROM dock.mau.dev/mautrix/googlechat:a835bccd269eace6c28196a3f869eb1fb3c8acf7-arm64
COPY fix_world_sections.py retry_initial_backfill.py fix_custom_emoji.py custom_emoji.py \
    fix_group_names.py fix_notices_and_read.py /tmp/
RUN python3 /tmp/fix_world_sections.py && python3 /tmp/retry_initial_backfill.py \
    && python3 /tmp/fix_custom_emoji.py && python3 /tmp/fix_group_names.py \
    && python3 /tmp/fix_notices_and_read.py \
    && rm /tmp/fix_world_sections.py /tmp/retry_initial_backfill.py /tmp/fix_custom_emoji.py /tmp/custom_emoji.py \
        /tmp/fix_group_names.py /tmp/fix_notices_and_read.py

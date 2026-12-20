# Presentation chats and answer suggestions (Matrix events)

Version 1. Omnigram turns a room into a **stage** when it carries the marker below: pictures with a slow drift,
transitions, title cards, weather and effects, maps, clips, recaps and credits on top, the narration below. The first
source is the D&D Studio bridge (`mautrix-dndstudio`), whose field names mirror the Studio table's `/dnd/table/show`
payload. Any other source (for example a slide deck) can send the same events.

Every block is JSON in an event's `content`. Ignore unknown fields; missing fields mean the default.

## 1. Room marker (state)

Type `com.deltastone.presentation`, state_key `""`:

```json
{ "version": 1, "kind": "dnd-studio", "presenters": ["@dndstudiobot:example.org"], "ghost_prefix": "@dndstudio_" }
```

- Omnigram trusts the marker only if its sender has power level ≥ 50 in the room.
- It trusts the presentation blocks below only from senders in `presenters` or whose ID starts with `ghost_prefix`
  (at least 3 characters, starting with `@`). Anything else is an ordinary event.
- `kind` names the source; all kinds are drawn the same way.

## 2. A scene with a picture or clip

An ordinary `m.image` (or `m.video`) with `file` (encrypted) or `url`, `info` with `w`, `h`, `mimetype`; `body` is the
title or file name. Other clients just show the picture. Added:

```json
"com.deltastone.presentation.scene": {
  "id": "…", "title": "The bridge of Archet", "text": "", "show_text": false,
  "transition": "fade", "effect": null, "weather": "rain",
  "overlay": null, "fx": null, "still": false,
  "depth": { "url": "mxc://…" }
}
```

| Field | Values | Meaning |
|---|---|---|
| `transition` | `fade` (default), `black`, `title` | how this scene comes in: crossfade 0.6 s; 0.75 s to black; black, title card 2.5 s, then the scene |
| `effect` | `shake`, `flash`, null | one-shot on arrival (0.55 s / 0.7 s) |
| `weather` | `rain`, `snow`, `ash`, `fog`, `none` | stays until set again; a missing field keeps it, `none` ends it |
| `overlay` | `blood`, `water`, `mud`, `cracks`, `frost`, `<own name>`, null | lens overlay for this picture only |
| `fx` | `{tint: "#rrggbb", glow, grain, flicker, aberration, pulse: 0..1, particles: glow\|sparks\|dust}` | building blocks of an own overlay |
| `still` | bool | no drift, no parallax |
| `depth` | `{url}` or `{file}` | greyscale depth map (light = near) for 2.5D parallax |
| `text`, `show_text` | | scene text, shown over the picture only with `show_text` |

Extra fields (all optional):

- `map`: `{name, image: {url|file, info}, markers: [{name, x, y, avatar?, npc, fan?, stand?}], places: [{name, x, y}],
  places_off, fog: ["0101…", …], big}`. x and y in percent of the map; `fog` rows over the map's squares, `1` revealed.
  Without `big` a small map card sits in a corner; with `big` the map fills the stage.
- Clips (`m.video`): `loop`, `after: {url|file, info}` (the picture shown when the clip ends; else its last frame).
- `slides: [{image, seconds, title?}]` and `recap` (heading "Previously"): pictures crossfading one after another;
  the last stays.
- `credits: {title?, heroes: [], npcs: [], places: [], lines: []}`: a roll over the darkened picture.

## 3. Stage without a new picture (state)

`com.deltastone.presentation.stage`, a **state event** with state_key `""` (unencrypted, so it never pushes or counts
as unread), with the same fields as the block above and:

- `clear: true`: empty stage, weather and overlay off;
- `keep: true`: same picture, only weather, overlay, title or map markers change (markers glide 0.8 s);
- neither and no picture: a text scene (title and text large on black).

## 4. Current stage

The latest trusted scene (`m.image`/`m.video` with the block, or the stage state event), by time. Weather comes from the
latest event that has the field, since the last `clear`. On open Omnigram walks the timeline back (a few hundred
events) and uses the room state; nothing animates then.

## 5. Narration

One message per answer of the game master (one `say_line` call), from the game master's ghost (`@dndstudio_gm`). The
answer's parts (narrator, an NPC's quote, narrator …) are sections of it:

```json
{
  "msgtype": "m.text",
  "body": "Die Tür knarrt.\n\nHorst: „Wer da?“\n\nStille.",
  "format": "org.matrix.custom.html",
  "formatted_body": "<p>Die Tür knarrt.</p><p><strong>Horst</strong>: „Wer da?“</p><p>Stille.</p>",
  "com.deltastone.presentation.line": {
    "who": "",
    "seconds": 6.4,
    "parts": [
      {"who": "", "text": "Die Tür knarrt.", "avatar": null, "seconds": 2.1},
      {"who": "Horst", "text": "Wer da?", "avatar": "mxc://…", "seconds": 2.2},
      {"who": "", "text": "Stille.", "avatar": null, "seconds": 2.1}
    ]
  }
}
```

- `body`/`formatted_body` are for other clients. Omnigram shows one bubble with the sections: a narrator section
  plain, an NPC section under a small label row (`avatar`, the NPC ghost's portrait, else the initial, and the name).
- `who` on top is the speaker of a line with one part (`""` for the narrator, and for several parts); `seconds` is the
  sum of the parts'.
- In full screen the parts show one after another as subtitles, each for its `seconds`, with its speaker.
- **With voice** (the campaign is not in impro mode): `m.audio` with the same block, `body` the text as a caption
  (MSC2530), `filename` `antwort.wav`, `info.duration` in ms, the audio of the whole answer. The parts' `seconds` are
  then the spoken lengths. Omnigram shows the text bubble with a small play button; full screen plays it by itself
  for an answer that arrived while it was open (mute button in its top bar).
- Older events without `parts` (an `m.text` per line, also from an NPC's ghost, block `{"who", "seconds"}`) still show
  as before.

## 6. Dice

`m.notice`, `body` as a text line (`🎲 Brór – Perception: 14 [12] (success)`, dropped dice between tildes), plus
`"com.deltastone.presentation.roll": {system, who, label, dice: [{sides, value, kept}], total, ok, verdict}`.
Omnigram flickers the dice for 1.2 s + 90 ms per die, then shows the result for 8 s.

## 7. Values, spotlight, table (state, state_key `""`)

- `com.deltastone.presentation.status`: `{entries: {"Brór": {values: {"HP": "18/22"}, conditions: [], foe: false}}}`.
  A life value (HP, TP, LP, Leben, Ausdauer, Health) at 25 % or less adds a pulsing red frame.
- `com.deltastone.presentation.spotlight`: `{who, ask, avatar?}`; an empty `who` means none.
- `com.deltastone.presentation.table`: `{paused, doing}`. `doing` says what the presenter is busy with: `speaking`, `drawing`, `sound`, `writing`, `reading`, `thinking`, or `""` for nothing. Clients show it in place of the plain typing pill.
- The game master's ghost typing shows as "the game master is writing …".

## 8. Finds

`m.image` or `m.text` with `"com.deltastone.presentation.find": {title, text}`.

## 9. Answer suggestions (any chat)

On a message (usually `m.notice`), or as the state event `com.deltastone.suggestions` (state_key `""`) to take an
offer away:

```json
"com.deltastone.suggestions": {
  "id": "17",
  "entries": [
    { "for": null, "label": "", "ask": "What do you do?", "options": ["Cross the bridge", "Wait", "Go back"] },
    { "for": "@marvin:example.org", "label": "Brór", "ask": "Brór, do you strike?", "options": ["Yes", "No"] }
  ]
}
```

- `for`: the Matrix ID an entry is meant for, null for everyone; `label` the hero's name; 1–4 options. A free answer is
  always possible.
- The current offer is the latest event with this block from a trusted sender (outside presentation rooms: from
  anyone but me). `entries: []` takes it away. An entry is done once I answered it after the offer (for-everyone
  entries: once anyone did).
- A block on a text message ends its `body` with a numbered list, so other clients show the options too.
- Answer: an ordinary `m.text` with the option's text as `body` and
  `"com.deltastone.suggestion_reply": {"id": "17", "entry": 0, "option": 1}` (`option` counts from 1). A free answer
  has no block.
- Omnigram shows the open entries meant for me or everyone as chips above the composer.

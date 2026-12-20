<!--
SPDX-FileCopyrightText: 2019-Present Christian Kußowski
SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
SPDX-FileCopyrightText: 2026-Present Denny Preis

SPDX-License-Identifier: AGPL-3.0-or-later
-->

# Omnigram

*One Messenger To Rule Them All.*

A personal fork of [FluffyChat](https://github.com/krille-chan/fluffychat) by Christian Kußowski and contributors.

FluffyChat is a great Matrix client. This fork bends it towards one specific idea: **one chat per person, no matter
which network they write on.** WhatsApp, Signal, Telegram, Discord, Google Chat, Steam, e-mail and TeamSpeak come
in through [mautrix](https://github.com/mautrix)-style bridges on your own Matrix server, and the app puts them
back together around the people.

It is opinionated: iOS and macOS are the main platforms, and many features assume your own Matrix server with the
bridges in [`server/`](server/README.md). To run it with your own server and identifiers, see
[docs/BUILD_YOUR_OWN.md](docs/BUILD_YOUR_OWN.md). The texts this fork adds come in English and German; other
languages show them in English.

**This is not FluffyChat and not affiliated with it.** For everything that is not listed below (the Matrix client
itself, installation, translations, community, bug reports about the base app) please go to the original:

- Code and issues: https://github.com/krille-chan/fluffychat
- Website and downloads: https://fluffychat.im
- Translate: https://hosted.weblate.org/projects/fluffychat/
- Community: https://matrix.to/#/#fluffy-space:matrix.org
- Support the original developer: https://de.liberapay.com/KrilleChritzelius

## What this fork changes

### One chat per person

- **Person chat** replaces the single-room chat: all rooms of one person (across networks and bridges) show as one
  conversation, each message marked with the logo of its network.
- **Channel picker in the composer** decides which network a message goes out on; networks without a chat yet show
  as faded logos and start one on demand. A message that did not get through can be sent again over another channel.
- **Contact card** above the chat: networks, phone numbers and e-mail addresses (merged with the device address
  book), online status, "last seen", the Steam game being played, and media and files from all of the person's chats.
- **Merge and split people:** the app joins chats by address book entry and number, suggests people with the same
  name, and takes wrongly merged ones apart again. It can write a new number or address back to the address book.
- **Contacts tab** with filters per network, also the start page for a new chat. Starts chats by phone number
  (WhatsApp, Signal, Telegram) or e-mail address, Steam friends without a chat included.
- Calls and SMS through the phone from the chat header and the navigation bar.

### Networks and bridges

- **Connect networks in the app** through the bridges' provisioning API, with readable login texts; Google Chat and
  Discord sign in through a built-in browser. A bridge health view helps with debugging.
- Networks: WhatsApp, Signal, Telegram, Discord, Google Chat, **Steam**, **TeamSpeak** (with a button that joins the
  voice channel), **e-mail / Gmail** and **Zuhause**, a Home Assistant bridge.
- **New group on any network:** pick where the group lives, and the app creates it there if the bridge can; mail
  groups take addresses and a mailbox.
- **Claude Code sessions as chats:** with the bridge [mautrix-claudecode](https://github.com/denny99/mautrix-claudecode)
  (its own repository) and its Claude Code mod, every local Claude Code session is a chat; a reply there becomes the
  next prompt. Each session stays a separate chat with a Claude Code badge.
- **Presentation chats:** a room can be a stage. Pictures fill the top of the chat with a slow Ken Burns drift,
  crossfades and title cards, weather (rain, snow, ash, fog), one-shot effects, lens overlays, maps with markers and
  fog, clips, recaps and credits; narration runs below and as subtitles in full screen. The first source is
  [D&D Studio](https://github.com/denny99/dnd-character-creator): with the bridge `mautrix-dndstudio` (private
  repository) its AI game master's table plays as a chat, so a text adventure with pictures works from the phone: one
  bubble per answer with the game master's voice, the pill on the stage says what the game master is doing (speaking,
  drawing, thinking). A campaign can also be played in a Signal, WhatsApp or Google Chat group through that bridge's
  relay, so friends without Omnigram play along in plain text and pictures. The events are open
  (`docs/PRESENTATION_EVENTS.md`), so other sources such as slide decks can use them too.
- **Answer suggestions:** a bot can attach up to four suggested answers to a message; they show as chips above the
  composer, in any chat. Other clients see them as a numbered list.
- **Link cards for logins-only links:** a small server-side service, `server/bridges/vorschau/`, builds cards for
  Forge tickets and private GitHub pull requests, issues and commits with the access in its own server config (Forge
  via OAuth). The app asks it directly with its Matrix token, through the same proxy as bridge provisioning, so no bot
  has to be in the room and encrypted rooms work too. The app needs no tokens; it shows the card like any other link
  preview. Optionally the service's bot attaches cards in rooms it is invited to.
- **Less bridge noise:** no notifications for invites from bridges, bots and puppets do not count as members or
  unverified devices, bot chats only show while unread, automatic system events stay hidden, and names come without
  suffixes like "(WA)" or "(Signal)".
- A reminder on the iPhone every nine days to open WhatsApp and Signal, which otherwise unlink the bridge.

### E-mail

- Mails show as cards with "view e-mail" for the original. The first line of a new mail is its subject, a reply
  needs none.
- Several files and the text in front of them go out as one mail.
- With several own mailboxes a button next to the channel picker chooses the one to send from; a reply always goes
  from the mailbox the mail came to. Each mailbox has its own signature.
- Unsent text is kept as a draft in the mailbox.
- Deleting or clearing a mail chat moves its mails to the mailbox's trash; a setting does the same for mails read in
  the app.

### Messaging

- Message menu on long press, like WhatsApp, Signal and Telegram, instead of tap-to-select.
- **Schedule send** (MSC4140 delayed events) and **delete after read** behind the chevron of the send button.
- **Disappearing messages** per person, across all networks that support it.
- **Clear chat** hides the history in the app on all own devices; server and contact keep it (except in mail chats,
  see above).
- **Attachments open in the app** instead of only downloading: PDF, CSV and Excel as tables, text, logs, code and
  Markdown; Word, Excel and PowerPoint files as PDF through your own
  [omnigram-converter](https://github.com/denny99/omnigram-converter) (otherwise as plain text). Save, share and
  "open with" stay one tap away.
- Attachments wait as a preview above the composer. Holding the camera button records a video.
- Sent and read ticks on own messages; "Forwarded" from WhatsApp as a translated header.
- **"An Claude"**: hand a message to Claude; it lands in an inbox the MCP server below can read, and a Claude Code
  session opens with the message prefilled.

### Stickers, emoji and GIFs

- One panel above the composer for emoji, stickers and GIFs, with search and recently used ones. GIFs come from Giphy
  and need your own API key.
- Built-in sticker packs, many of them animated: Claude, cats, deltastone, gaming, Poolmeier, Fluent Emoji 3D and Noto
  Animated Emoji. They are uploaded once per account into a hidden private room and work like any other Matrix image
  pack (MSC2545).
- Add own stickers from a file or a link.
- `:` suggests emoji and stickers while typing. On the iPhone, stickers, Memoji and Genmoji from the system keyboard
  arrive as stickers.

### Sharing

- **Share into a person:** "Share with …" offers people and groups like the chat list, contacts without a chat
  included. Share extensions on iPhone and Mac; the iPhone also suggests people in the system share sheet.

### Looks

- Own name, logo and popup style; dialogs, sheets and toasts look the same on every platform, and lists, panels and
  bubbles are animated, unless "reduce motion" is on.
- **Seasonal look** (off by default): animated scenes for eight seasons and holidays as chat background. Each chat can
  have its own background.
- **App icon that follows the season** (iPhone, Dock).
- **Birthdays** from the address book: a party hat on the avatar and a suggested greeting.
- **Chat effects** for occasions such as birthdays, New Year, Christmas or congratulations.

### Chat list and navigation

- Network logos on avatars and as a stack per person; a readable preview that skips events nobody wrote.
- Swipe for read, archive and delete; archive and delete instead of "leave" in the context menu.
- Search also finds contacts that have no chat yet.
- Spaces can be reordered by drag and drop on the desktop and show their unread chats, sub-spaces included.
- Phones get a bottom navigation bar with spaces as filter chips above the list.
- The app switcher preview can be hidden.

### Notifications

- **Push through your own Sygnal** to the iPhone, without Firebase.
- **Decrypted on the device**: the notification service extension shows sender and text. It fetches room keys that
  arrived after the message itself and decrypts them with [vodozemac](https://github.com/matrix-org/vodozemac)
  in a small Rust library (`ios/NotificationCrypto`).
- Reply and mark as read straight from the notification.
- **Siri and CarPlay:** Siri reads messages aloud and sends replies, also on AirPods. It knows each person once and
  answers on the right channel.
- App badge counts unread chats only: spaces, archived chats and old bridge invites do not count, muted chats
  only with a mention.
- Muted chats send no push at all. iOS shows every push that reaches the phone (hiding one needs an entitlement
  Apple grants on request), so the app sets no push rules that would wake the phone for them.

### macOS

- **Keyboard shortcuts** for chats and messages (reply, copy, forward, mute, archive, delete), shown in the menus and
  in an overview; Esc closes dialogs and panels.
- Dock badge and an app icon menu (mark all read, unread chats). Closing the window only hides the app, so messages
  keep coming in.
- "Show in Finder" after saving a file.
- **MCP server for Claude** (local, off by default, token protected): list and read chats, find contacts, send
  messages, mark as read, and the "An Claude" inbox. Claude also sees images from chats; PDFs and other files
  are saved to `~/Downloads/Omnigram`.

### Android

Android builds and starts, but gets less testing than iPhone and Mac.

- Address book, birthdays, connecting networks and calls/SMS use the same screens as on the iPhone.
- Push goes through [UnifiedPush](https://unifiedpush.org) with the ntfy app on the phone and ntfy.sh or your own ntfy
  server, without Firebase; see the [server guide](server/README.md#android-ntfy) (German).
- Not there yet: the seasonal app icon, the unread count on the icon, share suggestions and the Siri features.

Linux, Windows and the web come with the FluffyChat code, but nobody tests this fork there.

### Server

[`server/`](server/README.md) (German) describes the Synapse, Sygnal and bridge setup this app expects, including
the patches applied to the upstream bridges and the bridges written for this fork (TeamSpeak and Zuhause).

## Building

> [!IMPORTANT]
> The app identifier (`com.deltastone.chat-dev`), the Apple team, the App Group and the push settings committed
> here belong to deltastone. **They only work for local developer builds by Denny and other deltastone
> developers.** Everyone else has to register their own identifiers and run their own push gateway first:
> **[docs/BUILD_YOUR_OWN.md](docs/BUILD_YOUR_OWN.md)**.

As for FluffyChat (see its README), plus:

- Flutter through [fvm](https://fvm.app) (`.fvmrc`).
- For the iPhone build, Rust with the iOS targets: the build compiles `ios/NotificationCrypto` for the notification
  service extension.
- For the Android build, the Android SDK, a JDK (17 or 21) and Rust through rustup; the build adds the Android targets
  itself: `fvm flutter build apk --debug --target-platform android-arm64`. The application ID is
  `com.deltastone.chat_dev`, because Android allows no hyphen there.

## License and credits

Like FluffyChat, this fork is licensed under the [GNU Affero General Public License v3.0 or later](LICENSE).
All credit for the client this is built on goes to Christian Kußowski and the FluffyChat contributors, to
[Fabiyamada](https://github.com/fabiyamada) for the original artwork, to all FluffyChat translators, and to the
Matrix Foundation for the [emoji translations](https://github.com/matrix-org/matrix-spec/blob/main/data-definitions/sas-emoji.json)
used for emoji verification (Apache 2.0).

Bundled sticker packs:

- Fluent Emoji © Microsoft, MIT License
- Noto Animated Emoji by Google, CC BY 4.0

import 'dart:async';

import 'package:collection/collection.dart';
import 'package:cross_file/cross_file.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:emoji_picker_flutter/locales/default_emoji_set_locale.dart';
import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/contacts/contact_index.dart';
import 'package:fluffychat/contacts/contact_widgets.dart';
import 'package:fluffychat/contacts/contacts_page.dart'
    show showPersonCardForRoom;
import 'package:fluffychat/contacts/email_compose.dart';
import 'package:fluffychat/contacts/network_reach.dart';
import 'package:fluffychat/contacts/split_person.dart';
import 'package:fluffychat/contacts/write_email.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/networks/mail_draft.dart';
import 'package:fluffychat/networks/person_status.dart';
import 'package:fluffychat/networks/room_display_name.dart';
import 'package:fluffychat/networks/teamspeak_join_button.dart';
import 'package:fluffychat/pages/chat/attachments/add_attachment_menu.dart';
import 'package:fluffychat/pages/chat/attachments/attachment_tray.dart';
import 'package:fluffychat/pages/chat/attachments/pending_attachments.dart';
import 'package:fluffychat/pages/chat/attachments/send_attachments.dart';
import 'package:fluffychat/pages/chat/composer_metrics.dart';
import 'package:fluffychat/pages/chat/encryption_info.dart';
import 'package:fluffychat/pages/chat/event_info_dialog.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/pages/chat/input_bar.dart';
import 'package:fluffychat/pages/chat/recording_input_row.dart';
import 'package:fluffychat/pages/chat/recording_view_model.dart';
import 'package:fluffychat/pages/chat/seen_by_row.dart';
import 'package:fluffychat/pages/chat/trust_user_key_dialog.dart';
import 'package:fluffychat/pages/chat_list/chat_removal.dart';
import 'package:fluffychat/presentation/foreign_table.dart';
import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:fluffychat/presentation/stage_host.dart';
import 'package:fluffychat/presentation/stage_layers.dart';
import 'package:fluffychat/suggestions/suggestion_chips.dart';
import 'package:fluffychat/utils/date_time_extension.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/filtered_timeline_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/read_marker_extension.dart';
import 'package:fluffychat/utils/plain_text_body.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/recent_stickers_store.dart';
import 'package:fluffychat/utils/room_push_rule_state_extension.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/chat_settings_popup_menu.dart';
import 'package:fluffychat/widgets/empty_state.dart';
import 'package:fluffychat/widgets/escape_to_close.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/motion.dart';
import 'package:fluffychat/widgets/share_scaffold_dialog.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:scroll_to_index/scroll_to_index.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'attach_panel.dart';
import 'birthday_suggestion.dart';
import 'chat_background_sheet.dart';
import 'chat_shortcuts.dart';
import 'chat_shortcuts_view.dart';
import 'composer_actions.dart';
import 'composer_logic.dart';
import 'composer_widgets.dart';
import 'delete_on_read.dart';
import 'delete_on_read_watcher.dart';
import 'deleted_chats.dart';
import 'disappearing_timer_view.dart';
import 'keyboard_stickers.dart';
import 'mailbox_choice.dart';
import 'message_actions.dart';
import 'message_context_menu.dart';
import 'message_selection_bar.dart';
import 'person_chat_list_item.dart';
import 'person_chats.dart';
import 'pinned_events_bar.dart';
import 'room_state.dart';
import 'room_state_widgets.dart';
import 'scheduled_messages_bar.dart';
import 'send_effect_overlay.dart';
import 'send_effects.dart';
import 'send_elsewhere.dart';
import 'share_target_sheet.dart' show forwardedText;
import 'start_choices.dart';
// Messenger (Verlauf): Sprung, ungelesen, Statusgruppen, Tippen …
import 'timeline_features.dart';
import 'timeline_widgets.dart';

part 'person_chat_timeline.dart';

/// Ein Verlauf für alle Einzelchats einer Person, wie Beepers zusammengeführte
/// Chats: WhatsApp, Signal, Discord … in einer Zeitleiste, darunter ein
/// Eingabefeld mit Kanal-Knopf, der bestimmt, über welches Netz die Antwort
/// geht.
///
/// Je Raum läuft eine eigene [Timeline]; die Seite mischt deren sichtbare
/// Nachrichten nach Zeit. Dateien gehen wie im normalen Chat über die
/// Anhangsleiste über dem Eingabefeld; was das Eingabefeld nicht kann
/// (Sprachnachrichten, Bearbeiten), geht über den Einzelchat.
class PersonChatPage extends StatefulWidget {
  final String personKey;

  /// Raum, der als Kanal vorgewählt wird (`?room=`, etwa nach der Umleitung
  /// von `/rooms/<id>`).
  final String? roomId;

  /// Ereignis, zu dem gesprungen werden soll (`?event=`): der Verlauf springt
  /// dorthin und hebt es hervor (`jumpToEvent` in person_chat_timeline.dart).
  final String? eventId;

  /// Text für das Eingabefeld (`?body=`).
  final String? body;

  /// Messenger (Raum): `?action=call` (aus Anruf-Benachrichtigungen) startet
  /// den Anruf im Raum [roomId] oder tritt ihm bei.
  final String? action;

  /// Messenger (Raum): ein verlassener Raum aus dem Archiv
  /// (`/rooms/archive/<id>`, siehe ArchivedRoomChatPage); nur lesbar.
  final ArchivedRoom? archived;

  /// Messenger (Neuer Chat): die Person ohne Chat, für die [personKey] ein
  /// [newChatKey] ist (`extra` der Route).
  final ContactPerson? newPerson;

  const PersonChatPage({
    required this.personKey,
    this.roomId,
    this.eventId,
    this.body,
    this.action,
    this.archived,
    this.newPerson,
    super.key,
  });

  @override
  State<PersonChatPage> createState() => _PersonChatPageState();
}

/// Eine Nachricht im gemischten Verlauf mit der Zeitleiste ihres Raums, die
/// Message für Reaktionen, Bearbeitungen und Antworten braucht.
class _Item {
  final Event event;
  final Timeline timeline;

  const _Item(this.event, this.timeline);
}

// Messenger (Verlauf): Welche Ereignisse der Verlauf zeigt, steht in
// isShownInPersonChat (timeline_features.dart): auch Statusereignisse
// (zusammengeklappt) und nicht entschlüsselbare Nachrichten.

const _historyCount = 30;

final Set<String> _bigEmojis = defaultEmojiSet.fold(
  <String>{},
  (emojis, category) => {...emojis, ...category.emoji.map((e) => e.emoji)},
);

class _PersonChatPageState extends State<PersonChatPage>
    with WidgetsBindingObserver, _PersonChatTimeline {
  late final Client _client;
  late final SharedPreferences _store;
  late final PersonChats _personChats;
  PersonChat? _chat;
  final _timelines = <String, Timeline>{};
  final _loading = <String>{};
  List<_Item> _items = const [];
  bool _hasMoreHistory = false;
  bool _loadingHistory = false;

  /// Gesetzt, wenn ein Nachladen nichts brachte (Fehler, Server leer); dann
  /// lädt die Seite nicht mehr von selbst nach, sondern erst auf Knopfdruck.
  bool _historyStalled = false;

  String? _channelRoomId;
  bool _channelPicked = false;

  /// Der eben angelegte Mail-Chat, bis der Index ihn der Person zuordnet;
  /// dann wird er der Kanal. Solange geht nichts raus.
  String? _pendingEmailRoomId;
  Timer? _pendingEmailTimer;

  // Messenger (Neuer Chat): jemand ohne Chat. Das Fenster zeigt dann Person,
  // Kanalwahl und Eingabe; die erste Aktion (Senden, Anhängen, Sticker,
  // Kamera) legt den Chat im gewählten Kanal an und läuft dann im normalen
  // Fenster weiter (Wunsch von Denny, 16.12.2026).
  ContactPerson? _newPerson;
  PersonStartChoice? _newChoice;

  /// Der eben angelegte Raum, bis der Index ihn kennt.
  String? _newRoomId;
  bool _creatingChat = false;

  /// Was nach dem Anlegen weiterläuft (Senden, Fenster öffnen …).
  VoidCallback? _afterCreate;
  Event? _replyTo;

  /// Messenger (Mail-Chat): die eigenen Postfächer, einmal je Seite geladen,
  /// sobald ein Mail-Kanal gewählt ist; null = noch nicht geladen.
  List<String>? _mailboxes;
  bool _mailboxesLoading = false;

  /// Die eigene Nachricht, die gerade bearbeitet wird; Senden ersetzt sie.
  Event? _editing;

  // Messenger (Aktionen): Mehrfachauswahl wie ChatController.selectedEvents,
  // zeitlich sortiert, auch über mehrere Räume.
  final List<Event> _selectedEvents = [];

  /// Anhänge, die mit dem nächsten Senden in den gewählten Kanal gehen; ein
  /// Kanalwechsel nimmt sie mit.
  final List<XFile> _attachments = [];

  /// Die nächste Nachricht wird nach dem Lesen gelöscht (Schalter im
  /// Eingabefeld, gilt für ein Senden).
  bool _deleteOnRead = false;
  bool _dragging = false;
  final _readMarkerSent = <String, String>{};
  final _input = TextEditingController();
  late final FocusNode _focus = FocusNode(onKeyEvent: _onKey);
  // Messenger (Verlauf): AutoScrollController für den Sprung zu Nachrichten.
  final _scroll = AutoScrollController();

  /// Messenger (Kürzel): die Nachricht unter dem Mauszeiger, für ⌘R & Co.
  Event? _hoveredEvent;
  bool _scrolledUp = false;

  // Messenger (Eingabe): Emoji-/Sticker-Auswahl unter dem Feld und das
  // Einfügen von Dateien im Web (composer_widgets.dart, composer_actions.dart).
  // Messenger (Eingabe): welches Fenster über der Eingabe offen ist
  // (Emojis/Sticker/GIFs, Anhängen oder Kanalwahl), höchstens eins.
  ComposerPanel? _panel;

  // Messenger (Eingabe): die `:`/`@`-Vorschläge des Felds; Enter und Tab
  // übernehmen den markierten Vorschlag, solange die Liste offen ist.
  final _suggestions = InputBarSuggestions();

  // Messenger (Eingabe): Emoji-/Sticker-/GIF-Auswahl als Fläche über der
  // Eingabe statt in ihr.
  final _pickerLink = LayerLink();
  final _pickerPortal = OverlayPortalController();
  final _pickerGroup = Object();
  final _composerKey = GlobalKey();

  // Messenger (Effekte): Konfetti & Co. über dem Chat (send_effects.dart).
  final _effects = SendEffectController();

  void _setPanel(ComposerPanel? panel) {
    if (panel == _panel) return;
    // Messenger (Bewegung): das Overlay bleibt gezeigt (seit initState); ohne
    // Fenster ist es leer, so kann ein Fenster auch beim Schließen ausblenden.
    setState(() => _panel = panel);
    // Messenger (Esc): auch ohne Fokus im Fenster schließt Esc es.
    panel != null
        ? EscapeClosers.add(_closePanelToInput)
        : EscapeClosers.remove(_closePanelToInput);
  }

  VoidCallback? _stopWebPaste;

  /// Messenger (Raum): der offene Thread; der Verlauf zeigt dann nur ihn und
  /// Senden geht in ihn.
  PersonChatThread? _thread;

  /// Messenger (Raum): der Raum, dessen Details die dritte Spalte zeigt
  /// (sonst der Kanal).
  String? _detailsRoomId;

  void _enterThread(Room room, String rootEventId) => setState(() {
    _thread = PersonChatThread(room.id, rootEventId);
    _selectedEvents.clear();
    _channelRoomId = room.id;
    _channelPicked = true;
    _merge();
  });

  void _closeThread() => setState(() {
    _thread = null;
    _selectedEvents.clear();
    _merge();
  });

  /// Messenger (Raum): die Details in der dritten Spalte, falls breit genug
  /// und eingeschaltet.
  Room? get _detailsColumnRoom => detailsColumnRoom(
    shown:
        FluffyThemes.isThreeColumnMode(context) &&
        AppSettings.displayChatDetailsColumn.value,
    chosen: _detailsRoomId == null
        ? null
        : _chat?.chatOf(_detailsRoomId!)?.room,
    channel: _channel?.room,
  );

  /// Messenger (Raum): Details von [room] als dritte Spalte zeigen, oder
  /// ausblenden, wenn sie schon offen sind.
  Future<void> _toggleDetailsColumn(Room? room) async {
    final current = _detailsColumnRoom;
    final hide = current != null && (room == null || current.id == room.id);
    setState(() => _detailsRoomId = hide ? null : room?.id);
    await AppSettings.displayChatDetailsColumn.setItem(!hide);
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _client = Matrix.of(context).client;
    // Schon hier holen: _storeDraft läuft auch in dispose().
    _store = Matrix.of(context).store;
    WidgetsBinding.instance.addObserver(this);
    _personChats = PersonChats.of(_client);
    _personChats.index.addListener(_onIndex);
    _scroll.addListener(_onScroll);
    // Messenger (Bewegung): siehe _setPanel.
    _pickerPortal.show();
    final roomId = widget.roomId;
    if (roomId != null) {
      _channelRoomId = roomId;
      _channelPicked = true;
    }
    _applyIndex();
    // Messenger (Neuer Chat): die Netze nach den Nummern fragen.
    NetworkReach.changed.addListener(_onReach);
    final newPerson = _newPerson;
    if (newPerson != null) {
      unawaited(NetworkReach.resolvePerson(_client, newPerson));
    }
    _loadDraft();
    _applyShare();
    _input.addListener(_onInputChanged);
    // Messenger (Eingabe): Sticker aus der iPhone-Tastatur.
    KeyboardStickers.register(_focus, _sendKeyboardSticker);
    // Messenger (Eingabe): Tippen ins Feld schließt die Emoji-Auswahl.
    _focus.addListener(_onFocusForEmojiPicker);
    if (kIsWeb) _stopWebPaste = listenWebFilePaste(() => context, _addFiles);
    // Messenger (Raum): Anruf aus der Benachrichtigung.
    startCallForAction(context, widget.action, widget.roomId);
  }

  void _onFocusForEmojiPicker() {
    if (_panel != null && _focus.hasFocus) _setPanel(null);
  }

  /// Messenger (Eingabe): Knöpfe für die Fenster über der Eingabe, wie
  /// `emojiPickerAction` im Einzelchat: öffnen nimmt die Tastatur weg,
  /// schließen holt sie zurück (außer bei der Kanalwahl).
  /// Fenster zu und, am Desktop, weiter in der Eingabe tippen (nach Esc
  /// oder einem Sticker).
  void _closePanelToInput() {
    _setPanel(null);
    if (!PlatformInfos.isMobile) _focus.requestFocus();
  }

  void _togglePanel(ComposerPanel panel) {
    if (_panel == panel) {
      _setPanel(null);
      if (panel != ComposerPanel.channel) _focus.requestFocus();
      return;
    }
    _focus.unfocus();
    _setPanel(panel);
  }

  /// Symbol eines Fenster-Knopfs, solange sein Fenster offen ist.
  static IconData get _panelOpenIcon =>
      PlatformInfos.isMobile ? Icons.keyboard : Icons.close;

  /// Messenger (Bewegung): Symbol eines Fenster-Knopfs; beim Öffnen und
  /// Schließen dreht es sich leicht und blendet über.
  static Widget _panelIcon(IconData icon) =>
      MotionSwitcher(turns: -0.125, child: Icon(icon, key: ValueKey(icon)));

  /// Messenger (Eingabe): Sprachnachricht in den angezeigten Kanal.
  Future<void> _sendVoice(
    Room room,
    String path,
    int duration,
    List<int> waveform,
    String fileName,
  ) async {
    final sent = await sendVoiceMessage(
      context,
      room,
      path: path,
      duration: duration,
      waveform: waveform,
      fileName: fileName,
      inReplyTo: _replyTo,
    );
    if (sent && mounted) setState(() => _replyTo = null);
  }

  /// Messenger (Teilen): noch einmal in den offenen Chat geteilt (gleiche
  /// Route, die Seite bleibt): das Neue aus [PendingShare] holen, `?body=`
  /// nicht noch einmal.
  @override
  void didUpdateWidget(PersonChatPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final roomId = widget.roomId;
    if ((roomId != null && PendingShare.has(roomId)) ||
        PendingShare.has(_pendingShareKey)) {
      setState(() => _applyShare(withBody: false));
    }
  }

  /// Messenger (Teilen): unter diesem Schlüssel legt die Auswahl „Teilen
  /// mit …“ das Geteilte für jemanden ohne Chat ab (ShareContact).
  String get _pendingShareKey => personChatActiveId(widget.personKey)!;

  /// Messenger: `?body=` und was beim Teilen/Weiterleiten mitkam
  /// ([PendingShare], von der Umleitung `/rooms/<id>` abgelegt, für jemanden
  /// ohne Chat von der Auswahl unter [_pendingShareKey]): Text ins
  /// Eingabefeld, Dateien in die Anhangsleiste, weitergeleitete Nachrichten
  /// gehen wie im Einzelchat gleich in den Raum; ohne Raum kommt eine
  /// Textnachricht als Text in die Eingabe ([forwardedText]).
  void _applyShare({bool withBody = true}) {
    final texts = <String>[];
    final body = widget.body;
    if (withBody && body != null && body.isNotEmpty) texts.add(body);
    final roomId = widget.roomId;
    final items = [
      ...?(roomId == null ? null : PendingShare.take(roomId)),
      ...?PendingShare.take(_pendingShareKey),
    ];
    final room = roomId == null ? null : _client.getRoomById(RoomId(roomId));
    for (final item in items) {
      if (item is TextShareItem) texts.add(item.value);
      if (item is FileShareItem) _attachments.add(item.value);
      if (item is! ContentShareItem) continue;
      if (room == null) {
        final text = forwardedText(item);
        if (text != null) texts.add(text);
        continue;
      }
      unawaited(
        room.sendEvent(item.value.copy()).catchError((Object e) {
          Logs().w('Weitergeleitete Nachricht nicht gesendet', e);
          return null;
        }),
      );
    }
    // Ein Entwurf oder schon Getipptes bleibt stehen, das Neue kommt dahinter.
    final typed = _input.text.trim();
    if (texts.isNotEmpty) {
      _input.text = [if (typed.isNotEmpty) typed, ...texts].join('\n');
    }
  }

  /// Messenger: Entwurf je Person auf diesem Gerät, wie `draft_<roomId>` im
  /// einzelnen Chat (lib/pages/chat/chat.dart). Beim Bearbeiten einer
  /// gesendeten Nachricht wird nichts gemerkt.
  String get _draftKey => 'draft_person_${widget.personKey}';
  Timer? _draftTimer;

  /// Messenger: im Mail-Kanal geht der Entwurf auch ins Postfach (über die
  /// Mail-Bridge, lib/networks/mail_draft.dart), je Raum entprellt.
  final _mailDrafts = <String, MailDraftSync>{};

  void _loadDraft() {
    final draft = Matrix.of(context).store.getString(_draftKey);
    if (draft != null && draft.isNotEmpty) _input.text = draft;
  }

  void _onInputChanged() {
    _onTypingInput(_input.text); // Messenger (Verlauf): Tipp-Meldung
    if (_editing != null) return;
    final text = _input.text;
    final room = _channel?.room;
    if (room != null && isEmailConversation(room)) {
      _mailDrafts
          .putIfAbsent(room.id, () => MailDraftSync(room))
          .update(text, replyTo: _replyTo);
    }
    _draftTimer?.cancel();
    _draftTimer = Timer(
      const Duration(milliseconds: 500),
      () => _storeDraft(text),
    );
  }

  void _storeDraft(String text) {
    // Läuft auch in dispose(), wo context nicht mehr nach oben fragen darf.
    final store = _store;
    if (text.trim().isEmpty) {
      store.remove(_draftKey);
    } else {
      store.setString(_draftKey, text);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _effects.dispose();
    _personChats.index.removeListener(_onIndex);
    OpenPersonChat.clear(this);
    for (final timeline in _timelines.values) {
      timeline.cancelSubscriptions();
    }
    _timelines.clear();
    _pendingEmailTimer?.cancel();
    for (final draft in _mailDrafts.values) {
      unawaited(draft.dispose());
    }
    if (_draftTimer?.isActive ?? false) {
      _draftTimer!.cancel();
      if (_editing == null) _storeDraft(_input.text);
    }
    _input.removeListener(_onInputChanged);
    _stopWebPaste?.call(); // Messenger (Eingabe)
    _input.dispose();
    KeyboardStickers.unregister(_focus);
    EscapeClosers.remove(_closePanelToInput);
    NetworkReach.changed.removeListener(_onReach);
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) _setReadMarkers();
  }

  void _onIndex() {
    if (mounted) setState(_applyIndex);
  }

  /// Übernimmt die Person aus dem Index und hält die Zeitleisten passend zu
  /// ihren Räumen; der Index wird bei jedem Sync neu gebaut.
  void _applyIndex() {
    // Messenger (Raum): ein archivierter Raum steht in keinem Index.
    final archived = widget.archived;
    final index = _personChats.index.value;
    final chat = archived != null
        ? (_chat ?? PersonChat.ofRoom(archived.room))
        : index.find(widget.personKey, client: _client) ??
              _successorOf(_chat, index) ??
              (_newRoomId == null ? null : index.byRoomId[_newRoomId]);
    if (chat == null) {
      // Messenger (Neuer Chat): jemand ohne Chat.
      _newPerson =
          index.withoutChat[widget.personKey] ?? _newPerson ?? widget.newPerson;
      // Messenger (Chat löschen): Ist der offene Chat verschwunden (gelöscht,
      // auch auf einem anderen Gerät), bleibt sein alter Verlauf nicht
      // stehen; die Seite sagt „Diesen Chat gibt es nicht mehr“.
      if (_chat != null && index.ready) _dropChat();
      return;
    }
    _chat = chat;
    final roomIds = chat.chats.map((c) => c.room.id).toSet();
    for (final roomId in _timelines.keys.toList()) {
      if (!roomIds.contains(roomId)) {
        _timelines.remove(roomId)?.cancelSubscriptions();
      }
    }
    for (final c in chat.chats) {
      // Messenger (Raum): Einladungen haben noch keinen Verlauf.
      if (c.room.membership == Membership.invite) continue;
      if (!_timelines.containsKey(c.room.id) && _loading.add(c.room.id)) {
        _loadTimeline(c.room);
      }
    }
    _merge();
    _pickDefaultChannel();
    // Messenger (Neuer Chat): der Chat ist da; was ihn angelegt hat, läuft
    // jetzt im normalen Fenster weiter.
    final after = _afterCreate;
    if (after != null) {
      _afterCreate = null;
      _newRoomId = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) after();
      });
    }
  }

  void _onReach() {
    if (mounted && _chat == null && _newPerson != null) setState(() {});
  }

  /// Der gewählte Kanal für einen neuen Chat, sonst der erste mögliche.
  PersonStartChoice? _newChoiceOf(List<PersonStartChoice> choices) {
    final choice = _newChoice;
    return choice != null && choices.contains(choice)
        ? choice
        : choices.firstOrNull;
  }

  /// Messenger (Neuer Chat): legt den Chat im gewählten Kanal an (Bridge
  /// `start-chat` oder Mail-Chat) und lässt dann [then] im normalen Fenster
  /// laufen, sobald der Index den Raum kennt. Kennt er ihn nach 20 Sekunden
  /// nicht, öffnet sich der Raum selbst ([_switchToNewRoom]).
  Future<void> _createChat(VoidCallback then) async {
    final person = _newPerson;
    if (person == null || _creatingChat || _newRoomId != null) return;
    final choice = _newChoiceOf(personStartChoices(person));
    final messenger = ScaffoldMessenger.of(context);
    if (choice == null) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(L10n.of(context).personChatNoChannelKnown(person.name)),
        ),
      );
      return;
    }
    setState(() => _creatingChat = true);
    try {
      final roomId = choice.email
          ? await createEmailChat(context, choice.identifier)
          : await startBridgeChat(_client, choice.network, choice.identifier);
      if (roomId == null || !mounted) return;
      _afterCreate = then;
      _newRoomId = roomId;
      _switchToNewRoom(roomId);
      setState(_applyIndex);
    } catch (e, s) {
      Logs().w('Neuer Chat nicht angelegt', e, s);
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            L10n.of(context).personChatCreateFailed(
              choice.network.displayName(L10n.of(context)),
              e.toLocalizedString(context),
            ),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _creatingChat = false);
    }
  }

  /// Messenger (Chat löschen): die Person, in der ein Raum des bisher offenen
  /// Chats jetzt steht, wenn sich ihr Schlüssel geändert hat (etwa weil der
  /// Raum, aus dem er stammte, gelöscht ist).
  PersonChat? _successorOf(PersonChat? previous, PersonChatIndex index) {
    if (previous == null) return null;
    for (final c in previous.chats) {
      final chat = index.byRoomId[c.room.id];
      if (chat != null) return chat;
    }
    return null;
  }

  /// Messenger (Chat löschen): vergisst den verschwundenen Chat samt Verlauf.
  void _dropChat() {
    for (final timeline in _timelines.values) {
      timeline.cancelSubscriptions();
    }
    _timelines.clear();
    _items = const [];
    _chat = null;
    OpenPersonChat.clear(this);
  }

  Future<void> _loadTimeline(Room room) async {
    final Timeline timeline;
    try {
      // Messenger (Raum): ein archivierter Raum bringt seine Zeitleiste mit.
      timeline = widget.archived?.room.id == room.id
          ? widget.archived!.timeline
          : await room.getTimeline(
              onUpdate: () => _onUpdate(room.id),
              // Messenger (Verlauf): neue Nachrichten gleiten herein.
              onInsert: (i) {
                _onInsert(room.id, i);
                _playLiveEffect(room.id, i); // Messenger (Effekte)
              },
            );
    } catch (e, s) {
      Logs().w('Zeitleiste für ${room.id} nicht geladen', e, s);
      _loading.remove(room.id);
      return;
    }
    _loading.remove(room.id);
    if (!mounted || _chat?.chatOf(room.id) == null) {
      timeline.cancelSubscriptions();
      return;
    }
    _timelines[room.id] = timeline;
    timeline.requestKeys(onlineKeyBackupOnly: false);
    // Ein Raum ohne gespeicherte Nachrichten lädt gleich nach, sonst stünde
    // er im gemischten Verlauf leer da.
    if (timeline.events.isEmpty && timeline.canRequestHistory) {
      unawaited(timeline.requestHistory(historyCount: _historyCount));
    }
    if (room.markedUnread) unawaited(room.markUnread(false));
    _captureUnread(room); // Messenger (Verlauf): Linie „ungelesen“
    setState(() {
      _historyStalled = false;
      _merge();
      _pickDefaultChannel();
    });
    _positionInitially(); // Messenger (Verlauf): Sprungziel oder ungelesen
    _setReadMarkers();
  }

  void _onUpdate(String roomId) {
    if (!mounted || !_timelines.containsKey(roomId)) return;
    setState(() {
      _merge();
      _pickDefaultChannel();
    });
    _setReadMarkers();
  }

  /// Räume, deren Verlauf zu Ende ist, obwohl das SDK noch mehr verspricht:
  /// Nachladen brachte nichts (etwa ein neuer Mail-Chat, dessen Anfang vor
  /// dem eigenen Beitritt nicht sichtbar ist). Sie halten die Grenze nicht
  /// mehr fest, sonst blieben die Nachrichten der übrigen Räume verborgen.
  final _exhausted = <String>{};

  bool _canLoadMore(Timeline timeline) =>
      timeline.canRequestHistory &&
      !_exhausted.contains(timeline.room.id) &&
      // Messenger (Chat löschen): vor dem Löschen gibt es nichts zu zeigen.
      !reachedClear(
        timeline.events.lastOrNull?.originServerTs,
        chatClearedAt(timeline.room),
      );

  /// Die Grenze, bis zu der alle Räume geladen sind: die jüngste unter den
  /// ältesten geladenen Nachrichten der Räume, die noch Verlauf haben. Ältere
  /// Nachrichten bleiben verborgen, bis die übrigen Räume so weit nachgeladen
  /// haben; so landet Nachgeladenes immer oben und nie mitten im Verlauf.
  DateTime? _historyCutoff() {
    DateTime? cutoff;
    // Messenger (Verlauf): im Sprungmodus nur die Sprung-Zeitleisten.
    for (final timeline in _windowTimelines) {
      if (!_canLoadMore(timeline) || timeline.events.isEmpty) continue;
      final oldest = timeline.events.last.originServerTs;
      if (cutoff == null || oldest.isAfter(cutoff)) cutoff = oldest;
    }
    return cutoff;
  }

  /// Messenger (Präsentation in fremden Gruppen): ist [room] ein fremder
  /// Spieltisch mit Szenenbild im geladenen Verlauf?
  bool _foreignStage(Room room) {
    final events = _timelines[room.id]?.events ?? const <Event>[];
    return ForeignTable.latestScene(events) != null &&
        ForeignTable.isTable(room, events);
  }

  void _merge() {
    // Messenger (Raum): im Thread nur dessen Nachrichten, ohne Grenze.
    final thread = _thread;
    final cutoff = thread == null ? _historyCutoff() : null;
    final upper = _windowUpper(); // Messenger (Verlauf): Sprungfenster
    final items = <_Item>[];
    for (final timeline in _timelines.values) {
      final clearedAt = chatClearedAt(timeline.room); // Messenger (Löschen)
      final visible = personChatVisibleEvents(
        timeline.room.id,
        timeline.events,
        thread,
      );
      // Messenger (Präsentation in fremden Gruppen): die Stimme einer
      // Antwort der Spielleitung steht in deren Blase, nicht für sich.
      bool? foreignTable;
      for (final event in visible) {
        if (isClearedEvent(event, clearedAt)) continue; // Messenger (Löschen)
        if (ForeignTable.isPairedVoice(event, visible) &&
            (foreignTable ??= ForeignTable.isTable(
              timeline.room,
              timeline.events,
            ))) {
          continue;
        }
        if (!_showInMerge(event, upper)) continue; // Messenger (Verlauf)
        if (cutoff != null && event.originServerTs.isBefore(cutoff)) continue;
        items.add(_Item(event, timeline));
      }
    }
    // Stabil sortieren, damit gleich alte Nachrichten eines Raums in ihrer
    // Reihenfolge bleiben.
    mergeSort(
      items,
      compare: (a, b) =>
          b.event.originServerTs.compareTo(a.event.originServerTs),
    );
    _items = items;
    _hasMoreHistory = _windowTimelines.any(_canLoadMore); // Messenger (Verlauf)
  }

  int get _eventCount =>
      _timelines.values.fold(0, (sum, t) => sum + t.events.length);

  Future<void> _requestHistory({bool force = false}) async {
    if (_loadingHistory || (_historyStalled && !force)) return;
    final cutoff = _historyCutoff();
    // Messenger (Verlauf): im Sprungmodus nur die Sprung-Zeitleisten.
    final timelines = _windowTimelines
        .where(
          (t) =>
              _canLoadMore(t) &&
              !t.isRequestingHistory &&
              (t.events.isEmpty ||
                  cutoff == null ||
                  !t.events.last.originServerTs.isBefore(cutoff)),
        )
        .toList();
    if (timelines.isEmpty) return;
    final before = _eventCount;
    final counts = {for (final t in timelines) t: t.events.length};
    setState(() => _loadingHistory = true);
    var failed = false;
    try {
      await Future.wait(
        timelines.map((t) => t.requestHistory(historyCount: _historyCount)),
      );
    } catch (e, s) {
      failed = true;
      Logs().w('Verlauf nicht nachgeladen', e, s);
    }
    if (!mounted) return;
    var newlyExhausted = false;
    if (!failed) {
      counts.forEach((timeline, count) {
        if (timeline.events.length == count &&
            _exhausted.add(timeline.room.id)) {
          newlyExhausted = true;
        }
      });
    }
    setState(() {
      _loadingHistory = false;
      // Ist nur ein Raum zu Ende, rückt die Grenze weiter: kein Stillstand.
      _historyStalled = _eventCount == before && !newlyExhausted;
      _merge();
    });
  }

  void _onScroll() {
    final scrolledUp = _scroll.hasClients && _scroll.position.pixels > 64;
    if (scrolledUp == _scrolledUp) return;
    // Messenger (Verlauf): setState für den Knopf „nach unten“.
    setState(() => _scrolledUp = scrolledUp);
    if (!scrolledUp) _setReadMarkers();
  }

  /// Markiert jeden Raum mit neuen Nachrichten als gelesen, solange die Seite
  /// sichtbar ist und unten steht, wie der normale Chat.
  void _setReadMarkers() {
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    if (_scrolledUp) return;
    if (!_mayReadMarkers) return; // Messenger (Verlauf): erst positionieren
    for (final timeline in _timelines.values) {
      final room = timeline.room;
      // Messenger (Verlauf): Ziel wie im Einzelchat (Push-Regeln, Sprungmodus).
      final eventId = _readMarkerTarget(timeline);
      if (eventId == null || _readMarkerSent[room.id] == eventId) continue;
      _readMarkerSent[room.id] = eventId;
      // Messenger (#3764): Bestätigung auch über versteckte Ereignisse wie
      // verschlüsselte Reaktionen, sonst bleibt der Raum ungelesen.
      timeline.markAsRead().catchError((Object e, StackTrace s) {
        Logs().w('Lesemarke für ${room.id} nicht gesetzt', e, s);
        if (_readMarkerSent[room.id] == eventId) {
          _readMarkerSent.remove(room.id);
        }
      });
    }
  }

  ContactChat? get _channel {
    final roomId = _channelRoomId;
    return roomId == null ? null : _chat?.chatOf(roomId);
  }

  /// Standard-Kanal: der Raum der neuesten eingehenden Nachricht, sonst der
  /// mit der neuesten Aktivität. Folgt neuen Nachrichten, bis man selbst einen
  /// Kanal wählt, aber nie mitten im Tippen.
  void _pickDefaultChannel() {
    final chat = _chat;
    if (chat == null) return;
    final pending = _pendingEmailRoomId;
    if (pending != null) {
      if (chat.chatOf(pending) == null) return;
      _pendingEmailRoomId = null;
      _pendingEmailTimer?.cancel();
      _channelRoomId = pending;
      _channelPicked = true;
      return;
    }
    if (_channel != null &&
        (_channelPicked || _input.text.isNotEmpty || _attachments.isNotEmpty)) {
      return;
    }
    final me = _client.userID;
    final roomId = _items
        // Messenger (Verlauf): Statusereignisse und Meldungen der Bridge-Bots
        // wählen keinen Kanal.
        .firstWhereOrNull((i) => choosesChannel(i.event, me))
        ?.timeline
        .room
        .id;
    // Messenger: ohne geladenen Verlauf dieselbe Wahl wie für Siri.
    _channelRoomId = roomId ?? defaultChannelRoom(chat.rooms, me).id;
  }

  void _selectChannel(String roomId) {
    setState(() {
      _channelRoomId = roomId;
      _channelPicked = true;
      // Messenger (Raum): ein anderer Kanal verlässt den Thread.
      if (_thread != null && _thread!.roomId != roomId) {
        _thread = null;
        _merge();
      }
      if (_replyTo != null && _replyTo!.room.id != roomId) _replyTo = null;
      if (_editing != null && _editing!.room.id != roomId) {
        _editing = null;
        _input.clear();
      }
    });
    _focus.requestFocus();
  }

  static const _emailChoice = 'email:';
  static const _startChoice = 'start:';

  /// Netze, in denen es mit der Person noch keinen Chat gibt, er sich aber
  /// über die Bridge anlegen lässt (Mail-Adressen stehen eigens darunter).
  List<PersonStartChoice> _startChoices(ContactPerson person) => [
    for (final c in personStartChoices(person))
      if (!c.email) c,
  ];

  /// Auswahl in der Kanalwahl: ein Raum der Person oder `email:<Adresse>`
  /// für eine Adresse aus dem Adressbuch, zu der es noch keinen Mail-Chat
  /// gibt.
  /// Messenger (Eingabe): die Kanäle der Person, Netze zum Starten und
  /// Mail-Adressen ohne Chat, als Zeilen im Fenster über der Eingabe.
  List<Widget> _channelPanelItems(PersonChat chat, ContactChat channel) {
    void choose(String value) {
      _setPanel(null);
      _onChannelChoice(value);
    }

    return [
      // Messenger (Mail-Chat): ein Kontakt bei mehreren eigenen Postfächern
      // ist eine Zeile; das Postfach wählt der Knopf neben dem Kanal.
      for (final group in channelGroups(chat.chats))
        if (channelOfGroup(group, current: channel.room.id) case final c)
          PersonRoomTile(
            c,
            group: group,
            selected: c.room.id == channel.room.id,
            onTap: () => choose(c.room.id),
          ),
      if (chat.person case final person?)
        for (final start in _startChoices(person))
          ListTile(
            onTap: () => choose(
              '$_startChoice${start.network.name}:${start.identifier}',
            ),
            leading: NetworkLogo(start.network, size: 28),
            title: Text(start.network.displayName(L10n.of(context))),
            subtitle: Text(
              start.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.add),
          ),
      for (final address in chat.person?.emailsWithoutChat ?? const <String>[])
        ListTile(
          onTap: () => choose('$_emailChoice$address'),
          leading: NetworkLogo(ChatNetwork.email, size: 28),
          title: Text(ChatNetwork.email.displayName(L10n.of(context))),
          subtitle: Text(address, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: const Icon(Icons.add),
        ),
    ];
  }

  void _onChannelChoice(String value) {
    if (value.startsWith(_emailChoice)) {
      _startEmail(value.substring(_emailChoice.length));
    } else if (value.startsWith(_startChoice)) {
      final rest = value.substring(_startChoice.length);
      final colon = rest.indexOf(':');
      final network = ChatNetwork.values.byName(rest.substring(0, colon));
      _startNetwork(network, rest.substring(colon + 1));
    } else {
      _selectChannel(value);
    }
  }

  /// Legt über die Bridge von [network] den Chat mit [identifier] an
  /// (`start-chat`) und schaltet wie bei einer neuen Mail auf ihn um.
  Future<void> _startNetwork(ChatNetwork network, String identifier) async {
    final result = await showFutureLoadingDialog<String>(
      context: context,
      future: () => startBridgeChat(_client, network, identifier),
    );
    final roomId = result.result;
    if (roomId == null || !mounted) return;
    _switchToNewRoom(roomId);
  }

  /// Legt über die Mail-Bridge den Mail-Chat an [address] an und schaltet auf
  /// ihn um, sobald er im Index bei der Person steht. Ordnet ihn der Index
  /// nicht zu, öffnet sich nach 20 Sekunden der Raum selbst.
  Future<void> _startEmail(String address) async {
    final roomId = await createEmailChat(context, address);
    if (roomId == null || !mounted) return;
    _switchToNewRoom(roomId);
  }

  /// Messenger (Mail-Chat): lädt die eigenen Postfächer für den
  /// Postfach-Knopf, einmal je Seite.
  Future<void> _loadMailboxes() async {
    if (_mailboxes != null || _mailboxesLoading) return;
    _mailboxesLoading = true;
    List<String> mailboxes;
    try {
      mailboxes = await ownMailboxes(_client);
    } catch (e, s) {
      Logs().w('Postfächer nicht geladen', e, s);
      mailboxes = const [];
    }
    if (mounted) setState(() => _mailboxes = mailboxes);
  }

  /// Messenger (Mail-Chat): Postfach im Fenster über der Eingabe gewählt
  /// ([ComposerPanel.mailbox]). Ein anderes Postfach wechselt in den
  /// Mail-Chat der Person bei diesem Postfach oder legt ihn an (an die
  /// Adresse des jetzigen Mail-Chats). Der Text bleibt in der Eingabe, sein
  /// Entwurf zieht mit.
  Future<void> _switchMailbox(
    PersonChat chat,
    ContactChat channel,
    MailboxChoice choice,
    String picked,
  ) async {
    _setPanel(null);
    if (!mounted || choice.isCurrent(picked)) return;
    final from = channel.room;
    final contact = mailContactOfRoom(from);
    final existing = mailRoomForMailbox(
      [for (final c in chat.chats) c.room],
      picked,
      contact: contact,
    );
    final text = _input.text;
    if (existing != null) {
      _selectChannel(existing.id);
      if (text.trim().isNotEmpty) {
        _mailDrafts[from.id]?.update('');
        _mailDrafts
            .putIfAbsent(existing.id, () => MailDraftSync(existing))
            .update(text);
      }
      return;
    }
    final address =
        contact ??
        emailOfGhost(channel.userId) ??
        chat.person?.entry?.emails.firstOrNull;
    if (address == null) {
      Logs().w('Mail-Chat beim Postfach $picked: keine Adresse bekannt');
      return;
    }
    final roomId = await createEmailChat(
      context,
      address,
      login: 'email:$picked',
    );
    if (roomId == null || !mounted) return;
    if (text.trim().isNotEmpty) _mailDrafts[from.id]?.update('');
    _switchToNewRoom(roomId);
  }

  void _switchToNewRoom(String roomId) {
    setState(() {
      _pendingEmailRoomId = roomId;
      _replyTo = null;
      _pickDefaultChannel();
    });
    _pendingEmailTimer?.cancel();
    if (_pendingEmailRoomId != null) {
      _pendingEmailTimer = Timer(const Duration(seconds: 20), () {
        if (!mounted || _pendingEmailRoomId != roomId) return;
        setState(() => _pendingEmailRoomId = null);
        // Messenger: nicht mehr in den Einzelchat, sondern in den Chat des
        // Raums (er gehört nicht zu dieser Person, sonst wäre er Kanal).
        context.go(personChatRouteOfRoom(_client, roomId));
      });
    }
    _focus.requestFocus();
  }

  // Messenger (Aktionen): Was bearbeitet werden darf, steht in
  // message_actions.dart (canEditMessage: Text, Notiz, Emote; keine Medien).
  // Einzelne Nachrichten: message_context_menu.dart; Mehrfachauswahl
  // (Weiterleiten, Kopieren, Löschen): MessageSelectionBar.

  /// Der Text, mit dem das Bearbeiten von [event] beginnt.
  String _editText(Event event) {
    final timeline = _timelines[event.room.id];
    return (timeline == null ? event : event.getDisplayEvent(timeline))
        .calcLocalizedBody(MatrixLocals(L10n.of(context)), hideReply: true);
  }

  void _startEdit(Event event) {
    setState(() {
      _editing = event;
      _replyTo = null;
      _selectedEvents.clear();
      _channelRoomId = event.room.id;
      _channelPicked = true;
      _input.text = _editText(event);
    });
    _focus.requestFocus();
  }

  /// Messenger (Aktionen): Pfeil hoch im leeren Eingabefeld bearbeitet die
  /// letzte eigene Textnachricht im gewählten Kanal (vgl.
  /// ChatController._editLastSentMessage).
  bool _editLastMessage() {
    final timeline = _timelines[_channelRoomId];
    if (timeline == null) return false;
    final event = lastEditableMessage(
      timeline.events.filterByVisibleInGui(),
      _client.userID,
    );
    if (event == null) return false;
    _startEdit(event);
    return true;
  }

  /// Messenger (Aktionen): Bearbeiten beenden, bei geändertem Text erst nach
  /// Rückfrage (vgl. ChatController._cancelEditWithConfirmation).
  Future<void> _cancelEdit() async {
    final editing = _editing;
    if (editing == null) return;
    final discard = await confirmDiscardEdit(
      context,
      original: _editText(editing),
      current: _input.text,
    );
    if (!discard || !mounted || _editing != editing) return;
    setState(() {
      _editing = null;
      _input.clear();
    });
  }

  /// Antworten geht nur im Raum der Nachricht: der Kanal wechselt dorthin.
  void _reply(Event event) {
    setState(() {
      if (_editing != null) _input.clear();
      _editing = null;
      _replyTo = event;
      _selectedEvents.clear();
      _channelRoomId = event.room.id;
      _channelPicked = true;
    });
    _focus.requestFocus();
  }

  /// Messenger (Eingabe): Sticker, Memoji oder Genmoji aus der
  /// iPhone-Tastatur gehen sofort als Sticker in den gewählten Kanal, wie aus
  /// der Sticker-Auswahl.
  Future<void> _sendKeyboardSticker(KeyboardSticker sticker) async {
    final room = _channel?.room;
    if (room == null || _pendingEmailRoomId != null) return;
    if (composerBlockedReason(context, room) != null) return;
    final messenger = ScaffoldMessenger.of(context);
    final l10n = L10n.of(context);
    // Messenger: eine Mail trägt keine Sticker.
    if (_channel?.network == ChatNetwork.email) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.personChatStickerNotByMail)),
      );
      return;
    }
    try {
      await sendKeyboardSticker(context, room, sticker);
    } catch (e, s) {
      Logs().w('Tastatur-Sticker nicht gesendet', e, s);
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.personChatStickerSendFailed)),
      );
    }
  }

  Future<void> _send() async {
    // Messenger (Neuer Chat): erst den Chat anlegen, dann senden.
    if (_chat == null) {
      if (_newPerson != null &&
          (_input.text.trim().isNotEmpty || _attachments.isNotEmpty)) {
        unawaited(_createChat(_send));
      }
      return;
    }
    if (_pendingEmailRoomId != null) return;
    final editing = _editing;
    if (editing != null) {
      final text = _input.text.trim();
      if (text.isEmpty) return;
      unawaited(
        editing.room
            .sendTextEvent(text, editEventId: editing.eventId)
            .catchError((Object e, StackTrace s) {
              Logs().w('Änderung nicht gesendet', e, s);
              return null;
            }),
      );
      setState(() {
        _editing = null;
        _input.clear();
      });
      return;
    }
    final text = _input.text.trim();
    final room = _channel?.room;
    final files = List<XFile>.of(_attachments);
    if (room == null || (text.isEmpty && files.isEmpty)) return;
    // Messenger (Eingabe): nicht in Räume, in die man nicht schreiben kann.
    if (composerBlockedReason(context, room) != null) return;
    final proceed = await showTrustUserInRoomDialog(context, room);
    if (!mounted || !proceed) return;
    // Messenger (Eingabe): unbekannter /befehl → nachfragen, ggf. als Text.
    final parseCommands = await confirmUnknownCommand(context, room, text);
    if (!mounted || parseCommands == null) return;
    final replyTo = _replyTo;
    // Messenger (Raum): im Thread geht alles in den Thread.
    final thread = _thread?.roomId == room.id ? _thread : null;
    final threadLastEventId = thread == null
        ? null
        : threadLastEventIdOf(
            _timelines[room.id]?.events ?? const [],
            thread.rootEventId,
          );
    // Mails lassen sich nicht zurückholen.
    final deleteOnRead =
        _deleteOnRead && _channel?.network != ChatNetwork.email;
    Future<void> sendText() => deleteOnRead
        ? sendDeleteOnReadText(
            room,
            text,
            inReplyTo: replyTo,
            threadRootEventId: thread?.rootEventId,
            threadLastEventId: threadLastEventId,
          )
        : room.sendTextEvent(
            text,
            inReplyTo: replyTo,
            threadRootEventId: thread == null
                ? null
                : EventId(thread.rootEventId),
            threadLastEventId: threadLastEventId == null
                ? null
                : EventId(threadLastEventId),
            parseCommands: parseCommands,
          );
    if (files.isEmpty) {
      unawaited(
        sendText().catchError(
          (Object e, StackTrace s) =>
              Logs().w('Nachricht nicht gesendet', e, s),
        ),
      );
    } else {
      // Erst die Dateien, dann der Text (bei einer Datei als Bildunterschrift).
      unawaited(
        sendAttachmentsThenText(
          context: context,
          room: room,
          files: files,
          text: text,
          sendText: sendText,
          inReplyTo: replyTo,
          threadRootEventId: thread?.rootEventId,
          threadLastEventId: threadLastEventId,
          extraContent: deleteOnRead ? {deleteOnReadContentKey: true} : null,
          // Mail: Dateien und Text als eine Mail (mail_batch.dart).
          mailBatch: _channel?.network == ChatNetwork.email,
        ),
      );
    }
    _mailDrafts[room.id]?.sent(); // die Bridge löscht den Entwurf selbst
    setState(() {
      _input.clear();
      _replyTo = null;
      _attachments.clear();
      _deleteOnRead = false;
    });
    // Messenger (Verlauf): auch aus dem Sprungmodus zurück in die Gegenwart.
    unawaited(_scrollToBottom());
  }

  // Messenger (Später senden): Text als verzögertes Event (MSC4140) in den
  // gewählten Kanal, mit Antwort und Thread wie _send.
  Future<void> _scheduleSend(DateTime sendAt) async {
    final room = _channel?.room;
    final text = _input.text.trim();
    if (room == null || text.isEmpty || _editing != null) return;
    final thread = _thread?.roomId == room.id ? _thread : null;
    final ok = await scheduleTextMessage(
      context,
      room: room,
      text: text,
      sendAt: sendAt,
      replyTo: _replyTo,
      threadRootEventId: thread?.rootEventId,
      threadLastEventId: thread == null
          ? null
          : threadLastEventIdOf(
              _timelines[room.id]?.events ?? const [],
              thread.rootEventId,
            ),
    );
    if (!mounted || !ok) return;
    setState(() {
      _input.clear();
      _replyTo = null;
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    // Messenger (Eingabe): Vorschlagsliste offen: Enter oder Tab nimmt den
    // markierten Vorschlag (Pfeiltasten wählen ihn, das macht die Liste).
    if (event is KeyDownEvent &&
        (event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.numpadEnter ||
            event.logicalKey == LogicalKeyboardKey.tab) &&
        !HardwareKeyboard.instance.isShiftPressed &&
        _suggestions.isShowing) {
      _suggestions.selectHighlighted();
      return KeyEventResult.handled;
    }
    if (event.logicalKey.keyLabel == 'Enter' &&
        !HardwareKeyboard.instance.isShiftPressed &&
        AppSettings.sendOnEnter.value) {
      if (event is KeyDownEvent) _send();
      return KeyEventResult.handled;
    }
    // Messenger (Eingabe): Enter in einer Markdown-Liste setzt sie fort.
    if (event is KeyDownEvent && event.logicalKey.keyLabel == 'Enter') {
      final continued = continueMarkdownList(_input.value);
      if (continued != null) {
        _input.value = continued;
        return KeyEventResult.handled;
      }
    }
    // Messenger (#2843): Markdown-Kürzel am Desktop, ⌘ am Mac, sonst Strg.
    final keyboard = HardwareKeyboard.instance;
    final shortcutModifier = defaultTargetPlatform == TargetPlatform.macOS
        ? keyboard.isMetaPressed && !keyboard.isControlPressed
        : keyboard.isControlPressed && !keyboard.isMetaPressed;
    if (event is KeyDownEvent &&
        shortcutModifier &&
        !keyboard.isShiftPressed &&
        !keyboard.isAltPressed) {
      final marker = switch (event.logicalKey) {
        LogicalKeyboardKey.keyB => '**',
        LogicalKeyboardKey.keyI => '*',
        _ => null,
      };
      if (marker != null) {
        _input.value = wrapSelection(_input.value, marker);
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.keyE) {
        _togglePanel(ComposerPanel.emojis);
        return KeyEventResult.handled;
      }
    }
    // Messenger (Aktionen): Pfeil hoch bearbeitet die letzte eigene
    // Nachricht, Esc beendet Bearbeiten bzw. Auswahl.
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.arrowUp &&
        !PlatformInfos.isMobile &&
        _editing == null &&
        _replyTo == null &&
        _input.text.isEmpty &&
        _editLastMessage()) {
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape &&
        _editing != null) {
      _cancelEdit();
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape &&
        _selectedEvents.isNotEmpty) {
      setState(_selectedEvents.clear);
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape &&
        _attachments.isNotEmpty) {
      setState(_attachments.clear);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Messenger (Kürzel): Tastenkürzel für den offenen Chat und die Nachricht
  /// unter der Maus (chat_shortcuts.dart). In der Mehrfachauswahl gelten die
  /// der Auswahlleiste.
  KeyEventResult _onPageKey(FocusNode node, KeyEvent event) {
    final chat = _chat;
    if (chat == null ||
        widget.archived != null ||
        _selectedEvents.isNotEmpty ||
        event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final text = _input.text;
    final hovered = _hoveredEvent;
    final hovering =
        hovered != null &&
        _items.any((i) => i.event.eventId == hovered.eventId);
    final shortcut = chatShortcutOfEvent(
      event,
      inputEmpty: text.isEmpty,
      arrowsFree:
          _editing == null &&
          (text.isEmpty || (_replyTo != null && !text.contains('\n'))),
      hovering: hovering,
    );
    if (shortcut == null) return KeyEventResult.ignored;
    final myUserId = _client.userID;
    final actions = hovering
        ? SelectionActions.of([hovered], myUserId: myUserId)
        : const SelectionActions();
    Timeline? timelineOf(String roomId) => _timelines[roomId];
    switch (shortcut) {
      case ChatShortcut.deleteChat:
        unawaited(deleteChats(context, chat.rooms, name: chat.name));
      case ChatShortcut.toggleRead:
        unawaited(_toggleReadByShortcut(chat));
      case ChatShortcut.archive:
        unawaited(_toggleArchiveByShortcut(chat));
      case ChatShortcut.mute:
        unawaited(_toggleMuteByShortcut(chat));
      case ChatShortcut.replyOlder:
      case ChatShortcut.replyNewer:
        if (!_moveReplyTarget(older: shortcut == ChatShortcut.replyOlder)) {
          return KeyEventResult.ignored;
        }
      case ChatShortcut.replyToHovered:
        if (!actions.reply) return KeyEventResult.ignored;
        _reply(hovered!);
      case ChatShortcut.copyHovered:
        if (!actions.copy) return KeyEventResult.ignored;
        unawaited(copyMessages(context, [hovered!], timelineOf));
      case ChatShortcut.forwardHovered:
        if (!actions.forward) return KeyEventResult.ignored;
        unawaited(forwardMessages(context, [hovered!], timelineOf));
      case ChatShortcut.deleteHovered:
        if (!actions.delete) return KeyEventResult.ignored;
        unawaited(deleteMessages(context, [hovered!]));
    }
    return KeyEventResult.handled;
  }

  /// Messenger: eine reine Matrix-Gruppe behält „Verlassen“ (vgl.
  /// isPlainMatrixGroup in chat_removal.dart).
  bool _isPlainGroup(PersonChat chat) =>
      chat.chats.length == 1 && isPlainMatrixGroup(chat.chats.single.room);

  /// Messenger (Kürzel): die Einträge für den ganzen Chat im Menü oben, mit
  /// den Kürzeln aus chat_shortcuts.dart.
  /// Messenger (Hintergrund je Chat): Schlüssel des eigenen Hintergrunds.
  List<String> _chatIds(PersonChat chat) => [
    for (final c in chat.chats) c.userId,
  ];

  List<ChatMenuAction> _chatMenuActions(PersonChat chat) {
    final rooms = joinedRooms(chat.rooms);
    if (rooms.isEmpty || widget.archived != null) return const [];
    final unread = rooms.any((r) => r.isUnread);
    final archived = allArchived(rooms);
    final l10n = L10n.of(context);
    return [
      ChatMenuAction(
        unread
            ? Icons.mark_chat_read_outlined
            : Icons.mark_chat_unread_outlined,
        unread ? l10n.personChatMarkRead : l10n.markAsUnread,
        () => _toggleReadByShortcut(chat),
        shortcut: shortcutLabelOf(l10n, ChatShortcut.toggleRead),
      ),
      ChatMenuAction(
        archived ? Icons.unarchive_outlined : Icons.archive_outlined,
        archived ? l10n.personChatUnarchive : l10n.personChatArchive,
        () => _toggleArchiveByShortcut(chat),
        shortcut: shortcutLabelOf(l10n, ChatShortcut.archive),
      ),
      ChatMenuAction(
        chat.isMuted
            ? Icons.notifications_outlined
            : Icons.notifications_off_outlined,
        chat.isMuted ? l10n.personChatUnmute : l10n.personChatMute,
        () => _toggleMuteByShortcut(chat),
        shortcut: shortcutLabelOf(l10n, ChatShortcut.mute),
      ),
      // Messenger (Hintergrund je Chat).
      ChatMenuAction(
        Icons.wallpaper_outlined,
        l10n.chatBackground,
        () => showChatBackgroundSheet(
          context,
          client: _client,
          chatIds: _chatIds(chat),
        ),
      ),
      // Messenger (Trennen): falsch zugeordnete Chats aus der Person lösen.
      if (chat.person case final person? when canSplitPerson(person))
        ChatMenuAction(
          Icons.link_off_outlined,
          l10n.personChatSplit,
          () => showSplitPersonSheet(context, person),
        ),
      if (hasShortcutKeyboard)
        ChatMenuAction(
          Icons.keyboard_outlined,
          l10n.personChatShortcutsMenu,
          () => showChatShortcutsDialog(context),
        ),
      // Messenger (Chat leeren): alle Räume der Person, nur in der App.
      ChatMenuAction(
        Icons.cleaning_services_outlined,
        l10n.personChatClear,
        () => clearChats(context, chat.rooms, name: chat.name),
      ),
      if (!_isPlainGroup(chat))
        ChatMenuAction(
          Icons.delete_outlined,
          l10n.personChatDelete,
          () => deleteChats(context, chat.rooms, name: chat.name),
          shortcut: shortcutLabelOf(l10n, ChatShortcut.deleteChat),
          destructive: true,
        ),
    ];
  }

  /// Messenger (Kürzel ⇧⌘U): Ungelesenes als gelesen markieren, sonst als
  /// ungelesen und den Chat schließen (offen würde er gleich wieder gelesen).
  Future<void> _toggleReadByShortcut(PersonChat chat) async {
    final rooms = joinedRooms(chat.rooms);
    if (rooms.isEmpty) return;
    final unread = rooms.any((r) => r.isUnread);
    final result = await showFutureLoadingDialog(
      context: context,
      future: () => Future.wait([
        for (final r in rooms) unread ? r.markAsRead() : r.markUnread(true),
      ]),
    );
    if (!unread && !result.isError && mounted) context.go('/rooms');
  }

  /// Messenger (Kürzel ⌃⌘A): archivieren schließt den Chat wie in Mail.
  Future<void> _toggleArchiveByShortcut(PersonChat chat) async {
    final rooms = chat.rooms.toList();
    final archive = !allArchived(rooms);
    await toggleArchive(context, rooms);
    if (archive && mounted && allArchived(rooms)) context.go('/rooms');
  }

  /// Messenger (Kürzel ⇧⌘M): stumm (nur Erwähnungen) oder wieder laut, wie
  /// „Stumm“ im Menü der Chatliste.
  Future<void> _toggleMuteByShortcut(PersonChat chat) async {
    final mute = !chat.isMuted;
    final rooms = joinedRooms(chat.rooms);
    if (rooms.isEmpty) return;
    final result = await showFutureLoadingDialog(
      context: context,
      future: () => Future.wait([
        for (final r in rooms)
          r.setEffectivePushRuleState(
            mute ? PushRuleState.mentionsOnly : PushRuleState.notify,
          ),
      ]),
    );
    if (result.isError || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          mute
              ? L10n.of(context).personChatMuted
              : L10n.of(context).personChatUnmuted,
        ),
      ),
    );
  }

  /// Messenger (Kürzel ⌘↑/⌘↓): wählt die vorige bzw. nächste Nachricht als
  /// Antwortziel; ⌘↓ an der neuesten beendet die Antwort. False, wenn es
  /// nichts zu tun gab (dann bewegt die Taste den Cursor wie sonst).
  bool _moveReplyTarget({required bool older}) {
    if (!older && _replyTo == null) return false;
    final myUserId = _client.userID;
    final candidates = [
      for (final item in _items)
        if (item.event.stateKey == null &&
            const {
              EventTypes.Message,
              EventTypes.Sticker,
              EventTypes.Encrypted,
            }.contains(item.event.type) &&
            SelectionActions.of([item.event], myUserId: myUserId).reply)
          item.event,
    ];
    if (candidates.isEmpty) return false;
    final next = nextReplyTarget(
      candidates,
      _replyTo,
      older: older,
      same: (a, b) => a.eventId == b.eventId,
    );
    if (next == null) {
      setState(() => _replyTo = null);
      return true;
    }
    _reply(next);
    unawaited(jumpToEvent(next.room.id, next.eventId, highlight: false));
    return true;
  }

  /// Messenger: Die Einstellungen eines Raums (Mitglieder, Verschlüsselung
  /// …); `/rooms/<id>` selbst führt ja wieder hierher.
  void _openDetails(String roomId) {
    // Messenger (Raum): Details nur für beigetretene Räume (nicht für
    // Einladung und Archiv); breit als dritte Spalte neben dem Verlauf.
    if (_chat?.chatOf(roomId)?.room.membership != Membership.join) return;
    if (FluffyThemes.isThreeColumnMode(context)) {
      _toggleDetailsColumn(_chat?.chatOf(roomId)?.room);
      return;
    }
    context.push('/rooms/$roomId/details');
  }

  /// Messenger (Aktionen): Auswahl umschalten wie
  /// ChatController.onSelectMessage; gelöschte Nachrichten nicht.
  void _onSelect(Event event) {
    if (event.redacted) return;
    setState(() {
      if (_selectedEvents.any((e) => e.eventId == event.eventId)) {
        _selectedEvents.removeWhere((e) => e.eventId == event.eventId);
      } else {
        _selectedEvents.add(event);
      }
      _selectedEvents.sortBy((e) => e.originServerTs);
    });
  }

  /// Messenger (Nachrichten-Menü): das Menü einer Nachricht; Antworten,
  /// Thread, Bearbeiten und „Auswählen“ gehen an die Seite zurück.
  void _openMessageMenu(
    Event event,
    MessageMenuAnchor anchor,
    bool reactionsOnly,
  ) => openMessageMenu(
    context,
    event: event,
    anchor: anchor,
    myUserId: _client.userID,
    timelineOf: (roomId) => _timelines[roomId],
    onReply: _reply,
    onReplyInThread: _thread == null
        ? (e) => _enterThread(e.room, e.eventId)
        : null,
    onEdit: _startEdit,
    onSelect: _onSelect,
    onSendElsewhere: _sendElsewhereFor(event),
    onPlayEffect: _replayEffectFor(event),
    reactionsOnly: reactionsOnly,
  );

  // ---------------------------------------------------------------------
  // Messenger (Effekte): Konfetti & Co. über dem Chat (send_effects.dart).

  /// Spielt den Effekt der Nachricht, die eben live an [index] in den
  /// Verlauf von [roomId] kam (eigene gleich nach dem Senden).
  void _playLiveEffect(String roomId, int index) {
    final timeline = _timelines[roomId];
    if (!mounted || timeline == null || !AppSettings.chatEffects.value) return;
    final event = liveInsertedEvent(timeline, index);
    if (event == null) return;
    final effect = sendEffectOf(event, SendEffectMatcher.of(L10n.of(context)));
    if (effect == null || !sendEffectOn(effect)) return;
    _effects.play(effect, keys: [event.eventId, event.transactionId]);
  }

  /// „Effekt abspielen“ im Menü, wenn [event] einen Effekt hat.
  VoidCallback? _replayEffectFor(Event event) {
    if (Motion.reduced(context)) return null;
    final effect = sendEffectOf(event, SendEffectMatcher.of(L10n.of(context)));
    if (effect == null) return null;
    return () => _effects.play(effect);
  }

  /// Der Geburtstags-Sticker aus dem Vorschlag über der Eingabe.
  Future<void> _sendBirthdaySticker(
    Room room,
    ImagePackImageContent sticker,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = L10n.of(context);
    if (sendEffectOn(SendEffect.birthday)) _effects.play(SendEffect.birthday);
    unawaited(_scrollToBottom());
    try {
      await sendSticker(context, room, sticker);
    } catch (e, s) {
      Logs().w('Geburtstags-Sticker nicht gesendet', e, s);
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.personChatStickerSendFailed)),
      );
    }
  }

  /// Messenger (Nachrichten-Menü): „Über anderen Kanal senden“, wenn die
  /// Person für [event] noch einen anderen Kanal hat; danach schreibt die
  /// Eingabe in diesen Kanal.
  VoidCallback? _sendElsewhereFor(Event event) {
    final chat = _chat;
    if (chat == null) return null;
    final channels = otherChannelsFor(chat, event, myUserId: _client.userID);
    if (channels.isEmpty) return null;
    return () => unawaited(
      sendElsewhere(
        context,
        event: event,
        timeline: _timelines[event.room.id],
        channels: channels,
        onSent: (room) {
          if (mounted) _selectChannel(room.id);
        },
      ),
    );
  }

  bool _isSelected(Event event) =>
      _selectedEvents.any((e) => e.eventId == event.eventId);

  /// Messenger (Aktionen): Tipp auf ein Absenderbild erwähnt die Person im
  /// Raum der Nachricht (vgl. onMention in chat_event_list.dart); der Kanal
  /// wechselt dorthin, denn die Erwähnung gilt nur dort.
  void _mention(Event event) {
    if (_editing != null && _editing!.room.id != event.room.id) return;
    if (_channelRoomId != event.room.id) _selectChannel(event.room.id);
    _input.value = insertMention(
      _input.value,
      '${event.senderFromMemoryOrFallback.mention} ',
    );
    setState(() {});
    _focus.requestFocus();
  }

  /// Messenger (Aktionen): Sprung zu einer Nachricht, etwa aus der Leiste
  /// der angehefteten Nachrichten; der Raum wird dabei Kanal.
  void _jumpToEvent(String roomId, String eventId) {
    if (_chat?.chatOf(roomId) == null) return;
    _selectChannel(roomId);
    jumpToEvent(roomId, eventId);
  }

  /// Messenger (Bewegung): ob die Seite (Chat oder neuer Chat) schon einmal
  /// stand; siehe [build].
  bool _pageShown = false;

  /// Messenger (Bewegung): vom Warten (Kreisel) blendet die Seite einmal
  /// herüber. Danach wechselt nichts mehr mit Blende (neuer Chat zum Chat,
  /// „Chat weg“): sonst stünden zwei Seiten mit demselben GlobalKey und
  /// demselben Fokus kurz nebeneinander.
  @override
  Widget build(BuildContext context) {
    final chat = _chat;
    if (chat != null || _newPerson != null) _pageShown = true;
    return MotionSwitcher(
      expand: true,
      scale: 1,
      duration: Motion.medium,
      child: KeyedSubtree(
        key: ValueKey(_pageShown),
        child: _pageFor(context, chat),
      ),
    );
  }

  Widget _pageFor(BuildContext context, PersonChat? chat) {
    final newPerson = _newPerson;
    if (chat == null && newPerson != null) {
      return _newChatScaffold(context, newPerson);
    }
    if (chat == null) {
      final ready = _personChats.index.value.ready;
      return Scaffold(
        appBar: AppBar(
          leading: FluffyThemes.isColumnMode(context)
              ? null
              : BackButton(onPressed: () => context.go('/rooms')),
        ),
        body: Center(
          child: MotionSwitcher(
            scale: 1,
            child: ready
                ? Padding(
                    key: const ValueKey('gone'),
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      L10n.of(context).personChatGone,
                      textAlign: TextAlign.center,
                    ),
                  )
                : const CircularProgressIndicator.adaptive(
                    key: ValueKey('loading'),
                  ),
          ),
        ),
      );
    }
    // Messenger: Benachrichtigungen für die Räume dieses Chats schweigen,
    // solange er offen ist (MatrixState.activeRoomIds).
    OpenPersonChat.set(this, {
      for (final c in chat.chats) c.room.id,
    }, _channel?.room.id);
    // Messenger (Aktionen): Zurück leert erst die Auswahl (vgl. chat_view).
    return PopScope(
      canPop: _selectedEvents.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(_selectedEvents.clear);
      },
      // Messenger (Kürzel): fängt, was Eingabefeld und Verlauf durchlassen.
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onPageKey,
        child: _scaffold(context, chat),
      ),
    );
  }

  /// Messenger (Neuer Chat): das Fenster für jemanden ohne Chat: oben die
  /// Person, unten die Eingabe wie im Chat, mit Kanalwahl aus den Netzen,
  /// in denen sich ein Chat anlegen lässt.
  Widget _newChatScaffold(BuildContext context, ContactPerson person) {
    final columnMode = FluffyThemes.isColumnMode(context);
    final choices = personStartChoices(person);
    final choice = _newChoiceOf(choices);
    final asking = personStartChoicesAsking(person);
    final l10n = L10n.of(context);
    final String hint;
    if (choice != null) {
      hint = l10n.personChatNoMessagesWith(person.name);
    } else if (asking) {
      hint = l10n.personChatAskingNetworks;
    } else {
      hint = l10n.personChatNoChannelDetail(person.name);
    }
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: columnMode
            ? null
            : BackButton(onPressed: () => context.go('/rooms')),
        titleSpacing: columnMode ? 24 : 0,
        title: Row(
          children: [
            PersonAvatar(person, size: 36),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                person.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          Expanded(
            // Messenger (Leere Seiten): Logo statt reinem Text; beim Fragen
            // der Netze schaut es mit der Lupe.
            // Messenger (Bewegung): Fragen und Ergebnis blenden über.
            child: MotionSwitcher(
              expand: true,
              scale: 1,
              duration: Motion.medium,
              child: EmptyState(
                key: ValueKey(hint),
                kind: asking && choice == null
                    ? EmptyStateKind.noResults
                    : EmptyStateKind.empty,
                text: hint,
                detail: choice != null ? l10n.emptyStateSayHello : null,
                child: asking && choice == null
                    ? const CircularProgressIndicator.adaptive()
                    : null,
              ),
            ),
          ),
          _newChatComposer(context, choices, choice),
        ],
      ),
    );
  }

  Widget _newChatComposer(
    BuildContext context,
    List<PersonStartChoice> choices,
    PersonStartChoice? choice,
  ) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final busy = _creatingChat || _newRoomId != null;
    final ready = choice != null && !busy;
    final canSend =
        ready && (_input.text.trim().isNotEmpty || _attachments.isNotEmpty);
    final mail = choice?.email ?? false;
    void create(VoidCallback then) => unawaited(_createChat(then));
    void onChannel(void Function(Room room) action) => create(() {
      final room = _channel?.room;
      if (room != null) action(room);
    });
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: FluffyThemes.maxTimelineWidth,
            ),
            child: Material(
              color: theme.colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(AppConfig.borderRadius),
              clipBehavior: Clip.hardEdge,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_attachments.isNotEmpty)
                    AttachmentTray(
                      files: _attachments,
                      onRemove: (file) =>
                          setState(() => _attachments.remove(file)),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                    child: TextField(
                      controller: _input,
                      focusNode: _focus,
                      readOnly: !ready,
                      autofocus: !PlatformInfos.isMobile,
                      minLines: 1,
                      maxLines: 8,
                      keyboardType: TextInputType.multiline,
                      textCapitalization: TextCapitalization.sentences,
                      textInputAction:
                          AppSettings.sendOnEnter.value &&
                              PlatformInfos.isMobile
                          ? TextInputAction.send
                          : null,
                      onSubmitted: (_) => _send(),
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: busy
                            ? l10n.personChatCreatingVia(
                                choice?.network.displayName(l10n) ?? '',
                              )
                            : choice == null
                            ? l10n.personChatNoChannel
                            : mail
                            ? l10n.personChatNewMailHint
                            : l10n.personChatMessageVia(
                                choice.network.displayName(l10n),
                              ),
                        hintMaxLines: 1,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      const SizedBox(width: 4),
                      SizedBox(
                        width: 48,
                        height: _controlHeight,
                        child: Center(
                          child: IconButton(
                            tooltip: l10n.personChatAttach,
                            icon: const Icon(Icons.add_circle_outline),
                            color: theme.colorScheme.onPrimaryContainer,
                            onPressed: ready
                                ? () => create(
                                    () => _togglePanel(ComposerPanel.attach),
                                  )
                                : null,
                          ),
                        ),
                      ),
                      _NewChatChannelButton(
                        choices: choices,
                        selected: choice,
                        busy: busy,
                        height: _controlHeight,
                        onSelected: (picked) {
                          setState(() => _newChoice = picked);
                          _focus.requestFocus();
                        },
                      ),
                      if (!mail || composerShowsEmojiTab)
                        SizedBox(
                          width: 48,
                          height: _controlHeight,
                          child: Center(
                            child: IconButton(
                              tooltip: mail
                                  ? l10n.emojis
                                  : l10n.personChatStickersGifs,
                              icon: Icon(
                                mail
                                    ? Icons.emoji_emotions_outlined
                                    : Icons.sticky_note_2_outlined,
                              ),
                              onPressed: ready
                                  ? () => create(
                                      () => _togglePanel(ComposerPanel.emojis),
                                    )
                                  : null,
                            ),
                          ),
                        ),
                      const Spacer(),
                      if (PlatformInfos.isMobile && ready)
                        CameraHoldButton(
                          onPhoto: () => onChannel(
                            (room) => _onAddAction(
                              room,
                              AddPopupMenuActions.photoCamera,
                            ),
                          ),
                          onVideo: () => onChannel(
                            (room) => _onAddAction(
                              room,
                              AddPopupMenuActions.videoCamera,
                            ),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 8),
                        // Messenger (Bewegung): Senden und Kreisel blenden über.
                        child: MotionSwitcher(
                          scale: 0.6,
                          child: busy
                              ? const Padding(
                                  key: ValueKey('busy'),
                                  padding: EdgeInsets.all(12),
                                  child: SizedBox.square(
                                    dimension: 20,
                                    child: CircularProgressIndicator.adaptive(
                                      strokeWidth: 2,
                                    ),
                                  ),
                                )
                              : IconButton(
                                  key: const Key('person_chat_send_button'),
                                  tooltip: L10n.of(context).send,
                                  icon: const Icon(Icons.send_outlined),
                                  onPressed: canSend ? _send : null,
                                  style: canSend
                                      ? IconButton.styleFrom(
                                          backgroundColor: theme.bubbleColor,
                                          foregroundColor: theme.onBubbleColor,
                                        )
                                      : null,
                                ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _scaffold(BuildContext context, PersonChat chat) {
    final pinnedRoom = _channel?.room;
    // Messenger (Raum): Einladung, Archiv, ersetzter oder verlassener Raum.
    final stateRoom = (_channel ?? chat.newestChat).room;
    final banner = roomStateBannerOf(stateRoom);
    final page = Scaffold(
      // Messenger (Bewegung): die Auswahlleiste gleitet herein.
      appBar: MotionAppBarSwitcher(
        mode: _selectedEvents.isNotEmpty,
        child: _selectedEvents.isNotEmpty
            ? MessageSelectionBar(
                events: List.of(_selectedEvents),
                myUserId: _client.userID,
                timelineOf: (roomId) => _timelines[roomId],
                onDone: () {
                  if (!mounted) return;
                  setState(_selectedEvents.clear);
                  if (!PlatformInfos.isMobile) _focus.requestFocus();
                },
              )
            : _appBar(context, chat),
      ),
      body: DropTarget(
        onDragDone: (details) {
          setState(() => _dragging = false);
          _addFiles(details.files);
        },
        onDragEntered: (_) => setState(() => _dragging = true),
        onDragExited: (_) => setState(() => _dragging = false),
        child: Stack(
          children: [
            Column(
              children: [
                // Messenger (Raum): Thread-Leiste, Einladungskarte statt
                // Verlauf, Zustandsleiste statt oder über dem Eingabefeld.
                MotionReveal(
                  child: _thread == null
                      ? null
                      : PersonChatThreadBar(onClose: _closeThread),
                ),
                // Messenger (Aktionen): angeheftete Nachrichten des Kanals.
                if (pinnedRoom != null && banner == RoomStateBanner.none)
                  PinnedEventsBar(room: pinnedRoom, onJump: _jumpToEvent),
                // Messenger (Später senden): geplante Nachrichten des Chats.
                if (banner == RoomStateBanner.none)
                  ScheduledMessagesBar(
                    rooms: [for (final c in chat.chats) c.room],
                  ),
                // Messenger (Verlauf): Hintergrund oder Saison-Szene hinter
                // Verlauf und Eingabe; die Eingabe schwebt darüber.
                Expanded(
                  child: TimelineBackdropArea(
                    client: _client,
                    // Messenger (Hintergrund je Chat).
                    chatIds: _chatIds(chat),
                    enabled: banner != RoomStateBanner.invite,
                    child: Column(
                      children: [
                        // Messenger (Präsentation): in einem Präsentationsraum
                        // steht die Bühne über dem Verlauf; der Host besitzt
                        // den Controller des Raums (Key: neuer Raum, neuer
                        // Controller).
                        // Am fremden Spieltisch (Relay in eine Gruppe)
                        // erst, wenn ein Szenenbild da ist.
                        if (_channel?.room case final room?
                            when banner == RoomStateBanner.none &&
                                (isPresentationRoom(room) ||
                                    _foreignStage(room)))
                          PresentationStageHost(
                            key: ValueKey('stage-${room.id}'),
                            room: room,
                            foreign: !isPresentationRoom(room),
                            input: _input,
                            onSend: _send,
                            events: () =>
                                _timelines[room.id]?.events ?? const <Event>[],
                            layers: stageLayers,
                          ),
                        // Messenger (Bewegung): Einladung und Verlauf blenden
                        // ineinander über, Zustandsleiste und Eingabe klappen
                        // auf und zu (etwa beim Annehmen einer Einladung).
                        Expanded(
                          child: MotionSwitcher(
                            expand: true,
                            scale: 1,
                            duration: Motion.medium,
                            child: banner == RoomStateBanner.invite
                                ? RoomInviteCard(
                                    stateRoom,
                                    key: const ValueKey('invite'),
                                  )
                                // Messenger (Verlauf): Leiste, Knopf „nach unten“;
                                // neu bei jeder Änderung des Saison-Looks (Blasen im
                                // Hintergrund-Stil).
                                : ListenableBuilder(
                                    key: const ValueKey('timeline'),
                                    listenable: TimelineBackdrop.changes,
                                    builder: (context, _) => _timelineOverlays(
                                      _timeline(context, chat),
                                    ),
                                  ),
                          ),
                        ),
                        MotionReveal(
                          alignment: Alignment.bottomCenter,
                          child: banner != RoomStateBanner.none
                              ? RoomStateBar(room: stateRoom, banner: banner)
                              : null,
                        ),
                        // Messenger (Geburtstag): „Alles Gute wünschen“.
                        BirthdaySuggestion(
                          person: chat.person,
                          personKey: widget.personKey,
                          room:
                              banner != RoomStateBanner.none ||
                                  _channel?.network == ChatNetwork.email
                              ? null
                              : _channel?.room,
                          events: _items.map((item) => item.event),
                          store: _store,
                          onSend: _sendBirthdaySticker,
                        ),
                        // Messenger (Antwortvorschläge): offene Antworten
                        // der Gegenseite als Chips; liest die ungefilterten
                        // Events des Kanals (eigenständige Vorschläge sind im
                        // Verlauf versteckt).
                        SuggestionChips(
                          room:
                              banner != RoomStateBanner.none ||
                                  _channel?.network == ChatNetwork.email
                              ? null
                              : _channel?.room,
                          events:
                              _timelines[_channel?.room.id]?.events ??
                              const <Event>[],
                        ),
                        MotionReveal(
                          alignment: Alignment.bottomCenter,
                          child:
                              roomStateHidesComposer(
                                banner,
                                onlyRoom: chat.chats.length == 1,
                              )
                              ? null
                              // Messenger (Eingabe): Aufnahme der Sprachnachricht.
                              : RecordingViewModel(
                                  builder: (context, recording) =>
                                      _composer(context, chat, recording),
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            // Messenger (Bewegung): die Fläche zum Ablegen blendet ein und
            // aus, das Symbol wächst dabei leicht.
            Positioned.fill(
              child: IgnorePointer(
                ignoring: !_dragging,
                child: MotionSwitcher(
                  expand: true,
                  scale: 1,
                  child: _dragging
                      ? Container(
                          key: const ValueKey('drop'),
                          color: Theme.of(
                            context,
                          ).scaffoldBackgroundColor.withAlpha(230),
                          alignment: Alignment.center,
                          child: TweenAnimationBuilder<double>(
                            tween: Tween(begin: 0.8, end: 1),
                            duration: Motion.of(context, Motion.medium),
                            curve: Motion.curve,
                            builder: (context, scale, child) =>
                                Transform.scale(scale: scale, child: child),
                            child: const Icon(Icons.upload_outlined, size: 100),
                          ),
                        )
                      : const SizedBox.shrink(key: ValueKey('no-drop')),
                ),
              ),
            ),
            // Messenger (Effekte): Konfetti & Co., nimmt keine Tipps an.
            Positioned.fill(child: SendEffectOverlay(controller: _effects)),
          ],
        ),
      ),
    );
    // Messenger (Raum): auf breiten Bildschirmen die Details als dritte
    // Spalte, wie im Einzelchat.
    final detailsRoom = _detailsColumnRoom;
    if (detailsRoom == null) return page;
    return Row(
      children: [
        Expanded(child: page),
        RoomDetailsColumn(
          room: detailsRoom,
          onClose: () => _toggleDetailsColumn(null),
        ),
      ],
    );
  }

  /// Die Nummern der Person: aus dem Adressbuch (mit Etikett), dann die der
  /// Telefon-Chats (WhatsApp, Signal), ohne doppelte.
  List<(String, String)> _phoneNumbers(PersonChat chat) {
    final seen = <String>{};
    final numbers = <(String, String)>[];
    void add(String label, String raw) {
      final number = raw.replaceAll(RegExp(r'[^\d+*#]'), '');
      final digits = number.replaceAll(RegExp(r'\D'), '');
      if (digits.isEmpty) return;
      // +49 171 … und 0171 … sind dieselbe Nummer.
      final key = digits.length > 9
          ? digits.substring(digits.length - 9)
          : digits;
      if (seen.add(key)) numbers.add((label, number));
    }

    // Messenger: Räume ohne Person (Gruppen, Bots) haben kein Telefon.
    if (chat.isRoomOnly) return numbers;
    for (final phone in chat.person!.phones) {
      add(phone.label, phone.value);
    }
    for (final c in chat.chats) {
      final digits = directChatPhoneDigits(c.room);
      if (digits != null) add('', '+$digits');
    }
    return numbers;
  }

  PreferredSizeWidget _appBar(BuildContext context, PersonChat chat) => AppBar(
    automaticallyImplyLeading: false,
    leading: FluffyThemes.isColumnMode(context)
        ? null
        : BackButton(onPressed: () => context.go('/rooms')),
    titleSpacing: FluffyThemes.isColumnMode(context) ? 24 : 0,
    // Tipp auf Bild oder Namen: die Kontaktkarte der Person, bei einem Raum
    // ohne Person (Gruppe, Bot) dessen Details.
    title: InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => chat.isRoomOnly
          ? _openDetails(chat.chats.first.room.id)
          // Die Kontaktkarte direkt über dem Chat, ohne die Kontaktliste.
          : showPersonCardForRoom(context, chat.chats.first.room.id),
      child: Row(
        children: [
          _avatar(chat),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // Messenger (Bewegung): ein neuer Name blendet über.
                MotionSwitcher(
                  scale: 1,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    chat.name,
                    key: ValueKey(chat.name),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    // Messenger (Bewegung): ein Netz ohne Chat wird
                    // kräftig, sobald es einen hat (gleicher Key, also
                    // dasselbe Logo).
                    for (final (network, pending) in [
                      for (final n in chat.networks) (n, false),
                      for (final n in chat.pendingNetworks) (n, true),
                    ])
                      Padding(
                        key: ValueKey(network),
                        padding: const EdgeInsets.only(right: 3),
                        child: AnimatedOpacity(
                          opacity: pending ? 0.45 : 1,
                          duration: Motion.of(context, Motion.medium),
                          curve: Motion.curve,
                          child: NetworkLogo(network, size: 14),
                        ),
                      ),
                    const SizedBox(width: 4),
                    // Messenger (Geburtstag): Hinweis vor dem Status.
                    // Messenger (Bewegung): Hinweise schieben sich auf.
                    MotionReveal(
                      axis: Axis.horizontal,
                      alignment: Alignment.centerLeft,
                      child: (chat.person?.hasBirthdayToday() ?? false)
                          ? const Padding(
                              padding: EdgeInsets.only(right: 6),
                              child: BirthdayHint(),
                            )
                          : null,
                    ),
                    // Messenger: Timer selbstlöschender Nachrichten im
                    // gewählten Raum.
                    DisappearingTimerHint((_channel ?? chat.newestChat).room),
                    Flexible(
                      child: PersonStatus(
                        [for (final c in chat.chats) c.room],
                        key: ValueKey(chat.chats.map((c) => c.room.id).join()),
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    ),
    actions: [
      // Messenger (TeamSpeak): Sprachkanal betreten, nur in Räumen der Bridge.
      TeamSpeakJoinButton(
        room: (_channel ?? chat.newestChat).room,
        key: ValueKey('ts_${(_channel ?? chat.newestChat).room.id}'),
      ),
      // Messenger (Raum): Anruf (MatrixRTC) im gewählten Raum.
      if ((_channel ?? chat.newestChat).room case final room
          when room.membership == Membership.join)
        RoomCallButton(room, key: ValueKey('call_${room.id}')),
      if (_phoneNumbers(chat) case final numbers when numbers.isNotEmpty)
        // Anruf und SMS über das Telefon, wie im Kopf des Einzelchats.
        PopupMenuButton<Uri>(
          icon: const Icon(Icons.phone_forwarded_outlined),
          tooltip: L10n.of(context).personChatCallByPhone,
          onSelected: launchUrl,
          itemBuilder: (_) => [
            for (final (label, number) in numbers) ...[
              PopupMenuItem(
                value: Uri(scheme: 'tel', path: number),
                child: ListTile(
                  leading: const Icon(Icons.call_outlined),
                  title: Text(L10n.of(context).startCall),
                  subtitle: Text(label.isEmpty ? number : '$label · $number'),
                ),
              ),
              PopupMenuItem(
                value: Uri(scheme: 'sms', path: number),
                child: ListTile(
                  leading: const Icon(Icons.sms_outlined),
                  title: const Text('SMS'),
                  subtitle: Text(label.isEmpty ? number : '$label · $number'),
                ),
              ),
            ],
          ],
        ),
      // Messenger (Raum): Einladung und Archiv haben keine Details.
      if (chat.chats.first.room.membership != Membership.join)
        const SizedBox.shrink()
      else if (chat.chats.length == 1)
        IconButton(
          icon: const Icon(Icons.info_outlined),
          tooltip: L10n.of(context).personChatDetailsVia(
            chat.chats.first.network.displayName(L10n.of(context)),
          ),
          onPressed: () => _openDetails(chat.chats.first.room.id),
        )
      else
        PopupMenuButton<String>(
          icon: const Icon(Icons.info_outlined),
          tooltip: L10n.of(context).personChatDetails,
          onSelected: _openDetails,
          itemBuilder: (context) => [
            for (final c in chat.chats)
              PopupMenuItem(
                value: c.room.id,
                child: PersonRoomTile(
                  c,
                  withMailbox: mailboxNeeded(c, chat.chats),
                  title: L10n.of(context).personChatDetailsVia(
                    c.network.displayName(L10n.of(context)),
                  ),
                ),
              ),
          ],
        ),
      // Messenger (Raum): Suche, Verschlüsselung, Verlassen … des gewählten
      // Raums.
      if ((_channel ?? chat.newestChat).room case final room
          when room.membership == Membership.join)
        ChatSettingsPopupMenu(
          room,
          false,
          personRooms: [for (final c in chat.chats) c.room],
          // Messenger (Kürzel): der ganze Chat mit seinen Tastenkürzeln;
          // „Chat löschen“ ersetzt dort „Verlassen“ (wie in der Chatliste).
          chatActions: () => _chatMenuActions(chat),
          showLeave: _isPlainGroup(chat),
          key: ValueKey('menu_${room.id}'),
        ),
    ],
  );

  /// Bild der Person, bei einem Raum ohne Person das Raumbild wie in der
  /// Chatliste.
  Widget _avatar(PersonChat chat, {double size = 36}) {
    final person = chat.person;
    if (person != null) return PersonAvatar(person, size: size);
    final room = chat.chats.first.room;
    return Avatar(
      mxContent: room.avatar,
      name: room.getDisplayNameWithoutBots(MatrixLocals(L10n.of(context))),
      size: size,
    );
  }

  Widget _timeline(BuildContext context, PersonChat chat) {
    final theme = Theme.of(context);
    final colors = [theme.secondaryBubbleColor, theme.bubbleColor];
    final horizontalPadding = FluffyThemes.isColumnMode(context) ? 8.0 : 0.0;
    final networks = {for (final c in chat.chats) c.room.id: c.network};
    final items = _items;
    // Messenger (Verlauf): Linie „ungelesen“, „gesehen von“, Hintergrundbild.
    final readMarkerIndex = _readMarkerIndex();
    final latestOwn = _latestOwnEventIds();
    final hasWallpaper = TimelineBackdrop.isSet(
      _client,
      chatIds: _chatIds(chat),
    );
    // Messenger (Leere Seiten): ganz ohne Nachrichten das Logo.
    final empty =
        items.isEmpty &&
        !_hasMoreHistory &&
        !_loadingHistory &&
        _loading.isEmpty &&
        _timelines.isNotEmpty;
    // Messenger (Bewegung): Logo und Verlauf blenden ineinander über.
    return MotionSwitcher(
      expand: true,
      scale: 1,
      duration: Motion.medium,
      child: KeyedSubtree(
        key: ValueKey(empty),
        child: empty
            ? EmptyState(
                kind: EmptyStateKind.empty,
                text: L10n.of(context).personChatNoMessagesWith(chat.name),
                detail: L10n.of(context).emptyStateSayHello,
                framed: true,
              )
            : _timelineList(
                context,
                items: items,
                colors: colors,
                horizontalPadding: horizontalPadding,
                networks: networks,
                readMarkerIndex: readMarkerIndex,
                latestOwn: latestOwn,
                hasWallpaper: hasWallpaper,
              ),
      ),
    );
  }

  Widget _timelineList(
    BuildContext context, {
    required List<_Item> items,
    required List<Color> colors,
    required double horizontalPadding,
    required Map<String, ChatNetwork> networks,
    required int? readMarkerIndex,
    required Set<String> latestOwn,
    required bool hasWallpaper,
  }) {
    // Messenger (Bewegung): Zeilen behalten ihren Zustand, wenn unten eine
    // neue Nachricht dazukommt (sonst baute jede neu und nichts könnte sich
    // in ihr bewegen, etwa „gesehen von“, das zur neuen Nachricht wandert).
    Map<String, int>? indexOfKey;
    int? findIndex(Key key) {
      if (key is! ValueKey<String>) return null;
      indexOfKey ??= {
        for (final (i, item) in items.indexed)
          item.event.transactionId ?? item.event.eventId: i,
      };
      return indexOfKey![key.value];
    }

    return SelectionArea(
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(AppSettings.fontSizeFactor.value),
        ),
        child: ListView.builder(
          controller: _scroll,
          reverse: true,
          padding: EdgeInsets.symmetric(
            vertical: 8,
            horizontal: horizontalPadding,
          ),
          keyboardDismissBehavior: PlatformInfos.isIOS
              ? ScrollViewKeyboardDismissBehavior.onDrag
              : ScrollViewKeyboardDismissBehavior.manual,
          itemCount: items.length + 1,
          findChildIndexCallback: findIndex,
          itemBuilder: (context, i) {
            if (i == items.length) return _historyFooter(context);
            final item = items[i];
            final event = item.event;
            final older = i + 1 < items.length ? items[i + 1] : null;
            final newer = i > 0 ? items[i - 1] : null;
            final network = networks[event.room.id];
            final displayDate =
                older == null ||
                !event.originServerTs.sameDay(older.event.originServerTs);
            // Messenger (Verlauf): Statusgruppen wie in chat_event_list.dart.
            final collapse = collapseState(
              isState: event.isCollapsedState,
              newerIsState: newer?.event.isCollapsedState,
              olderIsState: older?.event.isCollapsedState,
              expanded: _expandedEventIds.contains(event.eventId),
            );
            final key = event.transactionId ?? event.eventId;
            final tile = Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Messenger (Bewegung): eine neue Nachricht (samt Datum)
                // klappt mit Blenden auf; beim ersten Laden und beim Scrollen
                // steht sie sofort da.
                MotionEnter(
                  animate: key == _animateInKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (displayDate && !collapse.isCollapsed)
                        _DateChip(event.originServerTs),
                      Message(
                        event,
                        // Nachbarn nur aus demselben Raum: so beginnt bei jedem
                        // Wechsel des Netzes ein neuer Block mit Uhrzeit und Logo.
                        nextEvent: older?.timeline == item.timeline
                            ? older!.event
                            : null,
                        previousEvent: newer?.timeline == item.timeline
                            ? newer!.event
                            : null,
                        bigEmojis: _bigEmojis,
                        onSwipe: () => _reply(event),
                        // Messenger (Aktionen): Info, Erwähnen, Mehrfachauswahl.
                        onInfoTab: (e) => e.showInfoDialog(context),
                        onMention: () => _mention(event),
                        onEdit: () => _startEdit(event),
                        onSelect: _onSelect,
                        // Messenger (Verlauf): Tippen auf die Antwort-Vorlage.
                        scrollToEventId: (id) => jumpToEvent(event.room.id, id),
                        highlightMarker: _highlightEventId == event.eventId,
                        // Die Linie kommt unter „gesehen von“, siehe unten.
                        displayReadMarker: false,
                        wallpaperMode: hasWallpaper,
                        isCollapsed: collapse.isCollapsed,
                        onExpand: collapse.canExpand
                            ? () => _expandFrom(
                                i,
                                !_expandedEventIds.contains(event.eventId),
                              )
                            : null,
                        longPressSelect: _selectedEvents.isNotEmpty,
                        selected: _isSelected(event),
                        singleSelected:
                            _selectedEvents.singleOrNull?.eventId ==
                            event.eventId,
                        timeline: item.timeline,
                        scrollController: _scroll,
                        colors: colors,
                        // Messenger (Raum): Thread-Wurzeln mit „n Antworten“.
                        enterThread: _thread == null
                            ? (id) => _enterThread(event.room, id)
                            : null,
                        networkBadge: network == null
                            ? null
                            : NetworkLogo(network, size: 13),
                        // Messenger (Nachrichten-Menü): Rechtsklick, langes
                        // Drücken und Knöpfe beim Überfahren statt Auswahl.
                        onContextMenu: (anchor, {reactionsOnly = false}) =>
                            _openMessageMenu(event, anchor, reactionsOnly),
                      ),
                    ],
                  ),
                ),
                // Messenger (Verlauf): gesehen von, Tippen, Verschlüsselung.
                // Messenger (Bewegung): „gesehen von“ und die Linie klappen
                // auf und zu, etwa wenn „gesehen von“ zur neuen Nachricht
                // wandert.
                MotionReveal(
                  child: latestOwn.contains(event.eventId)
                      ? SeenByRow(event: event, timeline: item.timeline)
                      : null,
                ),
                MotionReveal(
                  child: i == readMarkerIndex ? const ReadMarkerLine() : null,
                ),
                if (i == 0) _timelineBottom(networks),
              ],
            );
            // Messenger (Verlauf): AutoScrollTag für jumpToEvent.
            return AutoScrollTag(
              key: ValueKey(key),
              index: i,
              controller: _scroll,
              // Messenger (Kürzel): merkt sich die Nachricht unter der Maus.
              child: MouseRegion(
                opaque: false,
                onEnter: (_) => _hoveredEvent = event,
                onExit: (_) {
                  if (_hoveredEvent?.eventId == event.eventId) {
                    _hoveredEvent = null;
                  }
                },
                child: tile,
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _historyFooter(BuildContext context) {
    if (!_hasMoreHistory) return const SizedBox(height: 8);
    if (!_loadingHistory && !_historyStalled) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _requestHistory();
      });
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(8),
        // Messenger (Bewegung): Kreisel und Knopf blenden ineinander über.
        child: MotionSwitcher(
          scale: 0.9,
          child: _loadingHistory
              ? const CircularProgressIndicator.adaptive(
                  key: ValueKey('history-loading'),
                  strokeWidth: 2,
                )
              : TextButton.icon(
                  key: const ValueKey('history-button'),
                  onPressed: () => _requestHistory(force: true),
                  icon: const Icon(Icons.arrow_upward_outlined),
                  label: Text(L10n.of(context).personChatLoadOlder),
                ),
        ),
      ),
    );
  }

  /// Höhe der Knöpfe neben dem Eingabefeld wie im normalen Chat, damit
  /// Kanal-Logo, ⊕, Eingabe und Senden auf einer Linie sitzen.
  static const double _controlHeight = composerControlHeight;

  void _addFiles(Iterable<XFile> files) {
    if (files.isEmpty || !mounted) return;
    setState(() => _attachments.addAll(files));
    _focus.requestFocus();
  }

  Future<void> _onAddAction(Room room, AddPopupMenuActions action) async {
    if (action == AddPopupMenuActions.photoCamera ||
        action == AddPopupMenuActions.videoCamera) {
      _focus.unfocus();
    }
    final files = await runAddPopupMenuAction(context, room, action);
    _addFiles(files);
  }

  /// Messenger (Später senden): nur Text, keine Anhänge, Änderungen oder
  /// Mails.
  ValueChanged<DateTime>? _scheduleFor(ContactChat channel) =>
      _attachments.isEmpty &&
          _editing == null &&
          channel.network != ChatNetwork.email
      ? _scheduleSend
      : null;

  /// Messenger (Nach dem Lesen löschen): nicht beim Bearbeiten, nicht als
  /// Mail.
  ValueChanged<bool>? _deleteOnReadFor(ContactChat channel) =>
      _editing == null && channel.network != ChatNetwork.email
      ? (v) => setState(() => _deleteOnRead = v)
      : null;

  /// Messenger (Eingabe): Sticker aus der `:`-Liste des Felds, wie aus der
  /// Sticker-Auswahl.
  void _sendStickerFromSearch(Room room, ImagePackImageContent sticker) {
    final store = Matrix.of(context).store;
    sendSticker(context, room, sticker)
        .then((sent) async {
          if (!sent) return;
          await RecentStickersStore.add(store, room.client.userID, sticker.url);
        })
        .catchError(
          (Object e, StackTrace s) => Logs().w('Sticker nicht gesendet', e, s),
        );
  }

  /// Einfügen wie im normalen Chat: Dateien oder ein Bild aus der
  /// Zwischenablage kommen in die Anhangsleiste, sonst wird Text eingefügt.
  Future<void> _pasteFromClipboard() async {
    final files = await Pasteboard.files();
    if (files.isNotEmpty) {
      _addFiles(files.map(XFile.new));
      return;
    }
    final image = await Pasteboard.image;
    if (image != null) {
      _addFiles([imageXFileFromBytes(image)]);
      return;
    }
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (text == null || text.isEmpty) return;
    final value = _input.value;
    final selection = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    _input.value = TextEditingValue(
      text: value.text.replaceRange(selection.start, selection.end, text),
      selection: TextSelection.collapsed(offset: selection.start + text.length),
    );
    setState(() {});
  }

  List<Emoji> _suggestionEmojis(BuildContext context) => getDefaultEmojiLocale(
    AppSettings.emojiSuggestionLocale.value.isNotEmpty
        ? Locale(AppSettings.emojiSuggestionLocale.value)
        : Localizations.localeOf(context),
  ).fold([], (emojis, category) => emojis..addAll(category.emoji));

  Widget _composer(
    BuildContext context,
    PersonChat chat,
    RecordingViewModelState recording,
  ) {
    final theme = Theme.of(context);
    final channel = _channel ?? chat.newestChat;
    final replyTo = _replyTo;
    final editing = _editing;
    final pendingEmail = _pendingEmailRoomId != null;
    // Messenger (Eingabe): Grund, warum im Kanal nichts rausgehen kann.
    final blocked = composerBlockedReason(context, channel.room);
    final canSend =
        blocked == null &&
        !pendingEmail &&
        (_input.text.trim().isNotEmpty || _attachments.isNotEmpty);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: FluffyThemes.maxTimelineWidth,
            ),
            child: OverlayPortal(
              controller: _pickerPortal,
              overlayChildBuilder: (_) =>
                  _panelOverlay(context, chat, channel, blocked, canSend),
              child: CompositedTransformTarget(
                link: _pickerLink,
                child: TapRegion(
                  groupId: _pickerGroup,
                  child: Material(
                    key: _composerKey,
                    color: theme.colorScheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(AppConfig.borderRadius),
                    clipBehavior: Clip.hardEdge,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Messenger (Bewegung): Antwort, Anhänge und Aufnahme
                        // klappen über dem Feld auf und zu.
                        MotionReveal(
                          alignment: Alignment.bottomCenter,
                          child: editing != null
                              ? _replyBar(
                                  context,
                                  editing,
                                  label: L10n.of(context).edit,
                                  // Messenger (Aktionen): mit Rückfrage bei
                                  // Änderungen.
                                  onClose: _cancelEdit,
                                )
                              : replyTo != null
                              ? _replyBar(context, replyTo)
                              : null,
                        ),
                        MotionReveal(
                          alignment: Alignment.bottomCenter,
                          child: _attachments.isEmpty
                              ? null
                              : AttachmentTray(
                                  files: _attachments,
                                  onRemove: (file) =>
                                      setState(() => _attachments.remove(file)),
                                ),
                        ),
                        // Messenger (Eingabe): laufende Aufnahme über dem Feld.
                        MotionReveal(
                          alignment: Alignment.bottomCenter,
                          child: !recording.isRecording
                              ? null
                              : RecordingInputRow(
                                  state: recording,
                                  onSend:
                                      (path, duration, waveform, fileName) =>
                                          _sendVoice(
                                            channel.room,
                                            path,
                                            duration,
                                            waveform,
                                            fileName,
                                          ),
                                ),
                        ),
                        Builder(
                          builder: (context) {
                            // Messenger (Eingabe): Kanalwahl als Fenster
                            // über der Eingabe, wie die Emoji-Auswahl.
                            final channelPicker = Tooltip(
                              message: L10n.of(context).personChatChooseChannel,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(
                                  _controlHeight / 2,
                                ),
                                onTap: () =>
                                    _togglePanel(ComposerPanel.channel),
                                child: SizedBox(
                                  height: _controlHeight,
                                  child: Padding(
                                    padding: const EdgeInsets.only(
                                      left: 12,
                                      right: 4,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        // Messenger (Bewegung): ein neuer
                                        // Kanal blendet sein Logo über.
                                        MotionSwitcher(
                                          child: pendingEmail
                                              ? const SizedBox.square(
                                                  key: ValueKey('pending'),
                                                  dimension: 24,
                                                  child:
                                                      CircularProgressIndicator.adaptive(
                                                        strokeWidth: 2,
                                                      ),
                                                )
                                              : KeyedSubtree(
                                                  key: ValueKey(
                                                    channel.room.id,
                                                  ),
                                                  child: NetworkLogo(
                                                    channel.network,
                                                    size: 24,
                                                  ),
                                                ),
                                        ),
                                        // ▾ zu, ▴ offen: dreht sich.
                                        AnimatedRotation(
                                          turns: _panel == ComposerPanel.channel
                                              ? 0.5
                                              : 0,
                                          duration: Motion.of(
                                            context,
                                            Motion.fast,
                                          ),
                                          curve: Motion.curve,
                                          child: const Icon(
                                            Icons.arrow_drop_down,
                                            size: 18,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                            final addButton = SizedBox(
                              width: 48,
                              height: _controlHeight,
                              child: Center(
                                // Messenger (Eingabe): Anhängen als Raster
                                // über der Eingabe, wie bei WhatsApp/Signal.
                                child: IconButton(
                                  tooltip: L10n.of(context).personChatAttach,
                                  icon: _panelIcon(
                                    _panel == ComposerPanel.attach
                                        ? _panelOpenIcon
                                        : Icons.add_circle_outline,
                                  ),
                                  color: theme.colorScheme.onPrimaryContainer,
                                  onPressed: blocked == null && !pendingEmail
                                      ? () => _togglePanel(ComposerPanel.attach)
                                      : null,
                                ),
                              ),
                            );
                            // Messenger: im Mail-Kanal keine Sticker und
                            // GIFs; am Handy bleibt dann nichts (Emojis
                            // bringt die Tastatur), am Desktop nur Emojis.
                            final mail = channel.network == ChatNetwork.email;
                            // Messenger (Mail-Chat): Postfach-Knopf neben dem
                            // Kanal, wenn es mehrere Postfächer gibt.
                            if (mail) unawaited(_loadMailboxes());
                            final mailboxChoice = pendingEmail
                                ? null
                                : mailboxChoiceFor(
                                    room: channel.room,
                                    mail: mail,
                                    replyTo: replyTo,
                                    mailboxes: _mailboxes,
                                  );
                            final emojiButton = SizedBox(
                              width: 48,
                              height: _controlHeight,
                              child: Center(
                                child: IconButton(
                                  // Messenger: Sticker-Symbol wie bei WhatsApp;
                                  // auf Handy und Tablet hat die Auswahl keine
                                  // Emojis (die bringt die Tastatur).
                                  tooltip: mail
                                      ? L10n.of(context).emojis
                                      : composerShowsEmojiTab
                                      ? L10n.of(
                                          context,
                                        ).personChatEmojisStickersGifs
                                      : L10n.of(context).personChatStickersGifs,
                                  icon: _panelIcon(
                                    _panel == ComposerPanel.emojis
                                        ? _panelOpenIcon
                                        : mail
                                        ? Icons.emoji_emotions_outlined
                                        : Icons.sticky_note_2_outlined,
                                  ),
                                  onPressed: blocked == null
                                      ? () => _togglePanel(ComposerPanel.emojis)
                                      : null,
                                ),
                              ),
                            );
                            final field = Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: 2.0,
                              ),
                              child: Actions(
                                actions: kIsWeb
                                    ? {}
                                    : <Type, Action<Intent>>{
                                        PasteTextIntent:
                                            CallbackAction<PasteTextIntent>(
                                              onInvoke: (_) =>
                                                  _pasteFromClipboard(),
                                            ),
                                      },
                                child: InputBar(
                                  room: channel.room,
                                  minLines: 1,
                                  maxLines: 8,
                                  // Messenger (Eingabe): gesperrter Kanal.
                                  readOnly: blocked != null,
                                  autofocus: !PlatformInfos.isMobile,
                                  keyboardType: TextInputType.multiline,
                                  textInputAction:
                                      AppSettings.sendOnEnter.value &&
                                          PlatformInfos.isMobile
                                      ? TextInputAction.send
                                      : null,
                                  onSubmitted: (_) => _send(),
                                  onSubmitImage: (image) {
                                    if (image != null) {
                                      _addFiles([imageXFileFromBytes(image)]);
                                    }
                                  },
                                  onInsertFile: (file) => _addFiles([file]),
                                  focusNode: _focus,
                                  controller: _input,
                                  onChanged: (_) => setState(() {}),
                                  suggestionEmojis: _suggestionEmojis(context),
                                  suggestions: _suggestions,
                                  onStickerSelected:
                                      blocked == null &&
                                          !pendingEmail &&
                                          channel.network != ChatNetwork.email
                                      ? (sticker) => _sendStickerFromSearch(
                                          channel.room,
                                          sticker,
                                        )
                                      : null,
                                  decoration: InputDecoration(
                                    contentPadding: const EdgeInsets.only(
                                      left: 6.0,
                                      right: 6.0,
                                      bottom: 6.0,
                                      top: 3.0,
                                    ),
                                    counter: const SizedBox.shrink(),
                                    // Im Mail-Chat wird jede Nachricht eine neue
                                    // Mail (vgl. ChatInputRow), eine Antwort
                                    // braucht keinen Betreff; beides nennt das
                                    // Postfach.
                                    // Messenger (Eingabe): gesperrter Kanal.
                                    hintText:
                                        blocked ??
                                        (pendingEmail
                                            ? L10n.of(
                                                context,
                                              ).personChatCreatingMailChat
                                            : mail
                                            ? mailComposerHint(
                                                L10n.of(context),
                                                reply: replyTo != null,
                                              )
                                            : L10n.of(
                                                context,
                                              ).personChatMessageVia(
                                                channel.network.displayName(
                                                  L10n.of(context),
                                                ),
                                              )),
                                    hintMaxLines: blocked == null ? 1 : 3,
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    filled: false,
                                  ),
                                ),
                              ),
                            );
                            final sendButton = ConstrainedBox(
                              constraints: const BoxConstraints(
                                minWidth: _controlHeight,
                                minHeight: _controlHeight,
                              ),
                              child: Padding(
                                // Messenger (Eingabe): Abstand der Pille zum Rand,
                                // wie oben und unten.
                                padding: const EdgeInsetsDirectional.only(
                                  end: 8,
                                ),
                                child: Center(
                                  // Messenger (Eingabe): Senden oder Mikrofon, daneben
                                  // das Chevron mit Sendeoptionen (wie bei Signal).
                                  child: ComposerSendButton(
                                    canSend: canSend,
                                    onSend: _send,
                                    // Keine Sprachnachrichten als Mail.
                                    offerVoice:
                                        blocked == null &&
                                        !pendingEmail &&
                                        editing == null &&
                                        channel.network != ChatNetwork.email,
                                    recording: recording,
                                    room: channel.room,
                                    onSchedule: _scheduleFor(channel),
                                    deleteOnRead: _deleteOnRead,
                                    onDeleteOnReadChanged: _deleteOnReadFor(
                                      channel,
                                    ),
                                    onToggleOptions: () =>
                                        _togglePanel(ComposerPanel.send),
                                    optionsOpen: _panel == ComposerPanel.send,
                                  ),
                                ),
                              ),
                            );
                            // Messenger (Eingabe): zweizeilig wie in der Claude-App:
                            // oben das Feld über die ganze Breite, darunter links ⊕,
                            // Kanal und Emoji/Sticker, rechts Kamera (Handy) und
                            // Senden/Mikrofon.
                            return Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    10,
                                    6,
                                    10,
                                    0,
                                  ),
                                  child: field,
                                ),
                                Row(
                                  children: [
                                    const SizedBox(width: 4),
                                    // Links die Knöpfe; der Postfach-Knopf
                                    // kürzt seinen Text, wenn es eng wird.
                                    Expanded(
                                      child: Row(
                                        children: [
                                          addButton,
                                          channelPicker,
                                          if (mailboxChoice != null)
                                            Flexible(
                                              child: MailboxButton(
                                                choice: mailboxChoice,
                                                height: _controlHeight,
                                                open:
                                                    _panel ==
                                                    ComposerPanel.mailbox,
                                                onPressed: () => _togglePanel(
                                                  ComposerPanel.mailbox,
                                                ),
                                              ),
                                            ),
                                          if (!mail || composerShowsEmojiTab)
                                            emojiButton,
                                        ],
                                      ),
                                    ),
                                    if (PlatformInfos.isMobile &&
                                        blocked == null &&
                                        !pendingEmail)
                                      // Halten nimmt ein Video auf.
                                      CameraHoldButton(
                                        onPhoto: () => _onAddAction(
                                          channel.room,
                                          AddPopupMenuActions.photoCamera,
                                        ),
                                        onVideo: () => _onAddAction(
                                          channel.room,
                                          AddPopupMenuActions.videoCamera,
                                        ),
                                      ),
                                    sendButton,
                                  ],
                                ),
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Messenger (Eingabe): das offene Fenster ([_panel]) schwebt über der
  /// Eingabe, links bündig; am Handy so breit wie die Eingabe, am Desktop
  /// schmaler. Die Emoji-Auswahl hat eine feste Höhe, Anhängen und
  /// Kanalwahl sind so hoch wie ihr Inhalt. Ein Tipp daneben oder Esc
  /// schließt es.
  Widget _panelOverlay(
    BuildContext context,
    PersonChat chat,
    ContactChat channel,
    String? blocked,
    bool canSend,
  ) {
    final panel = _panel;
    final window = panel == null
        ? null
        : _panelWindow(context, panel, chat, channel, blocked, canSend);
    // Die Sendeoptionen hängen rechts am Senden-Knopf, die übrigen links.
    final right = panel == ComposerPanel.send;
    // Messenger (Bewegung): je Ecke ein Wechsler; ein Fenster erscheint und
    // geht mit Blenden und kurzem Gleiten, ein Wechsel blendet über.
    Widget corner(bool atRight, Widget? child) => Align(
      alignment: Alignment.topLeft,
      child: CompositedTransformFollower(
        link: _pickerLink,
        targetAnchor: atRight ? Alignment.topRight : Alignment.topLeft,
        followerAnchor: atRight ? Alignment.bottomRight : Alignment.bottomLeft,
        offset: const Offset(0, -8),
        child: MotionPanelSwitcher(
          alignment: atRight ? Alignment.bottomRight : Alignment.bottomLeft,
          child: child,
        ),
      ),
    );
    return Stack(
      children: [
        corner(false, right ? null : window),
        corner(true, right ? window : null),
      ],
    );
  }

  /// Das Fenster [panel] selbst, oder `null`, wenn es gerade nichts zu
  /// zeigen hat.
  Widget? _panelWindow(
    BuildContext context,
    ComposerPanel panel,
    PersonChat chat,
    ContactChat channel,
    String? blocked,
    bool canSend,
  ) {
    final schedule = _scheduleFor(channel);
    final deleteOnRead = _deleteOnReadFor(channel);
    final mailboxChoice = mailboxChoiceFor(
      room: channel.room,
      mail: channel.network == ChatNetwork.email,
      replyTo: _replyTo,
      mailboxes: _mailboxes,
    );
    if (panel == ComposerPanel.mailbox &&
        (mailboxChoice == null || mailboxChoice.locked)) {
      return null;
    }
    // Sendeoptionen gibt es nur, solange etwas rausgehen kann.
    if (panel == ComposerPanel.send &&
        (!canSend || (schedule == null && deleteOnRead == null))) {
      return null;
    }
    final screen = MediaQuery.sizeOf(context);
    final composerWidth =
        _composerKey.currentContext?.size?.width ?? screen.width - 16;
    final phone = screen.width < 600;
    final width = phone
        ? composerWidth
        : composerWidth.clamp(0.0, switch (panel) {
            ComposerPanel.emojis => 440.0,
            ComposerPanel.attach => 380.0,
            ComposerPanel.channel => 420.0,
            ComposerPanel.mailbox => 380.0,
            ComposerPanel.send => 320.0,
          });
    final height = (screen.height * (phone ? 0.5 : 0.55)).clamp(240.0, 460.0);
    final theme = Theme.of(context);
    final room = channel.room;
    final content = switch (panel) {
      ComposerPanel.emojis =>
        blocked != null
            ? const SizedBox.shrink()
            : ComposerEmojiPicker(
                controller: _input,
                room: room,
                showStickersAndGifs: channel.network != ChatNetwork.email,
                onStickerSent: _closePanelToInput,
                onChanged: () => setState(() {}),
              ),
      ComposerPanel.attach => AttachPanel(
        onSelected: (action) {
          _setPanel(null);
          _onAddAction(room, action);
        },
      ),
      ComposerPanel.channel => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              L10n.of(context).personChatSendVia,
              style: theme.textTheme.titleSmall,
            ),
          ),
          ..._channelPanelItems(chat, channel),
        ],
      ),
      // Messenger (Mail-Chat): Postfächer im selben Fenster wie die Kanäle.
      ComposerPanel.mailbox => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              L10n.of(context).contactsEmailSendFrom,
              style: theme.textTheme.titleSmall,
            ),
          ),
          for (final mailbox in mailboxChoice!.mailboxes)
            ListTile(
              selected: mailboxChoice.isCurrent(mailbox),
              leading: const Icon(Icons.alternate_email),
              title: Text(
                mailbox,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () =>
                  _switchMailbox(chat, channel, mailboxChoice, mailbox),
            ),
        ],
      ),
      ComposerPanel.send => SendOptionsPanel(
        deleteOnRead: _deleteOnRead,
        onDeleteOnReadChanged: deleteOnRead,
        onSchedule: schedule == null
            ? null
            : (sendAt) {
                _setPanel(null);
                schedule(sendAt);
              },
        onPickTime: schedule == null
            ? null
            : () async {
                _setPanel(null);
                final sendAt = await pickScheduleDateTime(this.context);
                if (sendAt != null && mounted) schedule(sendAt);
              },
      ),
    };
    return TapRegion(
      key: ValueKey(panel),
      groupId: _pickerGroup,
      onTapOutside: (_) => _setPanel(null),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): _closePanelToInput,
        },
        child: SizedBox(
          width: width,
          height: panel == ComposerPanel.emojis ? height : null,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: height),
            child: Material(
              elevation: 8,
              color: theme.colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(AppConfig.borderRadius),
              clipBehavior: Clip.hardEdge,
              child: content,
            ),
          ),
        ),
      ),
    );
  }

  Widget _replyBar(
    BuildContext context,
    Event event, {
    String? label,
    VoidCallback? onClose,
  }) {
    final theme = Theme.of(context);
    final network = _chat?.chatOf(event.room.id)?.network;
    final timeline = _timelines[event.room.id];
    final body = (timeline == null ? event : event.getDisplayEvent(timeline))
        .calcLocalizedPlainText(
          MatrixLocals(L10n.of(context)),
          hideReply: true,
          removeMarkdown: true,
        );
    final sender = event.senderId == _client.userID
        ? L10n.of(context).you
        : event.senderFromMemoryOrFallback.calcCleanDisplayname();
    return Container(
      padding: const EdgeInsets.only(left: 12),
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: theme.colorScheme.primary, width: 3),
        ),
      ),
      child: Row(
        children: [
          if (network != null)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: NetworkLogo(network, size: 14),
            ),
          Expanded(
            child: Text(
              label == null
                  ? L10n.of(context).personChatReplyTo(sender, body)
                  : '$label: $body',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 18),
            tooltip: L10n.of(context).close,
            onPressed: onClose ?? () => setState(() => _replyTo = null),
          ),
        ],
      ),
    );
  }
}

/// Datumstrenner wie im normalen Chat.
class _DateChip extends StatelessWidget {
  final DateTime date;

  const _DateChip(this.date);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 12.0, bottom: 16.0),
      child: Center(
        child: Material(
          borderRadius: BorderRadius.circular(AppConfig.borderRadius * 2),
          color: theme.colorScheme.inverseSurface.withAlpha(200),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 2.0),
            child: Text(
              date.localizedDate(context),
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.onInverseSurface,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Messenger (Neuer Chat): Kanalwahl in der Eingabe für jemanden ohne Chat:
/// Logo des gewählten Netzes, darüber die Netze und Mail-Adressen, in denen
/// sich ein Chat anlegen lässt.
class _NewChatChannelButton extends StatelessWidget {
  final List<PersonStartChoice> choices;
  final PersonStartChoice? selected;
  final bool busy;
  final double height;
  final ValueChanged<PersonStartChoice> onSelected;

  const _NewChatChannelButton({
    required this.choices,
    required this.selected,
    required this.busy,
    required this.height,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final selected = this.selected;
    return PopupMenuButton<PersonStartChoice>(
      tooltip: L10n.of(context).personChatChooseChannel,
      enabled: !busy && choices.isNotEmpty,
      position: PopupMenuPosition.over,
      onSelected: onSelected,
      itemBuilder: (_) => [
        for (final choice in choices)
          PopupMenuItem(
            value: choice,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: NetworkLogo(choice.network, size: 28),
              title: Text(choice.network.displayName(L10n.of(context))),
              subtitle: Text(
                choice.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: choice == selected ? const Icon(Icons.check) : null,
            ),
          ),
      ],
      child: SizedBox(
        height: height,
        child: Padding(
          padding: const EdgeInsets.only(left: 12, right: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Messenger (Bewegung): ein neuer Kanal blendet sein Logo über.
              MotionSwitcher(
                child: busy
                    ? const SizedBox.square(
                        key: ValueKey('busy'),
                        dimension: 24,
                        child: CircularProgressIndicator.adaptive(
                          strokeWidth: 2,
                        ),
                      )
                    : selected == null
                    ? const Icon(Icons.chat_bubble_outline, size: 24)
                    : KeyedSubtree(
                        key: ValueKey(selected),
                        child: NetworkLogo(selected.network, size: 24),
                      ),
              ),
              const Icon(Icons.arrow_drop_down, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}

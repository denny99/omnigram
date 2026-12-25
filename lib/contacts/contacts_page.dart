import 'dart:async';

import 'package:collection/collection.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/contacts/steam_friends.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/networks/person_status.dart';
import 'package:fluffychat/pages/chat_list/messenger_bottom_bar.dart';
import 'package:fluffychat/person_chat/mailbox_choice.dart';
import 'package:fluffychat/person_chat/person_chats.dart';
import 'package:fluffychat/utils/adaptive_bottom_sheet.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/stream_extension.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/user_dialog.dart';
import 'package:fluffychat/widgets/empty_state.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/motion.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:url_launcher/url_launcher.dart';

import 'address_book_writeback.dart';
import 'contact_book.dart';
import 'contact_index.dart';
import 'contact_merges.dart';
import 'contact_names.dart';
import 'contact_widgets.dart';
import 'network_reach.dart';
import 'person_actions.dart';
import 'person_media_view.dart';
import 'rename_contact.dart';
import 'split_person.dart';
import 'write_email.dart';

/// Kontakte: Adressbuch und Chat-Partner aus allen Netzen in einer Liste, mit
/// Knöpfen zum Anrufen, für SMS und zum Öffnen des Chats. Damit ersetzt die
/// App das Telefonbuch und die einzelnen Messenger.
///
/// Nach dem Zugriff aufs Adressbuch fragt erst diese Seite, nie der App-Start.
/// Ohne Adressbuch (verweigert, andere Plattform) zeigt sie nur die Chats.
/// Das Menü oben führt zu den Vorschlägen (gleiche Namen) und schreibt die
/// Chats ins Adressbuch zurück, damit Zuordnungen auf allen Geräten halten.
class ContactsPage extends StatefulWidget {
  /// Öffnet gleich das Fenster der Person mit diesem Raum, etwa vom Kopf
  /// des Personen-Chats aus (/rooms/contacts?room=…).
  final String? openRoomId;

  /// Öffnet gleich das Fenster der Person mit diesem Adressbuch-Eintrag,
  /// etwa aus der Suche der Chatliste (/rooms/contacts?entry=…).
  final String? openEntryId;

  /// Eine Person ohne Chat (Steam-Freund) über die Matrix-ID ihres Ghosts.
  final String? openUserId;

  /// „Neuer Chat“ (Wunsch von Denny, 16.12.2026): nur Suche und Kontakte,
  /// oben „Neue Gruppe“. Ein Tipp öffnet den Chat mit der Person; wer noch
  /// keinen hat, bekommt ihr Fenster mit „Chat starten über …“.
  final bool newChat;

  const ContactsPage({
    super.key,
    this.openRoomId,
    this.openEntryId,
    this.openUserId,
    this.newChat = false,
  });

  @override
  State<ContactsPage> createState() => _ContactsPageState();
}

enum _MenuAction { suggestions, writeAll, reload }

class _ContactsPageState extends State<ContactsPage> {
  List<ContactBookEntry> _book = const [];
  ContactIndex _index = const ContactIndex([], []);
  bool _loadingBook = true;

  /// Zählt hoch, wenn sich Index oder Ladezustand ändern, damit ein offenes
  /// Kontakt-Fenster nachzieht (etwa „Im Adressbuch anlegen“ nach dem Lesen).
  final _sheetTick = ValueNotifier<int>(0);
  ContactBookProblem? _bookProblem;
  String _query = '';
  _ContactFilter? _filter;
  late final Client _client;
  StreamSubscription? _syncSub;

  /// Name für Adressbuch-Einträge ohne Namen; kommt in
  /// [didChangeDependencies], weil `L10n.of` in `initState` nicht geht.
  String _unnamed = '';

  @override
  void initState() {
    super.initState();
    _client = Matrix.of(context).client;
    // Erst das zuletzt gelesene Adressbuch zeigen, dann frisch lesen: es kann
    // sich in der Kontakte-App geändert haben.
    final cached = ContactBook.cached;
    if (cached != null) {
      _book = cached.entries;
      _bookProblem = cached.problem;
    }
    _rebuild();
    NetworkReach.changed.addListener(_onReach);
    SteamFriends.changed.addListener(_onSteam);
    unawaited(SteamFriends.refresh(_client));
    // Nach einem Kaltstart kommen die Namen erst aus der Datenbank.
    unawaited(
      PersonChats.of(_client).membersLoaded.then((_) {
        if (!mounted) return;
        setState(_rebuild);
        _sheetTick.value++;
      }),
    );
    _syncSub = _client.onSync.stream
        .where((s) => s.hasRoomUpdate || changesContacts(s))
        .rateLimit(const Duration(seconds: 2))
        .listen((_) {
          setState(_rebuild);
          _sheetTick.value++;
        });
    _loadBook(force: true).then((_) => _openInitialPerson());
    WidgetsBinding.instance.addPostFrameCallback((_) => _openInitialPerson());
  }

  bool _openedInitial = false;

  void _openInitialPerson() {
    final roomId = widget.openRoomId;
    final entryId = widget.openEntryId;
    final userId = widget.openUserId;
    if ((roomId == null && entryId == null && userId == null) ||
        _openedInitial ||
        !mounted) {
      return;
    }
    final person = _index.people.firstWhereOrNull(
      (p) =>
          (roomId != null && p.chats.any((c) => c.room.id == roomId)) ||
          (entryId != null && p.entry?.id == entryId) ||
          (userId != null && p.pending.any((c) => c.userId == userId)),
    );
    if (person == null) return;
    _openedInitial = true;
    _openPerson(person);
  }

  @override
  void dispose() {
    _syncSub?.cancel();
    NetworkReach.changed.removeListener(_onReach);
    SteamFriends.changed.removeListener(_onSteam);
    _sheetTick.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final unnamed = L10n.of(context).contactsUnnamed;
    if (unnamed == _unnamed) return;
    _unnamed = unnamed;
    // Nur die Namen ändern sich; die Erreichbarkeit nicht neu abfragen.
    _index = buildContactIndex(
      _client,
      _book,
      ContactMerges.of(_client),
      SteamFriends.pendingContacts(_client),
      _unnamed,
    );
  }

  void _rebuild() {
    _index = buildContactIndex(
      _client,
      _book,
      ContactMerges.of(_client),
      SteamFriends.pendingContacts(_client),
      _unnamed,
    );
    unawaited(NetworkReach.scan(_client, _index.people));
  }

  void _onRenamed() {
    if (!mounted) return;
    setState(_rebuild);
    _sheetTick.value++;
  }

  void _onSteam() {
    if (!mounted) return;
    setState(_rebuild);
    _sheetTick.value++;
    _openInitialPerson();
  }

  void _onReach() {
    if (!mounted) return;
    setState(() {});
    _sheetTick.value++;
  }

  Future<void> _loadBook({bool force = false}) async {
    if (force && !_loadingBook) {
      setState(() => _loadingBook = true);
      _sheetTick.value++;
    }
    final load = await ContactBook.load(force: force);
    if (!mounted) return;
    setState(() {
      _book = load.entries;
      _bookProblem = load.problem;
      _loadingBook = false;
      _rebuild();
    });
    _sheetTick.value++;
  }

  /// Dieselbe Person im neu gebauten Index: gleicher Adressbuch-Eintrag oder
  /// ein gemeinsamer Chat. Sonst die alte.
  ContactPerson _freshPerson(ContactPerson person) {
    final entryId = person.entry?.id;
    final chatIds = {for (final c in person.chats) c.userId};
    for (final p in _index.people) {
      if (entryId != null && p.entry?.id == entryId) return p;
      if (p.chats.any((c) => chatIds.contains(c.userId))) return p;
    }
    return person;
  }

  /// Ob das Adressbuch beschreibbar ist (Zugriff da, Apple-Gerät).
  bool get _canWrite => _bookProblem == null && !_loadingBook;

  Future<void> _openSuggestions() async {
    await context.push('/rooms/contacts/suggestions');
    if (mounted) setState(_rebuild);
  }

  Future<void> _writeAll() async {
    final written = await showAdaptiveBottomSheet<bool>(
      context: context,
      builder: (context) => AddressBookBulkSheet(_index.people),
    );
    if (written == true) await _loadBook(force: true);
  }

  void _onMenu(_MenuAction action) {
    switch (action) {
      case _MenuAction.suggestions:
        _openSuggestions();
      case _MenuAction.writeAll:
        _writeAll();
      case _MenuAction.reload:
        _loadBook(force: true);
        unawaited(SteamFriends.refresh(_client, force: true));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final matching = _index.people
        .where((p) => p.matches(_query.trim()))
        .toList();
    final filters = [
      for (final f in _ContactFilter.values)
        if (f == _filter || matching.any(f.matches)) f,
    ];
    final filter = _filter;
    final people = filter == null
        ? matching
        : matching.where(filter.matches).toList();
    final hint = _bookProblem;
    final suggestions = _index.suggestions.length;
    final l10n = L10n.of(context);
    return Scaffold(
      appBar: AppBar(
        // Kein Zurück: auf dem Handy führt die untere Leiste zu den Chats.
        // „Neuer Chat“ ist eine Unterseite der Chats, mit Zurück.
        automaticallyImplyLeading: widget.newChat,
        title: Text(widget.newChat ? l10n.newChat : l10n.contactsTitle),
        actions: [
          if (!widget.newChat)
            PopupMenuButton<_MenuAction>(
              icon: Badge(
                isLabelVisible: suggestions > 0,
                label: Text('$suggestions'),
                child: const Icon(Icons.more_vert),
              ),
              onSelected: _onMenu,
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: _MenuAction.suggestions,
                  child: ListTile(
                    leading: const Icon(Icons.call_merge_outlined),
                    title: Text(
                      l10n.contactsMergeSuggestionsCount(suggestions),
                    ),
                  ),
                ),
                PopupMenuItem(
                  value: _MenuAction.writeAll,
                  enabled: _canWrite,
                  child: ListTile(
                    leading: const Icon(Icons.contact_page_outlined),
                    title: Text(l10n.contactsWriteAllToAddressBook),
                  ),
                ),
                PopupMenuItem(
                  value: _MenuAction.reload,
                  child: ListTile(
                    leading: const Icon(Icons.refresh_outlined),
                    title: Text(l10n.contactsReloadAddressBook),
                  ),
                ),
              ],
            ),
        ],
      ),
      body: Column(
        children: [
          // Neuer Chat: „Neue Gruppe“ als großer Knopf direkt über der Suche.
          if (widget.newChat)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: () => context.go('/rooms/newgroup'),
                  icon: const Icon(Icons.group_add_outlined),
                  label: Text(l10n.contactsNewGroup),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: TextField(
              textInputAction: TextInputAction.search,
              // Neuer Chat am Desktop: gleich tippen.
              autofocus: widget.newChat && !PlatformInfos.isMobile,
              onChanged: (text) => setState(() => _query = text),
              decoration: InputDecoration(
                filled: true,
                fillColor: theme.colorScheme.secondaryContainer,
                border: OutlineInputBorder(
                  borderSide: BorderSide.none,
                  borderRadius: BorderRadius.circular(99),
                ),
                hintText: l10n.contactsSearchHint,
                hintStyle: TextStyle(
                  color: theme.colorScheme.onPrimaryContainer,
                  fontWeight: FontWeight.normal,
                ),
                prefixIcon: Icon(
                  Icons.search_outlined,
                  color: theme.colorScheme.onPrimaryContainer,
                ),
              ),
            ),
          ),
          // Filter, Hinweise, Vorschläge und Laden klappen weich auf und zu.
          MotionReveal(
            child: filters.isNotEmpty && !widget.newChat
                ? SizedBox(
                    height: 40,
                    child: ListView(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final f in filters)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Center(
                              child: FilterChip(
                                selected: f == _filter,
                                showCheckmark: false,
                                avatar: f.avatar,
                                label: Text(f.label(l10n)),
                                onSelected: (_) => setState(
                                  () => _filter = f == _filter ? null : f,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  )
                : null,
          ),
          MotionReveal(
            child: hint != null && !widget.newChat
                ? ListTile(
                    leading: const Icon(Icons.info_outlined),
                    title: Text(
                      hint.message(l10n),
                      style: theme.textTheme.bodySmall,
                    ),
                  )
                : null,
          ),
          MotionReveal(
            child: suggestions > 0 && _query.isEmpty && !widget.newChat
                ? ListTile(
                    leading: const Icon(Icons.call_merge_outlined),
                    title: Text(l10n.contactsSuggestionsBanner(suggestions)),
                    trailing: const Icon(Icons.chevron_right_outlined),
                    tileColor: theme.colorScheme.tertiaryContainer,
                    textColor: theme.colorScheme.onTertiaryContainer,
                    iconColor: theme.colorScheme.onTertiaryContainer,
                    onTap: _openSuggestions,
                  )
                : null,
          ),
          MotionReveal(
            child: _loadingBook
                ? const LinearProgressIndicator(minHeight: 2)
                : null,
          ),
          // Neuer Chat mit einer Matrix-ID, die (noch) kein Kontakt ist.
          MotionReveal(
            child: switch (_query.trim()) {
              final userId
                  when widget.newChat &&
                      userId.isValidMatrixIdStrict() &&
                      userId.startsWith('@') =>
                ListTile(
                  leading: const CircleAvatar(
                    child: Icon(Icons.person_add_alt),
                  ),
                  title: Text(l10n.contactsChatWith(userId)),
                  onTap: () => UserDialog.show(
                    context: context,
                    profile: Profile(userId: UserId(userId)),
                  ),
                ),
              _ => null,
            },
          ),
          // Liste, leere Seite und anderer Filter blenden übereinander;
          // beim Tippen in die Suche bleibt die Liste stehen.
          Expanded(
            child: MotionSwitcher(
              scale: 0.98,
              duration: Motion.medium,
              // Messenger (Leere Seiten): Logo, bei einer Suche mit Lupe.
              child: people.isEmpty
                  ? _loadingBook
                        ? const SizedBox.shrink(key: ValueKey('loading'))
                        : _query.isEmpty
                        ? EmptyState(
                            key: const ValueKey('empty'),
                            kind: EmptyStateKind.empty,
                            text: l10n.contactsEmpty,
                          )
                        : EmptyState(
                            key: const ValueKey('none-found'),
                            kind: EmptyStateKind.noResults,
                            text: l10n.contactsNoneFound,
                          )
                  : ListView.builder(
                      key: ValueKey(('list', _filter)),
                      itemCount: people.length,
                      itemBuilder: (context, i) => _PersonTile(
                        people[i],
                        key: ValueKey(_personTileKey(people[i])),
                        onTap: () => widget.newChat
                            ? _startChat(people[i])
                            : _openPerson(people[i]),
                      ),
                    ),
            ),
          ),
        ],
      ),
      // Handy: Kontakte ist ein Ziel der unteren Leiste, keine Unterseite.
      bottomNavigationBar: FluffyThemes.isColumnMode(context) || widget.newChat
          ? null
          : const MessengerBottomBar(selected: MessengerTab.contacts),
    );
  }

  /// Neuer Chat: der Chat mit der Person (der zuletzt aktive, der
  /// Personen-Chat zeigt ohnehin alle Netze); ohne Chat ihr Fenster.
  void _startChat(ContactPerson person) {
    final chat = maxBy(
      person.chats,
      (ContactChat c) => c.room.latestEventReceivedTime,
    );
    // Messenger (Neuer Chat): auch ohne Chat gleich das Chatfenster; dort
    // wählt man den Kanal und schreibt los.
    if (chat == null) {
      context.go('/rooms/person/${newChatKey(person)}', extra: person);
      return;
    }
    context.go('/rooms/${chat.room.id}');
  }

  Future<void> _openPerson(ContactPerson person) async {
    unawaited(NetworkReach.resolvePerson(_client, person));
    final changed = await showAdaptiveBottomSheet<_SheetResult>(
      context: context,
      builder: (context) => ValueListenableBuilder<int>(
        valueListenable: _sheetTick,
        builder: (context, _, _) => _PersonSheet(
          _freshPerson(person),
          people: _index.people,
          canWrite: _canWrite,
          onRenamed: _onRenamed,
          loadingBook: _loadingBook,
        ),
      ),
    );
    switch (changed) {
      case _SheetResult.book:
        await _loadBook(force: true);
      case _SheetResult.merged:
        if (mounted) setState(_rebuild);
      case null:
    }
  }
}

/// Was im Blatt einer Person geändert wurde, damit die Liste neu baut.
enum _SheetResult { book, merged }

/// Öffnet das Fenster der Person mit dem Raum [roomId] direkt über der
/// aktuellen Seite, etwa vom Kopf des Personen-Chats aus, ohne erst zur
/// Kontaktliste zu wechseln. Liest das Adressbuch nur, wenn es noch nicht
/// gelesen wurde; das Fenster zieht nach, sobald Chats oder Adressbuch sich
/// ändern.
Future<void> showPersonCardForRoom(BuildContext context, String roomId) async {
  final client = Matrix.of(context).client;
  final unnamed = L10n.of(context).contactsUnnamed;
  ContactIndex build(List<ContactBookEntry> book) => buildContactIndex(
    client,
    book,
    ContactMerges.of(client),
    SteamFriends.pendingContacts(client),
    unnamed,
  );
  ContactPerson? find(ContactIndex index) => index.people.firstWhereOrNull(
    (p) => p.chats.any((c) => c.room.id == roomId),
  );
  final cached = ContactBook.cached;
  var load = cached;
  var person = find(build(cached?.entries ?? const []));
  if (person == null || cached == null) {
    load = await ContactBook.load();
    person = find(build(load.entries));
  }
  if (person == null || !context.mounted) return;
  unawaited(NetworkReach.resolvePerson(client, person));
  final first = person;
  await showAdaptiveBottomSheet<_SheetResult>(
    context: context,
    builder: (context) => _PersonCardHost(
      client: client,
      person: first,
      initialBook: load?.entries ?? const [],
      canWrite: load?.problem == null,
      build: build,
    ),
  );
}

/// Hält das Fenster aus [showPersonCardForRoom] aktuell (wie die Seite
/// Kontakte mit `_sheetTick`): baut den Index bei neuen Chats, Zusammen-
/// führungen oder einem neu gelesenen Adressbuch neu.
class _PersonCardHost extends StatefulWidget {
  final Client client;
  final ContactPerson person;
  final List<ContactBookEntry> initialBook;
  final bool canWrite;
  final ContactIndex Function(List<ContactBookEntry>) build;

  const _PersonCardHost({
    required this.client,
    required this.person,
    required this.initialBook,
    required this.canWrite,
    required this.build,
  });

  @override
  State<_PersonCardHost> createState() => _PersonCardHostState();
}

class _PersonCardHostState extends State<_PersonCardHost> {
  late ContactIndex _index = widget.build(widget.initialBook);
  late List<ContactBookEntry> _book = widget.initialBook;
  StreamSubscription? _syncSub;

  @override
  void initState() {
    super.initState();
    _syncSub = widget.client.onSync.stream
        .where((s) => s.hasRoomUpdate || changesContacts(s))
        .rateLimit(const Duration(seconds: 2))
        .listen((_) => _rebuild());
    NetworkReach.changed.addListener(_onChange);
    SteamFriends.changed.addListener(_rebuild);
    ContactBook.loaded.addListener(_onBook);
  }

  @override
  void dispose() {
    _syncSub?.cancel();
    NetworkReach.changed.removeListener(_onChange);
    SteamFriends.changed.removeListener(_rebuild);
    ContactBook.loaded.removeListener(_onBook);
    super.dispose();
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  void _onBook() {
    final cached = ContactBook.cached;
    if (cached != null) _book = cached.entries;
    _rebuild();
  }

  void _rebuild() {
    if (!mounted) return;
    setState(() => _index = widget.build(_book));
  }

  /// Dieselbe Person im neu gebauten Index (wie `_freshPerson` der Seite).
  ContactPerson get _person {
    final person = widget.person;
    final entryId = person.entry?.id;
    final chatIds = {for (final c in person.chats) c.userId};
    for (final p in _index.people) {
      if (entryId != null && p.entry?.id == entryId) return p;
      if (p.chats.any((c) => chatIds.contains(c.userId))) return p;
    }
    return person;
  }

  @override
  Widget build(BuildContext context) => _PersonSheet(
    _person,
    people: _index.people,
    canWrite: widget.canWrite,
    onRenamed: _rebuild,
  );
}

/// Die Pills über der Kontaktliste: nach Netz (Chat da oder von der Bridge
/// bestätigt, bei E-Mail auch eine Adresse im Adressbuch) oder ob die Person
/// eine Handynummer hat.
enum _ContactFilter {
  whatsapp(ChatNetwork.whatsapp),
  signal(ChatNetwork.signal),
  telegram(ChatNetwork.telegram),
  steam(ChatNetwork.steam),
  discord(ChatNetwork.discord),
  googleChat(ChatNetwork.googleChat),
  email(ChatNetwork.email),
  mobile(null);

  final ChatNetwork? network;

  const _ContactFilter(this.network);

  String label(L10n l10n) =>
      network?.displayName(l10n) ?? l10n.contactsFilterMobile;

  Widget get avatar {
    final logo = network?.logoAsset;
    return logo == null
        ? const Icon(Icons.smartphone_outlined, size: 18)
        : CircleAvatar(backgroundImage: AssetImage(logo));
  }

  bool matches(ContactPerson person) {
    final network = this.network;
    if (network == null) {
      return person.phones.any(
        (phone) =>
            RegExp(
              r'mobil|handy|mobile|cell|iphone',
              caseSensitive: false,
            ).hasMatch(phone.label) ||
            RegExp(r'^491[567]').hasMatch(normalizePhone(phone.value) ?? ''),
      );
    }
    if (person.networks.contains(network) ||
        person.pending.any((c) => c.network == network)) {
      return true;
    }
    if (network == ChatNetwork.email) {
      return person.entry?.emails.any((e) => e.contains('@')) ?? false;
    }
    if (!NetworkReach.phoneNetworks.contains(network)) return false;
    return NetworkReach.phoneDigits(
      person,
    ).any((d) => NetworkReach.reach(network, d) == true);
  }
}

/// Fester Schlüssel einer Zeile der Kontaktliste, damit eine Zeile beim
/// Filtern nicht die Bewegungen einer anderen Person übernimmt.
String _personTileKey(ContactPerson person) =>
    person.entry?.id ??
    person.chats.firstOrNull?.room.id ??
    person.pending.firstOrNull?.userId ??
    person.name;

class _PersonTile extends StatelessWidget {
  final ContactPerson person;
  final VoidCallback onTap;

  const _PersonTile(this.person, {required this.onTap, super.key});

  @override
  Widget build(BuildContext context) {
    final networks = person.networks;
    // Bei WhatsApp, aber noch ohne Chat: blasses Logo.
    final whatsAppOnly = NetworkReach.whatsAppWithoutChat(person) != null;
    // Netze ohne Chat (Steam-Freunde): ebenfalls blass.
    final pendingNetworks = {
      for (final c in person.pending)
        if (!networks.contains(c.network)) c.network,
    };
    final faded = {
      if (whatsAppOnly) ChatNetwork.whatsapp,
      ...pendingNetworks,
    }.difference(networks.toSet());
    final duration = Motion.of(context, Motion.fast);
    return ListTile(
      leading: PersonAvatar(person),
      title: Text(person.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      // Logos statt Nummer blenden über; ein Netz, das einen Chat bekommt,
      // wird weich vom blassen zum vollen Logo.
      subtitle:
          networks.isNotEmpty || whatsAppOnly || pendingNetworks.isNotEmpty
          ? MotionSwitcher(
              scale: 1,
              alignment: Alignment.centerLeft,
              child: Row(
                key: const ValueKey('networks'),
                children: [
                  for (final network in {...networks, ...faded})
                    Padding(
                      key: ValueKey(network),
                      padding: const EdgeInsets.only(right: 4, top: 2),
                      child: AnimatedOpacity(
                        opacity: faded.contains(network) ? 0.45 : 1,
                        duration: duration,
                        curve: Motion.curve,
                        child: NetworkLogo(network, size: 18),
                      ),
                    ),
                ],
              ),
            )
          : person.phones.isNotEmpty
          ? MotionSwitcher(
              scale: 1,
              alignment: Alignment.centerLeft,
              child: Text(
                person.phones.first.value,
                key: const ValueKey('phone'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            )
          : null,
      onTap: onTap,
    );
  }
}

class _PersonSheet extends StatelessWidget {
  final ContactPerson person;
  final List<ContactPerson> people;
  final bool canWrite;
  final bool loadingBook;

  /// Baut den Index des Aufrufers neu, das Fenster bleibt offen.
  final VoidCallback onRenamed;

  const _PersonSheet(
    this.person, {
    required this.people,
    required this.canWrite,
    required this.onRenamed,
    this.loadingBook = false,
  });

  Future<void> _writeBack(BuildContext context) async {
    final navigator = Navigator.of(context);
    if (await writePersonToAddressBook(context, person)) {
      navigator.pop(_SheetResult.book);
    }
  }

  /// Mit einer anderen Person zusammenführen: als Gruppe in den
  /// Account-Daten, gilt also auf allen Geräten. Zwei Adressbuch-Einträge
  /// stehen nicht zur Wahl, die legt man in der Kontakte-App zusammen.
  Future<void> _merge(BuildContext context) async {
    final l10n = L10n.of(context);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final client = Matrix.of(context).client;
    final other = await showAdaptiveBottomSheet<ContactPerson>(
      context: context,
      builder: (context) => _MergePicker(person, [
        for (final p in people)
          if (p != person && (person.entry == null || p.entry == null)) p,
      ]),
    );
    if (other == null) return;
    try {
      await mergePeople(client, person, other);
    } catch (e, s) {
      Logs().w('Zusammenführung nicht gespeichert', e, s);
      messenger.showSnackBar(SnackBar(content: Text(l10n.contactsSaveFailed)));
      return;
    }
    messenger.showSnackBar(
      SnackBar(content: Text(l10n.contactsMerged(person.name, other.name))),
    );
    navigator.pop(_SheetResult.merged);
  }

  /// Messenger (Umbenennen): eigener Name nur in der App, auf allen Geräten.
  /// Ein leeres Feld bringt den ursprünglichen Namen zurück.
  Future<void> _rename(BuildContext context) async {
    final renamed = await showRenameDialog(
      context,
      client: Matrix.of(context).client,
      keys: person.keys,
      name: person.name,
      originalName: person.originalName,
    );
    if (renamed) onRenamed();
  }

  Future<void> _split(BuildContext context) async {
    final navigator = Navigator.of(context);
    if (await showSplitPersonSheet(context, person)) {
      navigator.pop(_SheetResult.merged);
    }
  }

  Future<void> _launch(
    BuildContext context,
    String scheme,
    String number,
  ) async {
    final uri = Uri(
      scheme: scheme,
      path: number.replaceAll(RegExp(r'[^\d+*#]'), ''),
    );
    final messenger = ScaffoldMessenger.of(context);
    final l10n = L10n.of(context);
    var ok = false;
    try {
      ok = await launchUrl(uri);
    } catch (e, s) {
      Logs().w('Konnte $uri nicht öffnen', e, s);
    }
    if (!ok) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.contactsCouldNotOpen(number))),
      );
    }
  }

  /// Netze und Nummern, über die sich ein neuer Chat beginnen lässt: nur
  /// Netze ohne Chat und nur Nummern, die dort bestätigt sind. Solange die
  /// Bridge noch gefragt wird, steht das Netz mit `asking` da.
  List<({ChatNetwork network, String digits, bool asking})> _startOptions() {
    final digits = NetworkReach.phoneDigits(person);
    return [
      for (final network in NetworkReach.phoneNetworks)
        if (!person.networks.contains(network)) ...[
          for (final d in digits)
            if (NetworkReach.reach(network, d) == true)
              (network: network, digits: d, asking: false),
          if (!digits.any((d) => NetworkReach.reach(network, d) == true))
            for (final d in digits)
              if (NetworkReach.isAsking(network, d))
                (network: network, digits: d, asking: true),
        ],
    ];
  }

  /// Neuer Chat über die Bridge, danach öffnen (siehe [startNetworkChat]).
  Future<void> _startChat(
    BuildContext context,
    ChatNetwork network,
    String digits,
  ) async {
    final navigator = Navigator.of(context);
    final router = GoRouter.of(context);
    final client = Matrix.of(context).client;
    final messenger = ScaffoldMessenger.of(context);
    final l10n = L10n.of(context);
    NotOnNetworkException? notThere;
    final result = await showFutureLoadingDialog<String?>(
      context: context,
      future: () async {
        try {
          return await startNetworkChat(client, network, digits);
        } on NotOnNetworkException catch (e) {
          notThere = e;
          return null;
        }
      },
    );
    final notOnNetwork = notThere;
    if (notOnNetwork != null) {
      messenger.showSnackBar(
        SnackBar(content: Text(notOnNetwork.message(l10n))),
      );
    }
    final roomId = result.result;
    if (roomId == null) return;
    navigator.pop();
    router.go('/rooms/$roomId');
  }

  /// Chat mit jemandem ohne Chat (Steam-Freund) über die Bridge anlegen und
  /// öffnen.
  Future<void> _startPendingChat(
    BuildContext context,
    PendingContact contact,
  ) async {
    final navigator = Navigator.of(context);
    final router = GoRouter.of(context);
    final client = Matrix.of(context).client;
    final result = await showFutureLoadingDialog<String>(
      context: context,
      future: () => startBridgeChat(
        client,
        contact.network,
        contact.userId.localpart!.replaceFirst('${contact.network.name}_', ''),
      ),
    );
    final roomId = result.result;
    if (roomId == null) return;
    navigator.pop();
    router.go('/rooms/$roomId');
  }

  /// Neue Mail an [address] über die Mail-Bridge: Raum anlegen und öffnen
  /// (siehe [createEmailChat]).
  Future<void> _writeEmail(BuildContext context, String address) async {
    final navigator = Navigator.of(context);
    final router = GoRouter.of(context);
    final roomId = await createEmailChat(context, address);
    if (roomId == null) return;
    navigator.pop();
    router.go('/rooms/$roomId');
  }

  void _openChat(BuildContext context, ContactChat chat) {
    final router = GoRouter.of(context);
    Navigator.of(context).pop();
    router.go('/rooms/${chat.room.id}');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final entry = person.entry;
    final networks = {
      for (final chat in person.chats) chat.network.displayName(l10n),
      for (final network in NetworkReach.phoneNetworks)
        if (!person.networks.contains(network) &&
            NetworkReach.phoneDigits(
              person,
            ).any((d) => NetworkReach.reach(network, d) == true))
          l10n.contactsOnNetwork(network.displayName(l10n)),
    };
    final startOptions = _startOptions();
    for (final c in person.pending) {
      networks.add(l10n.contactsOnNetwork(c.network.displayName(l10n)));
    }
    final emails = {
      for (final email in entry?.emails ?? const <String>[])
        email.trim().toLowerCase(),
    }.where((e) => e.contains('@')).toList();
    final summary = [
      ...networks,
      entry == null
          ? l10n.contactsNotInAddressBook
          : entry.containerName.isEmpty
          ? l10n.contactsInAddressBook
          : l10n.contactsInAddressBookContainer(entry.containerName),
    ].join(' · ');

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: const Center(child: CloseButton()),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Center(child: PersonAvatar(person, size: 88)),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              person.name,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.headlineSmall,
            ),
          ),
          if (person.customName != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                l10n.contactsOriginalName(person.originalName),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
            ),
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              summary,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          if (person.chats.isNotEmpty)
            Center(
              child: PersonStatus(
                [for (final c in person.chats) c.room],
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
          const SizedBox(height: 16),
          // Abschnitte, die nach dem Laden (Adressbuch, Netze) dazukommen
          // oder gehen, klappen weich auf und zu.
          _reveal(person.phones.isNotEmpty, [
            _sectionTitle(context, l10n.contactsSectionPhone),
            for (final phone in person.phones)
              ListTile(
                leading: _roundIcon(context, Icons.phone_outlined),
                title: Text(phone.value),
                subtitle: phone.label.isEmpty ? null : Text(phone.label),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton.filledTonal(
                      icon: const Icon(Icons.call_outlined),
                      tooltip: l10n.networkPhoneCall,
                      onPressed: () => _launch(context, 'tel', phone.value),
                    ),
                    const SizedBox(width: 4),
                    IconButton.filledTonal(
                      icon: const Icon(Icons.sms_outlined),
                      tooltip: l10n.contactsSms,
                      onPressed: () => _launch(context, 'sms', phone.value),
                    ),
                  ],
                ),
              ),
          ]),
          _reveal(emails.isNotEmpty, [
            _sectionTitle(context, l10n.contactsSectionEmail),
            for (final email in emails)
              ListTile(
                leading: _roundIcon(context, Icons.mail_outline),
                title: Text(
                  email,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton.filledTonal(
                      icon: const Icon(Icons.edit_outlined),
                      tooltip: l10n.contactsWriteInMessenger,
                      onPressed: () => _writeEmail(context, email),
                    ),
                    const SizedBox(width: 4),
                    IconButton.filledTonal(
                      icon: const Icon(Icons.open_in_new_outlined),
                      tooltip: l10n.contactsOpenInMailApp,
                      onPressed: () =>
                          launchUrl(Uri(scheme: 'mailto', path: email)),
                    ),
                  ],
                ),
                onTap: () => _writeEmail(context, email),
              ),
          ]),
          _reveal(person.chats.isNotEmpty, [
            _sectionTitle(context, l10n.chats),
            // Messenger (Mail-Chat): ein Kontakt bei mehreren eigenen
            // Postfächern ist eine Zeile; im Chat wählt man das Postfach.
            for (final group in channelGroups(person.chats))
              if (channelOfGroup(group) case final chat)
                ListTile(
                  leading: NetworkLogo(chat.network, size: 32),
                  title: Text(chat.network.displayName(l10n)),
                  subtitle: Text(
                    roomSubtitle(l10n, chat.room, chat.name),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: const Icon(Icons.chevron_right_outlined),
                  onTap: () => _openChat(context, chat),
                ),
          ]),
          _reveal(person.chats.isNotEmpty, [
            _sectionTitle(context, l10n.contactsSectionMedia),
            PersonMediaSection(person),
          ]),
          _reveal(startOptions.isNotEmpty || person.pending.isNotEmpty, [
            _sectionTitle(context, l10n.contactsSectionStartChat),
            for (final contact in person.pending)
              ListTile(
                leading: NetworkLogo(contact.network, size: 32),
                title: Text(contact.network.displayName(l10n)),
                subtitle: Text(contact.name),
                trailing: const Icon(Icons.edit_outlined),
                onTap: () => _startPendingChat(context, contact),
              ),
            for (final option in startOptions)
              ListTile(
                leading: NetworkLogo(option.network, size: 32),
                title: Text(option.network.displayName(l10n)),
                subtitle: Text(
                  option.asking
                      ? l10n.contactsNumberChecking(option.digits)
                      : '+${option.digits}',
                ),
                // Fragen und Antwort der Bridge wechseln weich.
                trailing: MotionSwitcher(
                  child: option.asking
                      ? const SizedBox.square(
                          key: ValueKey('asking'),
                          dimension: 20,
                          child: CircularProgressIndicator.adaptive(
                            strokeWidth: 2,
                          ),
                        )
                      : const Icon(Icons.edit_outlined, key: ValueKey('edit')),
                ),
                onTap: option.asking
                    ? null
                    : () => _startChat(context, option.network, option.digits),
              ),
          ]),
          _reveal(
            person.phones.isEmpty && person.chats.isEmpty && emails.isEmpty,
            [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  l10n.contactsNoPhoneNoChat,
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
          _sectionTitle(context, l10n.contactsAddressBook),
          _reveal(!canWrite && loadingBook && person.chats.isNotEmpty, [
            ListTile(
              enabled: false,
              leading: const SizedBox.square(
                dimension: 32,
                child: Padding(
                  padding: EdgeInsets.all(6),
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
              title: Text(l10n.contactsReadingAddressBook),
              subtitle: Text(l10n.contactsCreateAfterReading),
            ),
          ]),
          _reveal(entry != null && ContactBook.canOpen, [
            ListTile(
              leading: _roundIcon(context, Icons.contact_page_outlined),
              title: Text(l10n.contactsOpenInContactsApp),
              subtitle: Text(l10n.contactsOpenInContactsAppHint),
              trailing: const Icon(Icons.open_in_new_outlined),
              onTap: () => ContactBook.openContact(entry!.id),
            ),
          ]),
          _reveal(
            canWrite &&
                person.chats.isNotEmpty &&
                (entry == null || !addressBookAddition(person).isEmpty),
            [
              ListTile(
                leading: _roundIcon(context, Icons.person_add_alt_outlined),
                title: Text(
                  entry == null
                      ? l10n.contactsAddToAddressBook
                      : l10n.contactsUpdateInAddressBook,
                ),
                subtitle: Text(
                  entry == null
                      ? l10n.contactsAddToAddressBookHint
                      : l10n.contactsUpdateInAddressBookHint,
                ),
                trailing: const Icon(Icons.chevron_right_outlined),
                onTap: () => _writeBack(context),
              ),
            ],
          ),
          ListTile(
            leading: _roundIcon(context, Icons.edit_outlined),
            title: Text(l10n.contactsRename),
            subtitle: Text(l10n.contactsRenameHint),
            trailing: const Icon(Icons.chevron_right_outlined),
            onTap: () => _rename(context),
          ),
          ListTile(
            leading: _roundIcon(context, Icons.call_merge_outlined),
            title: Text(l10n.contactsMergeWithOther),
            subtitle: Text(l10n.contactsMergeWithOtherHint),
            trailing: const Icon(Icons.chevron_right_outlined),
            onTap: () => _merge(context),
          ),
          // Messenger (Trennen): falsch Zugeordnetes wieder lösen.
          _reveal(canSplitPerson(person), [
            ListTile(
              leading: _roundIcon(context, Icons.link_off_outlined),
              title: Text(l10n.contactsSplit),
              subtitle: Text(l10n.contactsSplitHint),
              trailing: const Icon(Icons.chevron_right_outlined),
              onTap: () => _split(context),
            ),
          ]),
        ],
      ),
    );
  }

  /// Ein Abschnitt, der weich auf- und zuklappt, wenn [show] wechselt.
  Widget _reveal(bool show, List<Widget> children) => MotionReveal(
    child: show
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          )
        : null,
  );

  Widget _sectionTitle(BuildContext context, String title) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        title,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }

  /// Rundes Symbol in der Größe der Netz-Logos, damit alle Zeilen fluchten.
  Widget _roundIcon(BuildContext context, IconData icon) {
    final theme = Theme.of(context);
    return CircleAvatar(
      radius: 16,
      backgroundColor: theme.colorScheme.secondaryContainer,
      foregroundColor: theme.colorScheme.onSecondaryContainer,
      child: Icon(icon, size: 18),
    );
  }
}

/// Durchsuchbare Liste, um die Person zu wählen, mit der zusammengeführt
/// wird.
class _MergePicker extends StatefulWidget {
  final ContactPerson person;
  final List<ContactPerson> candidates;

  const _MergePicker(this.person, this.candidates);

  @override
  State<_MergePicker> createState() => _MergePickerState();
}

class _MergePickerState extends State<_MergePicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final list = widget.candidates
        .where((p) => p.matches(_query.trim()))
        .toList();
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: const Center(child: CloseButton()),
        title: Text(
          L10n.of(context).contactsMergeWithName(widget.person.name),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: TextField(
              autofocus: true,
              onChanged: (text) => setState(() => _query = text),
              decoration: InputDecoration(
                hintText: L10n.of(context).contactsSearchHint,
                prefixIcon: const Icon(Icons.search_outlined),
              ),
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: list.length,
              itemBuilder: (context, i) => InkWell(
                onTap: () => Navigator.of(context).pop(list[i]),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: PersonSummary(list[i]),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

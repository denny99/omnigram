// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/contacts/contact_book.dart';
import 'package:fluffychat/contacts/contact_index.dart';
import 'package:fluffychat/contacts/contact_merges.dart';
import 'package:fluffychat/contacts/network_reach.dart';
import 'package:fluffychat/contacts/steam_friends.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/networks/network_accounts.dart';
import 'package:fluffychat/networks/provisioning.dart';
import 'package:fluffychat/networks/room_display_name.dart';
import 'package:fluffychat/pages/chat_list/chat_swipe_actions.dart';
import 'package:fluffychat/pages/new_group/create_rooms.dart';
import 'package:fluffychat/pages/new_group/group_home.dart';
import 'package:fluffychat/pages/new_group/group_home_view.dart';
import 'package:fluffychat/pages/new_group/new_group_view.dart';
import 'package:fluffychat/person_chat/disappearing_timer.dart';
import 'package:fluffychat/person_chat/person_chats.dart';
import 'package:fluffychat/stickers/default_sticker_packs.dart';
import 'package:fluffychat/utils/file_selector.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as sdk;
import 'package:matrix/matrix.dart';

class NewGroup extends StatefulWidget {
  final CreateGroupType createGroupType;
  final String? spaceId;
  const NewGroup({
    this.createGroupType = CreateGroupType.group,
    this.spaceId,
    super.key,
  });

  @override
  NewGroupController createState() => NewGroupController();
}

class NewGroupController extends State<NewGroup> {
  TextEditingController nameController = TextEditingController();

  bool publicGroup = false;
  bool groupCanBeFound = false;

  Uint8List? avatar;

  Uri? avatarUrl;

  bool loading = false;

  bool isSearching = false;

  // Messenger: Kandidaten statt Profilen – Leute aus dem gewählten Netz,
  // zusammengeführte Personen mit Adressbuch-Namen (group_home.dart).
  List<GroupCandidate> selectedUsers = [];

  final TextEditingController searchController = TextEditingController();

  List<GroupCandidate> foundUsers = [];

  CreateGroupType get createGroupType =>
      _createGroupType ?? widget.createGroupType;

  CreateGroupType? _createGroupType;

  void setCreateGroupType(Set<CreateGroupType> b) {
    setState(() {
      _createGroupType = b.single;
      // Messenger: ein Space ist immer Matrix; Leute aus anderen Netzen fallen
      // aus der Auswahl.
      selectedUsers.removeWhere(
        (c) => ChatNetwork.ofUserId(c.userId) != network,
      );
    });
    searchUsers();
  }

  // Messenger: die Gruppe lebt in einem Kanal (Matrix oder ein Netz), die
  // Wahl steht im Formular über dem Namen; Leute nur von dort. Ein Netz
  // legt die Gruppe selbst an.

  /// Gewählter Kanal, anfangs Matrix.
  GroupHome? home = GroupHome.matrix;

  /// Matrix und die geladenen Netze, sortiert ([sortGroupHomes]).
  List<GroupHome> homes = const [GroupHome.matrix];

  /// Es werden noch Netze geprüft.
  bool homesLoading = true;

  /// Konto im Netz, mit dem die Gruppe angelegt wird.
  String? accountId;

  /// Gruppentyp der Bridge (WhatsApp: `group`).
  BridgeGroupType? groupType;

  final TextEditingController topicController = TextEditingController();
  final TextEditingController usernameController = TextEditingController();

  DisappearingPreset disappearing = DisappearingPreset.off;

  List<ContactPerson> _people = const [];

  /// Netz, aus dem die Leute kommen.
  ChatNetwork get network => createGroupType == CreateGroupType.space
      ? ChatNetwork.matrix
      : home?.network ?? ChatNetwork.matrix;

  /// Die Gruppe wird über eine Bridge im Netz angelegt.
  bool get bridged =>
      createGroupType == CreateGroupType.group &&
      home != null &&
      !home!.isMatrix &&
      groupType != null;

  /// Ein Bild lässt sich setzen (Matrix immer, Netze laut Bridge).
  bool get avatarAllowed =>
      !bridged || groupType!.avatar.allowed || groupType!.avatar.required;

  /// Selbstlöschende Nachrichten beim Anlegen, wenn die Bridge sie kann.
  DisappearingCapability? get disappearingCapability =>
      bridged ? groupDisappearing(groupType!) : null;

  /// Höchstzahl ausgewählter Leute.
  int get maxParticipants {
    final max = bridged ? groupType!.participants.maxLength : 0;
    return max > 0 ? max : AppSettings.roomCreationMaxInvite.value;
  }

  /// Netze, in denen sich eine Gruppe anlegen lässt; die anderen stehen
  /// gar nicht erst zur Wahl.
  List<GroupHome> get availableHomes => [
    for (final h in homes)
      if (h.available) h,
  ];

  /// Kanal gewechselt: Wer dort auch erreichbar ist, bleibt ausgewählt,
  /// die anderen fallen raus (mit Hinweis).
  void selectHome(GroupHome selected) {
    if (selected == home) return;
    final before = selectedUsers.toList();
    setState(() {
      home = selected;
      accountId = preselectedAccount(
        selected,
        Matrix.of(context).client.userID!,
      );
      groupType = selected.types.firstOrNull;
      disappearing = DisappearingPreset.off;
      if (!avatarAllowed) {
        avatar = null;
        avatarUrl = null;
      }
    });
    final result = keepReachable(before, _candidates());
    setState(() => selectedUsers = result.kept);
    if (result.dropped.isNotEmpty) {
      final names = result.dropped.map((u) => u.name).join(', ');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            L10n.of(
              context,
            ).newGroupDropped(selected.displayName(L10n.of(context)), names),
          ),
        ),
      );
    }
    if (selected.network == ChatNetwork.whatsapp) {
      // Adressbuch-Nummern, die bei WhatsApp sind, kommen dazu.
      unawaited(NetworkReach.scan(Matrix.of(context).client, _people));
    }
    searchUsers();
  }

  void setAccount(String? id) => setState(() => accountId = id);

  void setGroupType(BridgeGroupType? type) => setState(() {
    groupType = type;
    if (!(disappearingCapability?.presets.contains(disappearing) ?? false)) {
      disappearing = DisappearingPreset.off;
    }
  });

  void setDisappearing(DisappearingPreset? preset) =>
      setState(() => disappearing = preset ?? DisappearingPreset.off);

  void _loadPeople() {
    final client = Matrix.of(context).client;
    _people = buildContactIndex(
      client,
      ContactBook.cached?.entries ?? const [],
      ContactMerges.of(client),
      SteamFriends.pendingContacts(client),
    ).people;
    if (ContactBook.cached == null) {
      // Adressbuch noch nicht gelesen: danach mit dessen Namen neu.
      ContactBook.load().then((_) {
        if (!mounted || ContactBook.cached == null) return;
        _loadPeople();
        searchUsers();
      });
    }
  }

  Future<void> _loadHomes() async {
    final matrix = Matrix.of(context);
    final client = matrix.client;
    final store = matrix.store;
    final l10n = L10n.of(context);
    var loaded = <GroupHome>[GroupHome.matrix];
    await Future.wait([
      for (final spec in networkSpecs)
        loadGroupHome(l10n, client, store, spec).then((home) {
          if (home == null || !mounted) return;
          loaded = sortGroupHomes([...loaded, home]);
          setState(() => homes = loaded);
        }),
    ]);
    if (mounted) setState(() => homesLoading = false);
  }

  void _onReachChanged() {
    if (mounted && network == ChatNetwork.whatsapp) searchUsers();
  }

  void setPublicGroup(bool b) =>
      setState(() => publicGroup = groupCanBeFound = b);

  void setGroupCanBeFound(bool b) => setState(() => groupCanBeFound = b);

  Future<void> selectPhoto() async {
    final photo = await selectFiles(
      context,
      type: FileType.image,
      allowMultiple: false,
    );
    final bytes = await photo.singleOrNull?.readAsBytes();

    setState(() {
      avatarUrl = null;
      avatar = bytes;
    });
  }

  Future<void> _createGroup() async {
    if (!mounted) return;
    final client = Matrix.of(context).client;

    final roomId = await createMatrixGroup(
      client,
      name: nameController.text,
      invite: [for (final candidate in selectedUsers) candidate.userId],
      public: publicGroup,
      discoverable: groupCanBeFound,
      avatarUrl: avatar == null ? null : avatarUrl,
    );
    await _addToSpace(roomId);
    if (!mounted) return;

    if (widget.spaceId != null) {
      context.go('/rooms?spaceId=${widget.spaceId}');
    } else {
      context.go('/rooms/$roomId');
    }
  }

  // Messenger: nur Leute aus dem gewählten Netz ([groupCandidates]): Chats
  // und zusammengeführte Personen, bei einer Suche dazu das Nutzerverzeichnis
  // (bei Netzen sind das Ghosts aus gemeinsamen Gruppen).
  List<GroupCandidate> _candidates([Iterable<Profile> directory = const []]) =>
      groupCandidates(
        network,
        _people,
        ownUserId: Matrix.of(context).client.userID!,
        directory: directory,
        whatsAppDigits: NetworkReach.whatsAppWithoutChat,
        typedAddress: searchController.text,
      );

  Future<void> searchUsers() async {
    // Messenger: beim Space filtert die Ansicht die eigenen Chats.
    if (createGroupType == CreateGroupType.space) {
      setState(() {});
      return;
    }
    final searchTerm = searchController.text.trim().toLowerCase();
    if (searchTerm.isEmpty) {
      setState(() {
        foundUsers = _candidates();
      });
      return;
    }

    setState(() {
      isSearching = true;
    });

    try {
      final result = await Matrix.of(
        context,
      ).client.searchUserDirectory(searchTerm);
      if (!mounted) return;
      setState(() {
        foundUsers = _candidates(result.results);
      });
    } finally {
      if (mounted) {
        setState(() {
          isSearching = false;
        });
      }
    }
  }

  // Messenger: Gruppe im Netz über die Provisioning-API der Bridge anlegen,
  // dann den Portal-Raum öffnen.
  Future<void> _createBridgedGroup() async {
    final l10n = L10n.of(context);
    final home = this.home!;
    final type = groupType!;
    final client = Matrix.of(context).client;
    final api = provisioningFor(client, home.spec!);
    final CreatedGroup created;
    try {
      created = await api.createGroup(
        type.id,
        createGroupBody(
          type,
          participants: [for (final c in selectedUsers) c.userId],
          name: nameController.text,
          topic: topicController.text,
          username: usernameController.text,
          avatarUrl: avatarUrl,
          disappear: disappearing.duration,
        ),
        loginId: accountId,
      );
    } finally {
      api.close();
    }
    // Die Gruppe gibt es jetzt im Netz: Was ab hier schiefgeht, ist kein
    // Fehler des Anlegens mehr (sonst legt ein zweiter Versuch sie doppelt an).
    Room? room;
    try {
      room = await joinPortalRoom(client, created.roomId);
      if (room != null) await _addToSpace(created.roomId);
    } catch (e, s) {
      sdk.Logs().w('Neue Gruppe: Portal-Raum ${created.roomId}', e, s);
    }
    if (!mounted) return;
    if (created.failed.isNotEmpty) {
      await showFailedParticipantsDialog(
        context,
        client: client,
        network: home.displayName(l10n),
        failed: created.failed,
        names: {for (final c in selectedUsers) c.userId: c.name},
      );
      if (!mounted) return;
    }
    if (widget.spaceId != null) {
      context.go('/rooms?spaceId=${widget.spaceId}');
    } else if (room != null) {
      context.go('/rooms/${created.roomId}');
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.newGroupCreatedIn(home.displayName(l10n)))),
      );
      context.go('/rooms');
    }
  }

  Future<void> _createSpace() async {
    if (!mounted) return;
    final client = Matrix.of(context).client;
    final chats = [
      for (final chat in spaceChats)
        if (selectedChats.contains(chat.key)) chat,
    ];
    // Messenger: die gewählten Chats einsortieren, bei einer Person alle ihre
    // Räume.
    final spaceId = await createMatrixSpace(
      client,
      name: nameController.text,
      roomIds: [
        for (final chat in chats)
          for (final room in chat.rooms) room.id,
      ],
      public: publicGroup,
      avatarUrl: avatar == null ? null : avatarUrl,
    );
    await _addToSpace(spaceId);
    if (!mounted) return;
    if (widget.spaceId != null) {
      context.go('/rooms?spaceId=${widget.spaceId}');
    } else {
      context.pop<String>(spaceId);
    }
  }

  Future<void> _addToSpace(String roomId) async {
    final spaceId = widget.spaceId;
    if (spaceId != null) {
      final activeSpace = Matrix.of(
        context,
      ).client.getRoomById(RoomId(spaceId));
      if (activeSpace == null) {
        throw Exception('Can not add group to space: Space not found $spaceId');
      }
      await activeSpace.postLoad();
      await activeSpace.setSpaceChild(roomId);
    }
  }

  Future<void> submitAction([_]) async {
    final client = Matrix.of(context).client;

    try {
      if (nameController.text.trim().isEmpty &&
          createGroupType == CreateGroupType.space) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(L10n.of(context).pleaseFillOut)));
        return;
      }

      // Messenger: Regeln der Bridge vor dem Anlegen prüfen.
      if (bridged) {
        final problem = accountId == null
            ? home!.isMail
                  ? L10n.of(context).newGroupPickMailbox
                  : L10n.of(context).newGroupPickAccount
            : groupInputProblem(
                L10n.of(context),
                groupType!,
                participants: selectedUsers.length,
                name: nameController.text,
                topic: topicController.text,
                username: usernameController.text,
              );
        if (problem != null) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(problem)));
          return;
        }
      }

      setState(() {
        loading = true;
      });

      final avatar = avatarAllowed ? this.avatar : null;
      avatarUrl ??= avatar == null ? null : await client.uploadContent(avatar);

      if (!mounted) return;

      switch (createGroupType) {
        case CreateGroupType.group when bridged:
          await _createBridgedGroup();
        case CreateGroupType.group:
          await _createGroup();
        case CreateGroupType.space:
          await _createSpace();
      }
    } catch (e, s) {
      sdk.Logs().d('Unable to create group', e, s);
      setState(() {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.toLocalizedString(context))));
        loading = false;
      });
    }
  }

  Room? get space {
    final spaceId = widget.spaceId;
    if (spaceId == null) return null;
    return Matrix.of(context).client.getRoomById(RoomId(spaceId));
  }

  // Messenger: ein Space ist ein Ordner für die eigenen Chats. Unten stehen
  // beim Space die Chats zum Einsortieren, nicht Leute zum Einladen (Wunsch
  // von Denny, 16.12.2026).

  /// Schlüssel ([PersonChat.key]) der Chats, die in den Space kommen.
  final Set<String> selectedChats = {};

  /// Chats für den Space, wie in der Chatliste je Person zusammengefasst;
  /// ohne Spaces, Bot-Chats der Bridges, Sticker-Raum und Archiviertes.
  List<PersonChat> get spaceChats {
    final client = Matrix.of(context).client;
    final rooms = client.rooms.where(
      (r) =>
          r.membership == Membership.join &&
          !r.isSpace &&
          !isStickerRoom(r) &&
          !isBridgeBotChat(r) &&
          !isArchived(r),
    );
    return [
      for (final entry in PersonChats.of(client).index.value.collapse(rooms))
        entry is PersonChat ? entry : PersonChat.ofRoom(entry as Room),
    ];
  }

  void toggleChat(PersonChat chat) => setState(() {
    if (!selectedChats.remove(chat.key)) selectedChats.add(chat.key);
  });

  void toggleUser(GroupCandidate user) {
    setState(() {
      if (!selectedUsers.remove(user)) {
        selectedUsers.add(user);
      }
    });
  }

  @override
  void initState() {
    final space = this.space;
    if (space != null) {
      publicGroup = space.joinRules == JoinRules.public;
    }
    // Messenger: Personen (auch zusammengeführte) und die Netze laden.
    _loadPeople();
    NetworkReach.changed.addListener(_onReachChanged);
    unawaited(_loadHomes());
    searchUsers();

    super.initState();
  }

  Timer? _searchCoolDown;

  static const Duration _coolDown = Duration(milliseconds: 500);

  void onSearchTextChanged([String? input]) {
    final searchTerm = input ?? searchController.text;
    if (searchTerm.isEmpty) {
      _searchCoolDown?.cancel();
      setState(() {
        _searchCoolDown = null;
      });
      searchUsers();
      return;
    }
    _searchCoolDown?.cancel();
    _searchCoolDown = Timer(_coolDown, searchUsers);
  }

  void cancelSearch() {
    _searchCoolDown?.cancel();
    searchController.clear();
    searchUsers();
  }

  @override
  void dispose() {
    nameController.dispose();
    searchController.dispose();
    // Messenger
    topicController.dispose();
    usernameController.dispose();
    NetworkReach.changed.removeListener(_onReachChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => NewGroupView(this);
}

enum CreateGroupType { group, space }

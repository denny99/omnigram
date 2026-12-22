import 'dart:async';

import 'package:collection/collection.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/contacts/contact_index.dart';
import 'package:fluffychat/networks/network_accounts.dart';
import 'package:fluffychat/networks/provisioning.dart';
import 'package:fluffychat/networks/room_display_name.dart';
import 'package:fluffychat/pages/new_group/create_rooms.dart';
import 'package:fluffychat/pages/new_group/group_home.dart';
import 'package:fluffychat/person_chat/disappearing_timer.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

import 'mcp_protocol.dart';
import 'tool_support.dart';

// Gruppen und Spaces: anlegen, ändern, Mitglieder und Rechte. Dieselben
// Funktionen wie die Seiten „Neue Gruppe“ und „Chat-Details“.

const _askFirst =
    'Others see this: tell the user exactly what you will do and get their '
    'confirmation first, unless they already asked for exactly this.';

final groupTools = <ToolEntry>[
  ToolEntry(
    McpTool(
      name: 'list_networks',
      description:
          'List the networks connected to the Messenger app (Matrix itself '
          'plus bridges such as WhatsApp, Signal, Telegram, e-mail) with the '
          'user\'s accounts and what kind of groups each can create: '
          'can_create_groups, or unavailable_reason; group_types with their '
          'fields (required/allowed, min/max length) and allowed '
          'disappearing timers. Call this before create_group on a network. '
          'Asks every bridge, so it can take a few seconds.',
      inputSchema: schema({}),
      annotations: readOnlyTool,
    ),
    _listNetworks,
  ),
  ToolEntry(
    McpTool(
      name: 'create_group',
      description:
          'Create a group chat and add people. A group lives in exactly one '
          'network: with network "matrix" (default) it is a Matrix group on '
          'the user\'s own server; with "whatsapp", "signal", … the bridge '
          'creates a real group in that network, which the members see in '
          'their own app. All members must belong to that network. '
          '$_askFirst '
          'Returns room_id, plus failed_participants and warnings: when they '
          'are present the group WAS created. Never call create_group again '
          'after an unclear error or timeout before checking list_chats, or '
          'the group exists twice.',
      inputSchema: schema({
        'network': stringArg(
          'Where the group lives (default matrix).',
          values: networkArgValues.keys.toList(),
        ),
        'name': stringArg('Name of the group.'),
        'members': listArg(
          'User IDs (@name:server) from find_contact, get_chat or '
          'search_directory. WhatsApp also takes phone numbers in '
          'international format (+49…), e-mail also plain addresses.',
        ),
        'topic': stringArg('Description of the group.'),
        'account': stringArg(
          'Account id from list_networks, if the user has several there.',
        ),
        'type': stringArg(
          'Group type id from list_networks (default: the first one).',
        ),
        'username': stringArg('Public user name, for types that need one.'),
        'avatar_path': stringArg('Group picture. $filePathHint'),
        'disappearing_hours': intArg(
          'Bridged groups: messages disappear after this many hours, if the '
          'type supports it.',
          min: 0,
        ),
        'public': boolArg('Matrix only: anyone can join (default false).'),
        'listed_in_directory': boolArg(
          'Matrix only: show in the server\'s public directory.',
        ),
        'encrypted': boolArg(
          'Matrix only: turn on end-to-end encryption (default true for '
          'private groups; not possible for public ones).',
        ),
        'space_id': stringArg('Also put the group into this space.'),
      }),
      annotations: visibleTool,
    ),
    _createGroup,
  ),
  ToolEntry(
    McpTool(
      name: 'create_space',
      description:
          'Create a space: a folder for chats, shown in the app\'s sidebar. '
          'Private by default, nobody else notices. Works with chats of all '
          'networks. Returns room_id of the space.',
      inputSchema: schema(
        {
          'name': stringArg('Name of the space.'),
          'room_ids': listArg('Chats to put into it.'),
          'public': boolArg('Anyone can join (default false).'),
          'avatar_path': stringArg('Picture. $filePathHint'),
          'parent_space_id': stringArg('Put it into this space.'),
        },
        ['name'],
      ),
      annotations: visibleTool,
    ),
    _createSpace,
  ),
  ToolEntry(
    McpTool(
      name: 'update_chat',
      description:
          'Change a group or space for EVERYONE in it: name, topic, picture, '
          'disappearing messages, who may join, who sees the history. In '
          'bridged groups the bridge passes name, topic, picture and timer on '
          'to the network, if the user may change them there. '
          'Pass only what should change; the current values are in get_chat. '
          'To give a chat or person a name only the user sees, use '
          'rename_contact. $_askFirst '
          'Returns the changed fields; fields that failed are listed in '
          'failed.',
      inputSchema: schema(
        {
          'room_id': roomIdArg,
          'name': stringArg('New name.'),
          'topic': stringArg('New description; empty removes it.'),
          'avatar_path': stringArg('New picture. $filePathHint'),
          'remove_avatar': boolArg('Remove the picture.'),
          'disappearing_hours': intArg(
            'Messages disappear after this many hours; 0 turns it off. '
            'WhatsApp allows 24, 168 and 2160. Also works in direct chats.',
            min: 0,
          ),
          'join_rule': stringArg(
            'Who may join. restricted: members of the spaces the chat is in.',
            values: [for (final r in JoinRules.values) r.text],
          ),
          'history_visibility': stringArg(
            'Who may read older messages.',
            values: [for (final v in HistoryVisibility.values) v.text],
          ),
          'guests_can_join': boolArg('Guests without an account may join.'),
          'listed_in_directory': boolArg(
            'Show in the server\'s public directory.',
          ),
          'add_alias': stringArg('New address, only the part after # .'),
          'alias_is_main': boolArg('Make add_alias the main address.'),
          'remove_alias': stringArg('Address to delete (#name:server).'),
        },
        ['room_id'],
      ),
      annotations: visibleTool,
    ),
    _updateChat,
  ),
  ToolEntry(
    McpTool(
      name: 'enable_encryption',
      description:
          'Turn on end-to-end encryption in a Matrix chat. Cannot be turned '
          'off again: always get the user\'s confirmation first.',
      inputSchema: schema({'room_id': roomIdArg}, ['room_id']),
      annotations: destructiveTool,
    ),
    _enableEncryption,
  ),
  ToolEntry(
    McpTool(
      name: 'upgrade_chat',
      description:
          'Replace a Matrix room by a new one with a newer room version and '
          'invite everyone again. The old room is closed for good: always get '
          'the user\'s confirmation first. Without version, only lists the '
          'versions the server offers.',
      inputSchema: schema(
        {'room_id': roomIdArg, 'version': stringArg('Room version.')},
        ['room_id'],
      ),
      annotations: destructiveTool,
    ),
    _upgradeChat,
  ),
  ToolEntry(
    McpTool(
      name: 'set_chat_permissions',
      description:
          'Change which role a member needs for an action in a group or '
          'space. Levels: 0 everyone, 50 moderators, 100 admins. The current '
          'levels are in get_chat (permissions). $_askFirst',
      inputSchema: schema(
        {
          'room_id': roomIdArg,
          'action': stringArg(
            'invite, kick, ban, redact (delete others\' messages), '
            'events_default (send messages), state_default (change '
            'settings), users_default (level of new members), or an event '
            'type such as m.room.name.',
          ),
          'level': intArg('Required level (0-100).', min: 0, max: 100),
          'category': stringArg(
            'events for event types, notifications for "room" (@room).',
            values: ['events', 'notifications'],
          ),
        },
        ['room_id', 'action', 'level'],
      ),
      annotations: visibleTool,
    ),
    _setPermissions,
  ),
  ToolEntry(
    McpTool(
      name: 'invite_members',
      description:
          'Add people to an existing group or space. In a bridged group they '
          'must belong to the same network (take the user ID of their chat '
          'there from find_contact); the bridge then adds them in the '
          'network, which can still refuse afterwards, e.g. because of a '
          'person\'s privacy settings: check get_chat a moment later. Also '
          'accepts people who asked to join (knock). $_askFirst '
          'Returns invited and failed (user and reason).',
      inputSchema: schema(
        {
          'room_id': roomIdArg,
          'members': listArg(
            'User IDs (@name:server); in WhatsApp groups also phone numbers '
            '(+49…), in e-mail groups also addresses the user already has a '
            'chat with.',
          ),
        },
        ['room_id', 'members'],
      ),
      annotations: visibleTool,
    ),
    _invite,
  ),
  ToolEntry(
    McpTool(
      name: 'remove_member',
      description:
          'Remove one person from a group or space (kick), ban them, or lift '
          'a ban (unban). Also withdraws an invitation (kick). In bridged '
          'groups the bridge does it in the network too. Always get the '
          'user\'s confirmation first.',
      inputSchema: schema(
        {
          'room_id': roomIdArg,
          'user_id': stringArg('Whom, from get_chat.'),
          'action': stringArg(
            'kick (default), ban or unban.',
            values: ['kick', 'ban', 'unban'],
          ),
          'reason': stringArg('Reason, visible to the members.'),
        },
        ['room_id', 'user_id'],
      ),
      annotations: destructiveTool,
    ),
    _removeMember,
  ),
  ToolEntry(
    McpTool(
      name: 'set_member_role',
      description:
          'Make one person in a group admin, moderator or a normal member. '
          'The user cannot take admin rights back from someone with the same '
          'level. Always get the user\'s confirmation first.',
      inputSchema: schema(
        {
          'room_id': roomIdArg,
          'user_id': stringArg('Whom, from get_chat.'),
          'role': stringArg(
            'admin (100), moderator (50) or member.',
            values: ['admin', 'moderator', 'member'],
          ),
          'level': intArg('Exact level instead of role.', min: 0, max: 100),
        },
        ['room_id', 'user_id'],
      ),
      annotations: visibleTool,
    ),
    _setRole,
  ),
];

Future<McpToolResult> _listNetworks(ToolContext context, ToolArgs args) async {
  final homes = await loadedGroupHomes(context);
  return McpToolResult.json({
    'networks': [
      for (final home in homes)
        {
          'network': home.network.ghostPrefix ?? 'matrix',
          'name': home.displayName(context.l10n),
          'can_create_groups': home.available,
          'unavailable_reason': ?home.unavailableReason,
          if (home.accounts.isNotEmpty)
            'accounts': [
              for (final a in home.accounts)
                {
                  'id': a.id,
                  'name': a.title,
                  'detail': ?a.detail,
                  'problem': ?a.problem,
                },
            ],
          if (home.types.isNotEmpty)
            'group_types': [for (final t in home.types) _typeJson(t)],
        },
    ],
  });
}

Map<String, Object?> _typeJson(BridgeGroupType type) {
  Object? field(GroupFieldCapability f) => !f.allowed && !f.required
      ? null
      : {
          'required': f.required,
          if (f.minLength > 0) 'min': f.minLength,
          if (f.maxLength > 0) 'max': f.maxLength,
        };
  return {
    'id': type.id,
    'description': type.description,
    'members': {
      'min': type.participants.minLength,
      if (type.participants.maxLength > 0) 'max': type.participants.maxLength,
    },
    'name': ?field(type.name),
    'topic': ?field(type.topic),
    'username': ?field(type.username),
    'avatar': ?field(type.avatar),
    if (groupDisappearing(type) case final cap?)
      'disappearing_hours': cap.timers?.map((t) => t.inHours).toList() ?? 'any',
  };
}

/// Matrix und alle verbundenen Netze; tauscht der Test aus.
@visibleForTesting
Future<List<GroupHome>> Function(ToolContext context) groupHomesLoader =
    _loadGroupHomes;

Future<List<GroupHome>> loadedGroupHomes(ToolContext context) =>
    groupHomesLoader(context);

Future<List<GroupHome>> _loadGroupHomes(ToolContext context) async =>
    sortGroupHomes([
      GroupHome.matrix,
      ...(await Future.wait([
        for (final spec in networkSpecs)
          loadGroupHome(context.l10n, context.client, AppSettings.store, spec),
      ])).nonNulls,
    ]);

/// Prüft [members] für eine Gruppe in [network] und macht daraus IDs, die
/// Matrix oder die Bridge versteht. Ein Ghost in einem fremden Raum bekäme
/// nie etwas, ohne dass es jemand merkt; das ist deshalb ein Fehler.
List<String> memberIds(
  ToolContext context,
  ChatNetwork network,
  List<String> members, {
  bool rawAddresses = false,
}) {
  final own = context.client.userID!;
  final domain = own.domain;
  final result = <String>{};
  for (final member in members) {
    if (network == ChatNetwork.email && isEmailAddress(member)) {
      if (rawAddresses) {
        result.add(member.toLowerCase());
        continue;
      }
      throw McpToolException(
        '"$member": pass the user_id of the e-mail chat from find_contact '
        '(start_chat creates one).',
      );
    }
    if (!member.startsWith('@')) {
      if (network == ChatNetwork.whatsapp) {
        final digits = normalizePhone(member);
        if (digits != null && digits.length >= 7) {
          result.add('@whatsapp_$digits:$domain');
          continue;
        }
      }
      throw McpToolException(
        '"$member" is not a user ID. Get the user_id in '
        '${network.ghostPrefix ?? 'matrix'} from find_contact.',
      );
    }
    final id = userIdOf(member);
    if (id == own) continue;
    if (isBridgeBot(id)) {
      throw McpToolException('$id is a bridge bot, not a person.');
    }
    final theirs = ChatNetwork.ofUserId(id);
    if (theirs != network ||
        (network != ChatNetwork.matrix && id.domain != domain)) {
      throw McpToolException(
        '$id belongs to ${theirs.ghostPrefix ?? 'matrix'}, but this group is '
        'in ${network.ghostPrefix ?? 'matrix'}. A group cannot mix networks: '
        'the person would never receive anything.',
      );
    }
    result.add(id);
  }
  return result.toList();
}

Future<McpToolResult> _createGroup(ToolContext context, ToolArgs args) async {
  final network =
      args.choice('network', networkArgValues) ?? ChatNetwork.matrix;
  final spaceId = args.optionalString('space_id');
  final space = spaceId == null ? null : roomById(context, spaceId);
  if (space != null && !space.isSpace) {
    throw McpToolException('$spaceId is not a space.');
  }
  return network == ChatNetwork.matrix
      ? _createMatrixGroup(context, args, space)
      : _createBridgedGroup(context, args, network, space);
}

Future<McpToolResult> _createMatrixGroup(
  ToolContext context,
  ToolArgs args,
  Room? space,
) async {
  for (final key in ['account', 'type', 'username', 'disappearing_hours']) {
    if (args.has(key)) {
      throw McpToolException('"$key" is only for groups in other networks.');
    }
  }
  final client = context.client;
  final members = memberIds(
    context,
    ChatNetwork.matrix,
    args.strings('members'),
  );
  final public = args.flag('public');
  final encrypted = args.optionalBool('encrypted') ?? !public;
  if (public && encrypted) {
    throw const McpToolException('Public groups cannot be encrypted.');
  }
  final avatarPath = args.optionalString('avatar_path');
  final avatar = avatarPath == null
      ? null
      : await uploadAvatar(client, avatarPath);
  final roomId = await readable(
    context,
    () => createMatrixGroup(
      client,
      name: args.optionalString('name')?.trim() ?? '',
      invite: members,
      public: public,
      discoverable: args.flag('listed_in_directory'),
      encrypted: encrypted,
      avatarUrl: avatar,
      waitForSync: false,
    ),
  );
  await waitUntil(client, () => client.getRoomById(RoomId(roomId)) != null);
  // Ab hier gibt es die Gruppe: nur noch Hinweise, keine Fehler mehr.
  final warnings = <String>[];
  final topic = args.optionalString('topic')?.trim() ?? '';
  if (topic.isNotEmpty) {
    await _soft(context, warnings, 'topic', () async {
      await client.setRoomStateWithKey(
        RoomId(roomId),
        EventTypes.RoomTopic,
        '',
        {'topic': topic},
      );
    });
  }
  if (space != null) {
    await _soft(context, warnings, 'space', () => addToSpace(space, roomId));
  }
  return McpToolResult.json({
    'room_id': roomId,
    'network': 'matrix',
    'invited': members,
    if (warnings.isNotEmpty) 'warnings': warnings,
  });
}

Future<void> _soft(
  ToolContext context,
  List<String> warnings,
  String what,
  Future<void> Function() action,
) async {
  try {
    await action();
  } catch (e) {
    warnings.add('$what: ${errorText(context, e)}');
  }
}

Future<McpToolResult> _createBridgedGroup(
  ToolContext context,
  ToolArgs args,
  ChatNetwork network,
  Room? space,
) async {
  final client = context.client;
  for (final key in ['public', 'listed_in_directory', 'encrypted']) {
    if (args.has(key)) {
      throw McpToolException('"$key" is only for Matrix groups.');
    }
  }
  final members = memberIds(
    context,
    network,
    args.strings('members'),
    rawAddresses: true,
  );
  final home = (await loadedGroupHomes(
    context,
  )).firstWhereOrNull((h) => h.network == network);
  if (home == null) {
    throw McpToolException('${network.label} is not connected.');
  }
  if (!home.available) {
    throw McpToolException('${network.label}: ${home.unavailableReason}');
  }
  final typeId = args.optionalString('type');
  final type = typeId == null
      ? home.types.first
      : home.types.firstWhereOrNull((t) => t.id == typeId) ??
            (throw McpToolException(
              'Unknown type "$typeId". Available: '
              '${home.types.map((t) => t.id).join(', ')}.',
            ));
  final accountArg = args.optionalString('account');
  final account = accountArg ?? preselectedAccount(home, client.userID!);
  if (account == null || !home.accounts.any((a) => a.id == account)) {
    throw McpToolException(
      'Pass account, one of: '
      '${home.accounts.map((a) => '${a.id} (${a.title})').join(', ')}.',
    );
  }
  final name = args.optionalString('name') ?? '';
  final topic = args.optionalString('topic') ?? '';
  final username = args.optionalString('username') ?? '';
  final problem = groupInputProblem(
    context.l10n,
    type,
    participants: members.length,
    name: name,
    topic: topic,
    username: username,
  );
  if (problem != null) throw McpToolException(problem);

  // Was der Typ nicht kann, fiele beim Anlegen still weg.
  void needs(String key, String value, GroupFieldCapability field) {
    if (value.trim().isNotEmpty && !field.allowed && !field.required) {
      throw McpToolException('${network.label} groups cannot have a $key.');
    }
  }

  final avatarPath = args.optionalString('avatar_path');
  needs('name', name, type.name);
  needs('topic', topic, type.topic);
  needs('username', username, type.username);
  needs('avatar', avatarPath ?? '', type.avatar);
  final timer = Duration(hours: args.optionalInt('disappearing_hours') ?? 0);
  if (timer > Duration.zero &&
      !(groupDisappearing(type)?.supports(timer) ?? false)) {
    throw const McpToolException(
      'This disappearing timer is not possible here, see list_networks.',
    );
  }
  final avatar = avatarPath == null
      ? null
      : await uploadAvatar(client, avatarPath);
  final api = provisioningOf(client, home.spec!);
  final CreatedGroup created;
  try {
    created = await api.createGroup(
      type.id,
      createGroupBody(
        type,
        participants: members,
        name: name,
        topic: topic,
        username: username,
        avatarUrl: avatar,
        disappear: timer,
      ),
      loginId: account,
    );
  } catch (e) {
    throw McpToolException(
      '${errorText(context, e)} — check list_chats before trying again, the '
      'group may exist.',
    );
  } finally {
    api.close();
  }
  // Ab hier gibt es die Gruppe im Netz: nur noch Hinweise.
  final warnings = <String>[];
  await _soft(context, warnings, 'open chat', () async {
    final room = await joinPortalRoom(client, created.roomId);
    if (room == null) {
      warnings.add('The chat has not appeared in the app yet; it will soon.');
    }
  });
  if (space != null) {
    await _soft(
      context,
      warnings,
      'space',
      () => addToSpace(space, created.roomId),
    );
  }
  return McpToolResult.json({
    'room_id': created.roomId,
    'network': network.ghostPrefix,
    'account': account,
    'members': members,
    if (created.failed.isNotEmpty)
      'failed_participants': [
        for (final f in created.failed)
          {
            'user': f.userId ?? f.networkUserId,
            'reason': failedParticipantReason(context.l10n, f),
          },
      ],
    if (warnings.isNotEmpty) 'warnings': warnings,
  });
}

Future<McpToolResult> _createSpace(ToolContext context, ToolArgs args) async {
  final name = args.string('name');
  final roomIds = args.strings('room_ids');
  for (final id in roomIds) {
    roomById(context, id);
  }
  final parentId = args.optionalString('parent_space_id');
  final parent = parentId == null ? null : roomById(context, parentId);
  if (parent != null && !parent.isSpace) {
    throw McpToolException('$parentId is not a space.');
  }
  final avatarPath = args.optionalString('avatar_path');
  final avatar = avatarPath == null
      ? null
      : await uploadAvatar(context.client, avatarPath);
  final spaceId = await readable(
    context,
    () => createMatrixSpace(
      context.client,
      name: name,
      roomIds: roomIds,
      public: args.flag('public'),
      avatarUrl: avatar,
    ),
  );
  final warnings = <String>[];
  if (parent != null) {
    await _soft(context, warnings, 'space', () => addToSpace(parent, spaceId));
  }
  return McpToolResult.json({
    'room_id': spaceId,
    if (warnings.isNotEmpty) 'warnings': warnings,
  });
}

/// Die Spaces, in denen [room] steckt (für die Regel „restricted“).
List<String> _parentSpaces(Room room) => {
  for (final space in room.client.rooms)
    if (space.isSpace && space.spaceChildren.any((c) => c.roomId == room.id))
      space.id as String,
  for (final parent in room.spaceParents)
    if (room.client.getRoomById(RoomId(parent.roomId ?? '')) != null)
      parent.roomId!,
}.toList();

Future<McpToolResult> _updateChat(ToolContext context, ToolArgs args) async {
  final room = await joinedRoomOf(context, args);
  final client = context.client;
  final steps = <String, Future<void> Function()>{};

  // Erst alles prüfen, dann ändern: ein Tippfehler soll nichts halb ändern.
  final name = args.optionalString('name')?.trim();
  if (name != null) {
    if (room.isDirectChat) {
      throw const McpToolException(
        'A direct chat has no name of its own. Use rename_contact to change '
        'the name the user sees.',
      );
    }
    if (name.isEmpty) throw const McpToolException('name must not be empty.');
    requireState(room, EventTypes.RoomName, 'the name');
    steps['name'] = () => room.setName(name);
  }
  final topic = args.optionalString('topic')?.trim();
  if (topic != null) {
    requireState(room, EventTypes.RoomTopic, 'the topic');
    steps['topic'] = () => room.setDescription(topic);
  }
  final avatarPath = args.optionalString('avatar_path');
  if (avatarPath != null || args.flag('remove_avatar')) {
    requireState(room, EventTypes.RoomAvatar, 'the picture');
    final file = avatarPath == null
        ? null
        : await readUploadFile(avatarPath, image: true);
    steps['avatar'] = () => room.setAvatar(file);
  }
  final hours = args.optionalInt('disappearing_hours');
  if (hours != null) {
    requireState(room, disappearingTimerStateType, 'the disappearing timer');
    final cap = disappearingCapabilityOf(room);
    final timer = Duration(hours: hours);
    if (cap == null || hours < 0 || !cap.supports(timer)) {
      throw McpToolException(
        cap == null
            ? 'Disappearing messages are not supported in this chat.'
            : 'Allowed hours here: 0, '
                  '${cap.timers?.map((t) => t.inHours).join(', ') ?? 'any'}.',
      );
    }
    steps['disappearing_hours'] = () => client.setRoomStateWithKey(
      room.id,
      disappearingTimerStateType,
      '',
      buildDisappearingTimerContent(cap, timer),
    );
  }
  final joinRule = args.choice('join_rule', {
    for (final r in JoinRules.values) r.text: r,
  });
  if (joinRule != null) {
    requireState(room, EventTypes.RoomJoinRules, 'who may join');
    final restricted =
        joinRule == JoinRules.restricted ||
        joinRule == JoinRules.knockRestricted;
    final parents = restricted ? _parentSpaces(room) : null;
    if (parents != null && parents.isEmpty) {
      throw const McpToolException(
        'restricted needs the chat to be in a space first (set_chat_state).',
      );
    }
    if (joinRule == JoinRules.public &&
        await resolveNetwork(room) != ChatNetwork.matrix) {
      throw const McpToolException('Only Matrix chats can be made public.');
    }
    steps['join_rule'] = () =>
        room.setJoinRules(joinRule, allowConditionRoomIds: parents);
  }
  final history = args.choice('history_visibility', {
    for (final v in HistoryVisibility.values) v.text: v,
  });
  if (history != null) {
    requireState(room, EventTypes.HistoryVisibility, 'the history visibility');
    steps['history_visibility'] = () => room.setHistoryVisibility(history);
  }
  final guests = args.optionalBool('guests_can_join');
  if (guests != null) {
    requireState(room, EventTypes.GuestAccess, 'guest access');
    steps['guests_can_join'] = () => room.setGuestAccess(
      guests ? GuestAccess.canJoin : GuestAccess.forbidden,
    );
  }
  final listed = args.optionalBool('listed_in_directory');
  if (listed != null) {
    steps['listed_in_directory'] = () => client.setRoomVisibilityOnDirectory(
      room.id,
      visibility: listed ? Visibility.public : Visibility.private,
    );
  }
  final alias = args.optionalString('add_alias')?.trim();
  if (alias != null && alias.isNotEmpty) {
    steps['add_alias'] = () =>
        _addAlias(room, alias, main: args.flag('alias_is_main'));
  }
  final removed = args.optionalString('remove_alias')?.trim();
  if (removed != null && removed.isNotEmpty) {
    steps['remove_alias'] = () => client.deleteRoomAlias(RoomAlias(removed));
  }
  if (steps.isEmpty) throw const McpToolException('Nothing to change.');

  final changed = <String>[];
  final failed = <String, String>{};
  for (final MapEntry(key: what, value: step) in steps.entries) {
    try {
      await step();
      changed.add(what);
    } catch (e) {
      failed[what] = errorText(context, e);
    }
  }
  if (changed.isEmpty) {
    throw McpToolException(
      failed.entries.map((e) => '${e.key}: ${e.value}').join('; '),
    );
  }
  return McpToolResult.json({
    'room_id': room.id,
    'changed': changed,
    if (failed.isNotEmpty) 'failed': failed,
  });
}

/// Legt die Adresse `#<name>` an und trägt sie im Raum ein.
Future<void> _addAlias(Room room, String name, {required bool main}) async {
  final client = room.client;
  final local = name.startsWith('#') ? name.substring(1) : name;
  final alias = RoomAlias.fromParts(
    local.split(':').first,
    client.userID!.domain!,
  );
  await client.setRoomAlias(alias, room.id);
  if (!room.canChangeStateEvent(EventTypes.RoomCanonicalAlias)) return;
  final others = {
    ...?room
        .getState(EventTypes.RoomCanonicalAlias)
        ?.content
        .tryGetList<String>('alt_aliases'),
    if (room.canonicalAlias.isNotEmpty) room.canonicalAlias,
    alias,
  };
  final canonical = main ? alias : room.canonicalAlias;
  others.remove(canonical);
  await client.setRoomStateWithKey(room.id, EventTypes.RoomCanonicalAlias, '', {
    if (canonical.isNotEmpty) 'alias': canonical,
    if (others.isNotEmpty) 'alt_aliases': others.toList(),
  });
}

Future<McpToolResult> _enableEncryption(
  ToolContext context,
  ToolArgs args,
) async {
  final room = await joinedRoomOf(context, args);
  if (room.encrypted) {
    return McpToolResult.json({'room_id': room.id, 'encrypted': true});
  }
  if (room.joinRules == JoinRules.public) {
    throw const McpToolException('Public chats cannot be encrypted.');
  }
  requireState(room, EventTypes.Encryption, 'the encryption');
  await readable(context, room.enableEncryption);
  return McpToolResult.json({'room_id': room.id, 'encrypted': true});
}

Future<McpToolResult> _upgradeChat(ToolContext context, ToolArgs args) async {
  final room = await joinedRoomOf(context, args);
  final offered =
      (await context.client.getCapabilities()).mRoomVersions?.available ??
      const {};
  final version = args.optionalString('version');
  if (version == null) {
    return McpToolResult.json({
      'room_id': room.id,
      'current_version': room.roomVersion,
      'available': {
        for (final e in offered.entries)
          e.key: e.value.toString().split('.').last,
      },
    });
  }
  if (await resolveNetwork(room) != ChatNetwork.matrix) {
    throw const McpToolException(
      'This chat belongs to a bridge; a new room would lose the connection.',
    );
  }
  requireState(room, EventTypes.RoomTombstone, 'the room version');
  if (!offered.containsKey(version) || version == room.roomVersion) {
    throw McpToolException(
      'Version $version is not available. Offered: ${offered.keys.join(', ')}.',
    );
  }
  final newRoomId = await readable(
    context,
    () => upgradeMatrixRoom(room, version),
  );
  return McpToolResult.json({'old_room_id': room.id, 'room_id': newRoomId});
}

/// Schreibt `m.room.power_levels` mit [change] und wartet auf den Sync.
Future<void> _changePowerLevels(
  Room room,
  void Function(Map<String, Object?> content) change,
  bool Function() arrived,
) async {
  final state = room.getState(EventTypes.RoomPowerLevels);
  if (state == null) {
    throw const McpToolException('This chat has no permission settings.');
  }
  final content = state.content.copy();
  change(content);
  await room.client.setRoomStateWithKey(
    room.id,
    EventTypes.RoomPowerLevels,
    '',
    content,
  );
  await waitUntil(room.client, arrived);
}

const _topLevelPermissions = {
  'invite',
  'kick',
  'ban',
  'redact',
  'events_default',
  'state_default',
  'users_default',
};

Future<McpToolResult> _setPermissions(
  ToolContext context,
  ToolArgs args,
) async {
  final room = await joinedRoomOf(context, args);
  final action = args.string('action').trim();
  final level = args.optionalInt('level');
  if (level == null || level < 0 || level > 100) {
    throw const McpToolException('level must be between 0 and 100.');
  }
  final top = _topLevelPermissions.contains(action);
  final category = args.optionalString('category') ?? (top ? null : 'events');
  if (category != null && !{'events', 'notifications'}.contains(category)) {
    throw const McpToolException('category must be events or notifications.');
  }
  if (category == 'events' && !action.contains('.')) {
    throw McpToolException(
      'Unknown action "$action". Use one of ${_topLevelPermissions.join(', ')} '
      'or an event type like m.room.name.',
    );
  }
  requireState(room, EventTypes.RoomPowerLevels, 'the permissions');
  if (room.ownPowerLevel < PowerLevel(level)) {
    throw const McpToolException(
      'The user cannot require a higher level than their own.',
    );
  }
  Object? current() {
    final content = room.getState(EventTypes.RoomPowerLevels)?.content;
    final levels = category == null
        ? content
        : content?.tryGetMap<String, Object?>(category);
    return levels?[action];
  }

  await readable(
    context,
    () => _changePowerLevels(room, (content) {
      if (category == null) {
        content[action] = level;
      } else {
        content[category] = {
          ...?content.tryGetMap<String, Object?>(category),
          action: level,
        };
      }
    }, () => current() == level),
  );
  return McpToolResult.json({
    'room_id': room.id,
    'action': action,
    'level': level,
  });
}

Future<McpToolResult> _invite(ToolContext context, ToolArgs args) async {
  final room = await joinedRoomOf(context, args);
  final network = room.isSpace
      ? ChatNetwork.matrix
      : await resolveNetwork(room);
  final members = memberIds(context, network, args.requiredStrings('members'));
  if (!room.canInvite) {
    throw const McpToolException('The user is not allowed to invite here.');
  }
  if (room.isDirectChat && network != ChatNetwork.matrix) {
    throw const McpToolException(
      'This is a direct chat in another network; nobody can be added. Use '
      'create_group instead.',
    );
  }
  final invited = <String>[];
  final failed = <Map<String, String>>[];
  for (final id in members) {
    try {
      await room
          .invite(UserId(id), waitForSync: false)
          .timeout(const Duration(seconds: 30));
      invited.add(id);
    } on TimeoutException {
      failed.add({
        'user_id': id,
        'reason': 'No answer from the server; check get_chat before retrying.',
      });
    } catch (e) {
      failed.add({'user_id': id, 'reason': errorText(context, e)});
    }
  }
  // Erst im Sync kennt der Client die Geräte für verschlüsselte Nachrichten.
  await waitUntil(
    context.client,
    () =>
        invited.every((id) => room.getState(EventTypes.RoomMember, id) != null),
  );
  if (invited.isEmpty && failed.isNotEmpty) {
    throw McpToolException(
      failed.map((f) => '${f['user_id']}: ${f['reason']}').join('; '),
    );
  }
  return McpToolResult.json({
    'room_id': room.id,
    'network': network.ghostPrefix ?? 'matrix',
    'invited': invited,
    if (failed.isNotEmpty) 'failed': failed,
    if (network != ChatNetwork.matrix)
      'note':
          'The bridge now adds them in ${network.label}. It can still refuse; '
          'check get_chat in a moment.',
  });
}

Future<User> _memberOf(Room room, String userId) async {
  final id = userIdOf(userId);
  final members = await room.requestParticipants(Membership.values, true);
  return members.firstWhereOrNull((m) => m.id == id) ??
      (throw McpToolException('$id is not in this chat.'));
}

Future<McpToolResult> _removeMember(ToolContext context, ToolArgs args) async {
  final room = await joinedRoomOf(context, args);
  final action =
      args.choice('action', {
        for (final a in ['kick', 'ban', 'unban']) a: a,
      }) ??
      'kick';
  final reason = args.optionalString('reason');
  final id = userIdOf(args.string('user_id'));
  if (id == context.client.userID) {
    throw const McpToolException(
      'That is the user. Use delete_chat to leave the chat.',
    );
  }
  final allowed = action == 'kick' ? room.canKick : room.canBan;
  if (!allowed) {
    throw McpToolException('The user is not allowed to $action here.');
  }
  // Gesperrte kennt der Client oft nicht, und sperren darf man auch, wer
  // noch nicht dabei ist: Darüber entscheidet der Server.
  if (action == 'kick') await _memberOf(room, id);
  if (action != 'unban' &&
      room.getPowerLevelByUserId(id) >= room.ownPowerLevel) {
    throw const McpToolException(
      'This person has the same or a higher role than the user.',
    );
  }
  await readable(
    context,
    () => switch (action) {
      'ban' => context.client.ban(room.id, id, reason: reason),
      'unban' => context.client.unban(room.id, id, reason: reason),
      _ => context.client.kick(room.id, id, reason: reason),
    },
  );
  return McpToolResult.json({
    'room_id': room.id,
    'user_id': id,
    'action': action,
  });
}

Future<McpToolResult> _setRole(ToolContext context, ToolArgs args) async {
  final room = await joinedRoomOf(context, args);
  final member = await _memberOf(room, args.string('user_id'));
  final content = room.getState(EventTypes.RoomPowerLevels)?.content;
  final level =
      args.optionalInt('level') ??
      args.choice('role', {
        'admin': 100,
        'moderator': 50,
        'member': content?.tryGet<int>('users_default') ?? 0,
      }) ??
      (throw const McpToolException('Pass role or level.'));
  if (level < 0 || level > 100) {
    throw const McpToolException('level must be between 0 and 100.');
  }
  requireState(room, EventTypes.RoomPowerLevels, 'roles');
  final own = room.ownPowerLevel;
  if (PowerLevel(level) > own) {
    throw const McpToolException(
      'The user cannot give a higher role than their own.',
    );
  }
  final id = UserId(member.id);
  if (id != context.client.userID && room.getPowerLevelByUserId(id) >= own) {
    throw const McpToolException(
      'This person has the same or a higher role than the user.',
    );
  }
  await readable(context, () => room.setPower(id, level));
  await waitUntil(
    context.client,
    () => room.getPowerLevelByUserId(id).level == level,
  );
  return McpToolResult.json({
    'room_id': room.id,
    'user_id': id,
    'level': level,
  });
}

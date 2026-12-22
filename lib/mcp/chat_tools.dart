import 'dart:async';

import 'package:collection/collection.dart';
import 'package:fluffychat/contacts/contact_index.dart';
import 'package:fluffychat/contacts/email_compose.dart';
import 'package:fluffychat/contacts/network_reach.dart';
import 'package:fluffychat/networks/network_accounts.dart';
import 'package:fluffychat/networks/room_display_name.dart';
import 'package:fluffychat/pages/chat_list/chat_removal.dart';
import 'package:fluffychat/pages/chat_list/chat_swipe_actions.dart';
import 'package:fluffychat/pages/new_group/group_home.dart';
import 'package:fluffychat/person_chat/deleted_chats.dart';
import 'package:fluffychat/person_chat/disappearing_timer.dart';
import 'package:fluffychat/person_chat/person_chats.dart';
import 'package:fluffychat/stickers/default_sticker_packs.dart';
import 'package:fluffychat/utils/room_push_rule_state_extension.dart';
import 'package:fluffychat/utils/stale_last_events.dart';
import 'package:material_ui/material_ui.dart' show SnackBarClosedReason;
import 'package:matrix/matrix.dart';

import 'mcp_protocol.dart';
import 'message_text.dart';
import 'tool_support.dart';

// Chats finden, öffnen, sortieren, leeren und löschen: was die Chatliste und
// die Kontakte können.

const _kinds = ['chats', 'archived', 'groups', 'invites', 'spaces', 'all'];

final chatTools = <ToolEntry>[
  ToolEntry(
    McpTool(
      name: 'list_chats',
      description:
          'List the user\'s chats in the Messenger app (Matrix, bridged to '
          'WhatsApp, Signal, Telegram, Discord, Google Chat, Steam, TeamSpeak '
          'and e-mail), most recent activity first. Returns room_id, name, '
          'network, is_direct, unread (number of unread notifications), the '
          'last message (sender, local ISO time, preview) and, where they '
          'apply, archived, favourite, low_priority, notifications, tags. '
          'kind selects open invitations (invites, answer with '
          'respond_to_invite), spaces, groups or archived chats. '
          'pending_invites counts invitations that wait for an answer. To '
          'find a person across networks, prefer find_contact.',
      inputSchema: schema({
        'limit': intArg(
          'Maximum number of chats (1-200, default 30).',
          min: 1,
          max: 200,
        ),
        'query': stringArg(
          'Case-insensitive filter on the chat name or the Matrix ID of the '
          'direct chat partner.',
        ),
        'kind': stringArg(
          'chats (default: joined chats, archived ones marked), archived, '
          'groups, invites, spaces or all.',
          values: _kinds,
        ),
        'network': stringArg(
          'Only chats in this network.',
          values: networkArgValues.keys.toList(),
        ),
        'unread_only': boolArg('Only chats with unread messages.'),
      }),
      annotations: readOnlyTool,
    ),
    _listChats,
  ),
  ToolEntry(
    McpTool(
      name: 'get_chat',
      description:
          'Everything about one chat, group or space: name, topic, network, '
          'members with user_id, role and membership (join, invite, knock = '
          'asked to join, ban), what the user may do (can), permissions, '
          'pinned messages, disappearing timer, who may join, addresses, '
          'spaces it is in; for a space its chats. Call this before changing '
          'a group.',
      inputSchema: schema(
        {
          'room_id': roomIdArg,
          'member_limit': intArg(
            'Maximum number of members (1-1000, default 200).',
            min: 1,
            max: 1000,
          ),
        },
        ['room_id'],
      ),
      annotations: readOnlyTool,
    ),
    _getChat,
  ),
  ToolEntry(
    McpTool(
      name: 'search_directory',
      description:
          'Search the Matrix server: users (people the user has no chat with '
          'yet, including network contacts seen in shared groups) or public '
          'rooms to join. For known people prefer find_contact.',
      inputSchema: schema(
        {
          'query': stringArg('What to search for.'),
          'kind': stringArg(
            'users (default) or rooms.',
            values: ['users', 'rooms'],
          ),
          'server': stringArg('Rooms only: search this server\'s directory.'),
        },
        ['query'],
      ),
      annotations: readOnlyTool,
    ),
    _searchDirectory,
  ),
  ToolEntry(
    McpTool(
      name: 'start_chat',
      description:
          'Open a direct chat with one person and return its room_id; an '
          'existing chat is reused. WhatsApp and Signal take a phone number '
          'in international format, Telegram also a user name, Steam a '
          'Steam ID, e-mail an address, Matrix a user ID (@name:server). '
          'Any network also takes a user_id from find_contact, get_chat or '
          'search_directory. Nothing is sent yet, except that a new Matrix '
          'partner gets an invitation: confirm with the user first. E-mail: '
          'the first message you send becomes a new mail and its first line '
          'the subject.',
      inputSchema: schema(
        {
          'network': stringArg(
            'The network.',
            values: networkArgValues.keys.toList(),
          ),
          'to': stringArg('Phone number, address, user name or user_id.'),
          'account': stringArg(
            'E-mail: which mailbox to send from (address), if there are '
            'several.',
          ),
        },
        ['network', 'to'],
      ),
      annotations: visibleTool,
    ),
    _startChat,
  ),
  ToolEntry(
    McpTool(
      name: 'respond_to_invite',
      description:
          'Accept or decline an invitation (list_chats with kind invites). '
          'The inviter sees the answer: confirm with the user first.',
      inputSchema: schema(
        {
          'room_id': roomIdArg,
          'accept': boolArg('true joins, false declines.'),
        },
        ['room_id', 'accept'],
      ),
      annotations: visibleTool,
    ),
    _respondToInvite,
  ),
  ToolEntry(
    McpTool(
      name: 'join_room',
      description:
          'Join a public Matrix room by address (#name:server) or room ID, '
          'or ask to join (knock). The members see it: confirm with the user '
          'first.',
      inputSchema: schema(
        {
          'room': stringArg('Address or room ID.'),
          'via': listArg('Servers that know the room, for a bare room ID.'),
          'knock': boolArg('Ask to be let in instead of joining.'),
          'reason': stringArg('Message for a knock.'),
        },
        ['room'],
      ),
      annotations: visibleTool,
    ),
    _joinRoom,
  ),
  ToolEntry(
    McpTool(
      name: 'set_chat_state',
      description:
          'Sort a chat for the user: archive, mute, favourite, unread mark, '
          'tags, spaces. Syncs to the user\'s devices. The others in the '
          'chat do not notice, with two exceptions: read true sends a read '
          'receipt, and in a shared space its members see added or removed '
          'chats. $markReadMailWarning Pass only what should change.',
      inputSchema: schema(
        {
          'room_id': roomIdArg,
          'read': boolArg(
            'true marks as read (like mark_read), false as unread.',
          ),
          'archived': boolArg('Move to the archive or back.'),
          'notifications': stringArg(
            'all, mentions (only mentions) or none (muted).',
            values: ['all', 'mentions', 'none'],
          ),
          'favourite': boolArg('Pin to the top of the chat list.'),
          'low_priority': boolArg('Mark as low priority.'),
          'add_tag': stringArg('Put the chat under this label.'),
          'remove_tag': stringArg('Remove this label.'),
          'add_to_space': stringArg('room_id of the space.'),
          'remove_from_space': stringArg('room_id of the space.'),
        },
        ['room_id'],
      ),
      annotations: privateTool,
    ),
    _setChatState,
  ),
  ToolEntry(
    McpTool(
      name: 'clear_chat',
      description:
          'Empty a chat for the user on all their devices; the others keep '
          'their messages, the chat stays. For e-mail chats this ALSO moves '
          'the mails into the mailbox\'s trash. Always get the user\'s '
          'confirmation first. Returns restore_point for '
          'restore_cleared_chat.',
      inputSchema: schema({'room_id': roomIdArg}, ['room_id']),
      annotations: destructiveTool,
    ),
    _clearChat,
  ),
  ToolEntry(
    McpTool(
      name: 'restore_cleared_chat',
      description:
          'Undo clear_chat: show the old messages again. Mails already moved '
          'to the trash stay there.',
      inputSchema: schema(
        {
          'room_id': roomIdArg,
          'restore_point': intArg('From clear_chat; leave out if it was null.'),
        },
        ['room_id'],
      ),
      annotations: privateTool,
    ),
    _restoreChat,
  ),
  ToolEntry(
    McpTool(
      name: 'delete_chat',
      description:
          'Delete a chat from the app, or leave a group or space. Matrix '
          'groups and spaces: the user leaves, others see that. WhatsApp and '
          'Signal groups: the user also leaves the group in that network. '
          'Other bridged chats stay in the network\'s own app and come back '
          'with the next message, without the old history. E-mail chats: ALL '
          'mails of the chat, also the sent ones, move to the mailbox\'s '
          'trash. Cannot be undone; '
          'rejoining a private group needs a new invitation. Always get the '
          'user\'s confirmation first, naming the chat.',
      inputSchema: schema({'room_id': roomIdArg}, ['room_id']),
      annotations: destructiveTool,
    ),
    _deleteChat,
  ),
  ToolEntry(
    McpTool(
      name: 'block_user',
      description:
          'Block or unblock a user: their messages and invitations are '
          'hidden everywhere. Blocking ALSO leaves the direct chats with '
          'them and reloads all chats in the app. It works in Matrix only: '
          'a contact in WhatsApp, Signal and so on is not blocked there. '
          'Always get the user\'s confirmation first. Blocked users are in '
          'get_profile.',
      inputSchema: schema(
        {
          'user_id': stringArg('@name:server.'),
          'blocked': boolArg('true blocks, false unblocks.'),
        },
        ['user_id', 'blocked'],
      ),
      annotations: destructiveTool,
    ),
    _blockUser,
  ),
  ToolEntry(
    McpTool(
      name: 'report',
      description:
          'Report a message, a user or a whole room to the administrator of '
          'the Matrix server. Pass room_id with event_id for a message, only '
          'room_id for the room, or user_id. Always confirm with the user '
          'first.',
      inputSchema: schema(
        {
          'reason': stringArg('Why.'),
          'room_id': roomIdArg,
          'event_id': eventIdArg,
          'user_id': stringArg('@name:server.'),
        },
        ['reason'],
      ),
      annotations: visibleTool,
    ),
    _report,
  ),
];

/// Räume, die die App selbst anlegt und nicht zeigt.
bool _visible(Room room) => !isStickerRoom(room);

String _shorten(String text, int maxLength) {
  final oneLine = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (oneLine.length <= maxLength) return oneLine;
  return '${oneLine.substring(0, maxLength - 1)}…';
}

String _notifications(Room room) => switch (room.effectivePushRuleState) {
  PushRuleState.notify => 'all',
  PushRuleState.mentionsOnly => 'mentions',
  PushRuleState.dontNotify => 'none',
};

Map<String, Object?> _stateJson(Room room) => {
  if (isArchived(room)) 'archived': true,
  if (room.isFavourite) 'favourite': true,
  if (room.isLowPriority) 'low_priority': true,
  if (_notifications(room) != 'all') 'notifications': _notifications(room),
  if (_tags(room) case final tags when tags.isNotEmpty) 'tags': tags,
};

List<String> _tags(Room room) => [
  for (final tag in room.tags.keys)
    if (tag.startsWith('u.') && tag != kArchiveTag) tag.substring(2),
];

String? _inviter(Room room) =>
    room.getState(EventTypes.RoomMember, room.client.userID!)?.senderId;

Future<McpToolResult> _listChats(ToolContext context, ToolArgs args) async {
  final client = context.client;
  final limit = (args.optionalInt('limit') ?? 30).clamp(1, 200);
  final query = args.optionalString('query')?.trim().toLowerCase() ?? '';
  final kind = args.choice('kind', {for (final k in _kinds) k: k}) ?? 'chats';
  final network = args.choice('network', networkArgValues);
  final unreadOnly = args.flag('unread_only');
  bool fits(Room room) {
    if (!_visible(room)) return false;
    final joined = room.membership == Membership.join;
    final invited = room.membership == Membership.invite;
    return switch (kind) {
      'invites' => invited,
      'spaces' => joined && room.isSpace,
      'groups' => joined && !room.isSpace && directChatPartner(room) == null,
      'archived' => joined && !room.isSpace && isArchived(room),
      'all' => joined || invited,
      _ => joined && !room.isSpace,
    };
  }

  final rooms = client.rooms
      .where(fits)
      .sorted(
        (a, b) =>
            b.latestEventReceivedTime.compareTo(a.latestEventReceivedTime),
      );
  final chats = <Map<String, Object?>>[];
  for (final room in rooms) {
    final name = roomName(context, room);
    final partner = directChatPartner(room);
    if (query.isNotEmpty &&
        !name.toLowerCase().contains(query) &&
        !(partner?.toLowerCase().contains(query) ?? false)) {
      continue;
    }
    if (unreadOnly && !room.isUnread) continue;
    final itsNetwork = networkOfRoom(room);
    if (network != null && itsNetwork != network) continue;
    // Messenger: „Chat geöffnet“ ist keine Nachricht.
    final last = StaleLastEvents.isHiddenPreview(room.lastEvent)
        ? null
        : room.lastEvent;
    final invited = room.membership == Membership.invite;
    chats.add({
      'room_id': room.id,
      'name': name,
      'network': itsNetwork.label,
      if (room.isSpace) 'is_space': true,
      'is_direct': partner != null,
      if (invited) ...{'membership': 'invite', 'invited_by': ?_inviter(room)},
      'unread': room.notificationCount,
      if (room.markedUnread) 'marked_unread': true,
      ..._stateJson(room),
      if (last != null && !invited)
        'last_message': {
          'sender': last.senderFromMemoryOrFallback.calcDisplayname(
            i18n: context.i18n,
          ),
          'own': last.senderId == client.userID,
          'time': isoLocal(last.originServerTs),
          'preview': _shorten(messageText(last, context.i18n), 200),
        },
    });
    if (chats.length >= limit) break;
  }
  final invites = client.rooms
      .where((r) => r.membership == Membership.invite && _visible(r))
      .length;
  return McpToolResult.json({
    'chats': chats,
    if (invites > 0) 'pending_invites': invites,
  });
}

Future<McpToolResult> _getChat(ToolContext context, ToolArgs args) async {
  final room = roomOf(context, args);
  final client = context.client;
  final joined = room.membership == Membership.join;
  if (joined) await room.postLoad();
  final limit = (args.optionalInt('member_limit') ?? 200).clamp(1, 1000);
  final members = !joined
      ? const <User>[]
      : (await room.requestParticipants(
          const [
            Membership.join,
            Membership.invite,
            Membership.knock,
            Membership.ban,
            // Die lokale Liste gilt als vollständig, auch wenn Gesperrte und
            // Anklopfende fehlen: immer den Server fragen.
          ],
          true,
          null,
          true,
        )).sorted((a, b) {
          final byLevel = b.powerLevel.level.compareTo(a.powerLevel.level);
          return byLevel != 0 ? byLevel : a.id.compareTo(b.id);
        });
  final network = joined ? await resolveNetwork(room) : networkOfRoom(room);
  final levels = room.getState(EventTypes.RoomPowerLevels)?.content;
  final timer = disappearingTimerOf(room);
  final cap = disappearingCapabilityOf(room);
  final aliases = room
      .getState(EventTypes.RoomCanonicalAlias)
      ?.content
      .tryGetList<String>('alt_aliases');
  return McpToolResult.json({
    'room_id': room.id,
    'name': roomName(context, room),
    if (room.topic.isNotEmpty) 'topic': room.topic,
    'network': network.label,
    'membership': room.membership.name,
    if (room.membership == Membership.invite) 'invited_by': ?_inviter(room),
    'is_direct': room.isDirectChat,
    if (room.isSpace) 'is_space': true,
    'encrypted': room.encrypted,
    'has_picture': room.avatar != null,
    ..._stateJson(room),
    'notifications': _notifications(room),
    'members_total': room.summary.mJoinedMemberCount ?? members.length,
    'members': [
      for (final m in members.take(limit))
        {
          'user_id': m.id,
          'name': m.calcDisplayname(i18n: context.i18n),
          'role': m.powerLevel.role.name,
          'level': m.powerLevel.level,
          if (m.membership != Membership.join) 'membership': m.membership.name,
          if (m.id == client.userID) 'is_user': true,
          if (isBridgeBot(m.id)) 'is_bridge_bot': true,
        },
    ],
    if (members.length > limit) 'members_truncated': true,
    if (joined)
      'can': [
        if (room.canSendDefaultMessages) 'send_messages',
        if (room.canInvite) 'invite',
        if (room.canKick) 'kick',
        if (room.canBan) 'ban',
        if (room.canRedact) 'delete_others_messages',
        if (room.canChangePowerLevel) 'change_roles_and_permissions',
        for (final (type, name) in const [
          (EventTypes.RoomName, 'change_name'),
          (EventTypes.RoomTopic, 'change_topic'),
          (EventTypes.RoomAvatar, 'change_picture'),
          (EventTypes.RoomJoinRules, 'change_join_rule'),
          (EventTypes.RoomPinnedEvents, 'pin_messages'),
        ])
          if (room.canChangeStateEvent(type)) name,
      ],
    'permissions': ?levels == null ? null : ({...levels}..remove('users')),
    if (room.pinnedEventIds.isNotEmpty) 'pinned_event_ids': room.pinnedEventIds,
    if (cap != null) ...{
      'disappearing_hours': (timer?.inMinutes ?? 0) / 60,
      'disappearing_hours_allowed':
          cap.timers?.map((t) => t.inHours).toList() ?? 'any',
    },
    'join_rule': ?room.joinRules?.text,
    'history_visibility': ?room.historyVisibility?.text,
    if (room.canonicalAlias.isNotEmpty) 'address': room.canonicalAlias,
    if (aliases != null && aliases.isNotEmpty) 'other_addresses': aliases,
    if (_spacesOf(room) case final spaces when spaces.isNotEmpty)
      'in_spaces': [
        for (final s in spaces) {'room_id': s.id, 'name': roomName(context, s)},
      ],
    if (room.isSpace)
      'chats': [
        for (final child in room.spaceChildren)
          if (child.roomId case final id?)
            {
              'room_id': id,
              'name': ?switch (client.getRoomById(RoomId(id))) {
                final r? => roomName(context, r),
                null => null,
              },
            },
      ],
  });
}

List<Room> _spacesOf(Room room) => [
  for (final space in room.client.rooms)
    if (space.isSpace && space.spaceChildren.any((c) => c.roomId == room.id))
      space,
];

Future<McpToolResult> _searchDirectory(
  ToolContext context,
  ToolArgs args,
) async {
  final query = args.string('query').trim();
  final client = context.client;
  if (args.optionalString('kind') == 'rooms') {
    final result = await readable(
      context,
      () => client.queryPublicRooms(
        server: args.optionalString('server'),
        filter: PublicRoomQueryFilter(genericSearchTerm: query),
        limit: 20,
      ),
    );
    return McpToolResult.json({
      'rooms': [
        for (final r in result.chunk)
          {
            'room_id': r.roomId,
            'name': ?r.name,
            'address': ?r.canonicalAlias,
            'topic': ?(r.topic == null ? null : _shorten(r.topic!, 300)),
            'members': r.numJoinedMembers,
            'join_rule': ?r.joinRule,
            if (r.roomType == RoomCreationTypes.mSpace) 'is_space': true,
          },
      ],
    });
  }
  final result = await readable(
    context,
    () => client.searchUserDirectory(query, limit: 30),
  );
  return McpToolResult.json({
    'users': [
      for (final u in result.results)
        if (!isBridgeBot(u.userId))
          {
            'user_id': u.userId,
            'name': ?u.displayName,
            'network': ChatNetwork.ofUserId(u.userId).label,
          },
    ],
  });
}

Future<McpToolResult> _startChat(ToolContext context, ToolArgs args) async {
  final network =
      args.choice('network', networkArgValues) ??
      (throw const McpToolException('Missing required argument "network".'));
  final to = args.string('to').trim();
  // Alles außer Nummern geht wörtlich in einen Befehl an den Bot.
  if (to.contains(RegExp(r'[\r\n]'))) {
    throw const McpToolException('"to" must be a single line.');
  }
  final roomId = await readable(
    context,
    () => _open(context, network, to, args.optionalString('account')),
  );
  final room = context.client.getRoomById(RoomId(roomId));
  return McpToolResult.json({
    'room_id': roomId,
    'network': network.label,
    'name': ?(room == null ? null : roomName(context, room)),
  });
}

Future<String> _open(
  ToolContext context,
  ChatNetwork network,
  String to,
  String? account,
) async {
  final client = context.client;
  if (network == ChatNetwork.email && !to.startsWith('@')) {
    if (!isEmailAddress(to)) {
      throw McpToolException('"$to" is not an e-mail address.');
    }
    return startEmailChat(client, await _mailbox(client, account), to);
  }
  if (to.startsWith('@') && to.contains(':')) {
    final id = userIdOf(to);
    if (id == client.userID) {
      throw const McpToolException('That is the user\'s own account.');
    }
    if (ChatNetwork.ofUserId(id) != network) {
      throw McpToolException(
        '$id belongs to ${ChatNetwork.ofUserId(id).label}, not '
        '${network.label}.',
      );
    }
    final digits = RegExp(r'^@whatsapp_(\d+):').firstMatch(id)?.group(1);
    if (digits != null && client.getDirectChatFromUserId(id) == null) {
      return startNetworkChat(client, network, digits);
    }
    return client.startDirectChat(id);
  }
  if (network == ChatNetwork.matrix) {
    throw const McpToolException('Matrix needs a user ID (@name:server).');
  }
  final isPhone = RegExp(r'^[+0][\d\s\-()/.]{5,}$').hasMatch(to);
  if (isPhone && network != ChatNetwork.steam) {
    return startNetworkChat(client, network, normalizePhone(to)!);
  }
  if (network == ChatNetwork.whatsapp || network == ChatNetwork.signal) {
    throw const McpToolException(
      'Pass the phone number in international format, e.g. +49170….',
    );
  }
  if (to.contains(RegExp(r'\s'))) {
    throw McpToolException('"$to" is not a user name or ID.');
  }
  return startBridgeChat(client, network, to);
}

Future<String> _mailbox(Client client, String? account) async {
  final logins = await emailLogins(client);
  if (logins.isEmpty) {
    throw const McpToolException('No mailbox is connected.');
  }
  final boxes = logins.map((l) => l.substring('email:'.length)).join(', ');
  if (account != null) {
    final wanted = account.trim().toLowerCase();
    return logins.firstWhereOrNull(
          (l) =>
              {l.toLowerCase(), l.toLowerCase().substring(6)}.contains(wanted),
        ) ??
        (throw McpToolException('Unknown mailbox. Available: $boxes.'));
  }
  return preferredEmailLogin(logins, client.userID!) ??
      (throw McpToolException('Pass account, one of: $boxes.'));
}

Future<McpToolResult> _respondToInvite(
  ToolContext context,
  ToolArgs args,
) async {
  final room = roomOf(context, args);
  final accept = args.boolean('accept');
  if (room.membership != Membership.invite) {
    throw const McpToolException('There is no open invitation for this room.');
  }
  await readable(context, () => accept ? room.join() : room.leave());
  return McpToolResult.json({'room_id': room.id, 'joined': accept});
}

Future<McpToolResult> _joinRoom(ToolContext context, ToolArgs args) async {
  final target = args.string('room').trim();
  if (!target.startsWith('#') && !target.startsWith('!')) {
    throw const McpToolException('room must start with # or !.');
  }
  final via = args.strings('via');
  final knock = args.flag('knock');
  final client = context.client;
  final roomId = await readable(
    context,
    () => knock
        ? client.knockRoom(
            target,
            via: via.isEmpty ? null : via,
            reason: args.optionalString('reason'),
          )
        : client.joinRoom(target, via: via.isEmpty ? null : via),
  );
  if (!knock) {
    await waitUntil(client, () => client.getRoomById(roomId) != null);
  }
  return McpToolResult.json({'room_id': roomId, 'joined': !knock});
}

Future<McpToolResult> _setChatState(ToolContext context, ToolArgs args) async {
  final room = await joinedRoomOf(context, args);
  Room? space(String key) {
    final id = args.optionalString(key);
    if (id == null) return null;
    final space = roomById(context, id);
    if (!space.isSpace) throw McpToolException('$id is not a space.');
    return space;
  }

  final into = space('add_to_space');
  final outOf = space('remove_from_space');
  final notifications = args.choice('notifications', {
    'all': PushRuleState.notify,
    'mentions': PushRuleState.mentionsOnly,
    'none': PushRuleState.dontNotify,
  });
  String? tag(String key) {
    final name = args.optionalString(key)?.trim();
    if (name == null || name.isEmpty) return null;
    return 'u.$name';
  }

  final newTag = tag('add_tag');
  final oldTag = tag('remove_tag');
  final steps = <String, Future<void> Function()>{
    if (args.optionalBool('read') case final read?)
      'read': () => read ? markRoomRead(room) : room.markUnread(true),
    if (args.optionalBool('archived') case final archive?)
      'archived': () => setArchived([room], archive: archive),
    if (notifications != null)
      'notifications': () => room.setEffectivePushRuleState(notifications),
    if (args.optionalBool('favourite') case final v?)
      'favourite': () => room.setFavourite(v),
    if (args.optionalBool('low_priority') case final v?)
      'low_priority': () => room.setLowPriority(v),
    if (newTag != null) 'add_tag': () => room.addTag(newTag),
    if (oldTag != null) 'remove_tag': () => room.removeTag(oldTag),
    if (into != null) 'add_to_space': () => addToSpace(into, room.id),
    if (outOf != null)
      'remove_from_space': () async {
        await outOf.postLoad();
        requireState(outOf, EventTypes.SpaceChild, 'the chats of this space');
        await outOf.removeSpaceChild(room.id);
      },
  };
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

Future<McpToolResult> _clearChat(ToolContext context, ToolArgs args) async {
  final room = await joinedRoomOf(context, args);
  if (room.isSpace) throw const McpToolException('This is a space.');
  final previous = await readable(context, () => clearChatHistory([room]));
  PersonChats.existing(context.client)?.rebuild();
  final mails = mailClearPoints([room]);
  final trashed =
      mails.isEmpty ||
      await trashClearedMails(
        mails,
        provisioning: (client) => provisioningOf(client, mailNetworkSpec),
        // In der App ist hier der Hinweis mit „Rückgängig“ vorbei.
        toastClosed: Future.value(SnackBarClosedReason.timeout),
      );
  return McpToolResult.json({
    'room_id': room.id,
    'cleared': true,
    'restore_point': previous[room],
    if (mails.isNotEmpty) 'mails_moved_to_trash': trashed,
  });
}

Future<McpToolResult> _restoreChat(ToolContext context, ToolArgs args) async {
  final room = roomOf(context, args);
  final point = args.optionalInt('restore_point');
  await readable(context, () => restoreClearedChats({room: point}));
  PersonChats.existing(context.client)?.rebuild();
  return McpToolResult.json({'room_id': room.id, 'restored': true});
}

Future<McpToolResult> _deleteChat(ToolContext context, ToolArgs args) async {
  final room = roomOf(context, args);
  if (room.membership == Membership.invite) {
    throw const McpToolException(
      'This is an open invitation: use respond_to_invite.',
    );
  }
  final joined = await joinedRoomOf(context, args);
  final network = await resolveNetwork(joined);
  final name = roomName(context, room);
  // Reine Matrix-Gruppen und Spaces verlässt man nur, wie in der App.
  final leaveOnly =
      room.isSpace ||
      (network == ChatNetwork.matrix && isPlainMatrixGroup(room));
  final leftInNetwork =
      !leaveOnly && !room.isDirectChat && groupLeaveNetworks.contains(network);
  await readable(context, () => leaveOnly ? room.leave() : removeChats([room]));
  return McpToolResult.json({
    'room_id': room.id,
    'name': name,
    'network': network.label,
    leaveOnly ? 'left' : 'deleted': true,
    if (leftInNetwork) 'also_left_in_network': true,
  });
}

Future<McpToolResult> _blockUser(ToolContext context, ToolArgs args) async {
  final id = userIdOf(args.string('user_id'));
  final blocked = args.boolean('blocked');
  final client = context.client;
  if (id == client.userID) {
    throw const McpToolException('The user cannot block themselves.');
  }
  if (client.ignoredUsers.contains(id) != blocked) {
    await readable(
      context,
      () => blocked ? client.ignoreUser(id) : client.unignoreUser(id),
    );
  }
  return McpToolResult.json({'user_id': id, 'blocked': blocked});
}

Future<McpToolResult> _report(ToolContext context, ToolArgs args) async {
  final reason = args.string('reason').trim();
  final client = context.client;
  if (args.optionalString('user_id') case final user?) {
    final id = userIdOf(user);
    await readable(context, () => client.reportUser(id, reason));
    return McpToolResult.json({'reported': id});
  }
  final room = roomOf(context, args);
  final eventId = args.optionalString('event_id');
  await readable(
    context,
    () => eventId == null
        ? client.reportRoom(room.id, reason)
        : client.reportEvent(room.id, EventId(eventId), reason: reason),
  );
  return McpToolResult.json({'reported': eventId ?? room.id});
}

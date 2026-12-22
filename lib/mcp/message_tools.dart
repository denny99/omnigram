import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/networks/mail_batch.dart';
import 'package:fluffychat/networks/room_display_name.dart';
import 'package:fluffychat/person_chat/delete_on_read_watcher.dart';
import 'package:fluffychat/person_chat/message_actions.dart';
import 'package:fluffychat/person_chat/message_context_menu.dart';
import 'package:fluffychat/person_chat/scheduled_messages.dart';
import 'package:fluffychat/person_chat/scheduled_messages_bar.dart';
import 'package:fluffychat/person_chat/send_elsewhere.dart';
import 'package:matrix/matrix.dart';

import 'mcp_protocol.dart';
import 'message_text.dart';
import 'tool_support.dart';

// Nachrichten senden, ändern, löschen, planen: was Eingabefeld und
// Nachrichten-Menü können.

const _confirm =
    'The recipients see it immediately: ALWAYS show the user exactly what '
    'goes to which chat and get their confirmation first.';

final messageTools = <ToolEntry>[
  ToolEntry(
    McpTool(
      name: 'send_message',
      description:
          'Send a text message to a chat the user has joined, as the user, '
          'encrypted like any message from the app. $_confirm Text goes out '
          'as-is unless markdown is true. For a new contact call start_chat '
          'first. In a new e-mail chat the first line is the subject. '
          'Returns the event_id; that means the Matrix server has it, a '
          'bridge can still fail to deliver it.',
      inputSchema: schema(
        {
          'room_id': roomIdArg,
          'text': stringArg('Message text.'),
          'reply_to_event_id': stringArg(
            'event_id (from read_messages) to reply to.',
          ),
          'thread_root_event_id': stringArg(
            'event_id of the message whose thread this belongs to.',
          ),
          'markdown': boolArg('Format the text as Markdown (default false).'),
          'delete_after_read': boolArg(
            'Delete the message for everyone once it was read. Not for '
            'e-mail.',
          ),
        },
        ['room_id', 'text'],
      ),
      annotations: visibleTool,
    ),
    _send,
  ),
  ToolEntry(
    McpTool(
      name: 'send_files',
      description:
          'Send one or more files or images from the user\'s computer, '
          'optionally with a caption. In an e-mail chat they become one mail '
          'with attachments. $_confirm Returns the event_ids.',
      inputSchema: schema(
        {
          'room_id': roomIdArg,
          'paths': listArg(filePathHint),
          'caption': stringArg('Text for the last file.'),
          'reply_to_event_id': stringArg('event_id to reply to.'),
          'original_size': boolArg(
            'Images: send in full size instead of at most 1600 pixels.',
          ),
        },
        ['room_id', 'paths'],
      ),
      annotations: visibleTool,
    ),
    _sendFiles,
  ),
  ToolEntry(
    McpTool(
      name: 'edit_message',
      description:
          'Replace the text of a message the user sent. Networks may refuse '
          'edits of older messages; e-mails cannot be changed. $_confirm',
      inputSchema: schema(
        {
          'room_id': roomIdArg,
          'event_id': eventIdArg,
          'text': stringArg('The new full text.'),
          'markdown': boolArg('Format the text as Markdown (default false).'),
        },
        ['room_id', 'event_id', 'text'],
      ),
      annotations: visibleTool,
    ),
    _edit,
  ),
  ToolEntry(
    McpTool(
      name: 'delete_messages',
      description:
          'Delete messages for EVERYONE in the chat (unsend), also in the '
          'bridged network where it allows that. The user\'s own messages, or '
          'others\' with the right role. Cannot be undone: always get the '
          'user\'s confirmation first, quoting the messages.',
      inputSchema: schema(
        {
          'room_id': roomIdArg,
          'event_ids': listArg('event_ids from read_messages.'),
          'reason': stringArg('Reason, visible to the others.'),
        },
        ['room_id', 'event_ids'],
      ),
      annotations: destructiveTool,
    ),
    _delete,
  ),
  ToolEntry(
    McpTool(
      name: 'react',
      description:
          'React to a message with an emoji, or take the user\'s reaction '
          'back (remove). $_confirm',
      inputSchema: schema(
        {
          'room_id': roomIdArg,
          'event_id': eventIdArg,
          'emoji': stringArg('One emoji.'),
          'remove': boolArg('Take this reaction back.'),
        },
        ['room_id', 'event_id', 'emoji'],
      ),
      annotations: visibleTool,
    ),
    _react,
  ),
  ToolEntry(
    McpTool(
      name: 'pin_message',
      description:
          'Pin a message at the top of a chat for everyone, or unpin it. '
          '$_confirm',
      inputSchema: schema(
        {
          'room_id': roomIdArg,
          'event_id': eventIdArg,
          'pinned': boolArg('true pins (default), false unpins.'),
        },
        ['room_id', 'event_id'],
      ),
      annotations: visibleTool,
    ),
    _pin,
  ),
  ToolEntry(
    McpTool(
      name: 'forward_message',
      description:
          'Forward a message, including images and files, to other chats, '
          'also across networks. $_confirm',
      inputSchema: schema(
        {
          'room_id': roomIdArg,
          'event_id': eventIdArg,
          'to_room_ids': listArg('Target chats.'),
        },
        ['room_id', 'event_id', 'to_room_ids'],
      ),
      annotations: visibleTool,
    ),
    _forward,
  ),
  ToolEntry(
    McpTool(
      name: 'send_location',
      description: 'Send a place on the map to a chat. $_confirm',
      inputSchema: schema(
        {
          'room_id': roomIdArg,
          'latitude': {'type': 'number', 'minimum': -90, 'maximum': 90},
          'longitude': {'type': 'number', 'minimum': -180, 'maximum': 180},
          'label': stringArg('Name of the place.'),
        },
        ['room_id', 'latitude', 'longitude'],
      ),
      annotations: visibleTool,
    ),
    _location,
  ),
  ToolEntry(
    McpTool(
      name: 'create_poll',
      description: 'Start a poll in a chat. $_confirm',
      inputSchema: schema(
        {
          'room_id': roomIdArg,
          'question': stringArg('The question.'),
          'answers': listArg('2 to 10 different answers.'),
          'multiple': boolArg('Allow several answers per person.'),
          'hide_votes': boolArg('Show the votes only when the poll ends.'),
        },
        ['room_id', 'question', 'answers'],
      ),
      annotations: visibleTool,
    ),
    _createPoll,
  ),
  ToolEntry(
    McpTool(
      name: 'vote_poll',
      description:
          'Vote in a poll for the user (replaces an earlier vote). The '
          'answer ids are in read_messages. $_confirm',
      inputSchema: schema(
        {
          'room_id': roomIdArg,
          'event_id': eventIdArg,
          'answer_ids': listArg(
            'Chosen answer ids; empty takes the vote back.',
          ),
        },
        ['room_id', 'event_id', 'answer_ids'],
      ),
      annotations: visibleTool,
    ),
    _votePoll,
  ),
  ToolEntry(
    McpTool(
      name: 'end_poll',
      description: 'End a poll for everyone; it cannot be reopened. $_confirm',
      inputSchema: schema(
        {'room_id': roomIdArg, 'event_id': eventIdArg},
        ['room_id', 'event_id'],
      ),
      annotations: destructiveTool,
    ),
    _endPoll,
  ),
  ToolEntry(
    McpTool(
      name: 'list_stickers',
      description:
          'List the user\'s sticker packs, or with pack the stickers in one '
          'pack (key and description), for send_sticker.',
      inputSchema: schema(
        {'room_id': roomIdArg, 'pack': stringArg('Pack id.')},
        ['room_id'],
      ),
      annotations: readOnlyTool,
    ),
    _listStickers,
  ),
  ToolEntry(
    McpTool(
      name: 'send_sticker',
      description: 'Send a sticker from list_stickers. $_confirm',
      inputSchema: schema(
        {
          'room_id': roomIdArg,
          'pack': stringArg('Pack id.'),
          'sticker': stringArg('Key of the sticker.'),
        },
        ['room_id', 'pack', 'sticker'],
      ),
      annotations: visibleTool,
    ),
    _sendSticker,
  ),
  ToolEntry(
    McpTool(
      name: 'schedule_message',
      description:
          'Send a text message later. The server sends it at that time, even '
          'if the app is closed. Always show the user text, chat and time and '
          'get their confirmation first. Returns the id for '
          'change_scheduled_message.',
      inputSchema: schema(
        {
          'room_id': roomIdArg,
          'text': stringArg('Message text.'),
          'send_at': stringArg(
            'ISO 8601 time, e.g. 2026-12-24T18:00; local time without a zone.',
          ),
          'reply_to_event_id': stringArg('event_id to reply to.'),
        },
        ['room_id', 'text', 'send_at'],
      ),
      annotations: visibleTool,
    ),
    _schedule,
  ),
  ToolEntry(
    McpTool(
      name: 'list_scheduled_messages',
      description: 'Messages waiting to be sent, earliest first.',
      inputSchema: schema({'room_id': stringArg('Only this chat.')}),
      annotations: readOnlyTool,
    ),
    _listScheduled,
  ),
  ToolEntry(
    McpTool(
      name: 'change_scheduled_message',
      description:
          'Cancel a scheduled message or send it now. Confirm with the user '
          'first. To change the text, cancel and schedule it again.',
      inputSchema: schema(
        {
          'id': stringArg('From list_scheduled_messages.'),
          'action': stringArg(
            'cancel or send_now.',
            values: ['cancel', 'send_now'],
          ),
        },
        ['id', 'action'],
      ),
      annotations: visibleTool,
    ),
    _changeScheduled,
  ),
];

McpToolResult _sent(Room room, String? eventId) => McpToolResult.json({
  'sent': true,
  'room_id': room.id,
  'event_id': sentId(eventId),
});

Future<Room> _writable(
  ToolContext context,
  ToolArgs args, [
  String key = 'room_id',
]) async {
  final room = await joinedRoomOf(context, args, key);
  if (room.isSpace) {
    throw const McpToolException('This is a space, not a chat.');
  }
  requireCanWrite(room);
  return room;
}

Future<Event?> _optionalEvent(Room room, ToolArgs args, String key) async {
  final id = args.optionalString(key);
  return id == null || id.isEmpty ? null : eventOf(room, id);
}

/// Führt [action] mit der Zeitleiste aus, samt den Bezügen [relTypes] auf
/// [event] vom Server (Reaktionen, Bearbeitungen, Stimmen).
Future<T> _withRelations<T>(
  Event event,
  List<String> relTypes,
  Future<T> Function(Timeline timeline) action,
) async {
  final timeline = await event.room.getTimeline();
  try {
    for (final type in relTypes) {
      await timeline.fetchAggregatedEvents(EventId(event.eventId), type);
    }
    return await action(timeline);
  } finally {
    timeline.cancelSubscriptions();
  }
}

Future<McpToolResult> _send(ToolContext context, ToolArgs args) async {
  final room = await _writable(context, args);
  final text = args.string('text');
  final replyTo = await _optionalEvent(room, args, 'reply_to_event_id');
  final root = (await _optionalEvent(
    room,
    args,
    'thread_root_event_id',
  ))?.eventId;
  final markdown = args.flag('markdown');
  if (args.flag('delete_after_read')) {
    if (isEmailConversation(room)) {
      throw const McpToolException('An e-mail cannot delete itself.');
    }
    return _sent(
      room,
      await readable(
        context,
        () => sendDeleteOnReadText(
          room,
          text,
          inReplyTo: replyTo,
          threadRootEventId: root,
          threadLastEventId: root,
        ),
      ),
    );
  }
  return _sent(
    room,
    await readable(
      context,
      () => room.sendTextEvent(
        text,
        inReplyTo: replyTo,
        threadRootEventId: root == null ? null : EventId(root),
        threadLastEventId: root == null ? null : EventId(root),
        parseMarkdown: markdown,
        parseCommands: false,
      ),
    ),
  );
}

Future<McpToolResult> _sendFiles(ToolContext context, ToolArgs args) async {
  final room = await _writable(context, args);
  final paths = args.requiredStrings('paths');
  final caption = args.optionalString('caption')?.trim() ?? '';
  final replyTo = await _optionalEvent(room, args, 'reply_to_event_id');
  // Erst alle lesen: Fehlt die dritte Datei, soll keine schon fort sein.
  final files = [for (final path in paths) await readUploadFile(path)];
  int? maxSize;
  try {
    maxSize = (await context.client.getConfig()).mUploadSize;
  } catch (_) {
    // Grenze unbekannt: dann lehnt der Server selbst ab.
  }
  for (final file in files) {
    if (maxSize != null && file.bytes.length > maxSize) {
      throw McpToolException(
        '${file.name} is too large; the server takes at most '
        '${maxSize ~/ (1024 * 1024)} MB.',
      );
    }
  }
  final batchId = isEmailConversation(room)
      ? context.client.generateUniqueTransactionId()
      : null;
  final sent = <String>[];
  for (final (i, file) in files.indexed) {
    Future<String?> send() => room.sendFileEvent(
      file,
      inReplyTo: i == 0 ? replyTo : null,
      shrinkImageMaxDimension: args.flag('original_size') ? null : 1600,
      extraContent: {
        if (i == files.length - 1 && caption.isNotEmpty) 'body': caption,
        if (batchId != null)
          mailBatchContentKey: ?mailBatchPart(
            id: batchId,
            index: i,
            count: files.length,
          ),
      },
    );
    try {
      String? id;
      try {
        id = await send();
      } on MatrixException catch (e) {
        final wait = e.retryAfterMs;
        if (e.error != MatrixError.M_LIMIT_EXCEEDED || wait == null) rethrow;
        await Future.delayed(Duration(milliseconds: wait + 1000));
        id = await send();
      }
      sent.add(sentId(id));
    } catch (e) {
      throw McpToolException(
        '${file.name}: ${errorText(context, e)}. '
        '${sent.isEmpty ? 'Nothing was sent.' : 'Already sent, do not repeat: '
                  '${paths.take(sent.length).join(', ')}.'}',
      );
    }
  }
  return McpToolResult.json({
    'sent': true,
    'room_id': room.id,
    'event_ids': sent,
  });
}

Future<McpToolResult> _edit(ToolContext context, ToolArgs args) async {
  final room = await _writable(context, args);
  final event = await eventOf(room, args.string('event_id'));
  if (!canEditMessage(event, context.client.userID)) {
    throw const McpToolException(
      'Only the user\'s own text messages can be edited.',
    );
  }
  if (isEmailConversation(room)) {
    throw const McpToolException('A sent e-mail cannot be changed.');
  }
  final text = args.string('text');
  return _sent(
    room,
    await readable(
      context,
      () => room.sendTextEvent(
        text,
        editEventId: EventId(event.eventId),
        parseMarkdown: args.flag('markdown'),
        parseCommands: false,
      ),
    ),
  );
}

Future<McpToolResult> _delete(ToolContext context, ToolArgs args) async {
  final room = await joinedRoomOf(context, args);
  final events = [
    for (final id in args.requiredStrings('event_ids')) await eventOf(room, id),
  ];
  for (final event in events) {
    if (event.senderId != context.client.userID && !room.canRedact) {
      throw McpToolException(
        'The user is not allowed to delete ${event.eventId}.',
      );
    }
  }
  final reason = args.optionalString('reason');
  final deleted = <String>[];
  final failed = <String, String>{};
  for (final event in events) {
    try {
      if (!event.redacted) await event.redactEvent(reason: reason);
      deleted.add(event.eventId);
    } catch (e) {
      failed[event.eventId] = errorText(context, e);
    }
  }
  if (deleted.isEmpty) throw McpToolException(failed.values.join('; '));
  return McpToolResult.json({
    'room_id': room.id,
    'deleted': deleted,
    if (failed.isNotEmpty) 'failed': failed,
  });
}

Future<McpToolResult> _react(ToolContext context, ToolArgs args) async {
  final room = await _writable(context, args);
  final event = await eventOf(room, args.string('event_id'));
  final emoji = args.string('emoji').trim();
  final remove = args.flag('remove');
  if (event.redacted) {
    throw const McpToolException('This message was deleted.');
  }
  return readable(
    context,
    () => _withRelations(event, const [RelationshipTypes.reaction], (
      timeline,
    ) async {
      final existing = ownReactions(event, timeline)[emoji];
      if (remove) {
        if (existing == null) {
          throw McpToolException('The user has not reacted with $emoji.');
        }
        await existing.redactEvent();
      } else if (existing == null) {
        sentId(await room.sendReaction(EventId(event.eventId), emoji));
      }
      return McpToolResult.json({
        'room_id': room.id,
        'event_id': event.eventId,
        remove ? 'removed' : 'reacted': emoji,
      });
    }),
  );
}

Future<McpToolResult> _pin(ToolContext context, ToolArgs args) async {
  final room = await joinedRoomOf(context, args);
  requireState(room, EventTypes.RoomPinnedEvents, 'pinned messages');
  final pinned = args.optionalBool('pinned') ?? true;
  final id = EventId(args.string('event_id'));
  // Lösen geht auch, wenn es die Nachricht nicht mehr gibt.
  if (pinned) await eventOf(room, id);
  final ids = [...room.pinnedEventIds];
  if (ids.contains(id) != pinned) {
    pinned ? ids.add(id) : ids.remove(id);
    await readable(context, () => room.setPinnedEvents(ids));
    await waitUntil(
      context.client,
      () => room.pinnedEventIds.contains(id) == pinned,
    );
  }
  return McpToolResult.json({
    'room_id': room.id,
    'event_id': id,
    'pinned': pinned,
  });
}

Future<McpToolResult> _forward(ToolContext context, ToolArgs args) async {
  final room = await joinedRoomOf(context, args);
  final event = await eventOf(room, args.string('event_id'));
  if (event.redacted ||
      (event.type != EventTypes.Message && event.type != EventTypes.Sticker)) {
    throw const McpToolException('This message cannot be forwarded.');
  }
  final targets = <Room>[];
  for (final id in args.requiredStrings('to_room_ids')) {
    final target = await joinedRoomById(context, id);
    if (target.isSpace) throw McpToolException('$id is a space.');
    requireCanWrite(target);
    targets.add(target);
  }
  final content = await _withRelations(event, const [
    RelationshipTypes.edit,
  ], (timeline) async => contentToSendElsewhere(event, timeline));
  final sent = <String, String>{};
  final failed = <String, String>{};
  for (final target in targets) {
    try {
      sent[target.id] = sentId(
        await target.sendEvent(content.copy(), type: event.type),
      );
    } catch (e) {
      failed[target.id] = errorText(context, e);
    }
  }
  if (sent.isEmpty) throw McpToolException(failed.values.join('; '));
  return McpToolResult.json({
    'sent': sent,
    if (failed.isNotEmpty) 'failed': failed,
  });
}

Future<McpToolResult> _location(ToolContext context, ToolArgs args) async {
  final room = await _writable(context, args);
  final latitude = args.number('latitude');
  final longitude = args.number('longitude');
  if (latitude.abs() > 90 || longitude.abs() > 180) {
    throw const McpToolException('Coordinates out of range.');
  }
  final label = args.optionalString('label')?.trim() ?? '';
  final link =
      'https://www.openstreetmap.org/?mlat=$latitude&mlon=$longitude'
      '#map=16/$latitude/$longitude';
  final body = label.isEmpty ? link : '$label\n$link';
  return _sent(
    room,
    await readable(
      context,
      // m.pin: ein Ort, nicht der Standort des Nutzers (m.self).
      () => room.sendLocation(
        body,
        'geo:$latitude,$longitude',
        assetType: 'm.pin',
      ),
    ),
  );
}

Future<McpToolResult> _createPoll(ToolContext context, ToolArgs args) async {
  final room = await _writable(context, args);
  final answers = args.requiredStrings('answers');
  if (answers.length < 2 || answers.length > 10) {
    throw const McpToolException('A poll needs 2 to 10 different answers.');
  }
  return _sent(
    room,
    await readable(
      context,
      () => room.startPoll(
        question: args.string('question').trim(),
        answers: [
          for (final (i, text) in answers.indexed)
            PollAnswer(id: '${i + 1}', mText: text),
        ],
        kind: args.flag('hide_votes')
            ? PollKind.undisclosed
            : PollKind.disclosed,
        maxSelections: args.flag('multiple') ? answers.length : 1,
      ),
    ),
  );
}

Future<Event> _openPoll(ToolContext context, Room room, ToolArgs args) async {
  final event = await eventOf(room, args.string('event_id'));
  if (event.type != PollEventContent.startType || event.redacted) {
    throw const McpToolException('This message is not a poll.');
  }
  final ended = await _withRelations(event, const [
    RelationshipTypes.reference,
  ], (timeline) async => event.getPollHasBeenEnded(timeline));
  if (ended) throw const McpToolException('This poll has already ended.');
  return event;
}

Future<McpToolResult> _votePoll(ToolContext context, ToolArgs args) async {
  final room = await _writable(context, args);
  final event = await _openPoll(context, room, args);
  final ids = args.strings('answer_ids');
  final known = {
    for (final a in event.parsedPollEventContent.pollStartContent.answers) a.id,
  };
  if (!known.containsAll(ids)) {
    throw McpToolException('Unknown answer id. Known: ${known.join(', ')}.');
  }
  return _sent(room, await readable(context, () => event.answerPoll(ids)));
}

Future<McpToolResult> _endPoll(ToolContext context, ToolArgs args) async {
  final room = await _writable(context, args);
  final event = await _openPoll(context, room, args);
  return _sent(room, await readable(context, event.endPoll));
}

Future<McpToolResult> _listStickers(ToolContext context, ToolArgs args) async {
  final room = await joinedRoomOf(context, args);
  final packs = room.getImagePacks(ImagePackUsage.sticker);
  final wanted = args.optionalString('pack');
  if (wanted == null) {
    return McpToolResult.json({
      'packs': [
        for (final MapEntry(:key, :value) in packs.entries)
          {
            'pack': key,
            'name': value.pack.displayName ?? key,
            'stickers': value.images.length,
          },
      ],
    });
  }
  final pack =
      packs[wanted] ?? (throw McpToolException('Unknown pack "$wanted".'));
  return McpToolResult.json({
    'pack': wanted,
    'stickers': [
      for (final MapEntry(:key, :value) in pack.images.entries)
        {'sticker': key, 'description': ?value.body},
    ],
  });
}

Future<McpToolResult> _sendSticker(ToolContext context, ToolArgs args) async {
  final room = await _writable(context, args);
  final sticker = room
      .getImagePacks(ImagePackUsage.sticker)[args.string('pack')]
      ?.images[args.string('sticker')];
  if (sticker == null) {
    throw const McpToolException('Unknown sticker, see list_stickers.');
  }
  return _sent(
    room,
    await readable(
      context,
      () => room.sendEvent({
        'body': sticker.body ?? args.string('sticker'),
        'info': sticker.info ?? <String, Object?>{},
        'url': sticker.url.toString(),
      }, type: EventTypes.Sticker),
    ),
  );
}

ScheduledMessagesService _scheduler(ToolContext context) =>
    ScheduledMessagesService(context.client, AppSettings.store);

Future<McpToolResult> _schedule(ToolContext context, ToolArgs args) async {
  final room = await _writable(context, args);
  final text = args.string('text');
  final sendAt = DateTime.tryParse(args.string('send_at').trim())?.toLocal();
  if (sendAt == null) {
    throw const McpToolException('send_at must be an ISO 8601 time.');
  }
  final problem = validateScheduleTime(context.l10n, sendAt, DateTime.now());
  if (problem != null) throw McpToolException(problem);
  final replyTo = await _optionalEvent(room, args, 'reply_to_event_id');
  final id = await readable(
    context,
    () => _scheduler(context).schedule(
      room,
      buildScheduledTextContent(
        text,
        replyToEventId: replyTo?.eventId,
        replyToSenderId: replyTo?.senderId,
      ),
      l10n: context.l10n,
      text: text,
      sendAt: sendAt,
      replyToEventId: replyTo?.eventId,
    ),
  );
  return McpToolResult.json({
    'id': id,
    'room_id': room.id,
    'send_at': isoLocal(sendAt),
  });
}

Future<List<ScheduledMessage>> _scheduled(ToolContext context) => readable(
  context,
  () => _scheduler(
    context,
  ).load({for (final room in context.client.rooms) room.id}),
);

Future<McpToolResult> _listScheduled(ToolContext context, ToolArgs args) async {
  final only = args.optionalString('room_id');
  final messages = await _scheduled(context);
  return McpToolResult.json({
    'messages': [
      for (final m in messages)
        if (only == null || m.roomId == only)
          {
            'id': m.delayId,
            'room_id': m.roomId,
            'chat': ?switch (context.client.getRoomById(RoomId(m.roomId))) {
              final room? => roomName(context, room),
              null => null,
            },
            'send_at': isoLocal(m.sendAt),
            if (m.textKnown)
              'text': m.text
            else
              'note': 'Scheduled on another device; the text is unknown here.',
          },
    ],
  });
}

Future<McpToolResult> _changeScheduled(
  ToolContext context,
  ToolArgs args,
) async {
  final id = args.string('id');
  final action =
      args.choice('action', {
        'cancel': DelayedEventAction.cancel,
        'send_now': DelayedEventAction.send,
      }) ??
      (throw const McpToolException('Missing required argument "action".'));
  final messages = await _scheduled(context);
  if (!messages.any((m) => m.delayId == id)) {
    throw const McpToolException(
      'There is no such scheduled message; it may have been sent already.',
    );
  }
  await readable(context, () => _scheduler(context).act(id, action));
  return McpToolResult.json({'id': id, 'done': args.string('action')});
}

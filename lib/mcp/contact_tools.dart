import 'package:collection/collection.dart';
import 'package:fluffychat/contacts/contact_book.dart';
import 'package:fluffychat/contacts/contact_index.dart';
import 'package:fluffychat/contacts/person_actions.dart';
import 'package:fluffychat/networks/network_accounts.dart';
import 'package:fluffychat/networks/provisioning.dart';
import 'package:fluffychat/networks/room_display_name.dart';
import 'package:matrix/matrix.dart';

import 'mcp_protocol.dart';
import 'tool_support.dart';

// Kontakte, eigenes Profil und Mail-Einstellungen.

final _contactIdArg = stringArg(
  'contact_id or user_id from find_contact, or the room_id of a direct chat.',
);

final contactTools = <ToolEntry>[
  ToolEntry(
    McpTool(
      name: 'find_contact',
      description:
          'Search the user\'s contacts by name or phone number. Uses the '
          'macOS address book (if access was granted) merged with all chat '
          'partners across networks, so one person can have chats on several '
          'networks. Returns persons with contact_id, name, phone numbers, '
          'e-mails and their direct chats (room_id, network, room name, '
          'user_id). Use the room_id with read_messages or send_message, the '
          'user_id of the right network for groups. A person without a chat '
          'in a network: start_chat with a phone number or address.',
      inputSchema: schema(
        {
          'query': stringArg(
            'Name (or part of it) or at least 3 digits of a phone number.',
          ),
        },
        ['query'],
      ),
      annotations: readOnlyTool,
    ),
    _findContact,
  ),
  ToolEntry(
    McpTool(
      name: 'rename_contact',
      description:
          'Give a person or group the name the user sees in the app, on all '
          'their devices. Nobody else sees it and the address book stays as '
          'it is. To rename a group for everyone, use update_chat.',
      inputSchema: schema(
        {
          'contact': stringArg(
            'contact_id or user_id from find_contact, or the room_id of any '
            'chat or group.',
          ),
          'name': stringArg('The new name; empty brings the original back.'),
        },
        ['contact', 'name'],
      ),
      annotations: privateTool,
    ),
    _rename,
  ),
  ToolEntry(
    McpTool(
      name: 'merge_contacts',
      description:
          'Treat two contacts as one person, so their chats appear together. '
          'Only in the app; undo with split_contact. Confirm with the user '
          'that they are the same person.',
      inputSchema: schema(
        {'contact': _contactIdArg, 'other': _contactIdArg},
        ['contact', 'other'],
      ),
      annotations: privateTool,
    ),
    _merge,
  ),
  ToolEntry(
    McpTool(
      name: 'split_contact',
      description:
          'Take one chat partner (or the address book entry) out of a person '
          'they were wrongly merged with. Only in the app; undo with '
          'merge_contacts.',
      inputSchema: schema(
        {
          'contact': _contactIdArg,
          'part': stringArg(
            'user_id of the chat to take out, or "address_book".',
          ),
        },
        ['contact', 'part'],
      ),
      annotations: privateTool,
    ),
    _split,
  ),
  ToolEntry(
    McpTool(
      name: 'get_profile',
      description:
          'The user\'s own Matrix profile: user_id, display name, whether '
          'there is a picture, and the blocked users.',
      inputSchema: schema({}),
      annotations: readOnlyTool,
    ),
    _getProfile,
  ),
  ToolEntry(
    McpTool(
      name: 'update_profile',
      description:
          'Change the user\'s own Matrix display name, picture or status '
          'text. Everyone in their Matrix chats sees it; profiles in '
          'WhatsApp, Signal and so on stay as they are. Confirm with the user '
          'first.',
      inputSchema: schema({
        'display_name': stringArg('New name.'),
        'avatar_path': stringArg('New picture. $filePathHint'),
        'remove_avatar': boolArg('Remove the picture.'),
        'status': stringArg('Status text; empty removes it.'),
      }),
      annotations: visibleTool,
    ),
    _updateProfile,
  ),
  ToolEntry(
    McpTool(
      name: 'get_mail_settings',
      description:
          'Settings of the connected mailboxes: the signature of each and '
          'whether mails go to the trash once read in the app '
          '(trash_on_read).',
      inputSchema: schema({}),
      annotations: readOnlyTool,
    ),
    _getMailSettings,
  ),
  ToolEntry(
    McpTool(
      name: 'update_mail_settings',
      description:
          'Change the signature of one mailbox or trash_on_read for all. '
          'With trash_on_read true, every mail the user reads in the app '
          'moves to the mailbox\'s trash: get their confirmation first.',
      inputSchema: schema({
        'account': stringArg('Mailbox id from get_mail_settings.'),
        'signature': stringArg('New signature; empty removes it.'),
        'trash_on_read': boolArg('Move read mails to the trash.'),
      }),
      annotations: destructiveTool,
    ),
    _updateMailSettings,
  ),
];

/// Warum das Adressbuch fehlt, als Hinweis für Claude.
String _addressBookNote(ContactBookProblem problem) => switch (problem) {
  ContactBookProblem.denied =>
    'No address book access; only chat partners are searched.',
  ContactBookProblem.unavailable =>
    'No address book on this device; only chat partners are searched.',
  ContactBookProblem.unreadable =>
    'The address book could not be read; only chat partners are searched.',
};

String? _contactId(ContactPerson person) =>
    person.chats.firstOrNull?.userId ?? person.keys.firstOrNull;

Future<McpToolResult> _findContact(ToolContext context, ToolArgs args) async {
  final query = args.string('query').trim();
  final lower = query.toLowerCase();
  final book = await quietAddressBook();
  final matches =
      (await allPeople(context.client))
          .where(
            (p) =>
                p.matches(query) ||
                p.originalName.toLowerCase().contains(lower) ||
                p.chats.any(
                  (c) =>
                      c.name.toLowerCase().contains(lower) ||
                      c.userId.toLowerCase().contains(lower),
                ),
          )
          .toList()
        ..sort((a, b) {
          final aStarts = a.name.toLowerCase().startsWith(lower) ? 0 : 1;
          final bStarts = b.name.toLowerCase().startsWith(lower) ? 0 : 1;
          return aStarts.compareTo(bStarts);
        });
  return McpToolResult.json({
    if (book.problem != null) 'address_book': _addressBookNote(book.problem!),
    'total': matches.length,
    'persons': [
      for (final person in matches.take(20))
        {
          'contact_id': ?_contactId(person),
          'name': person.name,
          if (person.customName != null) 'original_name': person.originalName,
          'in_address_book': person.entry != null,
          'phones': [
            for (final phone in person.phones)
              {'label': phone.label, 'number': phone.value},
          ],
          if (person.entry?.emails.isNotEmpty ?? false)
            'emails': person.entry!.emails,
          'chats': [
            for (final chat in person.chats)
              {
                'room_id': chat.room.id,
                'network': chat.network.label,
                'room_name': roomName(context, chat.room),
                'user_id': chat.userId,
              },
          ],
          if (person.pending.isNotEmpty)
            'without_chat': [
              for (final c in person.pending)
                {
                  'network': c.network.label,
                  'user_id': c.userId,
                  'name': c.name,
                },
            ],
        },
    ],
  });
}

ContactPerson? _personOf(List<ContactPerson> people, String id) =>
    people.firstWhereOrNull(
      (p) =>
          p.keys.contains(id) ||
          p.chats.any((c) => c.userId == id || c.room.id == id) ||
          p.pending.any((c) => c.userId == id),
    );

ContactPerson _requirePerson(List<ContactPerson> people, String id) =>
    _personOf(people, id) ??
    (throw McpToolException('Unknown contact "$id", see find_contact.'));

Future<McpToolResult> _rename(ToolContext context, ToolArgs args) async {
  final id = args.string('contact').trim();
  final name =
      args.optionalString('name')?.trim() ??
      (throw const McpToolException(
        'Missing required string argument "name".',
      ));
  if (name.length > 100) {
    throw const McpToolException('The name must have at most 100 characters.');
  }
  final person = _personOf(await allPeople(context.client), id);
  final Set<String> keys;
  final String original;
  if (person != null) {
    keys = person.keys;
    original = person.originalName;
  } else {
    // Eine Gruppe: der Name hängt an der Raum-ID.
    if (!id.startsWith('!')) {
      throw McpToolException('Unknown contact "$id", see find_contact.');
    }
    final room = roomById(context, id);
    keys = {directChatPartner(room) ?? room.id};
    original = room.getNetworkDisplayName(context.i18n);
  }
  await readable(
    context,
    () => saveCustomName(
      context.client,
      keys,
      name: name,
      originalName: original,
    ),
  );
  return McpToolResult.json({
    'contact': id,
    'name': name.isEmpty ? original : name,
    'original_name': original,
  });
}

Future<McpToolResult> _merge(ToolContext context, ToolArgs args) async {
  final people = await allPeople(context.client);
  final person = _requirePerson(people, args.string('contact').trim());
  final other = _requirePerson(people, args.string('other').trim());
  if (identical(person, other)) {
    throw const McpToolException('They already are one person.');
  }
  await readable(context, () => mergePeople(context.client, person, other));
  return McpToolResult.json({
    'merged': [person.name, other.name],
    'user_ids': [
      for (final p in [person, other])
        for (final c in p.chats) c.userId,
    ],
  });
}

Future<McpToolResult> _split(ToolContext context, ToolArgs args) async {
  final person = _requirePerson(
    await allPeople(context.client),
    args.string('contact').trim(),
  );
  final part = args.string('part').trim();
  final entry = person.entry;
  final parts = {
    if (entry != null)
      'address_book': 'ab:${contactNameKey(entry.displayName)}',
    for (final c in person.chats) c.userId: c.userId,
    for (final c in person.pending) c.userId: c.userId,
  };
  final key = parts[part];
  if (key == null || parts.length < 2) {
    throw McpToolException(
      parts.length < 2
          ? '${person.name} has only one part, nothing to split.'
          : 'part must be one of: ${parts.keys.join(', ')}.',
    );
  }
  await readable(context, () => splitFromPerson(context.client, person, key));
  return McpToolResult.json({'split': part, 'from': person.name});
}

Future<McpToolResult> _getProfile(ToolContext context, ToolArgs args) async {
  final profile = await readable(context, context.client.fetchOwnProfile);
  return McpToolResult.json({
    'user_id': context.client.userID,
    'display_name': ?profile.displayName,
    'has_picture': profile.avatarUrl != null,
    'blocked_users': context.client.ignoredUsers,
  });
}

Future<McpToolResult> _updateProfile(ToolContext context, ToolArgs args) async {
  final client = context.client;
  final name = args.optionalString('display_name')?.trim();
  if (name != null && name.isEmpty) {
    throw const McpToolException('display_name must not be empty.');
  }
  final status = args.optionalString('status')?.trim();
  final path = args.optionalString('avatar_path');
  final picture = path == null ? null : await readUploadFile(path, image: true);
  final changed = <String>[];
  if (name != null) {
    await readable(
      context,
      () => client.setProfileField(client.userID!, 'displayname', {
        'displayname': name,
      }),
    );
    changed.add('display_name');
  }
  if (picture != null || args.flag('remove_avatar')) {
    await readable(context, () => client.setAvatar(picture));
    changed.add('avatar');
  }
  if (status != null) {
    await readable(
      context,
      () => client.setPresence(
        client.userID!,
        PresenceType.online,
        statusMsg: status,
      ),
    );
    changed.add('status');
  }
  if (changed.isEmpty) throw const McpToolException('Nothing to change.');
  return McpToolResult.json({'changed': changed});
}

Future<T> _withMail<T>(
  ToolContext context,
  Future<T> Function(BridgeProvisioning api) action,
) async {
  final api = provisioningOf(context.client, mailNetworkSpec);
  try {
    return await readable(context, () => action(api));
  } finally {
    api.close();
  }
}

Future<McpToolResult> _getMailSettings(ToolContext context, ToolArgs args) =>
    _withMail(context, (api) async {
      final logins = (await api.whoami()).logins;
      return McpToolResult.json({
        'trash_on_read': (await api.mailUserSettings()).trashOnRead,
        'mailboxes': [
          for (final login in logins)
            {
              'account': login.id,
              'name': login.name,
              'signature': (await api.mailSettings(login.id)).signature,
            },
        ],
      });
    });

Future<McpToolResult> _updateMailSettings(
  ToolContext context,
  ToolArgs args,
) async {
  final signature = args.optionalString('signature');
  final trash = args.optionalBool('trash_on_read');
  if (signature == null && trash == null) {
    throw const McpToolException('Nothing to change.');
  }
  final account = signature == null ? null : args.string('account');
  if ((signature?.length ?? 0) > MailAccountSettings.maxSignatureLength) {
    throw const McpToolException('The signature is too long.');
  }
  return _withMail(context, (api) async {
    if (account != null) {
      final logins = (await api.whoami()).logins;
      if (!logins.any((l) => l.id == account)) {
        throw McpToolException(
          'Unknown account. Available: ${logins.map((l) => l.id).join(', ')}.',
        );
      }
    }
    return McpToolResult.json({
      if (account != null) ...{
        'account': account,
        'signature': (await api.setMailSettings(
          account,
          signature: signature!,
        )).signature,
      },
      if (trash != null)
        'trash_on_read': (await api.setMailUserSettings(
          trashOnRead: trash,
        )).trashOnRead,
    });
  });
}

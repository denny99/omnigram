// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/home_widgets/home_widget_privacy_tile.dart';
import 'package:fluffychat/home_widgets/home_widgets.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/person_chat/disappearing_timer.dart';
import 'package:fluffychat/person_chat/send_effect_overlay.dart';
import 'package:fluffychat/utils/adaptive_bottom_sheet.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_modal_action_popup.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_text_input_dialog.dart';
import 'package:fluffychat/widgets/layouts/max_width_body.dart';
import 'package:fluffychat/widgets/motion.dart';
import 'package:fluffychat/widgets/settings_switch_list_tile.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_effects_settings.dart';
import 'settings_chat.dart';

class SettingsChatView extends StatelessWidget {
  final SettingsChatController controller;
  const SettingsChatView(this.controller, {super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(L10n.of(context).chat),
        automaticallyImplyLeading: !FluffyThemes.isColumnMode(context),
        centerTitle: FluffyThemes.isColumnMode(context),
      ),
      // Messenger (Effekte): die Vorschau spielt über der ganzen Seite.
      body: Stack(
        children: [
          ListTileTheme(
            iconColor: theme.textTheme.bodyLarge!.color,
            child: MaxWidthBody(
              child: Column(
                children: [
                  SettingsSwitchListTile.adaptive(
                    title: L10n.of(context).formattedMessages,
                    subtitle: L10n.of(context).formattedMessagesDescription,
                    setting: AppSettings.renderHtml,
                  ),
                  SettingsSwitchListTile.adaptive(
                    title: L10n.of(context).hideRedactedMessages,
                    subtitle: L10n.of(context).hideRedactedMessagesBody,
                    setting: AppSettings.hideRedactedEvents,
                  ),
                  SettingsSwitchListTile.adaptive(
                    title: L10n.of(context).hideRoomsInSpaces,
                    setting: AppSettings.hideRoomsInSpaces,
                  ),
                  SettingsSwitchListTile.adaptive(
                    title: L10n.of(context).hideInvalidOrUnknownMessageFormats,
                    setting: AppSettings.hideUnknownEvents,
                  ),
                  if (PlatformInfos.isMobile)
                    SettingsSwitchListTile.adaptive(
                      title: L10n.of(context).autoplayImages,
                      setting: AppSettings.autoplayImages,
                    ),
                  SettingsSwitchListTile.adaptive(
                    title: L10n.of(context).sendOnEnter,
                    setting: AppSettings.sendOnEnter,
                  ),
                  SettingsSwitchListTile.adaptive(
                    title: L10n.of(context).swipeRightToLeftToReply,
                    setting: AppSettings.swipeRightToLeftToReply,
                  ),
                  SettingsSwitchListTile.adaptive(
                    title: L10n.of(context).showThumbnailsInTimeline,
                    setting: AppSettings.showThumbnailsInTimeline,
                  ),
                  // Messenger: Link-Karten (lib/link_preview/); der Schalter
                  // für verschlüsselte Chats klappt mit dem Hauptschalter auf.
                  SettingsSwitchListTile.adaptive(
                    title: L10n.of(context).linkPreviews,
                    subtitle: L10n.of(context).linkPreviewsDescription,
                    setting: AppSettings.linkPreviews,
                    onChanged: (_) => controller.updateState(),
                  ),
                  MotionReveal(
                    child: !AppSettings.linkPreviews.value
                        ? null
                        : SettingsSwitchListTile.adaptive(
                            title: L10n.of(context).linkPreviewsEncrypted,
                            subtitle: L10n.of(
                              context,
                            ).linkPreviewsEncryptedDescription,
                            setting: AppSettings.linkPreviewsEncrypted,
                          ),
                  ),
                  // Messenger (Anhang-Vorschau): eigener Konverter für
                  // Office-Dateien (omnigram-converter).
                  ListTile(
                    title: Text(L10n.of(context).officeConverter),
                    subtitle: Text(
                      AppSettings.officeConverterUrl.value.isEmpty
                          ? L10n.of(context).officeConverterNotSet
                          : AppSettings.officeConverterUrl.value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () async {
                      final l10n = L10n.of(context);
                      final value = await showTextInputDialog(
                        context: context,
                        title: l10n.officeConverter,
                        message: l10n.officeConverterDescription,
                        initialText: AppSettings.officeConverterUrl.value,
                        hintText: 'https://',
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        validator: (input) {
                          final text = input.trim();
                          if (text.isEmpty) return null;
                          final uri = Uri.tryParse(text);
                          return uri != null &&
                                  uri.hasAuthority &&
                                  (uri.scheme == 'https' ||
                                      uri.scheme == 'http')
                              ? null
                              : l10n.officeConverterInvalid;
                        },
                      );
                      if (value == null) return;
                      await AppSettings.officeConverterUrl.setItem(
                        value.trim(),
                      );
                      controller.updateState();
                    },
                  ),
                  SettingsSwitchListTile.adaptive(
                    title: L10n.of(context).doubleTapToReact,
                    subtitle: L10n.of(context).doubleTapToReactDescription,
                    setting: AppSettings.doubleTapToReact,
                    onChanged: (_) => controller.updateState(),
                  ),
                  // Messenger: Die Wahl der Reaktion klappt mit dem Schalter
                  // auf und zu; ein neues Emoji springt herein.
                  MotionReveal(
                    child: !AppSettings.doubleTapToReact.value
                        ? null
                        : ListTile(
                            title: Text(L10n.of(context).doubleTapReaction),
                            trailing: MotionSwitcher(
                              child: Text(
                                AppSettings.doubleTapReaction.value,
                                key: ValueKey(
                                  AppSettings.doubleTapReaction.value,
                                ),
                                style: const TextStyle(fontSize: 24),
                              ),
                            ),
                            onTap: () async {
                              final emoji =
                                  await showAdaptiveBottomSheet<String>(
                                    context: context,
                                    builder: (context) => Scaffold(
                                      appBar: AppBar(
                                        title: Text(
                                          L10n.of(context).doubleTapReaction,
                                        ),
                                        leading: CloseButton(
                                          onPressed: () =>
                                              Navigator.of(context).pop(null),
                                        ),
                                      ),
                                      body: SizedBox(
                                        height: double.infinity,
                                        child: EmojiPicker(
                                          onEmojiSelected: (_, emoji) =>
                                              Navigator.of(
                                                context,
                                              ).pop(emoji.emoji),
                                          config: Config(
                                            locale: Localizations.localeOf(
                                              context,
                                            ),
                                            emojiViewConfig:
                                                const EmojiViewConfig(
                                                  backgroundColor:
                                                      Colors.transparent,
                                                ),
                                            bottomActionBarConfig:
                                                const BottomActionBarConfig(
                                                  enabled: false,
                                                ),
                                            categoryViewConfig:
                                                CategoryViewConfig(
                                                  initCategory:
                                                      Category.SMILEYS,
                                                  backspaceColor:
                                                      theme.colorScheme.primary,
                                                  iconColor: theme
                                                      .colorScheme
                                                      .primary
                                                      .withAlpha(128),
                                                  iconColorSelected:
                                                      theme.colorScheme.primary,
                                                  indicatorColor:
                                                      theme.colorScheme.primary,
                                                  backgroundColor:
                                                      theme.colorScheme.surface,
                                                ),
                                            skinToneConfig: SkinToneConfig(
                                              dialogBackgroundColor: Color.lerp(
                                                theme.colorScheme.surface,
                                                theme
                                                    .colorScheme
                                                    .primaryContainer,
                                                0.75,
                                              )!,
                                              indicatorColor:
                                                  theme.colorScheme.onSurface,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                              if (emoji != null) {
                                await AppSettings.doubleTapReaction.setItem(
                                  emoji,
                                );
                                controller.updateState();
                              }
                            },
                          ),
                  ),
                  // Messenger: Vorauswahl im Chat-Menü „Selbstlöschende
                  // Nachrichten“; stellt keinen Chat um.
                  ListTile(
                    leading: const Icon(Icons.timer_outlined),
                    title: Text(L10n.of(context).settingsDisappearingDefault),
                    subtitle: Text(
                      L10n.of(context).settingsDisappearingDefaultHint,
                    ),
                    trailing: Builder(
                      builder: (context) {
                        final label = DisappearingPreset.ofDays(
                          AppSettings.disappearingTimerDefaultDays.value,
                        ).label(L10n.of(context));
                        return MotionFade(
                          alignment: AlignmentDirectional.centerEnd,
                          child: Text(label, key: ValueKey(label)),
                        );
                      },
                    ),
                    onTap: () => _pickDisappearingDefault(context),
                  ),
                  // Messenger: Homescreen-Widgets (docs/HOME_WIDGETS.md).
                  if (HomeWidgets.supported) const HomeWidgetPrivacyTile(),
                  // Messenger (Mail): gilt für alle Postfächer, gespeichert in der
                  // Mail-Bridge; klappt auf, sobald sie geantwortet hat.
                  MotionReveal(
                    child: switch (controller.trashReadMails) {
                      null => null,
                      final trashReadMails => SwitchListTile.adaptive(
                        value: trashReadMails,
                        title: Text(L10n.of(context).mailTrashOnRead),
                        subtitle: Text(
                          L10n.of(context).mailTrashOnReadDescription,
                        ),
                        onChanged: controller.setTrashReadMails,
                      ),
                    },
                  ),
                  Divider(color: theme.dividerColor),
                  // Messenger (Effekte): alle Effekte zum Ansehen und Ausschalten.
                  ChatEffectsSettings(
                    effects: controller.effects,
                    onChanged: controller.updateState,
                  ),
                  Divider(color: theme.dividerColor),
                  ListTile(
                    title: Text(
                      L10n.of(context).customEmojisAndStickers,
                      style: TextStyle(
                        color: theme.colorScheme.secondary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  ListTile(
                    title: Text(L10n.of(context).customEmojisAndStickers),
                    subtitle: Text(
                      L10n.of(context).customEmojisAndStickersBody,
                    ),
                    onTap: () => context.go('/rooms/settings/chat/emotes'),
                    trailing: const Padding(
                      padding: EdgeInsets.all(16.0),
                      child: Icon(Icons.chevron_right_outlined),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned.fill(
            child: SendEffectOverlay(controller: controller.effects),
          ),
        ],
      ),
    );
  }

  // Messenger: Standard für selbstlöschende Nachrichten wählen.
  Future<void> _pickDisappearingDefault(BuildContext context) async {
    final current = DisappearingPreset.ofDays(
      AppSettings.disappearingTimerDefaultDays.value,
    );
    final l10n = L10n.of(context);
    final choice = await showModalActionPopup<DisappearingPreset>(
      context: context,
      title: l10n.settingsDisappearingDefault,
      cancelLabel: l10n.cancel,
      actions: [
        for (final p in DisappearingPreset.values)
          AdaptiveModalAction(
            label: p.label(l10n),
            value: p,
            // Die aktuelle Wahl mit Haken, wie vorher der gewählte Radioknopf.
            icon: p == current ? const Icon(Icons.check) : null,
            isDefaultAction: p == current,
          ),
      ],
    );
    if (choice == null || choice == current) return;
    await AppSettings.disappearingTimerDefaultDays.setItem(choice.days);
    controller.updateState();
  }
}

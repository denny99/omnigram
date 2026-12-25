import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_modal_action_popup.dart';
import 'package:fluffychat/widgets/motion.dart';
import 'package:material_ui/material_ui.dart';

import 'home_widget_privacy.dart';
import 'home_widgets.dart';

/// „In Widgets zeigen“ unter Einstellungen → Chats.
class HomeWidgetPrivacyTile extends StatefulWidget {
  const HomeWidgetPrivacyTile({super.key});

  @override
  State<HomeWidgetPrivacyTile> createState() => _HomeWidgetPrivacyTileState();
}

class _HomeWidgetPrivacyTileState extends State<HomeWidgetPrivacyTile> {
  /// Null, bis die App-Sperre gelesen ist.
  bool? _hasAppLock;

  @override
  void initState() {
    super.initState();
    HomeWidgets.hasAppLock().then((hasAppLock) {
      if (mounted) setState(() => _hasAppLock = hasAppLock);
    });
  }

  String _label(L10n l10n, HomeWidgetPrivacy privacy) => switch (privacy) {
    HomeWidgetPrivacy.full => l10n.homeWidgetPrivacyFull,
    HomeWidgetPrivacy.names => l10n.homeWidgetPrivacyNames,
    HomeWidgetPrivacy.counts => l10n.homeWidgetPrivacyCounts,
  };

  Future<void> _pick() async {
    final l10n = L10n.of(context);
    final current = HomeWidgetPrivacy.effective(
      hasAppLock: _hasAppLock ?? true,
    );
    final choice = await showModalActionPopup<HomeWidgetPrivacy>(
      context: context,
      title: l10n.homeWidgetPrivacy,
      cancelLabel: l10n.cancel,
      actions: [
        for (final privacy in HomeWidgetPrivacy.values)
          AdaptiveModalAction(
            label: _label(l10n, privacy),
            value: privacy,
            icon: privacy == current ? const Icon(Icons.check) : null,
            isDefaultAction: privacy == current,
          ),
      ],
    );
    if (choice == null) return;
    await choice.choose();
    // Gleich, nicht erst beim nächsten Sync: Wer etwas ausblendet, will es
    // weghaben.
    await HomeWidgets.flush();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final hasAppLock = _hasAppLock;
    final lockedByDefault =
        HomeWidgetPrivacy.chosen == null && hasAppLock == true;
    final label = hasAppLock == null
        ? ''
        : _label(l10n, HomeWidgetPrivacy.effective(hasAppLock: hasAppLock));
    return ListTile(
      leading: const Icon(Icons.widgets_outlined),
      title: Text(l10n.homeWidgetPrivacy),
      subtitle: lockedByDefault ? Text(l10n.homeWidgetPrivacyLocked) : null,
      trailing: MotionFade(
        alignment: AlignmentDirectional.centerEnd,
        child: Text(label, key: ValueKey(label)),
      ),
      onTap: _pick,
    );
  }
}

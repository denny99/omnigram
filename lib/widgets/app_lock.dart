// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/home_widgets/home_widgets.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/app_switcher_privacy.dart';
import 'package:fluffychat/widgets/lock_screen.dart';
import 'package:fluffychat/widgets/motion.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class AppLockWidget extends StatefulWidget {
  const AppLockWidget({
    required this.child,
    required this.pincode,
    required this.useBiometrics,
    required this.isLoggedIn,
    super.key,
  });

  final bool isLoggedIn, useBiometrics;
  final String? pincode;
  final Widget child;

  @override
  State<AppLockWidget> createState() => AppLock();
}

class AppLock extends State<AppLockWidget> with WidgetsBindingObserver {
  String? _pincode;
  bool _isLocked = false;
  bool _useBiometrics = false;
  bool _triedAutoBiometrics = false;
  bool _paused = false;
  // Upstream-PR #3063: App-Umschalter-Schutz.
  AppLifecycleState _lifecycleState =
      WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed;

  bool get _hasPincode =>
      _pincode != null &&
      int.tryParse(_pincode!) != null &&
      _pincode!.length >= 4;

  bool get isActive => _hasPincode && !_paused;

  bool get _appSwitcherPrivacyEnabled {
    if (!AppSwitcherPrivacy.isMobile) return false;
    switch (AppSettings.appSwitcherPrivacy.appSwitcherPrivacyMode) {
      case AppSwitcherPrivacyMode.off:
        return false;
      case AppSwitcherPrivacyMode.appLock:
        return _hasPincode;
      case AppSwitcherPrivacyMode.always:
        return true;
    }
  }

  bool get _isForeground => _lifecycleState == AppLifecycleState.resumed;

  /// iOS (und andere Mobilgeräte außer Android): Das System fotografiert die
  /// App für den App-Umschalter, wenn sie inaktiv wird; bis dahin liegt die
  /// Abdeckung über dem Inhalt. Android nimmt die Plattform-API.
  bool get _showAppSwitcherPrivacyCover =>
      _appSwitcherPrivacyEnabled &&
      !AppSwitcherPrivacy.isAndroid &&
      {
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      }.contains(_lifecycleState);
  bool get useBiometrics => _useBiometrics;

  @override
  void initState() {
    _useBiometrics = widget.useBiometrics;
    _pincode = widget.pincode;
    _isLocked = isActive;
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback(_checkLoggedIn);
    // Messenger: erst nach dem ersten Bild, damit der Grund für die
    // Abfrage aus den Übersetzungen kommen kann.
    if (isActive && useBiometrics) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unlockWithBiometrics(),
      );
    }
    unawaited(syncAppSwitcherPrivacy());
  }

  Future<void> _checkLoggedIn(_) async {
    if (widget.isLoggedIn) return;

    await changePincode(null);
    setState(() {
      _isLocked = false;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    setState(() {
      _lifecycleState = state;
    });
    unawaited(syncAppSwitcherPrivacy());

    if (isActive && state == AppLifecycleState.hidden && !_isLocked) {
      showLockScreen();
    }
    if (_isLocked &&
        state == AppLifecycleState.resumed &&
        useBiometrics &&
        !_triedAutoBiometrics) {
      unlockWithBiometrics();
    }
  }

  bool get isLocked => _isLocked;

  Future<void> changeUseBiometrics(bool useBiometrics) async {
    await const FlutterSecureStorage().write(
      key: 'chat.fluffy.use_biometrics',
      value: useBiometrics.toString(),
    );
    _useBiometrics = useBiometrics;
    return;
  }

  Future<void> changePincode(String? pincode) async {
    await const FlutterSecureStorage().write(
      key: 'chat.fluffy.app_lock',
      value: pincode,
    );
    _pincode = pincode;
    await syncAppSwitcherPrivacy();
    // Messenger: Ohne eigene Wahl zeigen die Widgets dann nur Zahlen.
    HomeWidgets.schedule();
    return;
  }

  Future<bool> unlockWithBiometrics() async {
    _triedAutoBiometrics = true;
    final reason = L10n.of(context).biometricUnlockReason;
    final localAuth = LocalAuthentication();
    final bool unlocked;
    try {
      unlocked = await localAuth.authenticate(
        localizedReason: reason,
        persistAcrossBackgrounding: true,
        biometricOnly: true,
      );
    } on LocalAuthException {
      // E.g. biometric lockout. The user can still unlock with the PIN.
      return false;
    }
    if (unlocked) {
      setState(() {
        _isLocked = false;
        _triedAutoBiometrics = false;
      });
    }
    return unlocked;
  }

  bool unlock(String pincode) {
    final isCorrect = pincode == _pincode;
    if (isCorrect) {
      setState(() {
        _isLocked = false;
      });
    }
    return isCorrect;
  }

  void showLockScreen() => setState(() {
    _isLocked = true;
  });

  Future<T> pauseWhile<T>(Future<T> future) async {
    _paused = true;
    try {
      return await future;
    } finally {
      _paused = false;
    }
  }

  Future<void> syncAppSwitcherPrivacy() => AppSwitcherPrivacy.setState(
    enabled: _appSwitcherPrivacyEnabled,
    foreground: _isForeground,
  );

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(AppSwitcherPrivacy.setState(enabled: false, foreground: true));
    super.dispose();
  }

  static AppLock of(BuildContext context) =>
      Provider.of<AppLock>(context, listen: false);

  @override
  Widget build(BuildContext context) => Provider<AppLock>(
    create: (_) => this,
    child: Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        // Messenger: Schutz und Sperre liegen sofort da (sonst schiene der
        // Inhalt durch, auch im Bild für den App-Umschalter) und blenden
        // beim Entsperren und Zurückkommen aus.
        MotionCover(
          child: _showAppSwitcherPrivacyCover
              ? const _AppSwitcherPrivacyCover()
              : null,
        ),
        MotionCover(child: isLocked ? const LockScreen() : null),
      ],
    ),
  );
}

class _AppSwitcherPrivacyCover extends StatelessWidget {
  const _AppSwitcherPrivacyCover();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ColoredBox(
      key: const ValueKey('app_switcher_privacy_cover'),
      color: theme.colorScheme.surface,
      child: Center(
        child: Icon(
          Icons.lock_outline,
          color: theme.colorScheme.onSurface.withAlpha(96),
          size: 96,
        ),
      ),
    );
  }
}

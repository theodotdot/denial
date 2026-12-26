@Plugin()
library;

import 'package:denial_flutter_sdk/application.dart';
import 'package:denial_flutter_sdk/dashboard.dart';
import 'package:denial_flutter_sdk/plugin_settings.dart';
import 'package:denial_flutter_sdk/surfaces.dart';
import 'package:denial_sdk/composition.dart';
import 'package:flutter/widgets.dart';

import 'src/thor/thor_notifications.dart';
import 'src/thor/thor_plugins.dart';
import 'src/thor/thor_shell.dart';

export 'src/thor/thor_notifications.dart' show ThorNotificationSurface;
export 'src/thor/thor_plugins.dart' show ThorShellSettingsPage;
export 'src/thor/thor_shell.dart' show ThorShell;

/// The Thor shell composition: the two-panel shell plus any surfaces,
/// quick tiles and settings pages contributed by selected plugins.
@Provides(ShellApplication)
class ThorApplication implements ShellApplication {
  const ThorApplication({
    this.surfaces = const <ShellSurface>[],
    this.quickTiles = const <ShellQuickTile>[],
    this.settingsPages = const <ShellSettingsPage>[],
  });

  final List<ShellSurface> surfaces;
  final List<ShellQuickTile> quickTiles;
  final List<ShellSettingsPage> settingsPages;

  @override
  Widget createShell() => ThorShell(
    surfaces: <ShellSurface>[const ThorNotificationSurface(), ...surfaces],
    quickTiles: quickTiles,
    settingsPages: <ShellSettingsPage>[
      const ThorShellSettingsPage(),
      ...settingsPages,
    ],
  ).createShell();
}

import 'package:flutter/widgets.dart';

import 'package:denial_flutter_sdk/rendering.dart';
import 'package:denial_flutter_sdk/shell_theme.dart';
import 'package:denial_flutter_sdk/theme_engine.dart';
import 'package:denial_mobile_ui/app_flight_motion.dart';

/// Moves only presentation: the app keeps its normal panel-sized layout and
/// is uniformly scaled and cropped into the theme's card.
class ThorAppFlight extends StatelessWidget {
  const ThorAppFlight({
    super.key,
    required this.motion,
    required this.opening,
    required this.progress,
    required this.child,
  });

  final AppMotion motion;
  final bool opening;

  final Animation<double> progress;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final screen = constraints.biggest;
      if (screen.isEmpty) return child;
      final full = Offset.zero & screen;
      // Thor does not track a shared launcher icon. Fall back to the same
      // card near the middle of this panel in either direction.
      final origin =
          motion.origin(null, screen) ??
          const Alignment(0, -0.38).inscribe(screen * 0.58, full);
      final pose = progress.drive(
        DirectAppFlightPose(
          motion: motion,
          opening: opening,
          full: full,
          origin: origin,
          radius: context.shellTheme.windowRadius,
        ),
      );
      return ClipRect(
        child: PosedWindow(pose: pose, child: child),
      );
    },
  );
}

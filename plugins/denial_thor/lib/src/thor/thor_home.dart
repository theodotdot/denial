import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter/gestures.dart' show LongPressGestureRecognizer;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:denial_flutter_sdk/applications.dart';
import 'package:denial_flutter_sdk/localization.dart';
import 'package:denial_flutter_sdk/models.dart';
import 'package:denial_flutter_sdk/rendering.dart';
import 'package:denial_flutter_sdk/settings.dart';
import 'package:denial_flutter_sdk/state.dart';
import 'package:denial_flutter_sdk/system_services.dart'
    show hapticsServiceProvider;
import 'package:denial_flutter_sdk/theme.dart';
import 'package:denial_mobile_ui/home_app_tile.dart';
import 'package:denial_mobile_ui/home_tile_metrics.dart';
import 'package:denial_mobile_ui/home_tiles.dart';
import 'package:denial_mobile_ui/launcher_icon.dart';

import '../launcher/home_drag_controller.dart';
import '../launcher/home_grid_geometry.dart';
import '../launcher/home_interactions.dart';
import '../launcher/home_pager.dart';
import '../launcher/home_resize_controller.dart';
import '../launcher/widgets/home_drag_layer.dart';
import '../launcher/widgets/home_folder_panel.dart';
import '../launcher/widgets/home_grid_page.dart';
import '../launcher/widgets/home_page_editor.dart';
import '../launcher/widgets/home_remove_pill.dart';
import '../launcher/widgets/home_resize_frame.dart';
import '../launcher/widgets/home_widget_tile.dart';
import '../widgets/overview/overview_card_label.dart';
import '../widgets/overview/overview_geometry.dart';
import 'thor_close_button.dart';
import 'thor_combo_settings.dart';
import 'thor_focus.dart';
import 'thor_model.dart';
import 'thor_theme_motion.dart';

List<HomeGridItem> _sortedApps(BuildContext context, HomeGridState? grid) {
  final apps = (grid?.catalog ?? const <HomeGridItem>[]).toList(growable: false)
    ..sort((a, b) {
      final byName = HomeAppTile.nameOf(
        context,
        a,
      ).toLowerCase().compareTo(HomeAppTile.nameOf(context, b).toLowerCase());
      if (byName != 0) return byName;
      return a.id.compareTo(b.id);
    });
  return apps;
}

/// Stock Denial mobile home on the top panel: clock/date widget and app
/// dock/pages from the shared home layout, with the stock touch editing
/// gestures (long-press an app to drag/rearrange/merge; long-press empty space
/// for the page editor; drag a widget to resize it).
class ThorTopHome extends ConsumerStatefulWidget {
  const ThorTopHome({super.key, required this.panel});

  final ThorPanelLayout panel;

  @override
  ConsumerState<ThorTopHome> createState() => _ThorTopHomeState();
}

class _ThorTopHomeState extends ConsumerState<ThorTopHome>
    implements HomeGridHost, HomeInteractions {
  final _pages = PageController();
  final _viewportKey = GlobalKey();
  final _surfaceKey = GlobalKey();
  final _hiddenItems = ValueNotifier<Set<String>>(const <String>{});
  @override
  final folders = HomeFolderController();
  @override
  late final HomeDragController drag = HomeDragController(this);
  @override
  late final HomeResizeController resize = HomeResizeController(this);

  HomeGridGeometry? _geometry;
  int? _pointer;
  bool _swallowTap = false;
  bool _editing = false;
  bool _compactChecked = false;
  bool _compactScheduled = false;
  LongPressGestureRecognizer? _backgroundHold;
  ({HomeGridItem item, int index, Rect rect, Offset start})? _heldWidget;

  static const double _widgetDragSlop = 28;

  @override
  void dispose() {
    _backgroundHold?.dispose();
    drag.dispose();
    resize.dispose();
    folders.dispose();
    _pages.dispose();
    _hiddenItems.dispose();
    super.dispose();
  }

  // HomeGridHost -------------------------------------------------------------

  @override
  HomeGridState? get grid => ref.read(homeGridControllerProvider).asData?.value;

  @override
  HomeGridController get gridController =>
      ref.read(homeGridControllerProvider.notifier);

  @override
  HomeGridGeometry? get geometry => _geometry;

  RenderBox? _boxOf(GlobalKey key) {
    final box = key.currentContext?.findRenderObject();
    return box is RenderBox && box.hasSize ? box : null;
  }

  @override
  Offset globalToGrid(Offset global) =>
      _boxOf(_viewportKey)?.globalToLocal(global) ?? global;

  @override
  Rect gridToGlobal(Rect rect) {
    final box = _boxOf(_viewportKey);
    return box == null ? rect : rect.shift(box.localToGlobal(Offset.zero));
  }

  Rect _gridToSurface(Rect rect) {
    final surface = _boxOf(_surfaceKey);
    final global = gridToGlobal(rect);
    return surface == null
        ? global
        : global.shift(surface.globalToLocal(Offset.zero));
  }

  @override
  void turnPage(int direction) {
    final page = grid?.page ?? 0;
    final target = page + direction;
    if (target < 0) return;
    unawaited(
      _pages.animateToPage(
        target,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  @override
  String folderNameFor(List<HomeGridItem> apps) {
    final l10n = context.l10n;
    Set<String> categoriesOf(HomeGridItem app) => {
      for (final category in [
        ...?app.app?.categories,
        ...?app.localApp?.categories,
      ])
        category.toLowerCase(),
    };
    final shared = apps.map(categoriesOf).reduce((a, b) => a.intersection(b));
    final names = <String, String>{
      'game': l10n.homeFolderGames,
      'development': l10n.homeFolderDevelopment,
      'graphics': l10n.homeFolderGraphics,
      'audiovideo': l10n.homeFolderMedia,
      'audio': l10n.homeFolderMedia,
      'video': l10n.homeFolderMedia,
      'office': l10n.homeFolderOffice,
      'network': l10n.homeFolderInternet,
      'education': l10n.homeFolderEducation,
      'science': l10n.homeFolderScience,
      'settings': l10n.homeFolderSettings,
      'system': l10n.homeFolderSystem,
      'utility': l10n.homeFolderUtilities,
    };
    for (final MapEntry(key: category, value: name) in names.entries) {
      if (shared.contains(category)) return name;
    }
    return l10n.homeFolderDefaultName;
  }

  // HomeInteractions ---------------------------------------------------------

  @override
  ValueListenable<Set<String>> get hiddenItems => _hiddenItems;

  @override
  void launch(HomeGridItem app, Rect iconRect) {
    if (_swallowTap || drag.active) return;
    unawaited(
      ref.read(thorShellControllerProvider.notifier).launchHomeItem(app),
    );
  }

  @override
  void openFolder(HomeGridItem folder, Rect iconRect) {
    if (_swallowTap || drag.active) return;
    folders.show(folder.id, iconRect);
  }

  @override
  void hold(
    HomeGridItem item,
    int index,
    Rect tileRect,
    Offset pointer, {
    bool inFolder = false,
  }) {
    if (drag.active) return;
    if (item.resizable) {
      resize.enter(index);
      _heldWidget = (item: item, index: index, rect: tileRect, start: pointer);
      return;
    }
    resize.exit();
    drag.start(
      item: item,
      source: index,
      inFolder: inFolder,
      tileRect: tileRect,
      global: pointer,
    );
  }

  // Input --------------------------------------------------------------------

  void _pointerDown(PointerDownEvent event) {
    if (_pointer != null) return;
    _pointer = event.pointer;
    _swallowTap = false;
    if (resize.active && !_onResizeFrame(event.position)) {
      resize.exit();
      _swallowTap = true;
    }
    final onBackground =
        !_swallowTap &&
        !_editing &&
        !resize.active &&
        folders.open.value == null &&
        !_onItem(event.position);
    if (onBackground) {
      _backgroundHold?.dispose();
      _backgroundHold = LongPressGestureRecognizer(
        duration: HomeSlidingTile.holdDuration,
      )..onLongPress = _openEditor;
      _backgroundHold!.addPointer(event);
    }
  }

  void _openEditor() {
    if (!mounted || grid == null || _geometry == null) return;
    ref.read(hapticsServiceProvider).heavyClick();
    setState(() => _editing = true);
  }

  void _pointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    final held = _heldWidget;
    if (held != null &&
        !drag.active &&
        (event.position - held.start).distance > _widgetDragSlop) {
      _heldWidget = null;
      resize.exit();
      drag.start(
        item: held.item,
        source: held.index,
        inFolder: false,
        tileRect: held.rect,
        global: held.start,
      );
    }
    drag.move(event.position);
  }

  void _pointerUp(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    _heldWidget = null;
    _backgroundHold?.dispose();
    _backgroundHold = null;
    if (drag.active) {
      drag.move(event.position);
      drag.end(cancelled: event is PointerCancelEvent);
    }
  }

  bool _onItem(Offset global) {
    final grid = this.grid;
    final geometry = _geometry;
    if (grid == null || geometry == null) return false;
    final point = globalToGrid(global);
    final cell = geometry.cellAt(point, grid.page);
    if (cell == null) return false;
    final anchor = HomeGridLayout.anchorForCell(cell, grid.slots);
    return anchor != null &&
        geometry.itemRect(anchor, grid.slots[anchor]!).contains(point);
  }

  bool _onResizeFrame(Offset global) {
    final index = resize.target.value;
    final grid = this.grid;
    final geometry = _geometry;
    final item = index == null || grid == null ? null : grid.slots[index];
    if (geometry == null || item == null) return false;
    return gridToGlobal(geometry.itemRect(index!, item))
        .inflate(HomeResizeFrame.handleExtent / 2)
        .contains(global);
  }

  void _pageChanged(int page) {
    resize.exit();
    gridController.setPage(page);
    drag.refresh();
  }

  void _layout(HomeGridGeometry geometry) {
    final changed = _geometry != geometry;
    _geometry = geometry;
    if (changed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.read(homeTileWidthProvider.notifier).show(geometry.tileSize.width);
      });
    }
    final grid = this.grid;
    if (grid == null || drag.active) return;
    if (!gridController.arrangedFor(geometry.orientation, geometry.gridSize)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          gridController.arrange(geometry.orientation, geometry.pageSize);
        }
      });
      return;
    }
    gridController.noteGrid(geometry.gridSize);
    final last =
        HomeGridLayout.pageCount(grid.slots, geometry.pageSize, grid.pages) - 1;
    if (grid.page > last) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) gridController.setPage(last);
      });
    }
    if (!identical(HomeGridLayout.conform(grid.slots), grid.slots)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) gridController.conform();
      });
    }
    _compactOnce(geometry.pageSize);
  }

  /// One-time cleanup of gaps left in the shared layout by older drag/page
  /// layouts, so the top home has no unexplained hole.
  void _compactOnce(int pageSize) {
    if (_compactChecked || _compactScheduled) return;
    if (ref.read(shellSettingsSyncStatusProvider).phase !=
        ShellSettingsSyncPhase.ready) {
      return;
    }
    _compactScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _compactScheduled = false;
      if (!mounted) return;
      _compactChecked = true;
      final settings = ref.read(shellSettingsProvider);
      if (settings.plugins.values[thorTopHomeCompactedOption] == true) return;
      ref
          .read(shellSettingsProvider.notifier)
          .setPluginOption(thorTopHomeCompactedOption, true);
      ref.read(homeGridControllerProvider.notifier).compactHoles(pageSize);
    });
  }

  // Page editor --------------------------------------------------------------

  void _closeEditor() {
    if (_editing) setState(() => _editing = false);
  }

  void _openPage(int page) {
    _closeEditor();
    if (_pages.hasClients) _pages.jumpToPage(page);
  }

  void _removePage(int page) {
    final geometry = _geometry;
    if (geometry == null) return;
    gridController.removePage(page, geometry.pageSize);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final shown = grid?.page;
      if (mounted && shown != null && _pages.hasClients) {
        _pages.jumpToPage(shown);
      }
    });
  }

  Widget _editor() {
    final grid = this.grid;
    final geometry = _geometry;
    if (grid == null || geometry == null) return const SizedBox.shrink();
    return HomePageEditor(
      slots: grid.slots,
      geometry: geometry,
      pageCount: HomeGridLayout.pageCount(
        grid.slots,
        geometry.pageSize,
        grid.pages,
      ),
      page: grid.page,
      drawer: grid.drawer,
      sharedBottomRow: grid.sharedBottomRow,
      onOpenPage: _openPage,
      onAddPage: () => gridController.addPage(geometry.pageSize),
      onRemovePage: _removePage,
      onDrawer: gridController.setDrawer,
      onSharedBottomRow: gridController.setSharedBottomRow,
      onDone: _closeEditor,
    );
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(homeGridControllerProvider);
    // Re-run layout once settings sync is ready so the one-time gap cleanup can
    // run; also rebuild when the flag lands.
    ref.watch(shellSettingsSyncStatusProvider.select((status) => status.phase));
    ref.watch(
      shellSettingsProvider.select(
        (settings) =>
            settings.plugins.values[thorTopHomeCompactedOption] == true,
      ),
    );
    final grid = async.value;
    final iconsPerRow = ref.watch(
      shellSettingsProvider.select(
        (settings) => (
          portrait: settings.appearance.homeColumns,
          landscape: settings.appearance.homeColumnsLandscape,
        ),
      ),
    );
    final colors = context.shellColors;
    if (grid == null) {
      return Center(
        child: Text(
          async.hasError ? 'Home could not be loaded' : 'Loading home…',
          style: TextStyle(fontSize: 13, color: colors.textSecondary),
        ),
      );
    }
    final content = Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _pointerDown,
      onPointerMove: _pointerMove,
      onPointerUp: _pointerUp,
      onPointerCancel: _pointerUp,
      child: Stack(
        key: _surfaceKey,
        fit: StackFit.expand,
        children: <Widget>[
          AnimatedOpacity(
            opacity: _editing ? 0 : 1,
            duration: const Duration(milliseconds: 200),
            child: IgnorePointer(
              ignoring: _editing,
              child: HomeInteractionScope(
                interactions: this,
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    HomePager(
                      slots: grid.slots,
                      hasError: async.hasError,
                      pages: grid.pages,
                      sharedBottomRow: grid.sharedBottomRow,
                      iconsPerRow: iconsPerRow,
                      controller: _pages,
                      viewportKey: _viewportKey,
                      onLayout: _layout,
                      onPageChanged: _pageChanged,
                    ),
                    Positioned.fill(
                      child: HomeResizeFrame(
                        geometry: () => _geometry,
                        gridToLocal: _gridToSurface,
                      ),
                    ),
                    const Positioned.fill(child: HomeFolderPanel()),
                    const Positioned.fill(child: HomeRemovePill()),
                    const Positioned.fill(child: HomeDragLayer()),
                  ],
                ),
              ),
            ),
          ),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            child: _editing
                ? HomeInteractionScope(
                    key: const ValueKey('thor-top-home-page-editor'),
                    interactions: this,
                    child: _editor(),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
    final arrival = ThorHomeArrival.of(context);
    final arriving = arrival?.active ?? false;
    // The tiles are not over their resting hit targets yet. Settle them on
    // the first down without launching the tile that happens to land there.
    return Listener(
      onPointerDown: arriving ? (_) => arrival!.finish() : null,
      child: AbsorbPointer(absorbing: arriving, child: content),
    );
  }
}

/// One app tile drawn with the stock launcher icon and label treatment.
class ThorAppGrid extends ConsumerWidget {
  const ThorAppGrid({
    super.key,
    required this.panel,
    this.group,
    this.overlay = false,
  });

  final ThorPanelLayout panel;
  final String? group;
  final bool overlay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final grid = ref.watch(homeGridControllerProvider).value;
    final colors = context.shellColors;
    final controller = ref.read(thorShellControllerProvider.notifier);
    final apps = _sortedApps(context, grid);
    if (apps.isEmpty) {
      return Center(
        child: Text(
          grid == null ? 'Loading apps…' : 'No applications found',
          style: TextStyle(fontSize: 12, color: colors.textSecondary),
        ),
      );
    }
    final chosen = ref.watch(
      shellSettingsProvider.select(
        (settings) => (
          portrait: settings.appearance.homeColumns,
          landscape: settings.appearance.homeColumnsLandscape,
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final landscape = constraints.maxWidth > constraints.maxHeight;
        final columns = HomeGridLayout.columnsForViewport(
          constraints.maxWidth - 24,
          chosen: landscape ? chosen.landscape : chosen.portrait,
        );
        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
          scrollCacheExtent: const ScrollCacheExtent.pixels(1200),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisExtent: 142,
            crossAxisSpacing: 10,
            mainAxisSpacing: 8,
          ),
          itemCount: apps.length,
          itemBuilder: (context, index) {
            final item = apps[index];
            final name = HomeAppTile.nameOf(context, item);
            return ThorFocusable(
              id: '${panel.role.name}.drawer.${item.id}',
              monitorId: panel.monitorId,
              label: name,
              group: group,
              borderRadius: 16,
              onActivate: () {
                if (overlay) controller.closeDrawer();
                unawaited(controller.launchHomeItem(item));
              },
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: HomeGridItemCard(
                  item: item,
                  allowMerge: false,
                  widgetBuilder: buildHomeWidgetTile,
                  scaleIcons: false,
                  scaleMergeMotion: false,
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class ThorAppDrawerOverlay extends ConsumerWidget {
  const ThorAppDrawerOverlay({super.key, required this.panel});

  final ThorPanelLayout panel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(thorShellControllerProvider.notifier);
    final group = thorDrawerGroup(panel.monitorId);
    return ColoredBox(
      color: context.shellColors.background.withValues(alpha: 0.96),
      child: Column(
        children: <Widget>[
          _OverlayHeader(
            title: 'Apps',
            monitorId: panel.monitorId,
            group: group,
            closeId: '${panel.role.name}.drawer.close',
            onClose: controller.closeDrawer,
          ),
          Expanded(
            child: ThorAppGrid(panel: panel, group: group, overlay: true),
          ),
        ],
      ),
    );
  }
}

class _OverlayHeader extends StatelessWidget {
  const _OverlayHeader({
    required this.title,
    this.subtitle,
    required this.monitorId,
    required this.group,
    required this.closeId,
    required this.onClose,
    this.closeFocusable = true,
  });

  final String title;
  final String? subtitle;
  final int monitorId;
  final String group;
  final String closeId;
  final VoidCallback onClose;

  /// Whether controller navigation can focus the close button.
  final bool closeFocusable;

  @override
  Widget build(BuildContext context) {
    final theme = context.shellTheme;
    final colors = theme.colors;
    return SizedBox(
      height: 52,
      child: Padding(
        padding: const EdgeInsets.only(left: 16, right: 12),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: colors.textPrimary,
                    ),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        color: colors.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
            ThorCloseButton(
              id: closeId,
              monitorId: monitorId,
              group: group,
              focusable: closeFocusable,
              onPressed: onClose,
            ),
          ],
        ),
      ),
    );
  }
}

class _ControllerGlyph extends StatelessWidget {
  const _ControllerGlyph({required this.label, this.dimmed = false});

  final String label;
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final theme = context.shellTheme;
    final colors = theme.colors;
    return Container(
      width: 28,
      height: 28,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: theme.accent.withValues(alpha: dimmed ? 0.08 : 0.22),
        border: Border.all(
          color: (dimmed ? colors.textTertiary : theme.accent).withValues(
            alpha: 0.85,
          ),
          width: 1.5,
        ),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: dimmed ? colors.textTertiary : colors.textPrimary,
        ),
      ),
    );
  }
}

class _ButtonVisual extends StatelessWidget {
  const _ButtonVisual({required this.label, required this.width});

  final String label;
  final double width;

  @override
  Widget build(BuildContext context) {
    final theme = context.shellTheme;
    final colors = theme.colors;
    return Container(
      width: width,
      height: 34,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh.withValues(alpha: 0.92),
        borderRadius: theme.borderRadius(10),
        border: Border.all(color: colors.hairline),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: colors.textPrimary,
        ),
      ),
    );
  }
}

/// Window management menu opened by the `...` button, QuickAccess or Y.
class ThorWindowMenuOverlay extends ConsumerWidget {
  const ThorWindowMenuOverlay({
    super.key,
    required this.panel,
    required this.foreground,
  });

  final ThorPanelLayout panel;
  final DenialWindow foreground;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = context.shellTheme;
    final colors = theme.colors;
    final controller = ref.read(thorShellControllerProvider.notifier);
    final group = thorWindowMenuGroup(panel.monitorId);
    final isTop = panel.role == ThorPanelRole.top;

    Widget action({
      required String id,
      required String label,
      required String glyph,
      required bool enabled,
      required VoidCallback onActivate,
    }) {
      final visual = Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: enabled
              ? colors.surfaceContainerHigh.withValues(alpha: 0.95)
              : colors.surfaceContainer.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: <Widget>[
            _ControllerGlyph(label: glyph, dimmed: !enabled),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: enabled ? colors.textPrimary : colors.textTertiary,
                ),
              ),
            ),
          ],
        ),
      );
      final padded = Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: enabled
            ? ThorFocusable(
                id: id,
                monitorId: panel.monitorId,
                group: group,
                label: label,
                borderRadius: 12,
                onActivate: onActivate,
                child: visual,
              )
            : Opacity(opacity: 0.7, child: visual),
      );
      return padded;
    }

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => controller.closeWindowMenu(panel.monitorId),
            child: const ColoredBox(color: Color(0x66000000)),
          ),
        ),
        Align(
          alignment: Alignment.bottomRight,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Container(
              width: math.min(300, MediaQuery.sizeOf(context).width - 28),
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
              decoration: BoxDecoration(
                color: colors.panelBackground.withValues(alpha: 0.98),
                borderRadius: theme.borderRadius(18),
                border: Border.all(color: colors.hairline),
                boxShadow: const <BoxShadow>[
                  BoxShadow(
                    color: Color(0x66000000),
                    blurRadius: 24,
                    offset: Offset(0, 8),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                    child: Text(
                      foreground.displayTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: colors.textPrimary,
                      ),
                    ),
                  ),
                  action(
                    id: '${panel.role.name}.menu.move',
                    label: isTop ? 'Move to bottom' : 'Move to top',
                    glyph: 'Y',
                    enabled: true,
                    onActivate: () =>
                        controller.sendPanelAppToOtherPanel(panel.monitorId),
                  ),
                  action(
                    id: '${panel.role.name}.menu.closeApp',
                    label: 'Close app',
                    glyph: 'X',
                    enabled: true,
                    onActivate: () => controller.closePanelApp(panel.monitorId),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Stock-style Denial recents over the bottom panel, listing open apps from
/// both screens. Tapping a card opens/focuses it where it currently lives.
class ThorRecentsOverlay extends ConsumerWidget {
  const ThorRecentsOverlay({super.key, required this.panel});

  final ThorPanelLayout panel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = context.shellTheme;
    final colors = theme.colors;
    final controller = ref.read(thorShellControllerProvider.notifier);
    final group = thorRecentsGroup(panel.monitorId);
    final windows = ref.watch(
      shellControllerProvider.select((state) => state.openAppWindows),
    );
    final foregroundId = ref.watch(
      shellControllerProvider.select((state) => state.foregroundObjectId),
    );
    final ordered = windows
        .where((window) => !thorSystemDialogWindow(window))
        .toList(growable: false)
        .reversed
        .toList(growable: false);
    if (foregroundId != null) {
      final index = ordered.indexWhere((w) => w.objectId == foregroundId);
      if (index > 0) {
        final focused = ordered.removeAt(index);
        ordered.insert(0, focused);
      }
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            colors.background.withValues(alpha: 0.90),
            colors.background.withValues(alpha: 0.97),
          ],
        ),
      ),
      child: Column(
        children: <Widget>[
          _OverlayHeader(
            title: 'Recents',
            subtitle: ordered.isEmpty
                ? null
                : '${ordered.length} open across both screens',
            monitorId: panel.monitorId,
            group: group,
            closeId: '${panel.role.name}.recents.close',
            closeFocusable: false,
            onClose: controller.closeRecents,
          ),
          Expanded(
            child: ordered.isEmpty
                ? Center(
                    child: Text(
                      'No recent apps',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: colors.textPrimary,
                      ),
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final maxHeight = constraints.maxHeight;
                      final aspect = viewAspectFor(
                        Size(constraints.maxWidth, maxHeight),
                      );
                      final cardWidth = math.min(
                        constraints.maxWidth * 0.62,
                        380.0,
                      );
                      final cardHeight = math.min(
                        math.max(120.0, maxHeight - 78),
                        cardWidth / aspect,
                      );
                      final sidePadding = math.max(
                        16.0,
                        (constraints.maxWidth - cardWidth) / 2,
                      );
                      return SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: EdgeInsets.symmetric(horizontal: sidePadding),
                        child: SizedBox(
                          height: maxHeight,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: <Widget>[
                              for (
                                var index = 0;
                                index < ordered.length;
                                index++
                              )
                                Padding(
                                  padding: EdgeInsets.only(
                                    right: index < ordered.length - 1 ? 16 : 0,
                                  ),
                                  child: _RecentsCard(
                                    panel: panel,
                                    window: ordered[index],
                                    group: group,
                                    width: cardWidth,
                                    height: cardHeight,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _RecentsCard extends ConsumerStatefulWidget {
  const _RecentsCard({
    required this.panel,
    required this.window,
    required this.group,
    required this.width,
    required this.height,
  });

  final ThorPanelLayout panel;
  final DenialWindow window;
  final String group;
  final double width;
  final double height;

  @override
  ConsumerState<_RecentsCard> createState() => _RecentsCardState();
}

class _RecentsCardState extends ConsumerState<_RecentsCard> {
  void _dismiss() {
    ref
        .read(thorShellControllerProvider.notifier)
        .closeRecentsWindow(widget.window);
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.shellTheme;
    final colors = theme.colors;
    final controller = ref.read(thorShellControllerProvider.notifier);
    final window = widget.window;
    final radius = theme.windowRadius;
    return SizedBox(
      width: widget.width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SizedBox(
            width: widget.width,
            child: OverviewCardLabel(window: window),
          ),
          const SizedBox(height: 10),
          ThorFocusable(
            id: '${widget.panel.role.name}.recents.${window.objectId}',
            monitorId: widget.panel.monitorId,
            group: widget.group,
            label: window.displayTitle,
            borderRadius: radius + 2,
            revealAlignment: 0.5,
            onActivate: () => controller.openFromRecents(window),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragEnd: (details) {
                if (details.velocity.pixelsPerSecond.dy < -450) {
                  _dismiss();
                }
              },
              child: SizedBox(
                width: widget.width,
                height: widget.height,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surfaceContainer,
                    borderRadius: BorderRadius.circular(radius),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(radius),
                    child: WindowSurface(
                      key: ValueKey<int>(window.objectId),
                      window: window,
                      radius: radius,
                      contentPadding: EdgeInsets.only(
                        top: thorPanelTopInset(widget.panel),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Thor shell settings: launch defaults, controller unlock and entry into
/// Denial Settings for theme, wallpaper and system options.
class ThorSettingsOverlay extends ConsumerWidget {
  const ThorSettingsOverlay({super.key, required this.panel});

  final ThorPanelLayout panel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = context.shellTheme;
    final colors = theme.colors;
    final controller = ref.read(thorShellControllerProvider.notifier);
    final group = thorSettingsGroup(panel.monitorId);
    final defaults = ref.watch(thorBottomDefaultAppsProvider);
    final auth = ref.watch(authenticationProvider);
    final recorder = ref.watch(thorComboRecorderProvider);
    final comboLength = recorder.configuredLength ?? auth.comboLength;
    final grid = ref.watch(homeGridControllerProvider).value;
    final apps = _sortedApps(
      context,
      grid,
    ).where((item) => item.app != null).toList(growable: false);

    Widget sectionTitle(String title, {String? subtitle}) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              title,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: colors.textPrimary,
              ),
            ),
            if (subtitle != null) ...<Widget>[
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: TextStyle(fontSize: 10, color: colors.textSecondary),
              ),
            ],
          ],
        ),
      );
    }

    Widget card(Widget child) {
      return Container(
        decoration: BoxDecoration(
          color: colors.surfaceContainer.withValues(alpha: 0.85),
          borderRadius: theme.borderRadius(12),
          border: Border.all(color: colors.hairlineSoft),
        ),
        clipBehavior: Clip.antiAlias,
        child: child,
      );
    }

    Widget actionCard({
      required String suffix,
      required IconData icon,
      required String title,
      required String subtitle,
      required VoidCallback onActivate,
    }) {
      return ThorFocusable(
        id: '${panel.role.name}.settings.$suffix',
        monitorId: panel.monitorId,
        group: group,
        label: title,
        borderRadius: 12,
        onActivate: onActivate,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: <Widget>[
              Icon(icon, size: 22, color: theme.accent),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 10,
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              _ButtonVisual(label: 'Open', width: 52),
            ],
          ),
        ),
      );
    }

    void tidyTopHome() {
      final grid = ref.read(homeGridControllerProvider).value;
      if (grid == null) return;
      final top = ref
          .read(thorPanelLayoutsProvider)
          .where((layout) => layout.role == ThorPanelRole.top)
          .firstOrNull;
      if (top == null) return;
      final settings = ref.read(shellSettingsProvider);
      final geometry = HomeGridGeometry.forViewport(
        Size(top.rect.width, math.max(1.0, top.rect.height)),
        inset: HomePager.inset,
        rowGap: HomePager.dotsReservedHeight,
        sharedBottomRow: grid.sharedBottomRow,
        iconsPerRow: (
          portrait: settings.appearance.homeColumns,
          landscape: settings.appearance.homeColumnsLandscape,
        ),
      );
      ref
          .read(homeGridControllerProvider.notifier)
          .compactHoles(geometry.pageSize);
    }

    return ColoredBox(
      color: colors.background.withValues(alpha: 0.98),
      child: Column(
        children: <Widget>[
          _OverlayHeader(
            title: 'Settings',
            subtitle:
                'Thor shell · home, launch, controller and Denial Settings',
            monitorId: panel.monitorId,
            group: group,
            closeId: '${panel.role.name}.settings.close',
            onClose: controller.closeSettings,
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
              scrollCacheExtent: const ScrollCacheExtent.pixels(2000),
              children: <Widget>[
                sectionTitle(
                  'Denial settings',
                  subtitle: 'Theme, wallpaper, sound and system options',
                ),
                actionCard(
                  suffix: 'denial',
                  icon: Icons.settings_rounded,
                  title: 'Open Denial Settings',
                  subtitle:
                      'Settings is a normal app and opens on the top screen',
                  onActivate: () {
                    controller.closeSettings();
                    unawaited(controller.launchSettingsApp());
                  },
                ),
                const SizedBox(height: 10),
                sectionTitle(
                  'Top screen home',
                  subtitle: 'Touch editing on the top panel',
                ),
                card(
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      'Long-press an app to lift it, then drag it to another '
                      'cell, swap it, or drop it on another app to make a '
                      'folder. Drag to a screen edge to change pages; '
                      'long-press empty space to manage pages. This is the '
                      'same home layout used by Denial.',
                      style: TextStyle(
                        fontSize: 10,
                        height: 1.4,
                        color: colors.textSecondary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                actionCard(
                  suffix: 'tidy-home',
                  icon: Icons.grid_view_rounded,
                  title: 'Tidy top home',
                  subtitle: 'Fill empty gaps; apps keep their order',
                  onActivate: tidyTopHome,
                ),
                const SizedBox(height: 10),
                sectionTitle(
                  'Controller',
                  subtitle: 'Pad input on the lock screen and in the shell',
                ),
                actionCard(
                  suffix: 'combo',
                  icon: Icons.sports_esports_rounded,
                  title: 'Controller unlock',
                  subtitle: comboLength > 0
                      ? '$comboLength buttons configured'
                      : 'Off · set a controller pattern',
                  onActivate: controller.openComboSettings,
                ),
                const SizedBox(height: 12),
                sectionTitle(
                  'Launch defaults',
                  subtitle: 'Open these apps on the bottom screen by default',
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                  child: Text(
                    'Apps stay movable at any time. This only chooses which '
                    'screen a new launch starts on.',
                    style: TextStyle(fontSize: 10, color: colors.textSecondary),
                  ),
                ),
                if (apps.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Center(
                      child: Text(
                        'No applications found',
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.textSecondary,
                        ),
                      ),
                    ),
                  )
                else
                  for (final item in apps)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: ThorFocusable(
                        id: '${panel.role.name}.defaults.${item.app!.id}',
                        monitorId: panel.monitorId,
                        group: group,
                        label:
                            '${item.app!.name}: '
                            '${defaults.contains(item.app!.id) ? 'bottom' : 'top'}',
                        borderRadius: 12,
                        onActivate: () =>
                            toggleThorBottomDefaultApp(ref, item.app!.id),
                        child: Container(
                          height: 54,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            color: colors.surfaceContainer.withValues(
                              alpha: 0.85,
                            ),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            children: <Widget>[
                              SizedBox.square(
                                dimension: 34,
                                child: LauncherIcon.of(
                                  HomeGridItem.app(item.app!),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  item.app!.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: colors.textPrimary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                defaults.contains(item.app!.id)
                                    ? 'Bottom'
                                    : 'Top',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: defaults.contains(item.app!.id)
                                      ? theme.accent
                                      : colors.textTertiary,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                width: 42,
                                height: 24,
                                padding: const EdgeInsets.all(3),
                                decoration: BoxDecoration(
                                  color: defaults.contains(item.app!.id)
                                      ? theme.accent
                                      : colors.surfaceContainerHighest,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Align(
                                  alignment: defaults.contains(item.app!.id)
                                      ? Alignment.centerRight
                                      : Alignment.centerLeft,
                                  child: Container(
                                    width: 18,
                                    height: 18,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: defaults.contains(item.app!.id)
                                          ? theme.accentPalette.onPrimary
                                          : colors.textSecondary,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                const SizedBox(height: 10),
                sectionTitle('About'),
                card(
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      'Thor shell · two built-in panels\n'
                      'Appearance, theme and wallpaper follow Denial Settings; '
                      'the shell keeps editable glass and accent colors in sync.',
                      style: TextStyle(
                        fontSize: 10,
                        height: 1.4,
                        color: colors.textSecondary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

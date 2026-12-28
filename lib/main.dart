import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;

import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:cryptography/cryptography.dart';

import 'backup.dart';
import 'browse.dart';
import 'chart.dart';
import 'chart_time.dart';
import 'chart_tools.dart';
import 'dukascopy.dart';
import 'drawing_geometry.dart';
import 'drawing_settings.dart';
import 'display_scale.dart';
import 'frame_timing_trace.dart';
import 'feeds.dart';
import 'markets.dart';
import 'pine.dart';
import 'qt.dart';
import 'qt_settings.dart';
import 'storage.dart';
import 'replay_view.dart';
import 'trading.dart';
import 'terminal_ui.dart';
import 'paper_dashboard.dart';
import 'paper_sync.dart';
import 'duka_go.dart';
import 'cloud_account.dart';
import 'account_workspace_snapshots.dart';
import 'cloud_workspace_sync.dart';
import 'account_avatar.dart';
import 'tvx_cloud_client.dart';
import 'economic_calendar.dart';
import 'timeframe_picker.dart';
import 'timeframe.dart' show timeframeEnd;

part 'chart_actions.dart';
part 'study_settings.dart';
part 'analysis_hub.dart';
part 'market_screens.dart';
part 'chart_chrome.dart';
part 'drawing_picker.dart';
part 'drawing_overlay.dart';
part 'workspace_import.dart';

typedef History =
    Future<List<Candle>> Function(Instrument, String, {int? before});

String _stableDrawingId(Map<String, dynamic> drawing) {
  final encoded = jsonEncode(drawing);
  var hash = 2166136261;
  for (final byte in utf8.encode(encoded)) {
    hash ^= byte;
    hash = (hash * 16777619) & 0xffffffff;
  }
  return 'drawing-${hash.toRadixString(16).padLeft(8, '0')}';
}

Future<List<Candle>> historyFor(Instrument m, String f, {int? before}) =>
    m.provider == 'Dukascopy'
    ? dukascopyHistory(m, f, before: before)
    : fetchHistory(m, f, before: before);

const _telegramChannelUrl = 'https://t.me/ecoute_prj';
const _externalLinks = MethodChannel('tvx/external');

Future<void> _openExternalLink(String url) async {
  try {
    await _externalLinks.invokeMethod<void>('openUrl', url);
  } catch (_) {
    // The menu remains usable if a device has no browser handler.
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  ErrorWidget.builder = (details) => Material(
    color: const Color(0xff101318),
    child: Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Text(
          'TVX could not render this screen. Restart the app or contact support.\n${details.exceptionAsString()}',
          style: const TextStyle(color: Colors.white70),
          textAlign: TextAlign.center,
        ),
      ),
    ),
  );
  runApp(const _StartupApp());
  try {
    final store = await Workspace.open();
    runApp(
      TvxApp(await loadMarkets(), store: store, initial: await store.read()),
    );
  } catch (e) {
    runApp(
      MaterialApp(
        home: Scaffold(
          body: SafeArea(
            child: Center(
              child: Text(
                'Cannot open local workspace. Files were preserved.\n$e',
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StartupApp extends StatelessWidget {
  const _StartupApp();

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'TVX PRO',
    debugShowCheckedModeBanner: false,
    theme: terminalTheme(),
    home: const Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 18),
            Text('Loading your workspace…'),
          ],
        ),
      ),
    ),
  );
}

class TvxApp extends StatelessWidget {
  const TvxApp(
    this.markets, {
    super.key,
    this.history = historyFor,
    this.binanceSocket,
    this.dukaSource,
    this.store,
    this.initial = const {},
    this.cloudClient,
  });
  final List<Instrument> markets;
  final History history;
  final BinanceSocket? binanceSocket;
  final DukaSource? dukaSource;
  final Workspace? store;
  final RowData initial;
  final TvxCloudClient? cloudClient;
  @override
  Widget build(BuildContext context) {
    final storedRecords = (initial['records'] as Map?)?.cast<String, String>();
    return FrameTimingTrace(
      child: DisplayScaleHost(
        initialScale: parseDisplayScale(storedRecords?[displayScaleRecordKey]),
        child: MaterialApp(
          title: 'TVX PRO',
          debugShowCheckedModeBanner: false,
          theme: terminalTheme(),
          builder: (context, child) => ScaledAppViewport(child: child!),
          // Keep initialization/render failures visible instead of presenting
          // an empty white route on restart.
          // ignore: deprecated_member_use
          home: _Terminal(this),
        ),
      ),
    );
  }
}

class _Terminal extends StatefulWidget {
  const _Terminal(this.app);
  final TvxApp app;
  @override
  State<_Terminal> createState() => _TerminalState();
}

class _IndicatorPicker extends StatefulWidget {
  const _IndicatorPicker({
    required this.selected,
    required this.symbol,
    required this.timeframe,
    required this.pine,
    required this.onToggle,
    required this.onEditor,
    required this.onRemovePine,
    required this.onSettings,
    required this.onStudy,
  });
  final Set<String> selected;
  final String symbol, timeframe;
  final bool pine;
  final Future<bool> Function(String) onStudy;
  final ValueChanged<String> onToggle;
  final VoidCallback onEditor, onRemovePine, onSettings;
  @override
  State<_IndicatorPicker> createState() => _IndicatorPickerState();
}

class _IndicatorPickerState extends State<_IndicatorPicker> {
  String query = '', filter = 'All';
  late bool pine = widget.pine;
  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final results = indicatorCatalog.where(
      (d) =>
          (filter == 'All' ||
              filter == 'Active' && selected.contains(d.id) ||
              filter == d.category ||
              filter == 'Overlays' && d.pane == IndicatorPane.overlay) &&
          '${d.name} ${d.category} ${d.id} ${d.id == 'pro-qt-kz' ? 'pagal billa smt killzones' : ''}'
              .toLowerCase()
              .contains(query),
    );
    return FractionallySizedBox(
      heightFactor: .9,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Indicators',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 20,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${selected.length + (pine ? 1 : 0)} active on ${widget.symbol} · ${widget.timeframe}',
                        style: const TextStyle(
                          color: TerminalColors.muted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  onPressed: widget.onEditor,
                  icon: const Icon(Icons.code, size: 17),
                  label: const Text('Pine Editor'),
                ),
              ],
            ),
            TextField(
              decoration: const InputDecoration(
                hintText: 'Search indicators',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (v) => setState(() => query = v.trim().toLowerCase()),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final group in {
                    'All',
                    'Active',
                    'Overlays',
                    ...indicatorCatalog.map((i) => i.category),
                  })
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(group),
                        selected: filter == group,
                        onSelected: (_) => setState(() => filter = group),
                      ),
                    ),
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(2, 8, 2, 3),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'BUILT-IN INDICATORS',
                  style: TextStyle(
                    color: TerminalColors.muted,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: .8,
                  ),
                ),
              ),
            ),
            const Divider(),
            Expanded(
              child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                children: [
                  if (pine)
                    ListTile(
                      title: const Text('Custom Pine script'),
                      trailing: IconButton(
                        icon: const Icon(Icons.remove_circle_outline),
                        onPressed: () {
                          widget.onRemovePine();
                          setState(() => pine = false);
                        },
                      ),
                    ),
                  if (results.isEmpty)
                    const ListTile(title: Text('No matching indicators')),
                  for (final d in results)
                    Material(
                      color: selected.contains(d.id)
                          ? TerminalColors.field
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(7),
                      child: ListTile(
                        dense: true,
                        minTileHeight: 58,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(7),
                        ),
                        leading: Icon(
                          d.pane == IndicatorPane.overlay
                              ? Icons.show_chart
                              : Icons.equalizer,
                          color: selected.contains(d.id)
                              ? TerminalColors.ink
                              : TerminalColors.muted,
                        ),
                        title: Text(d.name),
                        subtitle: Text(
                          d.id == 'pro-qt-kz'
                              ? 'Native  /  Quarters, SMT and killzones'
                              : d.category,
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (d.id != 'pro-qt-kz' && selected.contains(d.id))
                              IconButton(
                                onPressed: () async {
                                  final removed = await widget.onStudy(d.id);
                                  if (mounted && removed) {
                                    setState(() => selected.remove(d.id));
                                  }
                                },
                                tooltip: '${d.name} settings',
                                icon: const Icon(Icons.tune, size: 20),
                              ),
                            if (d.id == 'pro-qt-kz')
                              IconButton(
                                onPressed: widget.onSettings,
                                tooltip: 'Pro QT KZ settings',
                                icon: const Icon(Icons.tune),
                              ),
                            Icon(
                              selected.contains(d.id)
                                  ? Icons.remove
                                  : Icons.add,
                            ),
                          ],
                        ),
                        onTap: () {
                          widget.onToggle(d.id);
                          setState(() {
                            if (!selected.add(d.id)) selected.remove(d.id);
                          });
                        },
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _studyId(String id) => id.replaceFirst(RegExp(r'\d+$'), '');

Map<String, String> chartRecords(
  List<RowData> panes,
  int active,
  String layout,
  Map<String, Instrument> catalog,
  List<Instrument> watch,
  List<RowData> paper,
  Map<String, String> prior, {
  Iterable<Instrument> customMarkets = const [],
  Map<String, Set<String>> watchlists = const {},
  String listName = 'Watchlist',
}) {
  final current = panes[active];
  final drawings = <RowData>[];
  for (final (i, v) in panes.indexed) {
    final groups = {...v['savedDrawings'] as Map, v['key']: v['drawings']};
    for (final e in groups.entries) {
      final m = catalog[e.key];
      if (m == null) continue;
      for (final raw in e.value as List) {
        final d = ChartDrawing.fromJson(raw);
        if (d.sessionId == null) {
          drawings.add({
            ...d.windows('tvx-$i-${drawings.length}', m.symbol, v['frame']),
            'paneIndex': i,
          });
        }
      }
    }
  }
  final saved = jsonDecode(prior['tv_ultra_chart_quick_access_v1'] ?? '{}');
  return {
    'tv_ultra_chart_quick_access_v1': jsonEncode({
      'timeframes': [],
      'styles': [],
      if (saved is Map) ...saved,
      'tvx': {
        'layout': layout,
        'active': active,
        'panes': panes,
        'watch': watch.map((m) => m.key).toList(),
        'watchlists': watchlists.map(
          (name, keys) => MapEntry(name, keys.toList()),
        ),
        'listName': listName,
        'customMarkets': customMarkets.map((m) => m.toJson()).toList(),
        'paper': paper,
      },
    }),
    'tv_ultra_drawings_v1': jsonEncode({'version': 1, 'drawings': drawings}),
    'tv_ultra_indicators_v1': jsonEncode({
      'version': 1,
      'defaults': {},
      'indicators': [
        for (final d in indicatorCatalog)
          if (d.id != 'pro-qt-kz' && current['indicators'].contains(d.id))
            {
              'id': _studyId(d.id),
              'name': d.name,
              'instanceId': 'tvx-${d.id}',
              'visible': current['hidden']?.contains(d.id) != true,
              'color': '#2962ff',
              'pane':
                  (d.pane == IndicatorPane.overlay) !=
                      (current['movedStudies']?.contains(d.id) == true)
                  ? 'main'
                  : 'sub',
              'params': {
                ...?studyDefaults[d.id],
                ...?readStudyInputs(current['studyInputs'])[d.id],
              },
            },
      ],
    }),
  };
}

const _chartStyles = [
  'Candles',
  'Hollow candles',
  'Heikin Ashi',
  'Bars',
  'Line',
  'Area',
];

class _Pane {
  _Pane(this.m, {String? syncId}) : syncId = syncId ?? _newPaneSyncId();
  static int _nextSyncId = 0;
  static String _newPaneSyncId() =>
      'pane-${DateTime.now().microsecondsSinceEpoch}-${_nextSyncId++}';
  String syncId;
  Instrument m;
  String frame = '5m';
  bool drawing = false, pine = false, locked = false, grid = false;
  bool monochrome = true, collapsed = true;
  bool hideTrades = false, showOtherDrawings = true;
  String? replayFrame;
  bool dynamicClock = false;
  String? reviewFrame;
  List<Candle> reviewBars = [];
  final observationFrames = <int, String>{};
  List<Candle> replayViewBars = [];
  int? replayViewUntil, replayViewBefore;
  int replayViewGeneration = 0;
  bool replayViewExhausted = false;
  final replayComparisons = <String, List<Candle>>{};
  bool replayViewLoading = false;
  String? replayViewError;
  Set<String> hidden = {};
  String style = 'Candles';
  Set<String> starredFrames = {};
  Set<String> starredStyles = {};
  final view = ChartView();
  final undo = <List<ChartDrawing>>[], redo = <List<ChartDrawing>>[];
  void replaceDrawings(List<ChartDrawing> next) {
    undo.add(drawings);
    if (undo.length > 80) undo.removeAt(0);
    redo.clear();
    drawings = next;
  }

  bool autoScale = true, crosshair = false, magnet = false, keepDrawing = false;
  bool hideDrawings = false;
  bool snap45 = false;
  ScaleMode scaleMode = ScaleMode.regular;
  String drawingTool = 'trendline', timezone = 'UTC';
  StudyInputs inputs = {};
  Set<String> moved = {};
  Map<String, String> scales = {};
  Set<String> activeIndicators = {};
  Set<String> disabledQt = {};
  QtDisplay qt = QtDisplay();
  Map<String, bool> comparisons = {};
  final comparisonBars = <String, List<Candle>>{};
  QtStudy? study;
  String source = defaultPine;
  int pineBars = defaultPineBarLimit;
  List<Candle> bars = [];
  List<ChartDrawing> drawings = [];
  List<RowData>? mirroredRows;
  ChartDrawing? _selection;
  ChartDrawing? get selectedDrawing =>
      !hideDrawings && !locked && drawings.contains(_selection)
      ? _selection
      : null;
  set selectedDrawing(ChartDrawing? value) => _selection = value;
  Map<String, List<ChartDrawing>> savedDrawings = {};
  void storeDrawings() {
    savedDrawings[m.key] = drawings.where((d) => d.sessionId == null).toList();
  }

  Map<String, List<double?>> plots = {};
  Map<String, List<double?>> panelPlots = {};
  String? error;
  Future<void>? pending;
  int? tickCursor;
  bool offline = false;
  String? csvId;
  int revision = 0;
  int? historyBefore;
  int historyGeneration = 0;
  bool historyExhausted = false;
  final pineWork = PineWorkQueue();
  RowData settingsJson() => {
    'frame': frame,
    'style': style,
    'paneSizes': view.toJson(),
    'drawingTool': drawingTool,
    'scales': scales,
    'hideTrades': hideTrades,
    'showOtherDrawings': showOtherDrawings,
    'locked': locked,
    'grid': grid,
    'monochrome': monochrome,
    'hidden': hidden.toList(),
    'indicators': activeIndicators.toList(),
    'studyInputs': inputs,
    'movedStudies': moved.toList(),
    'comparisonSymbols': comparisons,
    'disabledQt': disabledQt.toList(),
    'qtDisplay': qt.toJson(),
    'scaleMode': scaleMode.name,
    'timezone': timezone,
    'autoScale': autoScale,
    'crosshair': crosshair,
    'magnet': magnet,
    'keepDrawing': keepDrawing,
    'hideDrawings': hideDrawings,
    'snap45': snap45,
    'pineBars': pineBars,
    'pineEnabled': pine,
  };

  RowData json() => {
    ...settingsJson(),
    'syncId': syncId,
    'key': m.key,
    'viewport': view.viewportJson(),
    'replayFrame': replayFrame,
    'starredFrames': starredFrames.toList(),
    'starredStyles': starredStyles.toList(),
    'drawings': [
      for (final d in drawings)
        if (d.sessionId == null)
          (() {
            final value = {...?d.original, ...d.toJson()};
            value['id'] ??= _stableDrawingId(value);
            return value;
          })(),
    ],
    'savedDrawings': {
      for (final e in savedDrawings.entries)
        if (e.key != m.key && e.value.isNotEmpty)
          e.key: [
            for (final d in e.value)
              (() {
                final value = {...?d.original, ...d.toJson()};
                value['id'] ??= _stableDrawingId(value);
                return value;
              })(),
          ],
    },
    'source': source,
    'pine': pine,
  };
}

class _TerminalState extends State<_Terminal> with WidgetsBindingObserver {
  static const _autoSyncRecord = 'tvx_cloud_auto_sync_v1';
  static const _portableCloudRecords = <String>{
    'tv_theme',
    'tv_watchlist', 'tv_last_symbol_v1', 'tv_last_timeframe_v1',
    'tv_ultra_drawings_v1', 'tv_pine_scripts_v1', 'tv_ultra_market_providers_v1',
    'tv_ultra_chart_layouts_v1', 'tv_ultra_chart_quick_access_v1',
    'tv_ultra_extension_v1', 'tvx_starred_extension_v1',
    'tvx_starred_drawing_tools_v1',
    'tv_ultra_indicators_v1',
    'tv_ultra_drawing_templates_v1',
    'tv_ultra_drawing_defaults_v1',
    'tv_ultra_chart_appearance_v1',
    'tv_ultra_drawing_toolbar_v1',
    'tv_ultra_keyboard_shortcuts_v1',
    'tvx_display_scale_v1',
    'tvx_avatar_style_v1',
    'tv_economic_calendar_currencies_v1',
  };
  static bool _isPortableCloudRecord(String key) =>
      _portableCloudRecords.contains(key);
  Map<String, dynamic>? cloudUser;
  final book = TradingBook();
  PaperSync? _paperSync;
  RowData _paperState = {};
  final _paperStatus = ValueNotifier<String>('');

  void _stopPaper() {
    _paperCursors.clear();
    _paperSync?.dispose();
    _paperSync = null;
    cloudClient.paperEvent = null;
    _paperStatus.value = '';
  }

  void _refreshTrades() {
    _syncLive();
    setState(() {});
  }

  void _startPaper() {
    _stopPaper();
    if (!cloudClient.signedIn || _activeWorkspaceUserId == null) return;
    if (cloudClient.user?['paperSync'] != 1) {
      _paperStatus.value = _paperState.containsKey('known')
          ? 'Paper sync unavailable · shared accounts paused'
          : 'Paper trading is local only · server update required';
      return;
    }
    final sync = PaperSync(
      client: cloudClient, book: book, state: _paperState,
      marketFor: (key) => catalog[key],
      limitHistory: _limitHistory,
      persist: () => _persistLocalWorkspace(requireDurable: true),
      changed: () {
        if (!mounted) return;
        _paperStatus.value = _paperSync!.summary;
        _refreshTrades();
      },
      history: (row) async {
        final market = _accountMarket(row);
        if (market == null) throw const FormatException('Market unavailable');
        final frame = row['timeframe'] as String;
        final bars = await _currentHistory(market, frame, paperOnly: true);
        if (bars.isEmpty || !bars.any((bar) => bar.time == row['replayTime'])) {
          throw const FormatException('Paper history incomplete');
        }
        final touches = await _limitTouches(market, frame, row);
        return () {
          _restoredPositions.remove(row['id']);
          touches();
          book.markPaperHistory(market, frame, bars);
        };
      },
      reset: () => unawaited(_refreshCloud()),
    );
    _paperSync = sync;
    _paperStatus.value = sync.status;
    cloudClient.paperEvent = sync.event;
    if (paused) sync.pause(true);
    sync.start();
  }

  Widget _paperPanel() => ValueListenableBuilder<String>(
    valueListenable: _paperStatus,
    builder: (context, value, child) {
      if (value.isEmpty) return const SizedBox.shrink();
      final sync = _paperSync;
      final archives = sync?.accounts.where((row) => row['active'] == false).toList() ?? [];
      return ListTile(
        dense: true,
        title: const Text('Paper trading'),
        subtitle: Text(value),
        trailing: sync == null ? null : PopupMenuButton<String>(
          tooltip: 'Paper controls',
          onSelected: (choice) async {
            if (choice == 'control') {
              await sync.sync(takeControl: true);
            } else if (choice == 'refresh') {
              await sync.sync();
            } else {
              final archive = archives.firstWhere((row) => row['id'] == choice);
              final confirm = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
                title: const Text('Activate archived account?'),
                content: Text('Switch to ${archive['label']} (${archive['trades']} trades)? The current account will be archived.'),
                actions: [TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
                  FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Activate'))],
              ));
              if (confirm == true) await sync.sync(activate: archive);
            }
          },
          itemBuilder: (_) => [
            if (!sync.writable) const PopupMenuItem(value: 'control', child: Text('Take control')),
            const PopupMenuItem(value: 'refresh', child: Text('Refresh paper accounts')),
            for (final row in archives) PopupMenuItem(value: row['id'] as String, enabled: sync.writable,
              child: Text('Archive: ${row['label']} · ${row['trades']} trades · ${row['id'].toString().substring(0, 6)}')),
          ],
        ),
      );
    },
  );
  late final TvxCloudClient cloudClient = widget.app.cloudClient ?? TvxCloudClient(
    Uri.parse(tvxApiOrigin),
    maxResponseBytes: 2 * 1024 * 1024,
  );
  BinanceLive? _binance;
  late final Map<String, Instrument> catalog;
  final customMarkets = <String, Instrument>{};
  final scripts = <String, String>{};
  late final List<Instrument> overview;
  late List<_Pane> panes;
  ({List<_Pane> panes, int active, String layout})? _liveWorkspace;
  List<_Pane> get _workspacePanes => _liveWorkspace?.panes ?? panes;

  void _enterReplayPane(_Pane next) {
    _liveWorkspace ??= (panes: panes, active: active, layout: layout);
    panes = [next];
    layout = 'Single';
    active = 0;
    _bindStars();
  }

  void _restoreLivePanes() {
    final live = _liveWorkspace;
    if (live == null) return;
    panes = live.panes;
    active = live.active;
    layout = live.layout;
    _liveWorkspace = null;
  }
  final watchlists = <String, Set<String>>{};
  final savedLayouts = <String, RowData>{};
  String listName = 'Watchlist';
  Set<String> get pinned => watchlists[listName]!;
  final quotes = <String, List<Candle>>{};
  final busy = <String>{}, failed = <String>{}, folded = <String>{};
  final records = <String, String>{};
  bool get autoSyncEnabled => records[_autoSyncRecord] != 'false';
  String get avatarStyle =>
      const [
        'tvx_mark',
        'initials',
        'person',
      ].contains(records['tvx_avatar_style_v1'])
      ? records['tvx_avatar_style_v1']!
      : 'tvx_mark';
  final drawingTemplates = <DrawingTemplate>[];
  List<CalendarEvent> _economicCalendarEvents = const [];
  final Set<String> starredDrawingTools = {};
  final _starredFrames = <String>{};
  final _starredStyles = <String>{};
  final workspaceStatus = ValueNotifier<String>('');
  Timer? _successExpiry;

  void _workspaceMessage(String text) {
    _successExpiry?.cancel();
    workspaceStatus.value = text;
  }

  void _workspaceSynced() {
    const success = '✓ Synced successfully';
    _workspaceMessage(success);
    _successExpiry = Timer(const Duration(seconds: 10), () {
      if (mounted && workspaceStatus.value == success)
        workspaceStatus.value = '';
    });
  }

  void _bindStars({bool restore = false}) {
    if (restore) {
      final frames = {for (final pane in _workspacePanes) ...pane.starredFrames};
      final styles = {for (final pane in _workspacePanes) ...pane.starredStyles};
      _starredFrames..clear()..addAll(frames);
      _starredStyles..clear()..addAll(styles);
    }
    for (final pane in {...panes, ..._workspacePanes}) {
      pane.starredFrames = _starredFrames;
      pane.starredStyles = _starredStyles;
    }
  }
  Set<String> _economicCalendarCurrencies = Set.of(defaultCalendarCurrencies);
  static const _economicCalendarTimezone = 'Local';
  int _economicCalendarGeneration = 0;
  final _visitedTabs = <int>{0};
  int tab = 0, active = 0;
  bool _cloudAlertSyncRunning = false;
  bool _cloudRefreshRunning = false;
  bool _applyingCloudAlerts = false;
  late final _cloudWorkspaceSyncTimer = CloudWorkspaceSyncScheduler(
    sync: (manual, hydrate) =>
        _performCloudWorkspaceSync(manual: manual, hydrate: hydrate),
    canSync: (manual) => mounted && shouldRunCloudWorkspaceSync(
      manual: manual,
      autoSyncEnabled: autoSyncEnabled,
      signedIn: cloudClient.signedIn,
      replay: replay && _liveWorkspace == null,
    ),
  );
  final _workspaceSyncQueue = CloudWorkspaceSyncQueue();
  late Map<String, dynamic> _accountWorkspaces = Map<String, dynamic>.from(
    widget.app.initial['accountWorkspaces'] as Map? ?? const {},
  );
  late Map? _guestWorkspace = widget.app.initial['guestWorkspace'] as Map?;
  bool _guestActive = false;
  String? _lastCloudWorkspaceFingerprint;
  String? _workspaceSyncUserId;
  String? get _activeWorkspaceUserId => _workspaceSyncUserId;
  set _activeWorkspaceUserId(String? id) {
    if (_workspaceSyncUserId == id) return;
    if (id != null && _guestActive) {
      _guestWorkspace = jsonDecode(jsonEncode(_localSnapshot()));
      _guestActive = false;
    }
    _stopPaper();
    _workspaceSyncUserId = id;
    final snapshot = accountWorkspaceSnapshot(_accountWorkspaces, id);
    _paperState = Map<String,dynamic>.from(snapshot?['paperSync'] as Map? ?? const {});
    cloudClient.resetGeneration = snapshot?['resetGeneration'] as int? ?? 0;
    _resetWrite = null;
    _resetNeedsSave = false;
    _workspaceMessage('');
    _updateCloudConnection();
    _lastCloudWorkspaceFingerprint = null;
    _workspaceSyncQueue.activate(id);
    _cloudWorkspaceSyncTimer.activate(id);
    if (id != null) {
      _workspaceSyncQueue.restore(id, snapshot?['workspaceDirty'] == true);
    }
  }
  Map<String, dynamic>? _cloudWorkspaceBase;
  int symbolDirection = 1;
  String layout = 'Single', category = 'Overview';
  static const layouts = {
    'Single': 1,
    'Stacked': 2,
    'Side by side': 2,
    'Three charts': 3,
    '2 x 2': 4,
  };
  int get count => layouts[layout]!;
  _Pane get p => panes[active];
  bool choosing = false,
      selectingReplayCandle = false,
      paused = false,
      full = false;
  bool _telegramPromptShown = false;
  bool get selectingCandle => choosing || selectingReplayCandle;
  Timer? refresh, play, _economicCalendarTimer;
  int? cursor;
  List<List<num>>? replaySnapshot;
  bool _extendingReplay = false;
  int? _forwardAfter;
  bool get replay => cursor != null;
  List<Candle> visible(_Pane pane) {
    if (!replay || pane != p) return pane.bars;
    final prefix = pane.bars.take(cursor!).toList();
    if (!pane.dynamicClock) return prefix;
    final row = book.replayState['replayBar'];
    if (row is! Map) return prefix;
    final bar = Candle(
      row['time'],
      (row['open'] as num).toDouble(),
      (row['high'] as num).toDouble(),
      (row['low'] as num).toDouble(),
      (row['close'] as num).toDouble(),
      (row['volume'] as num).toDouble(),
    );
    return [...prefix.where((b) => b.time < bar.time), bar];
  }

  int _replayClock(_Pane pane) =>
      book.replayState['replayCutoff'] as int? ??
      barEnd(visible(pane).last, pane.frame);

  String _chartFrame(_Pane pane) =>
      replay && pane == p ? pane.replayFrame ?? pane.frame : pane.frame;

  List<Candle> _chartBars(_Pane pane) {
    final prefix = visible(pane);
    final frame = _chartFrame(pane);
    if (prefix.isEmpty) return prefix;
    if (replay && pane == p && pane.dynamicClock && !pane.offline) {
      return pane.replayViewBars
          .where((b) => barEnd(b, frame) <= _replayClock(pane))
          .toList();
    }
    if (frame == pane.frame) return prefix;
    if (canAggregateReplay(pane.frame, frame)) {
      return aggregateReplayView(prefix, frame);
    }
    final cutoff = _replayClock(pane);
    return pane.replayViewBars
        .where((b) => barEnd(b, frame) <= cutoff)
        .toList();
  }

  Future<void> _loadReplayView(_Pane pane, {bool older = false}) async {
    final frame = _chartFrame(pane);
    final prefix = visible(pane);
    if (!replay ||
        pane != p ||
        prefix.isEmpty ||
        pane.offline ||
        (!pane.dynamicClock && canAggregateReplay(pane.frame, frame)) ||
        pane.replayViewLoading ||
        (older && pane.replayViewExhausted))
      return;
    final cutoff = _replayClock(pane);
    if (!older &&
        pane.replayViewUntil != null &&
        pane.replayViewUntil! >= cutoff)
      return;
    final id = book.activeReplayId, generation = pane.replayViewGeneration;
    final before = older
        ? pane.replayViewBefore ??
              pane.replayViewBars.firstOrNull?.time ??
              cutoff + 1
        : cutoff + 1;
    bool current() =>
        mounted &&
        replay &&
        p == pane &&
        id == book.activeReplayId &&
        _chartFrame(pane) == frame &&
        generation == pane.replayViewGeneration;
    pane.replayViewLoading = true;
    pane.replayViewError = null;
    try {
      List<Candle> bars;
      int? nextBefore;
      bool exhausted;
      if (pane.m.provider == 'Dukascopy' && widget.app.history == historyFor) {
        final page = await dukascopyHistoryPage(pane.m, frame, before: before);
        bars = page.bars;
        nextBefore = page.nextBefore;
        exhausted = page.exhausted;
      } else {
        bars = await widget.app.history(pane.m, frame, before: before);
        nextBefore = bars.firstOrNull?.time;
        exhausted = bars.isEmpty;
      }
      final comparisons = <String, List<Candle>>{};
      for (final key in pane.comparisons.keys.toList()) {
        final market = catalog[key];
        if (market == null || !current()) break;
        try {
          comparisons[key] = await widget.app.history(
            market,
            frame,
            before: before,
          );
        } catch (_) {
          // Missing comparison coverage must not prevent the primary chart.
        }
      }
      if (!current()) return;
      pane.replayViewBars = {
        for (final b in pane.replayViewBars) b.time: b,
        for (final b in bars)
          if (barEnd(b, frame) <= cutoff) b.time: b,
      }.values.toList()..sort((a, b) => a.time.compareTo(b.time));
      if (older || pane.replayViewUntil == null) {
        pane.replayViewBefore = nextBefore;
        pane.replayViewExhausted = exhausted;
      }
      for (final e in comparisons.entries) {
        pane.replayComparisons[e.key] = {
          for (final b in pane.replayComparisons[e.key] ?? const <Candle>[])
            b.time: b,
          for (final b in e.value)
            if (barEnd(b, frame) <= cutoff) b.time: b,
        }.values.toList()..sort((a, b) => a.time.compareTo(b.time));
      }
      pane.replayViewUntil = cutoff;
      if (pane.replayViewBars.isEmpty) {
        pane.replayViewError =
            'No display candles available at this replay time';
      } else if (older && bars.isEmpty) {
        message(
          exhausted
              ? 'Beginning of available display history.'
              : 'No candles in this period. Scroll again to continue earlier.',
        );
      }
      _indicators(pane);
    } catch (e) {
      if (current()) {
        if (!older)
          pane.replayViewError = 'Display history unavailable. Tap Retry.';
        message('Display history unavailable. Try again.');
      }
    } finally {
      if (generation == pane.replayViewGeneration) {
        pane.replayViewLoading = false;
        if (mounted && p == pane) {
          setState(() {});
          if (current() &&
              pane.replayViewUntil == cutoff &&
              visible(pane).isNotEmpty &&
              _replayClock(pane) != cutoff) {
            unawaited(_loadReplayView(pane));
          }
        }
      }
    }
  }

  List<Candle> _comparisonView(_Pane pane, String key) {
    final source = pane.comparisonBars[key] ?? const <Candle>[];
    if (!replay || pane != p) return source;
    final prefix = visible(pane);
    if (prefix.isEmpty) return const [];
    final cutoff = _replayClock(pane), frame = _chartFrame(pane);
    if (pane.dynamicClock || !canAggregateReplay(pane.frame, frame)) {
      return (pane.replayComparisons[key] ?? const <Candle>[])
          .where((b) => barEnd(b, frame) <= cutoff)
          .toList();
    }
    final safe = source.where((b) => barEnd(b, pane.frame) <= cutoff).toList();
    return frame == pane.frame ? safe : aggregateReplayView(safe, frame);
  }

  Instrument _primaryFeed(Instrument market) {
    return primaryMarket(market, catalog.values);
  }

  List<Instrument> get watch => {
    for (final key in pinned)
      if (catalog[key] case final market?)
        _primaryFeed(market).key: _primaryFeed(market),
  }.values.toList();
  List<Instrument> get cards {
    final markets = category == 'Overview'
        ? overview
        : {...watch, ...overview, ...catalog.values}
              .where(
                (market) =>
                    market.category == category &&
                    timeframesFor(market).isNotEmpty,
              )
              .toList();
    final seen = <String>{};
    return [
      for (final market in markets.map(_primaryFeed))
        if (seen.add(market.key)) market,
    ].take(12).toList();
  }

  List<Instrument> get _visibleQuoteMarkets => tab == 0 ? watch : cards;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final data = widget.app.initial;
    _telegramPromptShown = data['telegramPromptShown'] == true;
    catalog = {for (final m in widget.app.markets) m.key: m};
    for (final raw
        in data['customMarkets'] is List
            ? data['customMarkets'] as List
            : const []) {
      final m = Instrument.fromJson(raw);
      if (m != null && !catalog.containsKey(m.key)) {
        catalog[m.key] = customMarkets[m.key] = m;
      }
    }
    if (data['scripts'] is Map) {
      scripts.addAll(
        (data['scripts'] as Map).map(
          (key, value) =>
              MapEntry(key.toString(), value is String ? value : ''),
        ),
      );
      scripts.removeWhere((_, source) => source.isEmpty);
    }
    overview = [
      for (final key in [
        'Dukascopy:usa500idxusd',
        'Dukascopy:usa30idxusd',
        'Dukascopy:usatechidxusd',
        'Dukascopy:gbpjpy',
        'Binance:BTCUSDT',
        'Dukascopy:eurusd',
        'Binance:ETHUSDT',
        'Dukascopy:xauusd',
      ])
        if (catalog[key] case final market?) _primaryFeed(market),
      ...widget.app.markets.where((m) => m.provider == 'Dukascopy').take(4),
    ];
    watchlists[listName] = data['watch'] is! List
        ? overview.take(8).map((m) => m.key).toSet()
        : (data['watch'] as List)
              .cast<String>()
              .where(catalog.containsKey)
              .toSet();
    for (final e in (data['watchlists'] as Map? ?? const {}).entries) {
      if (e.key is! String || e.value is! List) continue;
      watchlists[e.key as String] = (e.value as List)
          .cast<String>()
          .where(catalog.containsKey)
          .toSet();
    }
    // Migrate saved legacy aliases to the matching TVX catalog identity.
    for (final keys in watchlists.values) {
      final primary = keys
          .map((key) => catalog[key])
          .whereType<Instrument>()
          .map(_primaryFeed)
          .map((market) => market.key)
          .toSet();
      keys
        ..clear()
        ..addAll(primary);
    }
    if (watchlists.containsKey(data['listName'])) listName = data['listName'];
    if (data['savedLayouts'] is Map) {
      for (final entry in (data['savedLayouts'] as Map).entries) {
        if (entry.key is String && entry.value is Map) {
          savedLayouts[entry.key as String] = Map<String, dynamic>.from(
            entry.value as Map,
          );
        }
      }
    }
    final savedPanes = data['panes'] is List
        ? (data['panes'] as List)
              .whereType<Map>()
              .take(4)
              .map((pane) => Map<String, dynamic>.from(pane))
              .toList()
        : <Map<String, dynamic>>[];
    panes = savedPanes.isEmpty
        ? [_Pane(overview.first)]
        : [
            for (final saved in savedPanes)
              _Pane(catalog[saved['key']] ?? overview.first),
          ];
    if (savedPanes.isNotEmpty) {
      final savedLayout = data['layout'];
      layout = layouts.containsKey(savedLayout) ? savedLayout : 'Single';
      active = data['active'] is int
          ? (data['active'] as int).clamp(0, panes.length - 1)
          : 0;
      for (final (i, pane) in savedPanes.indexed) {
        try {
          _restorePaneState(panes[i], pane);
        } catch (error) {
          debugPrint('Ignoring invalid saved chart pane $i: $error');
        }
      }
    }
    for (final entry in (data['records'] as Map? ?? const {}).entries) {
      if (entry.key is String && entry.value is String) {
        records[entry.key as String] = entry.value as String;
      }
    }
    records.remove('tv_economic_calendar_base_url_v1');
    _restoreDrawingTemplates();
    final savedDrawingStars = records['tvx_starred_drawing_tools_v1'];
    if (savedDrawingStars != null) {
      try {
        starredDrawingTools.addAll(
          (jsonDecode(savedDrawingStars) as List).whereType<String>().where(
            (id) => drawingToolCatalog.any((tool) => tool.id == id),
          ),
        );
      } catch (_) {
        records.remove('tvx_starred_drawing_tools_v1');
      }
    }
    _economicCalendarCurrencies = validCalendarCurrencies(
      records['tv_economic_calendar_currencies_v1']?.split(','),
    );
    records.remove('tv_economic_calendar_country_v1');
    if (data['book'] is Map) {
      try {
        book.restore(Map<String, dynamic>.from(data['book'] as Map));
      } catch (error) {
        debugPrint('Ignoring invalid saved trading workspace: $error');
      }
      _restoredPositions.addAll(
        _accounts.map((entry) => entry.$1['id'] as String),
      );
      if (book.activeReplayId != null) {
        final session = book.sessions.firstWhere(
          (s) => s['id'] == book.activeReplayId,
        );
        final saved = session['replayData'] ?? data['replay'];
        if (saved is Map) {
          try {
            _enterReplayPane(_Pane(p.m));
            final chart = session['chartState'];
            if (chart is Map)
              _restorePaneState(p, Map<String, dynamic>.from(chart));
            final source = session['marketSource'];
            final market = catalog.values
                .where(
                  (m) =>
                      m.symbol == session['symbol'] &&
                      m.id == source?['pair'] &&
                      providerId(m) == source?['provider'],
                )
                .firstOrNull;
            final frame = session['executionTimeframe'] ?? session['timeframe'];
            if (market == null ||
                frame is! String ||
                !timeframesFor(market).contains(frame) ||
                (session['dataProvider'] ?? providerId(market)) !=
                    providerId(market)) {
              throw const FormatException('Saved replay market unavailable');
            }
            p.m = market;
            p.frame = frame;
            p.bars = _readReplayBars(saved['bars']);
            final latest =
                p.bars.indexWhere((b) => b.time == session['replayTime']) + 1;
            if (latest < 1)
              throw const FormatException('Saved replay candle unavailable');
            final ledgerBar = session['replayBar'];
            if (ledgerBar is! Map ||
                !_sameCandleRow(_candleRow(p.bars[latest - 1]), [
                  session['replayTime'],
                  ledgerBar['open'],
                  ledgerBar['high'],
                  ledgerBar['low'],
                  ledgerBar['close'],
                  ledgerBar['volume'],
                ]) ||
                (session['lastMarketPrice'] != null &&
                    session['lastMarketPrice'] != p.bars[latest - 1].close)) {
              throw const FormatException(
                'Saved replay differs from its ledger',
              );
            }
            p.offline = saved['offline'] == true;
            p.csvId = saved['csvId'];
            if ((p.offline && p.csvId != source?['datasetId']) ||
                (!p.offline && source?['datasetId'] != null)) {
              throw const FormatException(
                'Saved replay dataset identity differs',
              );
            }
            if (!p.offline) {
              final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
              p.bars = freezeReplayBars(
                p.bars,
                frame,
                saved['closedOnly'] == true ? now : min(now, p.bars.last.time),
                executed: latest,
              );
            }
            _forwardAfter = saved['forwardAfter'] is int
                ? saved['forwardAfter']
                : null;
            cursor = latest;
            replaySnapshot = [for (final b in p.bars) _candleRow(b)];
            speed = const [1, 2, 4, 8].contains(saved['speed'])
                ? saved['speed']
                : 1;
            tab = 1;
            _restoreAnnotations();
            _restoreReplayExtras(session);
            _restoreReview(session, saved['cursor'], latest);
            _indicators(p);
          } catch (_) {
            cursor = null;
            _restoreLivePanes();
            book.finishReplay(archive: false);
          }
        } else {
          book.finishReplay(archive: false);
        }
      }
    }
    _bindStars(restore: true);
    book.paperAccess = () => _activeWorkspaceUserId == null
        ? !cloudClient.signedIn && (widget.app.initial['workspaceOwner'] == null || _guestActive)
        : _paperSync?.writable ?? (cloudClient.signedIn && cloudClient.user?['paperSync'] != 1 && !_paperState.containsKey('known'));
    book.addListener(_bookChanged);
    unawaited(_loadEconomicCalendarEvents());
    _economicCalendarTimer = Timer.periodic(
      const Duration(hours: 6),
      (_) => _loadEconomicCalendarEvents(),
    );
    if (widget.app.history == historyFor || widget.app.dukaSource != null) {
      _dukaTimer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => _pollDuka(),
      );
    }
    if (widget.app.binanceSocket != null || widget.app.history == historyFor) {
      _binance = BinanceLive(
        widget.app.binanceSocket ?? connectBinance,
        _onKline,
        _refresh,
        trade: _onTrade,
        seed: _seedBinance45m,
      );
    }
    _refresh();
    refresh = Timer.periodic(const Duration(seconds: 30), (_) {
      _refresh();
      unawaited(_refreshCloud());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_restoreCloudSession());
    });
    if (!_telegramPromptShown) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showTelegramWelcome();
      });
    }
  }

  Future<void> _restoreCloudSession() async {
    try {
      final restoring = cloudClient.restoreSession();
      final restoreGeneration = cloudClient.sessionGeneration;
      await restoring;
      if (!mounted) return;
      if (restoreGeneration != cloudClient.sessionGeneration) {
        if (!cloudClient.signedIn && cloudClient.sessionMessage != null) {
          message(cloudClient.sessionMessage!);
        }
        return;
      }
      _activeWorkspaceUserId = cloudClient.user?['id'] as String?;
      if (!cloudClient.signedIn && !cloudClient.requiresLogout) {
        if (widget.app.initial['workspaceOwner'] != null) {
          _restoreAccountSnapshot(_guestWorkspace ?? const {});
        }
        _guestActive = true;
      }
      final accountSnapshot = accountWorkspaceSnapshot(
        _accountWorkspaces,
        _activeWorkspaceUserId,
      );
      if (_activeWorkspaceUserId != null && !(replay && widget.app.initial['workspaceOwner'] == _activeWorkspaceUserId)) {
        _restoreAccountSnapshot(accountSnapshot ?? const <String, dynamic>{});
      }
      _cloudWorkspaceBase =
          accountSnapshot?['cloudBase'] is Map
          ? Map<String, dynamic>.from(accountSnapshot!['cloudBase'] as Map)
          : null;
      setState(() => cloudUser = cloudClient.user);
      if (cloudClient.signedIn) {
        await _acceptReset(cloudClient.user!);
        if (!mounted || restoreGeneration != cloudClient.sessionGeneration) return;
        if (_paperSync == null) _startPaper();
      }
      if (cloudClient.sessionMessage != null) message(cloudClient.sessionMessage!);
      if (cloudClient.signedIn && autoSyncEnabled) {
        final accountId = cloudClient.user?['id'] as String?;
        final generation = cloudClient.sessionGeneration;
        try {
          await syncWorkspace(hydrate: true);
        } catch (error) {
          debugPrint('TVX startup workspace sync failed: $error');
        }
        if (!_cloudSessionIsCurrent(accountId, generation)) return;
        try {
          await _syncCloudAlerts();
        } catch (error) {
          debugPrint('TVX startup alert sync failed: $error');
        }
      }
    } catch (error) {
      debugPrint('TVX session restore failed: $error');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    paused = state != AppLifecycleState.resumed;
    _paperSync?.pause(paused);
    _updateCloudConnection();
    _queuePriceUpdate();
    if (paused) {
      play?.cancel();
      _restoredPositions.addAll(
        _accounts.map((entry) => entry.$1['id'] as String),
      );
      save();
      _binance?.subscribe({});
    } else {
      _loadEconomicCalendarEvents();
      _refresh();
      if (cloudClient.signedIn) unawaited(_refreshCloud());
    }
  }

  @override
  void dispose() {
    _stopPaper();
    _paperStatus.dispose();
    cloudClient.close();
    refresh?.cancel();
    _cloudWorkspaceSyncTimer.dispose();
    _successExpiry?.cancel();
    workspaceStatus.dispose();
    _economicCalendarTimer?.cancel();
    _dukaTimer?.cancel();
    _quotePaintTimer?.cancel();
    for (final timer in _dukaRetryTimers.values) {
      timer.cancel();
    }
    _quoteUpdates.dispose();
    _priceUpdates.dispose();
    _binance?.subscribe({});
    play?.cancel();
    book.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _loadEconomicCalendarEvents() async {
    final generation = ++_economicCalendarGeneration;
    final now = DateTime.now();
    final start = DateTime.utc(now.year, now.month, now.day);
    final end = start.add(const Duration(days: 31));
    try {
      final events = await const EconomicCalendarClient().fetchRange(
        start,
        end,
        timezone: _economicCalendarTimezone,
        currencies: Set.of(_economicCalendarCurrencies),
      );
      if (!mounted || generation != _economicCalendarGeneration) return;
      change(() => _economicCalendarEvents = events);
    } catch (_) {
      if (!mounted || generation != _economicCalendarGeneration) return;
      change(() => _economicCalendarEvents = const []);
    }
  }

  void _showChartEconomicEvent(ChartEventMarker event) {
    final localDate = chartDate(event.time, _economicCalendarTimezone);
    _openFullEconomicCalendar(
      initialDate: localDate,
      highlightEventId: event.id,
    );
  }

  void _restorePaneState(_Pane pane, RowData v) {
    if (v['syncId'] is String) pane.syncId = v['syncId'];
    pane.m = catalog[v['key']] ?? pane.m;
    _restorePanePreferences(pane, v);
    pane
      ..replayFrame =
          v['replayFrame'] is String &&
              timeframesFor(pane.m).contains(v['replayFrame'])
          ? v['replayFrame']
          : null
      ..starredStyles = (v['starredStyles'] as List? ?? const [])
          .whereType<String>()
          .where(_chartStyles.contains)
          .toSet()
      ..starredFrames = (v['starredFrames'] as List? ?? const [])
          .whereType<String>()
          .toSet()
      ..source = v['source'] ?? defaultPine
      ..savedDrawings = {
        for (final e in (v['savedDrawings'] as Map? ?? {}).entries)
          e.key: [
            for (final d in e.value)
              ChartDrawing.fromJson(Map<String, dynamic>.from(d)),
          ],
      }
      ..drawings = [
        for (final l in v['lines'] as List? ?? const [])
          ChartDrawing('trendline', [
            for (final k in [0, 2])
              ChartPoint(l[k].toInt(), l[k + 1].toDouble()),
          ]),
        for (final d in v['drawings'] as List? ?? const [])
          ChartDrawing.fromJson(Map<String, dynamic>.from(d as Map)),
      ];
    pane.view.restoreViewport(v['viewport']);
  }

  void _restorePanePreferences(_Pane pane, RowData v) {
    pane
      ..frame = v['frame'] ?? pane.frame
      ..style = v['style'] ?? (v['line'] == true ? 'Line' : 'Candles')
      ..view.restorePaneFractions(v['paneSizes'])
      ..hideTrades = v['hideTrades'] == true
      ..showOtherDrawings = v['showOtherDrawings'] != false
      ..locked = v['locked'] == true
      ..snap45 = v['snap45'] == true
      ..pineBars = readPineBarLimit(v['pineBars'])
      ..grid = v['grid'] == true
      ..monochrome = v['monochrome'] != false
      ..hidden = (v['hidden'] as List? ?? []).cast<String>().toSet()
      ..disabledQt = (v['disabledQt'] as List? ?? []).cast<String>().toSet()
      ..timezone = validChartTimezone(v['timezone'])
      ..qt = QtDisplay.fromJson(v['qtDisplay'])
      ..comparisons = Map<String, bool>.from(v['comparisonSymbols'] ?? {})
      ..inputs = readStudyInputs(v['studyInputs'])
      ..moved = (v['movedStudies'] as List? ?? []).whereType<String>().toSet()
      ..activeIndicators = {
        ...(v['indicators'] as List? ?? const []).cast<String>(),
        if (v['sma'] == true) 'sma20',
      }
      ..scaleMode = ScaleMode.values.firstWhere(
        (mode) => mode.name == v['scaleMode'],
        orElse: () => ScaleMode.regular,
      )
      ..autoScale = v['autoScale'] as bool? ?? true
      ..crosshair = v['crosshair'] as bool? ?? false
      ..magnet = v['magnet'] as bool? ?? false
      ..keepDrawing = v['keepDrawing'] as bool? ?? false
      ..hideDrawings = v['hideDrawings'] as bool? ?? false
      ..pine = (v['pineEnabled'] ?? v['pine']) == true
      ..drawingTool = v['drawingTool'] ?? 'trendline'
      ..scales = Map<String, String>.from(v['scales'] ?? {});
  }

  void _restoreAnnotations({RowData? savedSession, _Pane? target}) {
    final item = target ?? p;
    final session =
        savedSession ??
        book.sessions.where((s) => s['id'] == book.activeReplayId).firstOrNull;
    if (session == null) return;
    final native = session['nativeDrawings'] as List?;
    item.savedDrawings.clear();
    item.drawings = [
      if (native != null)
        for (final d in native)
          ChartDrawing.fromJson({
            ...Map<String, dynamic>.from(d),
            'backtestSessionId': session['id'],
          })
      else
        for (final d in session['drawings'] as List? ?? [])
          ChartDrawing.fromWindowsJson({
            ...Map<String, dynamic>.from(d),
            'backtestSessionId': session['id'],
          }),
    ];
    item.undo.clear();
    item.redo.clear();
  }

  void _bookChanged() {
    for (final account in [...book.paper, ...book.sessions]) {
      for (final action in account['priceActions'] as List? ?? const []) {
        if (action['kind'] == 'alert' && action['status'] == 'triggered') {
          for (final pane in panes) {
            for (var index = 0; index < pane.drawings.length; index++) {
              final drawing = pane.drawings[index];
              if (drawing.original?['alertId'] == action['id'] &&
                  drawing.original?['alertStatus'] != 'triggered') {
                pane.drawings[index] = ChartDrawing(
                  drawing.tool,
                  drawing.points,
                  text: drawing.text,
                  color: 0xff8a9099,
                  width: drawing.width,
                  style: drawing.style,
                  locked: drawing.locked,
                  original: {...?drawing.original, 'alertStatus': 'triggered'},
                );
              }
            }
          }
        }
        if (action['status'] == 'triggered' && action['announced'] != true) {
          action['announced'] = true;
          final text = 'Alert: ${account['symbol']} at ${action['price']}';
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) message(text);
          });
        }
      }
    }
    if (book.notifyingPaper) {
      _paperSync?.edited();
      unawaited(_persistLocalWorkspace());
    } else if (!_applyingCloudAlerts) {
      save();
    }
  }

  Future<void> _syncCloudAlerts({bool manual = false}) async {
    if ((!autoSyncEnabled && !manual) ||
        _cloudAlertSyncRunning ||
        !cloudClient.signedIn ||
        !mounted || replay) {
      return;
    }
    _cloudAlertSyncRunning = true;
    final syncUserId = cloudClient.user?['id'] as String?;
    final generation = cloudClient.sessionGeneration;
    final reset = cloudClient.resetGeneration;
    bool current() => _cloudSessionIsCurrent(syncUserId, generation) &&
        cloudClient.resetGeneration == reset;
    try {
      var remote = await cloudClient.alerts();
      if (!current()) return;
      final before = jsonEncode(book.paper);
      final localPending = [
        for (final account in book.paper)
          for (final action in account['priceActions'] as List? ?? const [])
            if (action['kind'] == 'alert' &&
                action['status'] == 'pending' &&
                action['cloudAlertId'] == null)
              (account, action),
      ];
      for (final (account, action) in localPending) {
        final market = _accountMarket(account);
        if (market == null || market.provider != 'Dukascopy') continue;
        final direction = action['above'] == true ? 'above' : 'below';
        final price = (action['price'] as num).toDouble();
        final existing = remote.where((alert) {
          final remotePrice = alert['target_price'];
          return alert['status'] == 'active' &&
              alert['market_id'] == market.key &&
              alert['direction'] == direction &&
              remotePrice is num &&
              remotePrice.toDouble() == price;
        }).firstOrNull;
        if (existing != null && existing['id'] is String) {
          action['cloudAlertId'] = existing['id'];
          continue;
        }
        final result = await cloudClient.createAlert(
          instrument: market.key,
          position: direction,
          price: price,
          symbol: market.symbol,
          note: 'Synced from TVX Android',
        );
        if (!current()) return;
        action['cloudAlertId'] = result['id'];
      }
      if (localPending.isNotEmpty) remote = await cloudClient.alerts();
      if (!current()) return;
      final remoteIds = remote
          .map((alert) => alert['id'])
          .whereType<String>()
          .toSet();
      _applyingCloudAlerts = true;
      var restoredMarkers = false;
      for (final alert in remote) {
        final id = alert['id'];
        final marketId = alert['market_id'];
        final symbol = alert['symbol'];
        final direction = alert['direction'];
        final price = alert['target_price'];
        if (id is! String ||
            marketId is! String ||
            symbol is! String ||
            direction is! String ||
            price is! num) {
          continue;
        }
        final market = catalog[marketId];
        if (market == null || market.provider != 'Dukascopy') continue;
        final localAction = book.addCloudAlert(
          market: market,
          id: id,
          price: price.toDouble(),
          above: direction == 'above',
          createdAt: alert['created_at'] is String
              ? DateTime.tryParse(
                      alert['created_at'] as String,
                    )?.toUtc().toIso8601String() ??
                    DateTime.now().toUtc().toIso8601String()
              : DateTime.now().toUtc().toIso8601String(),
        );
        if (localAction != null) {
          restoredMarkers |= _ensureCloudAlertDrawing(market, localAction);
          localAction['price'] = price.toDouble();
          localAction['above'] = direction == 'above';
          final isTriggered = alert['status'] == 'triggered';
          if (isTriggered && localAction['status'] != 'triggered') {
            localAction['status'] = 'triggered';
          }
          if (localAction['status'] == 'triggered' &&
              localAction['triggeredAt'] == null &&
              alert['triggered_at'] is String) {
            localAction['triggeredAt'] = DateTime.tryParse(
              alert['triggered_at'] as String,
            )?.toUtc().toIso8601String();
          }
          final isLocallyTriggered = localAction['status'] == 'triggered';
          for (final pane in panes) {
            final index = pane.drawings.indexWhere(
              (drawing) => drawing.original?['alertId'] == localAction['id'],
            );
            if (index >= 0) {
              final drawing = pane.drawings[index];
              pane.drawings[index] = ChartDrawing(
                'hline',
                [
                  if (drawing.points.isNotEmpty)
                    ChartPoint(drawing.points.first.time, price.toDouble())
                  else
                    ChartPoint(0, price.toDouble()),
                ],
                style: 'dotted',
                color:
                    isLocallyTriggered ||
                        drawing.original?['alertStatus'] == 'triggered'
                    ? 0xff8a9099
                    : 0xffffc857,
                original: {
                  ...?drawing.original,
                  'cloudAlertId': id,
                  if (isLocallyTriggered) 'alertStatus': 'triggered',
                },
              );
            }
          }
        }
      }
      for (final account in book.paper) {
        final actions = account['priceActions'] as List? ?? const [];
        for (final action in [...actions]) {
          if (action['cloudAlertId'] is String &&
              !remoteIds.contains(action['cloudAlertId']) &&
              action['status'] != 'triggered') {
            for (final pane in panes) {
              pane.replaceDrawings([
                for (final drawing in pane.drawings)
                  if (drawing.original?['alertId'] != action['id']) drawing,
              ]);
            }
            book.removeAction(account, action);
          }
        }
      }
      if (restoredMarkers || before != jsonEncode(book.paper)) {
        _bookChanged();
        if (mounted) setState(() {});
        _applyingCloudAlerts = false;
        await _persistLocalWorkspace(requireDurable: manual);
      }
    } catch (error) {
      if (manual) rethrow;
      debugPrint('TVX cloud alert sync failed (${error.runtimeType})');
    } finally {
      _applyingCloudAlerts = false;
      _cloudAlertSyncRunning = false;
    }
  }

  static const _cloudPaneKeys = {
    'frame', 'style', 'paneSizes', 'drawingTool', 'scales', 'hideTrades',
    'showOtherDrawings', 'locked', 'grid', 'monochrome', 'hidden', 'indicators',
    'studyInputs', 'movedStudies', 'comparisonSymbols', 'disabledQt',
    'qtDisplay', 'scaleMode', 'timezone', 'autoScale', 'crosshair', 'magnet',
    'keepDrawing', 'hideDrawings', 'snap45', 'pineBars', 'pineEnabled',
  };

  Map<String, dynamic> _cloudSettings(Map value) {
    final source = value['settings'] is Map ? value['settings'] as Map : value;
    final rawPanes = source['panes'] ?? source['charts'];
    final chartSettings = <String, dynamic>{};
    final legacy = <String, Set<String>>{};
    if (rawPanes is List) {
      for (final (index, raw) in rawPanes.indexed) {
        if (raw is! Map) continue;
        chartSettings['$index'] = {
          for (final key in _cloudPaneKeys)
            if (raw.containsKey(key)) key: raw[key],
        };
        if (raw['starredFrames'] is List) {
          legacy.putIfAbsent('timeframes', () => <String>{})
              .addAll((raw['starredFrames'] as List).whereType<String>());
        }
        if (raw['starredStyles'] is List) {
          legacy.putIfAbsent('chartStyles', () => <String>{})
              .addAll((raw['starredStyles'] as List).whereType<String>());
        }
      }
    } else if (rawPanes is Map) {
      for (final index in const ['0', '1', '2', '3']) {
        final raw = rawPanes[index];
        if (raw is Map) {
          chartSettings[index] = {
            for (final key in _cloudPaneKeys)
              if (raw.containsKey(key)) key: raw[key],
          };
        }
      }
    }
    final rawRecords = source['records'];
    final favorites = value['globalFavorites'] ?? source['globalFavorites'];
    if (rawRecords is Map && rawRecords['tvx_starred_drawing_tools_v1'] is String) {
      try {
        final tools = jsonDecode(rawRecords['tvx_starred_drawing_tools_v1']);
        if (tools is List) legacy['drawingTools'] = tools.whereType<String>().toSet();
      } on FormatException {
        debugPrint('TVX ignored malformed legacy drawing favorites');
      }
    }
    return {
      if (rawPanes is Map || rawPanes is List) 'panes': chartSettings,
      if (rawRecords is Map)
        'records': {
          for (final entry in rawRecords.entries)
            if (entry.key is String && entry.value is String &&
                _isPortableCloudRecord(entry.key as String))
              entry.key as String: entry.value as String,
        },
      if (favorites is Map || legacy.isNotEmpty)
        'globalFavorites': {
          for (final key in const ['timeframes', 'chartStyles', 'drawingTools'])
            if ((favorites is Map && favorites[key] is List) || legacy.containsKey(key))
              key: (favorites is Map && favorites[key] is List
                  ? (favorites[key] as List).whereType<String>().toSet()
                  : legacy[key]!).toList()..sort(),
        },
    };
  }

  RowData _captureCloudSettings([_WorkspaceIssues? issues]) => _workspaceProjection({
    'backtests': book.sessions,
    'charts': [for (final pane in _workspacePanes) pane.json()],
    'activePane': _liveWorkspace?.active ?? active,
    'layout': _liveWorkspace?.layout ?? layout,
    'watchlists': watchlists.map((name, keys) => MapEntry(name, keys.toList())),
    'listName': listName,
    'watch': pinned.toList(),
    'customMarkets': customMarkets.values.map((market) => market.toJson()).toList(),
    'savedLayouts': savedLayouts,
    'scripts': scripts,
    'records': records,
    'globalFavorites': {
      'timeframes': _starredFrames.toList(),
      'chartStyles': _starredStyles.toList(),
      'drawingTools': starredDrawingTools.toList(),
    },
  }, issues: issues, local: true);

  void _applyCloudSettings(Map<String, dynamic> settings, {bool initialize = false}) {
    final incoming = settings['charts'] as List? ?? const [];
    final markets = <String, Instrument>{};
    for (final raw in settings['customMarkets'] as List? ?? const []) {
      final market = Instrument.fromJson(raw);
      if (market == null) throw const FormatException('Invalid cloud market');
      markets[market.key] = market;
    }
    final available = settings.containsKey('customMarkets')
        ? {for (final market in widget.app.markets) market.key: market, ...markets}
        : catalog;
    final staged = [if (initialize) for (final raw in incoming.take(4)) _nativePane(raw, available)];
    final lists = <String, Set<String>>{
      for (final entry in (settings['watchlists'] as Map? ?? const {}).entries)
        entry.key as String: Set<String>.from(entry.value as List),
    };
    final layoutsByName = <String, RowData>{
      for (final entry in (settings['savedLayouts'] as Map? ?? const {}).entries)
        entry.key as String: Map<String, dynamic>.from(entry.value as Map),
    };
    final sources = Map<String, String>.from(settings['scripts'] as Map? ?? const {});
    if (settings['backtests'] case final List sessions) {
      final existing = {for (final row in book.sessions) row['id']: row};
      final restored = <RowData>[];
      for (final row in sessions.cast<RowData>()) {
        final previous = existing[row['id']];
        restored.add(previous != null && cloudSettingsEqual(portableBacktest(previous), row)
            ? previous : row);
      }
      book.sessions..clear()..addAll(restored);
    }
    if (settings.containsKey('customMarkets')) {
      customMarkets..clear()..addAll(markets);
      catalog..clear()..addAll(available);
    }
    if (settings.containsKey('scripts')) scripts..clear()..addAll(sources);
    if (settings.containsKey('savedLayouts')) savedLayouts..clear()..addAll(layoutsByName);
    final watchChanged = lists.isNotEmpty && (settings['listName'] != listName ||
        !cloudSettingsEqual(settings['watchlists'], {
          for (final entry in watchlists.entries) entry.key: entry.value.toList(),
        }));
    if (lists.isNotEmpty) {
      watchlists..clear()..addAll(lists);
      listName = lists.containsKey(settings['listName']) ? settings['listName'] as String : lists.keys.first;
    }
    if (incoming.isNotEmpty && !_workspacePanes.any((pane) => pane.offline)) {
      if (staged.isNotEmpty && _liveWorkspace == null) {
        panes..clear()..addAll(staged);
        if (layouts.containsKey(settings['layout'])) layout = settings['layout'] as String;
        if (count > panes.length) layout = 'Single';
        active = (settings['activePane'] as int? ?? active).clamp(0, count - 1);
      } else {
        for (final (index, pane) in _workspacePanes.take(incoming.length).indexed) {
          final shared = _sharedPreferences(incoming[index]);
          final current = {...pane.settingsJson(), 'source': pane.source, 'pine': pane.pine};
          if (shared.entries.every((entry) => cloudSettingsEqual(current[entry.key], entry.value))) continue;
          _restorePanePreferences(pane, {...current, ...shared});
          pane.source = shared['source'] ?? pane.source;
          if (pane.bars.isNotEmpty) unawaited(_indicators(pane));
        }
      }
      _mirrorDrawings(_drawingGroups(incoming));
    }
    final cloudRecords = settings['records'];
    if (cloudRecords is Map) {
      records.removeWhere((key, _) => _isPortableCloudRecord(key));
      records.addAll(Map<String, String>.from(cloudRecords));
      _applyWorkspacePreferences();
    }
    final favorites = settings['globalFavorites'] as Map? ?? const {};
    if (favorites['timeframes'] case final List frames) {
      _starredFrames..clear()..addAll(frames.whereType<String>());
    }
    if (favorites['chartStyles'] case final List styles) {
      _starredStyles..clear()..addAll(styles.whereType<String>().where(_chartStyles.contains));
    }
    _bindStars();
    if (favorites['drawingTools'] is List) {
      starredDrawingTools
        ..clear()
        ..addAll((favorites['drawingTools'] as List).whereType<String>()
            .where((id) => drawingToolCatalog.any((tool) => tool.id == id)));
      if (starredDrawingTools.isNotEmpty || records.containsKey('tvx_starred_drawing_tools_v1')) {
        records['tvx_starred_drawing_tools_v1'] = jsonEncode(starredDrawingTools.toList()..sort());
      }
    }
    if (watchChanged && (tab == 0 || tab == 2)) _refresh();
  }

  bool _cloudRefreshPending = false;

  void _updateCloudConnection() {
    if (paused || (!autoSyncEnabled && cloudClient.user?['paperSync'] != 1) || _workspaceSyncUserId == null ||
        !cloudClient.signedIn) {
      cloudClient.disconnectUpdates();
      return;
    }
    cloudClient.connectUpdates(() {
      if (_cloudRefreshRunning) {
        _cloudRefreshPending = true;
      } else {
        unawaited(_refreshCloud());
      }
    });
  }

  Future<void> _refreshCloud() async {
    if (!mounted || paused || !cloudClient.signedIn ||
        _cloudRefreshRunning) {
      return;
    }
    final accountId = _activeWorkspaceUserId;
    final generation = cloudClient.sessionGeneration;
    _cloudRefreshRunning = true;
    unawaited(_paperSync?.sync());
    try {
      if (!autoSyncEnabled) {
        try {
          final user = await cloudClient.me();
          if (_cloudSessionIsCurrent(accountId, generation) && user['id'] == accountId) {
            await _acceptReset(user);
          }
        } catch (_) {
          return;
        }
        return;
      }
      await syncWorkspace(hydrate: true);
      if (_cloudSessionIsCurrent(accountId, generation)) await _syncCloudAlerts();
    } finally {
      _cloudRefreshRunning = false;
      if (_cloudRefreshPending) {
        _cloudRefreshPending = false;
        unawaited(_refreshCloud());
      }
    }
  }

  @visibleForTesting
  Future<void> syncWorkspace({bool manual = false, bool hydrate = false}) =>
      _cloudWorkspaceSyncTimer.request(manual: manual, hydrate: hydrate);

  Future<void> _performCloudWorkspaceSync({
    bool manual = false,
    bool hydrate = false,
  }) async {
    final accountId = _activeWorkspaceUserId;
    if (accountId == null || !mounted) return;
    final generation = cloudClient.sessionGeneration;
    final wasDirty = _workspaceSyncQueue.isDirty(accountId);
    final ticket = _workspaceSyncQueue.begin(accountId);
    bool current() => _workspaceSyncQueue.isCurrent(ticket) &&
        _cloudSessionIsCurrent(accountId, generation);
    try {
      await _finishResetWrite();
      if (!current()) return;
      final localIssues = _WorkspaceIssues();
      final fingerprint = jsonEncode(_captureCloudSettings(localIssues));
      if (!manual && !hydrate && !wasDirty &&
          fingerprint == _lastCloudWorkspaceFingerprint) {
        return;
      }
      final local = jsonDecode(fingerprint) as RowData;
      if (manual) _workspaceMessage('Downloading workspace…');
      if (wasDirty || manual)
        await _persistLocalWorkspace(requireDurable: true);
      if (!current()) return;
      final base = _cloudWorkspaceBase;
      for (var attempt = 0; attempt < 3; attempt++) {
        final response = await cloudClient.workspace(
          cached: attempt == 0 ? base : null,
        );
        if (!current() || (!manual && !autoSyncEnabled)) return;
        final revision = response['revision'];
        final raw = response['payload'];
        if (revision is! int || revision < 0 || raw is! Map) {
          throw const FormatException('Invalid cloud settings response');
        }
        if (await _acceptReset(response)) {
          if (_cloudSessionIsCurrent(accountId, generation)) {
            await _performCloudWorkspaceSync(manual: manual, hydrate: true);
          }
          return;
        }
        if (!current()) return;
        if (response['unchanged'] == true && !wasDirty &&
            !_workspaceSyncQueue.hasNewEdits(ticket) && !manual &&
            fingerprint == _lastCloudWorkspaceFingerprint) {
          _workspaceSynced();
          return;
        }
        final issues = _WorkspaceIssues();
        final remote = _workspaceProjection(raw, issues: issues);
        final prior = base == null
            ? _firstPullBase(local, remote)
            : _workspaceProjection({
                ...base,
                if (base['charts'] is List && base['charts'].length > 4)
                  'charts': (base['charts'] as List).take(4).toList(),
              }, issues: _WorkspaceIssues());
        void conflict() => message('Backtest conflict saved. Review copies in Backtest dashboard.');
        final preserveActive = replay && book.activeReplayId != null;
        final merged = revision == 0 ? Map<String, dynamic>.from(local)
            : !wasDirty && !preserveActive ? <String, dynamic>{...local, ...remote}
            : _mergeWorkspace(local, remote, prior, onBacktestConflict: conflict);
        merged['backtests'] ??= local['backtests'];
        if (preserveActive) {
          final currentSession = (local['backtests'] as List).where((row) => row['id'] == book.activeReplayId).firstOrNull;
          final sessions = merged['backtests'] as List;
          final incoming = sessions.where((row) => row['id'] == book.activeReplayId).firstOrNull;
          if (currentSession != null && !cloudSettingsEqual(currentSession, incoming)) {
            final copies = TradingBook()..sessions.addAll([for (final row in sessions) if (row != incoming) row, currentSession]);
            if (incoming != null) copies.sessions.addAll(copies.previewSessions([incoming]));
            merged['backtests'] = copies.sessions;
            conflict();
          }
        }
        if (issues.sections.contains('backtests') && local['backtests'] is List) {
          final sessions = merged['backtests'] as List;
          final ids = {for (final row in sessions) row['id']};
          merged['backtests'] = [...sessions, for (final row in local['backtests'])
            if (!ids.contains(row['id'])) row];
        }
        if (_workspacePanes.any((pane) => pane.offline) && !cloudSettingsEqual(local['charts'], remote['charts'])) {
          issues.reject('charts', 'Charts paused while an offline chart is open');
        }
        if (merged['watchlists'] is Map) {
          merged['watch'] = merged['watchlists'][merged['listName']] ?? [];
        }
        var acknowledged = Map<String, dynamic>.from(raw);
        final outgoing = Map<String, dynamic>.from(merged);
        issues.preserve(outgoing, remote);
        localIssues.preserve(outgoing, remote);
        final repair =
            issues.repairCharts &&
            !issues.sections.contains('charts') &&
            !issues.sections.contains('savedLayouts') &&
            localIssues.sections.isEmpty;
        if (issues.repairCharts && !repair) {
          issues.reject('charts', 'Chart recovery pending');
        }
        if (revision == 0 ||
            repair ||
            ((wasDirty || preserveActive) &&
                !cloudSettingsEqual(outgoing, remote))) {
          try {
            issues.preserve(outgoing, raw);
            localIssues.preserve(outgoing, raw);
            final saved = await cloudClient.saveWorkspace(
              revision: revision,
              payload: {
                'version': 1,
                if (repair && !wasDirty) ...{
                  ...raw,
                  'charts': outgoing['charts'],
                  'savedLayouts': outgoing['savedLayouts'],
                  'activePane': outgoing['activePane'] ?? 0,
                  if (outgoing.containsKey('globalFavorites'))
                    'globalFavorites': outgoing['globalFavorites'],
                } else
                  ...outgoing,
              },
            );
            if (!current()) return;
            if ((saved['resetGeneration'] ?? 0) !=
                cloudClient.resetGeneration) {
              throw TvxCloudException(412);
            }
            acknowledged = Map<String, dynamic>.from(saved['payload'] as Map);
            if (saved['revision'] is! int)
              throw const FormatException('Invalid revision');
          } on TvxCloudException catch (error) {
            if (!current()) return;
            if (![409, 412].contains(error.statusCode) || attempt == 2) rethrow;
            continue;
          }
        }
        if (!current()) return;
        if (manual) _workspaceMessage('Applying workspace…');
        final changed = _workspaceSyncQueue.hasNewEdits(ticket);
        final latest = changed ? _captureCloudSettings(localIssues) : local;
        final next = changed ? _mergeWorkspace(latest, merged, local, onBacktestConflict: conflict) : merged;
        localIssues.preserve(next, const {});
        final needsApply = !cloudSettingsEqual(latest, next);
        final initialize = base == null && prior.containsKey('charts') &&
            !changed && tab != 1 && !choosing && !_hasLocalView;
        if (needsApply) setState(() => _applyCloudSettings(next, initialize: initialize));
        final problems = {...issues.reasons, ...localIssues.reasons};
        final applied = _captureCloudSettings();
        final settled = !changed && problems.isEmpty;
        final newBase = jsonDecode(jsonEncode(acknowledged)) as RowData;
        if (wasDirty && problems.isNotEmpty) {
          issues.preserve(newBase, base ?? const {});
          localIssues.preserve(newBase, base ?? const {});
        }
        if (needsApply || changed || wasDirty || _lastCloudWorkspaceFingerprint == null ||
            !cloudSettingsEqual(newBase, base)) {
          await _persistLocalWorkspace(requireDurable: true, cloudBase: newBase, synced: settled);
          if (!current()) return;
        }
        _cloudWorkspaceBase = newBase;
        _lastCloudWorkspaceFingerprint = null;
        if (settled && _workspaceSyncQueue.acknowledge(ticket)) {
          _lastCloudWorkspaceFingerprint = jsonEncode(applied);
          _workspaceSynced();
        } else {
          final status = problems.isEmpty
              ? 'New edits pending sync'
              : 'Partially synced — ${problems.join('; ')}. Retry sync.';
          _workspaceMessage(status);
        }
        return;
      }
    } catch (error) {
      if (!current() && error is TvxCloudException && error.statusCode == 412)
        return;
      if (current()) {
        _lastCloudWorkspaceFingerprint = null;
        if (wasDirty) _workspaceSyncQueue.markDirty(accountId);
        final reason = error is TvxCloudException
            ? 'HTTP ${error.statusCode}'
            : error is FormatException
            ? 'invalid workspace data'
            : 'could not download or save changes';
        _workspaceMessage('Sync failed — $reason. Retry sync.');
      }
      debugPrint('TVX cloud settings sync failed (${error.runtimeType})');
      if (manual) rethrow;
    }
  }

  bool _ensureCloudAlertDrawing(Instrument market, RowData action) {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final price = (action['price'] as num).toDouble();
    var added = false;
    for (final pane in panes.where((item) => item.m.key == market.key)) {
      if (pane.drawings.any((drawing) => drawing.original?['alertId'] == action['id'])) {
        continue;
      }
      pane.drawings.add(ChartDrawing(
        'hline',
        [ChartPoint(now, price)],
        color: 0xffffc857,
        style: 'dotted',
        original: {
          'alert': true,
          'alertId': action['id'],
          'cloudAlertId': action['cloudAlertId'],
        },
      ));
      added = true;
    }
    return added;
  }

  void _captureReplay() {
    if (!replay || book.activeReplayId == null) return;
    final id = book.activeReplayId!;
    final owned = p.drawings.where((d) => d.sessionId == id).toList();
    final session = book.sessions.firstWhere((s) => s['id'] == id);
    session['drawings'] = [
      for (final (i, d) in owned.indexed)
        d.windows('mobile-$id-$i', p.m.symbol, p.frame),
    ];
    book.captureReplaySession(
      id,
      chartState: {
        ...(p.json()..remove('drawings')..remove('savedDrawings')),
        'historyBefore': p.historyBefore,
        'historyExhausted': p.historyExhausted,
        'comparisonBars': {
          for (final e in p.comparisonBars.entries)
            e.key: [for (final b in e.value) _candleRow(b)],
        },
        if (p.replayViewUntil != null)
          'replayView': {
            'frame': _chartFrame(p),
            'bars': [for (final b in p.replayViewBars) _candleRow(b)],
            'until': p.replayViewUntil,
            'before': p.replayViewBefore,
            'exhausted': p.replayViewExhausted,
            'comparisons': {
              for (final e in p.replayComparisons.entries)
                e.key: [for (final b in e.value) _candleRow(b)],
            },
          },
        'undoDrawings': [
          for (final step in p.undo) [for (final d in step) d.toJson()],
        ],
        'redoDrawings': [
          for (final step in p.redo) [for (final d in step) d.toJson()],
        ],
      },
      replayData: {
        'bars': replaySnapshot ??= [for (final b in p.bars) _candleRow(b)],
        'cursor': cursor,
        'offline': p.offline,
        'csvId': p.csvId,
        'speed': speed,
        'forwardAfter': _forwardAfter,
        'closedOnly': true,
        'dynamicClock': p.dynamicClock,
        'candleFrames': {
          for (final e in p.observationFrames.entries) '${e.key}': e.value,
        },
        if (p.dynamicClock) 'reviewCutoff': _replayClock(p),
        if (p.dynamicClock && book.reviewing && p.reviewFrame != null)
          'reviewObservation': {
            'frame': p.reviewFrame,
            'bars': [for (final b in p.reviewBars) _candleRow(b)],
          },
      },
      nativeDrawings: [
        for (final d in owned) {...?d.original, ...d.toJson()},
      ],
    );
  }

  bool _sameCandleRow(List a, List b) =>
      a.length == b.length &&
      List.generate(a.length, (i) => a[i] == b[i]).every((same) => same);

  List<num> _candleRow(Candle b) => [
    b.time,
    b.open,
    b.high,
    b.low,
    b.close,
    b.volume,
  ];

  void save() {
    _bindStars();
    if (_activeWorkspaceUserId != null && _liveWorkspace == null) _shareLocalDrawings();
    _captureReplay();
    if (!replay) replaySnapshot = null;
    final accountId = _activeWorkspaceUserId;
    if (accountId != null) _workspaceSyncQueue.markDirty(accountId);
    unawaited(_persistLocalWorkspace());
    _cloudWorkspaceSyncTimer.schedule();
  }

  RowData _localSnapshot() => {
    'watch': pinned.toList(),
    'watchlists': watchlists.map((name, keys) => MapEntry(name, keys.toList())),
    'listName': listName,
    'savedLayouts': savedLayouts,
    'customMarkets': customMarkets.values.map((market) => market.toJson()).toList(),
    'scripts': scripts,
    'layout': _liveWorkspace?.layout ?? layout,
    'active': _liveWorkspace?.active ?? active,
    'panes': _workspacePanes.map((pane) => pane.json()).toList(),
    'records': records,
    'book': book.toWorkspaceJson(),
    if (_activeWorkspaceUserId != null) 'paperSync': _paperState,
  };

  Future<void> _persistLocalWorkspace({bool requireDurable = false, RowData? cloudBase, bool synced = false}) async {
    final accountId = _activeWorkspaceUserId;
    final reset = cloudClient.resetGeneration;
    final snapshot = _localSnapshot();
    final accountWorkspaces = Map<String, dynamic>.from(_accountWorkspaces);
    if (accountId is String) {
      saveAccountWorkspaceSnapshot(accountWorkspaces, accountId, {
        ...snapshot,
        'resetGeneration': reset,
        'workspaceDirty': !synced && _workspaceSyncQueue.isDirty(accountId),
        if (cloudBase != null || _cloudWorkspaceBase != null) 'cloudBase': cloudBase ?? _cloudWorkspaceBase,
      });
    }
    try {
      await widget.app.store?.write({
        ...snapshot,
        if (accountId != null) 'workspaceOwner': accountId,
        if (_guestWorkspace != null) 'guestWorkspace': _guestWorkspace,
        'accountWorkspaces': accountWorkspaces,
        'telegramPromptShown': _telegramPromptShown,
        if (replay)
          'replay': {
            'cursor': cursor,
            'offline': p.offline,
            'csvId': p.csvId,
            'bars': replaySnapshot ??= [
              for (final b in p.bars)
                [b.time, b.open, b.high, b.low, b.close, b.volume],
            ],
          },
      });
      if (accountId != null && accountId == _activeWorkspaceUserId &&
          reset == cloudClient.resetGeneration) {
        _accountWorkspaces = accountWorkspaces;
      }
    } catch (_) {
      message('Could not save workspace. Retry before logging out.');
      if (requireDurable) rethrow;
    }
  }

  void _applyWorkspacePreferences() {
    _restoreDrawingTemplates();
    _economicCalendarCurrencies = validCalendarCurrencies(
      records['tv_economic_calendar_currencies_v1']?.split(','),
    );
    DisplayScaleHost.controllerOf(context).value = parseDisplayScale(records[displayScaleRecordKey]);
  }

  bool _hasLocalView = false;

  void _restoreAccountSnapshot(Map snapshot) {
    _restoreLivePanes();
    cursor = null;
    choosing = selectingReplayCandle = false;
    final autoSync = records[_autoSyncRecord];
    watchlists.clear();
    listName = snapshot['listName'] is String
        ? snapshot['listName'] as String
        : 'Watchlist';
    final storedWatchlists = snapshot['watchlists'] as Map? ?? const {};
    for (final entry in storedWatchlists.entries) {
      if (entry.key is String && entry.value is List) {
        watchlists[entry.key as String] = (entry.value as List)
            .whereType<String>()
            .toSet();
      }
    }
    watchlists.putIfAbsent(listName, () => <String>{});
    savedLayouts
      ..clear()
      ..addAll(
        (snapshot['savedLayouts'] as Map? ?? const {}).map(
          (key, value) =>
              MapEntry(key as String, Map<String, dynamic>.from(value as Map)),
        ),
      );
    scripts
      ..clear()
      ..addAll(
        Map<String, String>.from(snapshot['scripts'] as Map? ?? const {}),
      );
    catalog
      ..clear()
      ..addAll({for (final market in widget.app.markets) market.key: market});
    customMarkets.clear();
    for (final raw in snapshot['customMarkets'] as List? ?? const []) {
      final market = Instrument.fromJson(raw);
      if (market != null) {
        customMarkets[market.key] = catalog[market.key] = market;
      }
    }
    records
      ..clear()
      ..addAll(
        Map<String, String>.from(snapshot['records'] as Map? ?? const {}),
      );
    if (autoSync != null) records[_autoSyncRecord] = autoSync;
    starredDrawingTools.clear();
    final stars = records['tvx_starred_drawing_tools_v1'];
    if (stars != null) {
      try {
        starredDrawingTools.addAll((jsonDecode(stars) as List).whereType<String>());
      } catch (_) {}
    }
    _applyWorkspacePreferences();
    if (snapshot['book'] is Map) {
      book.restore(Map<String, dynamic>.from(snapshot['book'] as Map));
    } else {
      book.restore(TradingBook().toWorkspaceJson());
    }
    final rawPanes = snapshot['panes'] as List? ?? const [];
    _hasLocalView = rawPanes.isNotEmpty;
    final restored = <_Pane>[];
    for (final raw in rawPanes.take(4)) {
      if (raw is! Map) continue;
      try {
        restored.add(_nativePane(Map<String, dynamic>.from(raw), catalog));
      } catch (_) {}
    }
    panes
      ..clear()
      ..addAll(restored.isNotEmpty ? restored : [_Pane(overview.first)]);
    _bindStars(restore: true);
    _shareLocalDrawings();
    layout = layouts.containsKey(snapshot['layout'])
        ? snapshot['layout'] as String
        : 'Single';
    if (count > panes.length) layout = 'Single';
    active = (snapshot['active'] as int? ?? 0).clamp(0, count - 1);
  }

  void _showTelegramWelcome() {
    if (_telegramPromptShown || !mounted) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Stay in the loop'),
        content: const Text(
          'Join the TVX Telegram channel for release notes, market updates and app news.',
        ),
        actions: [
          TextButton(
            onPressed: () => _openExternalLink(_telegramChannelUrl),
            child: const Text('Join on Telegram'),
          ),
          FilledButton(
            onPressed: () {
              _telegramPromptShown = true;
              save();
              Navigator.pop(ctx);
            },
            child: const Text('Okay'),
          ),
        ],
      ),
    );
  }

  void change(VoidCallback fn) {
    setState(fn);
    save();
  }

  bool _cloudSessionIsCurrent(String? accountId, int generation) =>
      mounted && cloudClient.signedIn &&
      generation == cloudClient.sessionGeneration &&
      accountId == cloudClient.user?['id'] &&
      accountId == _activeWorkspaceUserId;

  Future<void> signedInCloudAccount() async {
    final accountId = cloudClient.user?['id'] as String?;
    final generation = cloudClient.sessionGeneration;
    _activeWorkspaceUserId = accountId;
    final cached = accountWorkspaceSnapshot(_accountWorkspaces, accountId);
    _cloudWorkspaceBase = cached?['cloudBase'] is Map
        ? Map<String, dynamic>.from(cached!['cloudBase'] as Map)
        : null;
    _restoreAccountSnapshot(cached ?? const <String, dynamic>{});
    if (mounted) setState(() {});
    await _acceptReset(cloudClient.user!);
    if (!_cloudSessionIsCurrent(accountId, generation)) return;
    if (_paperSync == null) _startPaper();
    if (!autoSyncEnabled) return;
    await syncWorkspace(hydrate: true);
    if (!_cloudSessionIsCurrent(accountId, generation)) return;
    await _syncCloudAlerts();
  }

  Future<void>? _resetWrite;
  bool _resetNeedsSave = false;

  Future<bool> _acceptReset(Map response) async {
    final account = _activeWorkspaceUserId;
    final next = response['resetGeneration'] ?? 0;
    if (next is! int || next < cloudClient.resetGeneration) {
      throw const FormatException('Stale account generation');
    }
    if (account == null || account != cloudClient.user?['id']) return false;
    if (next == cloudClient.resetGeneration) {
      await _finishResetWrite();
      return false;
    }
    _stopPaper();
    _paperState = {};
    cloudClient.resetGeneration = next;
    _workspaceSyncQueue.discard(account);
    _cloudWorkspaceSyncTimer.cancel();
    _cloudWorkspaceBase = null;
    _lastCloudWorkspaceFingerprint = null;
    _accountWorkspaces.remove(account);
    play?.cancel();
    setState(() {
      cursor = null;
      replaySnapshot = null;
      _backtestSettings = null;
      _forwardAfter = null;
      choosing = selectingReplayCandle = false;
      _restoredPositions.clear();
      _restoreAccountSnapshot(const {});
    });
    _resetNeedsSave = true;
    _resetWrite = null;
    await _finishResetWrite();
    if (mounted && account == _activeWorkspaceUserId) _startPaper();
    return true;
  }

  Future<void> _finishResetWrite() async {
    if (!_resetNeedsSave) return;
    final pending = _resetWrite;
    if (pending != null) return pending;
    _workspaceMessage('Saving account reset…');
    final write = _persistLocalWorkspace(requireDurable: true);
    _resetWrite = write;
    bool current() => mounted && identical(_resetWrite, write);
    try {
      await write;
      if (current()) {
        _resetNeedsSave = false;
        _workspaceMessage('Account data reset. Login and Telegram link kept.');
        _refresh();
      }
    } catch (_) {
      if (current())
        _workspaceMessage(
          'Cloud reset complete. Local save failed. Retry sync.',
        );
      rethrow;
    } finally {
      if (current()) _resetWrite = null;
    }
  }

  Future<void> resetAccountData(String password, String confirmation) async {
    final account = _activeWorkspaceUserId;
    final session = cloudClient.sessionGeneration;
    if (account == null || !_cloudSessionIsCurrent(account, session)) return;
    final expected = cloudClient.resetGeneration + 1;
    final response = await cloudClient.resetAccount(password, confirmation);
    if (!_cloudSessionIsCurrent(account, session)) return;
    if (response['resetGeneration'] != expected || response['revision'] is! int) {
      throw const FormatException('Reset not acknowledged');
    }
    await _acceptReset(response);
  }

  Future<void> signOutCloudAccount() async {
    await _paperSync?.release();
    await _persistLocalWorkspace(requireDurable: true);
    await cloudClient.logout();
    _activeWorkspaceUserId = null;
    _lastCloudWorkspaceFingerprint = null;
    _cloudWorkspaceBase = null;
    if (mounted) {
      setState(() {
        cloudUser = null;
        play?.cancel();
        cursor = null;
        replaySnapshot = null;
        choosing = selectingReplayCandle = false;
        _restoreAccountSnapshot(_guestWorkspace ?? const {});
        _guestActive = true;
      });
    }
  }

  Future<void> manualSyncCloudWorkspace() async {
    final accountId = _activeWorkspaceUserId;
    final generation = cloudClient.sessionGeneration;
    await syncWorkspace(manual: true);
    if (_cloudSessionIsCurrent(accountId, generation)) {
      await _syncCloudAlerts(manual: true);
    }
  }

  Future<void> cloudAccount() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CloudAccountScreen(
          client: cloudClient,
          workspace: _captureCloudSettings,
          workspaceStatus: workspaceStatus,
          paperPanel: _paperPanel(),
          avatarStyle: avatarStyle,
          onAvatarStyleChanged: (style) {
            setState(() => records['tvx_avatar_style_v1'] = style);
            save();
          },
          onRestore: (_) => manualSyncCloudWorkspace(),
          onSessionChanged: (user) {
            if (user?['id'] != cloudClient.user?['id']) return;
            _activeWorkspaceUserId = user?['id'] as String?;
            if (mounted) setState(() => cloudUser = user);
          },
          onSignedIn: signedInCloudAccount,
          onSignedOut: signOutCloudAccount,
          onManualSync: manualSyncCloudWorkspace,
          onReset: resetAccountData,
          autoSyncEnabled: autoSyncEnabled,
          onAutoSyncChanged: (enabled) {
            setState(() {
              records[_autoSyncRecord] = enabled ? 'true' : 'false';
            });
            unawaited(_persistLocalWorkspace());
            _updateCloudConnection();
            if (enabled && cloudClient.signedIn) {
              unawaited(() async {
                await _refreshCloud();
              }());
            }
          },
        ),
      ),
    );
  }

  Widget alertsOrders() {
    final accounts = [...book.paper, ...book.sessions];
    final rows = <(RowData, RowData, bool)>[];
    for (final account in accounts) {
      final isReplay = book.sessions.contains(account);
      for (final action in account['priceActions'] as List? ?? const []) {
        rows.add((account, action, isReplay));
      }
    }
    rows.sort(
      (left, right) => (right.$2['createdAt'] as String? ?? '').compareTo(
        left.$2['createdAt'] as String? ?? '',
      ),
    );
    final hasAlerts =
        cloudClient.signedIn || rows.any((row) => row.$2['kind'] == 'alert');
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Alerts & Orders',
          style: TextStyle(fontSize: 25, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        const Text(
          'Paper and replay items · active and history',
          style: TextStyle(color: TerminalColors.muted),
        ),
        const SizedBox(height: 16),
        if (hasAlerts)
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.delete_sweep_outlined),
              label: const Text('Clear all alerts'),
              onPressed: _confirmClearAllAlerts,
            ),
          ),
        if (rows.isEmpty)
          const Card(child: ListTile(title: Text('No alerts or orders yet'))),
        for (final (account, action, isReplay) in rows)
          Card(
            child: ListTile(
              leading: Icon(
                action['kind'] == 'alert'
                    ? Icons.notifications_outlined
                    : Icons.receipt_long_outlined,
              ),
              title: Text(
                '${action['kind']} · ${account['symbol']} @ ${action['price']}',
              ),
              subtitle: Text(
                '${account['label']} · ${action['timeframe']} · ${isReplay ? 'Replay' : 'Paper'} · ${action['status']}',
              ),
              onTap: action['kind'] == 'alert' && !isReplay
                  ? () {
                      final market = _accountMarket(account);
                      if (market == null) {
                        message('Instrument unavailable');
                        return;
                      }
                      open(market, frame: account['timeframe'] as String?);
                    }
                  : null,
              trailing: IconButton(
                tooltip: 'Delete',
                icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                onPressed: () async {
                  final id = action['id'];
                  if (!isReplay &&
                      action['kind'] == 'limit' &&
                      action['status'] == 'pending') {
                    final market = _accountMarket(account);
                    if (market == null) {
                      message('Instrument unavailable');
                      return;
                    }
                    await _cancelPaperLimit(market, account['timeframe'], id);
                    return;
                  }
                  if (action['kind'] == 'alert') {
                    final cloudId =
                        action['cloudAlertId'] ??
                        panes.expand((pane) => pane.drawings)
                            .where((d) => d.original?['alertId'] == id)
                            .firstOrNull
                            ?.original?['cloudAlertId'];
                    if (cloudId is String && cloudClient.signedIn) {
                      final accountId = _activeWorkspaceUserId;
                      final generation = cloudClient.sessionGeneration;
                      try {
                        await cloudClient.deleteAlert(cloudId);
                      } catch (error) {
                        if (_cloudSessionIsCurrent(accountId, generation)) {
                          message('Could not delete cloud alert: $error');
                        }
                        return;
                      }
                      if (!_cloudSessionIsCurrent(accountId, generation)) return;
                    }
                    for (final pane in panes) {
                      pane.replaceDrawings([
                        for (final d in pane.drawings)
                          if (d.original?['alertId'] != id) d,
                      ]);
                    }
                  }
                  try {
                    book.removeAction(account, action);
                    save();
                    if (mounted) setState(() {});
                  } catch (error) {
                    message('$error');
                  }
                },
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _confirmClearAllAlerts() async {
    final generation = cloudClient.sessionGeneration;
    final reset = cloudClient.resetGeneration;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear all alerts?'),
        content: Text(
          cloudClient.signedIn
              ? 'This permanently removes all alerts from this app and your TVX account on the server. Orders and positions are not affected.'
              : 'This removes all alerts from this app, including replay alerts. Orders and positions are not affected.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep alerts'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear all'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || reset != cloudClient.resetGeneration ||
        generation != cloudClient.sessionGeneration) return;
    try {
      if (cloudClient.signedIn) await cloudClient.clearAlerts();
      if (!mounted || generation != cloudClient.sessionGeneration || reset != cloudClient.resetGeneration) return;
      book.clearAllAlerts();
      for (final pane in panes) {
        pane.replaceDrawings([
          for (final drawing in pane.drawings)
            if (drawing.original?['alert'] != true) drawing,
        ]);
      }
      save();
      if (mounted) {
        setState(() {});
        message('All alerts cleared');
      }
    } catch (error) {
      if (mounted) message('Could not clear all alerts: $error');
    }
  }

  void _toggleDrawingFavorite(String id) {
    if (!starredDrawingTools.add(id)) starredDrawingTools.remove(id);
    records['tvx_starred_drawing_tools_v1'] = jsonEncode(
      starredDrawingTools.toList()..sort(),
    );
    _scheduleFavoriteSave();
  }

  static const _drawingTemplatesRecord = 'tv_ultra_drawing_templates_v1';

  void _restoreDrawingTemplates() {
    drawingTemplates.clear();
    final raw = records[_drawingTemplatesRecord];
    if (raw == null || raw.isEmpty) return;
    try {
      final value = jsonDecode(raw);
      if (value is! List) throw const FormatException('Invalid templates');
      final seen = <String>{};
      for (final item in value) {
        if (item is! Map) continue;
        try {
          final template = DrawingTemplate.fromJson(
            Map<String, dynamic>.from(item),
          );
          if (seen.add(template.id)) drawingTemplates.add(template);
        } on FormatException {
          // Ignore one malformed template while preserving the rest.
        }
      }
    } catch (_) {
      records.remove(_drawingTemplatesRecord);
    }
  }

  void _persistDrawingTemplates() {
    records[_drawingTemplatesRecord] = jsonEncode(
      drawingTemplates.map((template) => template.toJson()).toList(),
    );
  }

  Future<void> _exportDrawingTemplates() async {
    try {
      final payload = jsonEncode({
        'version': 1,
        'templates': drawingTemplates
            .map((template) => template.toJson())
            .toList(),
      });
      final name =
          'tvx-drawing-templates-${DateTime.now().millisecondsSinceEpoch}.json';
      if (await saveDocument(name, utf8.encode(payload)) && mounted) {
        message('Drawing templates exported');
      }
    } catch (error) {
      if (mounted) message('Could not export drawing templates. $error');
    }
  }

  Future<void> _importDrawingTemplates() async {
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
        withData: true,
      );
      if (picked == null || !mounted) return;
      final bytes = picked.files.single.bytes;
      if (bytes == null || bytes.length > 1_000_000) {
        throw const FormatException('Choose a template JSON file under 1 MB.');
      }
      final decoded = jsonDecode(utf8.decode(bytes));
      final raw = decoded is List
          ? decoded
          : decoded is Map
          ? decoded['templates']
          : null;
      if (raw is! List) throw const FormatException('Invalid template JSON.');
      final imported = <DrawingTemplate>[];
      var skipped = 0;
      for (final item in raw) {
        if (item is! Map) continue;
        try {
          imported.add(
            DrawingTemplate.fromJson(Map<String, dynamic>.from(item)),
          );
        } catch (_) {
          skipped++;
        }
      }
      if (!mounted) return;
      change(() {
        for (final template in imported) {
          final index = drawingTemplates.indexWhere(
            (existing) =>
                existing.tool == template.tool &&
                existing.name.toLowerCase() == template.name.toLowerCase(),
          );
          if (index >= 0) {
            drawingTemplates[index] = template;
          } else {
            drawingTemplates.add(template);
          }
        }
        _persistDrawingTemplates();
      });
      final suffix = imported.length == 1 ? '' : 's';
      final skippedLabel = skipped == 0 ? '' : ' ($skipped skipped)';
      message(
        'Imported ${imported.length} drawing template$suffix$skippedLabel',
      );
    } catch (error) {
      if (mounted) message('Could not import drawing templates. $error');
    }
  }

  Future<void> _renameDrawingTemplate(DrawingTemplate template) async {
    final controller = TextEditingController(text: template.name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename drawing template'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 64,
          decoration: const InputDecoration(labelText: 'Template name'),
          onSubmitted: (value) => Navigator.pop(ctx, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Rename'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || name == null || name.trim().isEmpty) return;
    final nextName = name.trim();
    if (drawingTemplates.any(
      (item) =>
          item.id != template.id &&
          item.tool == template.tool &&
          item.name.toLowerCase() == nextName.toLowerCase(),
    )) {
      message('A template with that name already exists for this tool');
      return;
    }
    change(() {
      final index = drawingTemplates.indexWhere(
        (item) => item.id == template.id,
      );
      if (index < 0) return;
      drawingTemplates[index] = DrawingTemplate(
        id: template.id,
        name: nextName,
        tool: template.tool,
        color: template.color,
        width: template.width,
        style: template.style,
        metadata: template.metadata,
      );
      _persistDrawingTemplates();
    });
    message('Renamed drawing template “$nextName”');
  }

  void _scheduleFavoriteSave() => save();

  final _priceUpdates = ValueNotifier<int>(0);
  bool _priceUpdateQueued = false;
  final _quoteUpdates = ValueNotifier<int>(0);
  Timer? _quotePaintTimer;
  Timer? _dukaTimer;
  final _polling = <String>{};
  final _dukaRetry = <String, DateTime>{};
  final _dukaRetryTimers = <String, Timer>{};
  final _dukaQuoteCursor = <String, int>{};
  final _quoteSnapshots = <String, int>{};

  void _queuePriceUpdate() {
    if (_priceUpdateQueued) return;
    _priceUpdateQueued = true;
    WidgetsBinding.instance.scheduleFrameCallback((_) {
      _priceUpdateQueued = false;
      if (mounted) _priceUpdates.value++;
    });
  }

  void _scheduleQuotePaint() {
    if (!mounted || _quotePaintTimer?.isActive == true) return;
    _quotePaintTimer = Timer(const Duration(milliseconds: 50), () {
      _quotePaintTimer = null;
      if (mounted) _quoteUpdates.value++;
    });
  }

  void _pauseDuka(String key, Duration duration) {
    _dukaRetryTimers.remove(key)?.cancel();
    final deadline = DateTime.now().add(duration);
    _dukaRetry[key] = deadline;
    _dukaRetryTimers[key] = Timer(duration, () {
      if (_dukaRetry[key] != deadline) return;
      _dukaRetry.remove(key);
      _dukaRetryTimers.remove(key);
      _pollDuka();
    });
  }

  void _resumeDuka(String key) {
    _dukaRetry.remove(key);
    _dukaRetryTimers.remove(key)?.cancel();
  }

  bool get _live => mounted && !paused && !choosing && !replay;
  Iterable<(RowData, Instrument, String)> get _accounts sync* {
    for (final a in book.paper) {
      if (a['status'] != 'active' || !TradingBook.hasActivity(a)) {
        continue;
      }
      final m = _accountMarket(a);
      if (m != null) yield (a, m, a['timeframe'] as String);
    }
  }

  void _pollDuka() {
    if (!paused && mounted && _paperSync?.writable == true) {
      _pollBackgroundPaper();
    }
    if (!_live) return;
    if (tab == 0 || tab == 2) {
      for (final market in _visibleQuoteMarkets) {
        if (market.provider == 'Dukascopy' &&
            (quotes[market.key]?.isNotEmpty ?? false)) {
          _dukaQuoteTick(market);
        }
      }
      return;
    }
    if (tab != 1) return;
    final groups = <String, List<_Pane>>{};
    for (final pane in panes.take(count)) {
      if (pane.m.provider != 'Dukascopy' ||
          pane.offline ||
          pane.pending != null ||
          _dukaRetry[pane.m.key]?.isAfter(DateTime.now()) == true ||
          pane.tickCursor == null ||
          pane.bars.isEmpty) {
        continue;
      }
      groups.putIfAbsent(pane.m.key, () => []).add(pane);
    }
    for (final group in groups.values) {
      _dukaTick(group);
    }
  }

  final _paperCursors = <String,int>{};
  final _paperTicks = <String>{};

  void _pollBackgroundPaper() {
    final sync = _paperSync;
    for (final (account, market, frame) in _accounts.toList()) {
      if (market.provider != 'Dukascopy' || !hasPaperTrades(account)) continue;
      final id = account['id'] as String;
      if (_live && tab == 1 && panes.take(count).any((pane) => pane.m.key == market.key && pane.frame == frame && !pane.offline)) {
        _paperCursors.remove(id);
        continue;
      }
      if (_paperRequests.contains(id) || !_paperTicks.add(id)) continue;
      final since = _paperCursors.putIfAbsent(id, () => DateTime.now().millisecondsSinceEpoch);
      unawaited(() async {
        try {
          final ticks = await (widget.app.dukaSource ?? fetchDukaTicks)(market, since);
          if (!mounted || sync != _paperSync || !book.canExecutePaper || ticks.isEmpty ||
              !book.paper.contains(account) || _paperCursors[id] != since || _paperRequests.contains(id)) return;
          final row = account['replayBar'];
          final bar = Candle(row['time'],row['open'].toDouble(),row['high'].toDouble(),row['low'].toDouble(),row['close'].toDouble(),row['volume'].toDouble());
          book.markPaperHistory(market,frame,dukaUpdates(bar,frame,ticks,since));
          _paperCursors[id] = max(since,ticks.last.timeMs);
        } catch (_) {
          if (mounted && book.paper.contains(account)) unawaited(_refreshPaper(account));
        } finally {
          _paperTicks.remove(id);
        }
      }());
    }
  }

  Future<void> _dukaQuoteTick(Instrument market) async {
    if (_dukaRetry[market.key]?.isAfter(DateTime.now()) == true ||
        !_polling.add(market.key)) {
      return;
    }
    try {
      final since =
          _dukaQuoteCursor[market.key] ?? DateTime.now().millisecondsSinceEpoch;
      final ticks = await (widget.app.dukaSource ?? fetchDukaTicks)(
        market,
        since,
      );
      if (!_live) return;
      if (ticks.isNotEmpty) {
        final bars = quotes[market.key];
        if (bars != null && bars.isNotEmpty) {
          final updates = dukaUpdates(bars.last, '1D', ticks, since);
          if (updates.isNotEmpty) {
            quotes[market.key] = mergeBinance(bars, updates);
            _dukaQuoteCursor[market.key] = ticks.last.timeMs;
            failed.remove(market.key);
            _scheduleQuotePaint();
          }
        }
      }
      if (ticks.isNotEmpty) {
        _dukaQuoteCursor[market.key] = max(
          _dukaQuoteCursor[market.key] ?? since,
          ticks.last.timeMs,
        );
      }
      _resumeDuka(market.key);
    } catch (_) {
      _pauseDuka(market.key, const Duration(seconds: 30));
    } finally {
      _polling.remove(market.key);
    }
  }

  Future<void> _dukaTick(List<_Pane> group) async {
    final market = group.first.m;
    if (!_polling.add(market.key)) return;
    final cursors = {for (final pane in group) pane: pane.tickCursor!};
    try {
      final ticks = await (widget.app.dukaSource ?? fetchDukaTicks)(
        market,
        cursors.values.reduce(min),
      );
      var recovered = false;
      for (final pane in group) {
        if (pane.error?.startsWith('TVX ticks paused.') == true) {
          pane.error = null;
          recovered = true;
        }
      }
      _resumeDuka(market.key);
      if (!_live || tab != 1) return;
      if (ticks.isEmpty) {
        if (recovered) setState(() {});
        return;
      }
      for (final pane in group) {
        if (!panes.take(count).contains(pane) ||
            pane.pending != null ||
            pane.offline ||
            pane.m != market ||
            pane.tickCursor != cursors[pane]) {
          continue;
        }
        final updates = dukaUpdates(
          pane.bars.last,
          pane.frame,
          ticks,
          cursors[pane]!,
        );
        if (updates.isEmpty) continue;
        pane.tickCursor = ticks.last.timeMs;
        pane.bars = mergeBinance(pane.bars, updates);
        _paperSync?.observeLimits(market, pane.frame, updates);
        book.markPaperHistory(market, pane.frame, updates);
        _indicators(pane);
      }
      if (recovered) setState(() {});
    } catch (_) {
      _pauseDuka(market.key, const Duration(minutes: 1));
      if (!_live) return;
      for (final pane in group) {
        if (panes.contains(pane) && pane.tickCursor == cursors[pane]) {
          pane.error = 'TVX ticks paused. Showing the last chart price.';
        }
      }
      setState(() {});
    } finally {
      _polling.remove(market.key);
      if (mounted) _queuePriceUpdate();
    }
  }

  void _syncLive() {
    if (_binance == null) return;
    _binance!.subscribe({
      if (!paused) ...[
        for (final (_, market, frame) in _accounts)
          if (market.provider == 'Binance') ...[
            binanceChannel(market, frame),
            '${market.id.toLowerCase()}@trade',
          ],
        if (tab == 1 && _live)
          for (final pane in panes.take(count))
            if (!pane.offline && pane.m.provider == 'Binance') ...[
              binanceChannel(pane.m, pane.frame),
              '${pane.m.id.toLowerCase()}@trade',
            ],
        if (tab == 0 || tab == 2)
          for (final market in _visibleQuoteMarkets)
            if (market.provider == 'Binance') binanceChannel(market, '1D'),
      ],
    });
  }

  Future<List<Candle>> _seedBinance45m(String channel) async {
    final id = channel.split('@').first.toUpperCase();
    final market = catalog.values
        .where(
          (candidate) => candidate.provider == 'Binance' && candidate.id == id,
        )
        .firstOrNull;
    if (market == null) return const <Candle>[];
    return widget.app.history(market, '15m');
  }

  // Trades drive the close and intrabar stops. The exchange's cumulative
  // kline owns volume, so a trade arriving twice cannot inflate it.
  void _onTrade(String pair, int ms, double price) {
    if (!mounted || paused) return;
    final seen = <String>{};
    void apply(Instrument m, String frame, Candle? previous) {
      if (m.provider != 'Binance' ||
          frame == '45m' ||
          m.id != pair ||
          previous == null ||
          !seen.add(frame)) {
        return;
      }
      final time = dukaBucket(ms ~/ 1000, frame);
      if (time < previous.time ||
          (time == previous.time && price == previous.close)) {
        return;
      }
      final bar = time == previous.time
          ? Candle(
              time,
              previous.open,
              max(previous.high, price),
              min(previous.low, price),
              price,
              previous.volume,
              tickMs: ms,
            )
          : Candle(time, price, price, price, price, 0, tickMs: ms);
      _paperSync?.observeLimits(m, frame, [bar]);
      _onKline(binanceChannel(m, frame), bar);
    }

    if (tab == 1 && _live) {
      for (final pane in panes.take(count)) {
        if (!pane.offline) apply(pane.m, pane.frame, pane.bars.lastOrNull);
      }
    }
    for (final (a, m, f) in _accounts.toList()) {
      final b = a['replayBar'];
      if (b is Map && b['close'] is num) {
        apply(
          m,
          f,
          Candle(
            b['time'],
            (b['open'] as num).toDouble(),
            (b['high'] as num).toDouble(),
            (b['low'] as num).toDouble(),
            (b['close'] as num).toDouble(),
            (b['volume'] as num).toDouble(),
          ),
        );
      }
    }
  }

  void _onKline(String channel, Candle bar) {
    if (!mounted || paused) return;
    if (tab == 1 && _live) {
      for (final pane in panes.take(count)) {
        if (pane.offline ||
            pane.m.provider != 'Binance' ||
            binanceChannel(pane.m, pane.frame) != channel) {
          continue;
        }
        final previous = pane.bars.lastOrNull;
        if (pane.frame == '45m' && previous?.time == bar.time) {
          bar = Candle(
            bar.time,
            previous!.open,
            max(previous.high, bar.high),
            min(previous.low, bar.low),
            bar.close,
            max(previous.volume, bar.volume),
          );
        }
        if (previous != null &&
            (bar.time < previous.time ||
                bar.time == previous.time && bar.volume < previous.volume)) {
          continue;
        }
        if (previous != null && bar.time > barEnd(previous, pane.frame)) {
          load(pane);
          continue;
        }
        if (previous != null && previous.time == bar.time) {
          pane.bars = [...pane.bars.take(pane.bars.length - 1), bar];
        } else {
          pane.bars = [...pane.bars, bar];
        }
        if (pane.pending == null && pane.error == null) {
          book.markPaperHistory(pane.m, pane.frame, [bar]);
        }
        _indicators(pane);
      }
    } else if (tab == 0 || tab == 2) {
      for (final m in _visibleQuoteMarkets) {
        if (m.provider != 'Binance' || binanceChannel(m, '1D') != channel) {
          continue;
        }
        quotes[m.key] = mergeBinance(quotes[m.key] ?? [], [bar]);
        failed.remove(m.key);
      }
    }
    for (final (a, m, f) in _accounts) {
      if (m.provider != 'Binance' ||
          binanceChannel(m, f) != channel ||
          _paperRequests.contains(a['id']) ||
          _live && tab == 1 &&
              panes
                  .take(count)
                  .any(
                    (pane) => pane.m == m && pane.frame == f && !pane.offline,
                  )) {
        continue;
      }
      final last = a['replayTime'] as int;
      final replayBar = a['replayBar'] as Map;
      if (f == '45m' && replayBar['time'] == bar.time) {
        bar = Candle(
          bar.time,
          (replayBar['open'] as num).toDouble(),
          max((replayBar['high'] as num).toDouble(), bar.high),
          min((replayBar['low'] as num).toDouble(), bar.low),
          bar.close,
          max((replayBar['volume'] as num).toDouble(), bar.volume),
        );
      }
      if (bar.time > barEnd(Candle(last, 0, 0, 0, 0, 0), f)) {
        _refreshPaper(a);
      } else if (bar.time > last ||
          bar.time == last && bar.volume >= replayBar['volume']) {
        if (_restoredPositions.remove(a['id']) && bar.time == last) {
          book.firstPaperSnapshot(m, f, bar);
        } else {
          book.markPaperHistory(m, f, [bar]);
        }
      }
    }
    _queuePriceUpdate();
    if (tab == 0 || tab == 2) {
      _scheduleQuotePaint();
    } else if (tab != 1) {
      setState(() {});
    }
  }

  void _refresh() {
    if (paused || !mounted) return;
    _syncLive();
    if (book.canExecutePaper || _live) {
      for (final account in book.paper) {
        if (account['status'] == 'active' && TradingBook.hasActivity(account)) {
          _refreshPaper(account);
        }
      }
    }
    if (tab == 1) {
      if (!replay && !choosing) {
        for (final pane in panes.take(count)) {
          load(pane);
        }
      }
    } else if (tab == 0 || tab == 2) {
      for (final m in _visibleQuoteMarkets) {
        quote(m);
      }
    }
  }

  final _paperRequests = <String>{};
  final _restoredPositions = <String>{};

  Future<void> _refreshPaper(RowData account) async {
    final frame = account['timeframe'] as String;
    final market = _accountMarket(account);
    if (market == null ||
        _live && tab == 1 &&
            panes
                .take(count)
                .any(
                  (pane) =>
                      pane.m == market && pane.frame == frame && !pane.offline,
                )) {
      return;
    }
    final id = account['id'] as String;
    if (!_paperRequests.add(id)) return;
    final revision = account['updatedAt'];
    try {
      final bars = await _currentHistory(market, frame, paperOnly: true);
      await _recoverRestoredLimits(market, frame);
      if (mounted &&
          !paused &&
          account['updatedAt'] == revision &&
          book.paper.contains(account)) {
        book.markPaperHistory(market, frame, bars);
      }
    } on FormatException catch (e) {
      if (mounted &&
          !paused &&
          !replay &&
          !choosing &&
          account['updatedAt'] == revision &&
          book.paper.contains(account) &&
          e.message.startsWith('Paper history incomplete')) {
        message(e.message);
      }
    } catch (_) {
      // A failed feed must not move the execution clock. Retry on refresh.
    } finally {
      _paperRequests.remove(id);
    }
  }

  Future<List<Candle>> _limitHistory(Instrument market, RowData request) async {
    final bid = request['quote']?['close'] as num?;
    if (bid != null &&
        (request['side'] == 'long'
            ? bid <= request['price']
            : bid >= request['price'])) {
      return const [];
    }
    final frame = request['frame'] as String;
    final since = DateTime.parse(request['createdAt']).millisecondsSinceEpoch;
    final now = DateTime.now().millisecondsSinceEpoch;
    final start = dukaBucket(since ~/ 1000, frame);
    final end = timeframeEnd(start, frame) * 1000;
    final samples = <Candle>[];
    if (market.provider == 'Dukascopy' &&
        (widget.app.dukaSource != null || widget.app.history == historyFor)) {
      final recent = request['quote'] != null && now - since < 295000;
      final bars = await dukaLimitBars(
        market,
        frame,
        since,
        recent ? now + 1 : min(end, now + 1),
        source: widget.app.dukaSource,
      );
      samples.addAll(bars.map(LimitSample.new));
      if (recent) return samples;
    } else if (market.provider == 'Binance' &&
        end - since > 60000 &&
        now - since > 60000) {
      final minutes = await _currentHistory(
        market,
        '1m',
        paperOnly: true,
        since: since ~/ 1000,
      );
      samples.addAll(
        minutes
            .where((bar) => bar.time * 1000 > since && bar.time * 1000 < end)
            .map(
              (bar) => LimitSample(
                Candle(
                  start,
                  bar.open,
                  bar.high,
                  bar.low,
                  bar.close,
                  bar.volume,
                ),
              ),
            ),
      );
    }
    if (request['quote'] != null && now >= end) {
      final history = await _currentHistory(
        market,
        frame,
        paperOnly: true,
        since: start,
      );
      if (history.isEmpty) {
        throw const FormatException('Paper history incomplete');
      }
      samples.addAll(history.where((bar) => bar.time > start));
    }
    return samples;
  }

  Future<void> _recoverRestoredLimits(Instrument market, String frame) async {
    if (_paperSync != null ||
        !book.canExecutePaper ||
        _restoredPositions.isEmpty) {
      return;
    }
    final id = book.paperAccountId(market, frame);
    if (id == null || !_restoredPositions.contains(id)) return;
    final row = book.paper.firstWhere((account) => account['id'] == id);
    if (!book
        .priceActions(market, frame, false)
        .any(
          (action) =>
              action['kind'] == 'limit' && action['status'] == 'pending',
        )) {
      return;
    }
    final apply = await _limitTouches(market, frame, row);
    if (mounted && !paused && _paperSync == null && book.paper.contains(row)) {
      apply();
      _restoredPositions.remove(id);
    }
  }

  Future<void Function()> _limitTouches(
    Instrument market,
    String frame,
    RowData row,
  ) async {
    final samples = <RowData, List<Candle>>{};
    for (final action in book.priceActions(market, frame, false).toList()) {
      if (action['kind'] == 'limit' &&
          action['status'] == 'pending' &&
          action['entryBar']['time'] >= row['replayTime']) {
        samples[action] = await _limitHistory(market, {
          ...action,
          'frame': frame,
        });
      }
    }
    return () {
      if (!book.canExecutePaper) return;
      samples.forEach((action, bars) => book.recoverLimit(row, action, bars));
    };
  }

  Future<List<Candle>> _currentHistory(
    Instrument market,
    String frame, {
    bool paperOnly = false,
    int? since,
  }) async {
    final latest = await widget.app.history(market, frame);
    final start = since ?? book.paperHistoryStart(market, frame);
    if (start == null || latest.isEmpty || latest.first.time <= start) {
      return latest;
    }
    // Only advance fills after reaching the last recorded candle. Keep the
    // provider's market closures and never manufacture missing intervals.
    final pages = [latest];
    while (pages.last.first.time > start) {
      if (!mounted || paused || !paperOnly && (replay || choosing)) return const [];
      final before = pages.last.first.time;
      if (pages.length >= 64) {
        throw const FormatException(
          'Paper history incomplete. Execution paused.',
        );
      }
      final earlier = await widget.app.history(market, frame, before: before);
      if (earlier.isEmpty || earlier.last.time >= before) {
        throw const FormatException(
          'Paper history incomplete. Execution paused.',
        );
      }
      pages.add(earlier);
    }
    return [for (final page in pages.reversed) ...page];
  }

  Future<void> quote(Instrument m) async {
    m = _primaryFeed(m);
    final now = DateTime.now().millisecondsSinceEpoch;
    // Reconcile daily OHLC after background gaps and across UTC day changes.
    // Between snapshots all published bids are applied by the live timer.
    if (m.provider == 'Dukascopy' &&
        (quotes[m.key]?.isNotEmpty ?? false) &&
        now - (_quoteSnapshots[m.key] ?? 0) < 120000)
      return;
    if (!busy.add(m.key)) return;
    final requestedAt = DateTime.now().millisecondsSinceEpoch;
    try {
      final bars = await widget.app.history(m, '1D');
      if (bars.isEmpty) throw const FormatException();
      final current = quotes[m.key] ?? const <Candle>[];
      quotes[m.key] = m.provider == 'Dukascopy'
          ? mergeDukaSnapshot(current, bars, liveSince: _dukaQuoteCursor[m.key])
          : m.provider == 'Binance'
          ? mergeBinance(current, bars)
          : bars;
      if (m.provider == 'Dukascopy') {
        _quoteSnapshots[m.key] = requestedAt;
        // Daily archives cover the last completed day. Start live coverage at
        // the snapshot request; never advance this cursor on an empty reply.
        _dukaQuoteCursor[m.key] ??= requestedAt;
      }
      failed.remove(m.key);
    } catch (_) {
      failed.add(m.key);
    } finally {
      busy.remove(m.key);
      _scheduleQuotePaint();
    }
  }

  Future<void> load(_Pane pane, {bool older = false}) {
    if (pane.offline ||
        (!older && (replay || choosing)) ||
        (older && (pane.historyExhausted || pane.bars.isEmpty))) {
      return Future.value();
    }
    return pane.pending ??= _loadHistory(
      pane,
      older,
    ).whenComplete(() => pane.pending = null);
  }

  Future<void> _loadHistory(_Pane pane, bool older) async {
    final m = pane.m, f = pane.frame;
    final sessionId = book.activeReplayId, generation = pane.historyGeneration;
    final wasReplay = replay, wasChoosing = choosing;
    final snapshot = DateTime.now().millisecondsSinceEpoch;
    bool current() =>
        mounted &&
        panes.contains(pane) &&
        pane.m == m &&
        pane.frame == f &&
        pane.historyGeneration == generation &&
        replay == wasReplay &&
        choosing == wasChoosing &&
        book.activeReplayId == sessionId;
    try {
      List<Candle> added;
      int? nextBefore;
      var exhausted = false;
      if (older &&
          m.provider == 'Dukascopy' &&
          widget.app.history == historyFor) {
        final page = await dukascopyHistoryPage(
          m,
          f,
          before: pane.historyBefore ?? pane.bars.first.time,
        );
        added = page.bars;
        nextBefore = page.nextBefore;
        exhausted = page.exhausted;
      } else {
        added = older
            ? await widget.app.history(
                m,
                f,
                before: pane.historyBefore ?? pane.bars.first.time,
              )
            : await _currentHistory(m, f);
        if (older) {
          nextBefore = added.firstOrNull?.time;
          exhausted = added.isEmpty;
        }
      }
      if (!current()) return;
      final visibleTime = replay && pane == p && cursor! > 0
          ? pane.bars[cursor! - 1].time
          : null;
      if (older) {
        pane.historyBefore = nextBefore;
        pane.historyExhausted = exhausted;
        final byTime = {
          for (final b in added) b.time: b,
          for (final b in pane.bars) b.time: b,
        };
        pane.bars = byTime.values.toList()
          ..sort((a, b) => a.time.compareTo(b.time));
        if (visibleTime != null) {
          cursor = pane.bars.indexWhere((b) => b.time == visibleTime) + 1;
          replaySnapshot = null;
        }
        if (added.isEmpty) {
          message(
            exhausted
                ? 'Beginning of available history.'
                : 'No candles in this period. Scroll again to continue earlier.',
          );
        }
      } else {
        if (added.isEmpty) throw const FormatException('No data');
        if (m.provider == 'Binance' || m.provider == 'Dukascopy') {
          pane.bars = m.provider == 'Dukascopy'
              ? mergeDukaSnapshot(pane.bars, added, liveSince: pane.tickCursor)
              : mergeBinance(pane.bars, added);
        } else {
          pane.bars = {
            for (final b in [...pane.bars, ...added]) b.time: b,
          }.values.toList()..sort((a, b) => a.time.compareTo(b.time));
        }
        if (m.provider == 'Dukascopy') {
          pane.tickCursor = max(pane.tickCursor ?? 0, snapshot);
        }
        await _recoverRestoredLimits(m, f);
        if (!current()) return;
        book.markPaperHistory(
          m,
          f,
          m.provider == 'Binance' || m.provider == 'Dukascopy'
              ? pane.bars
              : added,
        );
      }
      pane.error = null;
      _indicators(pane);
      if (pane.activeIndicators.contains('pro-qt-kz')) {
        _loadComparisons(pane, older: older);
      }
      if (replay && pane == p) save();
    } catch (e) {
      if (current()) {
        if (older) {
          message('Earlier history unavailable. Scroll again to retry.');
        } else {
          pane.error = '$e';
        }
      }
    } finally {
      if (mounted) {
        _queuePriceUpdate();
        setState(() {});
      }
    }
  }

  Future<void> _loadComparisons(_Pane item, {bool older = false}) async {
    if (item.offline || item.disabledQt.contains('SMT divergence')) return;
    for (final key in item.comparisons.keys.toList()) {
      final m = catalog[key];
      if (m == null) continue;
      try {
        final data = await widget.app.history(
          m,
          item.frame,
          before: older ? item.comparisonBars[key]?.firstOrNull?.time : null,
        );
        if (!mounted ||
            !panes.contains(item) ||
            !item.comparisons.containsKey(key)) {
          continue;
        }
        item.comparisonBars[key] = {
          for (final bar in [...?item.comparisonBars[key], ...data])
            bar.time: bar,
        }.values.toList()..sort((a, b) => a.time.compareTo(b.time));
        setState(() {
          _indicators(item);
        });
      } catch (_) {
        if (mounted && item == p) {
          message(
            'Comparison unavailable for ${m.symbol} / ${providerLabel(m.provider)}',
          );
        }
      }
    }
  }

  Future<void> _indicators(_Pane pane) async {
    ++pane.revision;
    unawaited(_loadReplayView(pane));
    final b = _chartBars(pane);
    final displayFrame = _chartFrame(pane);
    final shown = pane.activeIndicators.difference(pane.hidden);
    final values = shown.isEmpty
        ? IndicatorValues({}, {})
        : calculateIndicators(
            b,
            shown.difference(pane.moved),
            inputs: pane.inputs,
          );
    final oldPine = pane.pine && !pane.hidden.contains('pine');
    pane.plots = {
      ...values.overlays,
      if (oldPine)
        for (final e in pane.plots.entries)
          if (e.value is PineSeries) e.key: e.value,
    };
    pane.panelPlots = {
      ...values.panels,
      if (oldPine)
        for (final e in pane.panelPlots.entries)
          if (e.value is PineSeries) e.key: e.value,
    };
    pane.scales = {};
    for (final id in pane.moved.intersection(shown)) {
      final other = calculateIndicators(b, {id}, inputs: pane.inputs);
      pane.panelPlots.addAll(other.overlays);
      pane.plots.addAll(other.panels);
      for (final name in other.panels.keys) {
        pane.scales[name] = id;
      }
    }
    final off = pane.disabledQt;
    final unit = switch (displayFrame.substring(displayFrame.length - 1)) {
      's' => 1,
      'm' => 60,
      'h' => 3600,
      'D' => 86400,
      'W' => 604800,
      _ => 2592000,
    };
    pane.study =
        shown.contains('pro-qt-kz') &&
            !pane.qt.hiddenFrames.contains(displayFrame)
        ? calculateQt(
            b,
            timeframeSeconds:
                unit *
                (int.tryParse(
                      displayFrame.substring(0, displayFrame.length - 1),
                    ) ??
                    1),
            options: QtOptions(
              display: pane.qt,
              enableDQT: !off.contains('Quarterly theory'),
              enableLuxKZ: !off.contains('Killzones'),
              showOpens: !off.contains('Session opens'),
              showPivots: !off.contains('Pivots'),
              showMicro: !off.contains('Micro SMT'),
              enableSMT: !off.contains('SMT divergence'),
            ),
            comparisons: {
              for (final e in pane.comparisonBars.entries)
                if (pane.comparisons.containsKey(e.key))
                  e.key: _comparisonView(pane, e.key),
            },
            inverted: {
              for (final e in pane.comparisons.entries)
                if (e.value) e.key,
            },
          )
        : null;
    if (!pane.pine || pane.hidden.contains('pine') || b.isEmpty) return;
    final source = pane.source,
        symbol = pane.m.indicatorSymbol,
        frame = displayFrame,
        decimals = pane.m.decimals;
    pane.pineWork.schedule(() async {
      bool current() =>
          mounted &&
          panes.contains(pane) &&
          pane.source == source &&
          pane.m.indicatorSymbol == symbol &&
          _chartFrame(pane) == frame &&
          pane.pine &&
          !pane.hidden.contains('pine');
      if (!current()) return;
      try {
        final values = await runPine(
          source,
          b,
          symbol: symbol,
          timeframe: frame,
          decimals: decimals,
          barLimit: pane.pineBars,
        );
        if (current()) {
          pane.plots.removeWhere((_, value) => value is PineSeries);
          pane.panelPlots.removeWhere((_, value) => value is PineSeries);
          for (final e in values.entries) {
            final line = e.value;
            final target = line is PineSeries && !line.overlay
                ? pane.panelPlots
                : pane.plots;
            target['Pine ${e.key}'] = line;
          }
          _queuePriceUpdate();
        }
      } catch (e) {
        if (current()) {
          change(() => pane.pine = false);
          message('$e');
        }
      }
    });
  }

  void go(int i) {
    play?.cancel();
    setState(() {
      tab = i;
      full = false;
    });
    _refresh();
  }

  void open(Instrument m, {String? frame}) {
    if (choosing && !replay) exitReplay();
    if (replay) {
      message('Exit the backtest before changing the chart.');
      return;
    }
    final prev = p;
    prev.storeDrawings();
    change(() {
      choosing = false;
      selectingReplayCandle = false;
      _hasLocalView = true;
      panes[active] = _Pane(m, syncId: prev.syncId)
        ..frame =
            frame ?? (timeframesFor(m).contains(prev.frame) ? prev.frame : '5m')
        ..source = prev.source
        ..pineBars = prev.pineBars
        ..snap45 = prev.snap45
        ..locked = prev.locked
        ..grid = prev.grid
        ..monochrome = prev.monochrome
        ..hidden = {...prev.hidden}
        ..inputs = {...prev.inputs}
        ..moved = {...prev.moved}
        ..activeIndicators = {...prev.activeIndicators}
        ..disabledQt = {...prev.disabledQt}
        ..qt = prev.qt
        ..comparisons = m == prev.m ? {...prev.comparisons} : {}
        ..timezone = prev.timezone
        ..scaleMode = prev.scaleMode
        ..autoScale = prev.autoScale
        ..crosshair = prev.crosshair
        ..magnet = prev.magnet
        ..keepDrawing = prev.keepDrawing
        ..hideDrawings = prev.hideDrawings
        ..hideTrades = prev.hideTrades
        ..starredFrames = _starredFrames
        ..starredStyles = _starredStyles
        ..view.restorePaneFractions(prev.view.toJson())
        ..style = prev.style
        ..pine = prev.pine
        ..savedDrawings = prev.savedDrawings
        ..drawings = prev.savedDrawings[m.key] ?? [];
    });
    _restoreCloudAlertDrawings(m);
    go(1);
  }

  void _restoreCloudAlertDrawings(Instrument market, {_Pane? target}) {
    final pane = target ?? p;
    final activeAlerts = [
      for (final account in book.paper)
        if (_accountMarket(account)?.key == market.key)
          for (final action in account['priceActions'] as List? ?? const [])
            if (action['kind'] == 'alert' && action['status'] == 'pending')
              action,
    ];
    final activeIds = activeAlerts.map((action) => action['id']).toSet();
    pane.replaceDrawings([
      for (final drawing in pane.drawings)
        if (drawing.original?['alert'] != true ||
            activeIds.contains(drawing.original?['alertId']))
          drawing,
    ]);
    for (final action in activeAlerts) {
      final alertId = action['id'];
      if (pane.drawings.any(
        (drawing) => drawing.original?['alertId'] == alertId,
      )) {
        continue;
      }
      final price = (action['price'] as num).toDouble();
      final startTime = DateTime.tryParse(action['createdAt'] as String? ?? '');
      final start = startTime == null
          ? DateTime.now().millisecondsSinceEpoch ~/ 1000
          : startTime.millisecondsSinceEpoch ~/ 1000;
      pane.replaceDrawings([
        ...pane.drawings,
        ChartDrawing(
          'hline',
          [ChartPoint(start, price)],
          color: 0xffffc857,
          style: 'dotted',
          original: {
            'alert': true,
            'alertId': alertId,
            if (action['cloudAlertId'] is String)
              'cloudAlertId': action['cloudAlertId'],
          },
        ),
      ]);
    }
  }

  Future<void> search() async {
    symbolDirection = 1;
    final m = await Navigator.push<Instrument>(
      context,
      MaterialPageRoute(
        builder: (_) => SymbolSearch(catalog.values.toList(), pinned, (m) {
          final market = _primaryFeed(m);
          change(() {
            if (!pinned.remove(market.key)) {
              pinned.add(market.key);
              quote(market);
            }
          });
        }, onCreate: addCustomMarket),
      ),
    );
    if (mounted && m != null) open(m);
  }

  void addCustomMarket(Instrument m) {
    if (catalog.containsKey(m.key)) return;
    change(() => catalog[m.key] = customMarkets[m.key] = m);
  }

  Widget browse(bool explore) {
    Widget tile(Instrument m) => QuoteView(
      m,
      quotes[m.key] ?? [],
      () => open(m),
      failed: failed.contains(m.key),
      card: explore,
    );
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 13, 8, 10),
          child: Row(
            children: [
              const CustomPaint(size: Size.square(26), painter: TerminalMark()),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  explore ? 'Explore' : 'Watchlist',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -1,
                    fontSize: 27,
                  ),
                ),
              ),
              IconButton(
                onPressed: paperDashboard,
                tooltip: 'Paper dashboard',
                icon: const Icon(Icons.account_balance_wallet_outlined),
              ),
              IconButton(
                onPressed: dashboard,
                tooltip: 'Backtest dashboard',
                icon: const Icon(Icons.query_stats_rounded),
              ),
              IconButton(
                onPressed: search,
                tooltip: 'Search',
                icon: const Icon(Icons.search, size: 27),
              ),
            ],
          ),
        ),
        if (!explore && watch.isNotEmpty)
          MarketBreadth(
            watch
                .where((m) => !failed.contains(m.key))
                .map((m) => quotes[m.key] ?? const <Candle>[]),
          ),
        if (explore)
          filters(['Overview', ...categories], category, (v) {
            setState(() => category = v);
            _refresh();
          }),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () async =>
                Future.wait((explore ? cards : watch).map(quote)),
            child: explore
                ? GridView(
                    key: PageStorageKey('explore-$category'),
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(14),
                    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 240,
                      crossAxisSpacing: 11,
                      mainAxisSpacing: 12,
                      mainAxisExtent:
                          182 *
                          MediaQuery.textScalerOf(context).scale(1).clamp(1, 2),
                    ),
                    children: cards.map(tile).toList(),
                  )
                : ListView(
                    key: const PageStorageKey('watch'),
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      for (final group
                          in watch.map((m) => m.category).toSet()) ...[
                        ListTile(
                          dense: true,
                          tileColor: const Color(0xff0d0e11),
                          visualDensity: VisualDensity.compact,
                          title: Text(
                            '${group.toUpperCase()}    ${watch.where((m) => m.category == group).length}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 11,
                              letterSpacing: 1.2,
                              color: muted,
                            ),
                          ),
                          trailing: AnimatedRotation(
                            turns: folded.contains(group) ? -.25 : 0,
                            duration: TerminalMotion.duration(context),
                            child: const Icon(
                              Icons.expand_more,
                              size: 19,
                              color: muted,
                            ),
                          ),
                          onTap: () => setState(() {
                            if (!folded.remove(group)) folded.add(group);
                          }),
                        ),
                        if (!folded.contains(group))
                          for (final m in watch.where(
                            (m) => m.category == group,
                          )) ...[
                            Dismissible(
                              key: ValueKey(m.key),
                              direction: DismissDirection.endToStart,
                              background: const ColoredBox(
                                color: negative,
                                child: Align(
                                  alignment: Alignment.centerRight,
                                  child: Icon(Icons.delete_outline),
                                ),
                              ),
                              onDismissed: (_) =>
                                  change(() => pinned.remove(m.key)),
                              child: tile(m),
                            ),
                            const Divider(
                              indent: 68,
                              height: 1,
                              color: surface,
                            ),
                          ],
                      ],
                      Center(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: FilledButton.tonalIcon(
                            onPressed: search,
                            icon: const Icon(Icons.add),
                            label: const Text('Add Symbol'),
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.orientationOf(context) == Orientation.landscape;
    _syncLive();
    _visitedTabs.add(tab);
    return Scaffold(
      body: SafeArea(
        bottom: full,
        child: IndexedStack(
          index: tab,
          sizing: StackFit.expand,
          children: [
            for (var index = 0; index < 5; index++)
              TickerMode(
                enabled: index == tab,
                child: Offstage(
                  offstage: index != tab,
                  child: RepaintBoundary(
                    child: !_visitedTabs.contains(index)
                        ? const SizedBox.expand()
                        : switch (index) {
                            0 => marketScreen(false),
                            1 => terminal(wide),
                            2 => marketScreen(true),
                            3 => alertsOrders(),
                            _ => guestMenu(),
                          },
                  ),
                ),
              ),
          ],
        ),
      ),
      bottomNavigationBar: full
          ? null
          : SafeArea(
              top: false,
              child: Container(
                height: wide ? 40 : 54,
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: surface)),
                ),
                child: Row(
                  children: [
                    for (final (i, name) in [
                      'Watchlist',
                      'Chart',
                      'Explore',
                      'Alerts',
                      'Menu',
                    ].indexed)
                      Expanded(
                        child: InkWell(
                          onTap: () => go(i),
                          child: SizedBox.expand(
                            child: Flex(
                              direction: wide ? Axis.horizontal : Axis.vertical,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                _NavIcon(i, i == tab, size: wide ? 20 : 25),
                                SizedBox(height: 3, width: wide ? 8 : 0),
                                Flexible(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      name,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: i == tab
                                            ? Colors.white
                                            : Colors.white70,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
    );
  }

  AnimationStyle get _sheetMotion => TerminalMotion.sheet(context);

  // Charts retain their own rendering layers. Only inexpensive controls animate.
  Widget _chartFade(String id, Widget child) => RepaintBoundary(child: child);

  Widget pane(int i) => ValueListenableBuilder<int>(
    valueListenable: _priceUpdates,
    builder: (_, _, _) => _paneContent(i),
  );

  Widget _paneDivider({
    required bool vertical,
    required List<(int, int)> swaps,
  }) {
    var distance = 0.0;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) => distance = 0,
      onPanUpdate: (details) {
        distance += vertical ? details.delta.dx : details.delta.dy;
      },
      onPanEnd: (_) {
        if (distance.abs() < 36 || swaps.isEmpty) return;
        change(() {
          for (final (firstIndex, secondIndex) in swaps) {
            final first = panes[firstIndex];
            panes[firstIndex] = panes[secondIndex];
            panes[secondIndex] = first;
            if (active == firstIndex) {
              active = secondIndex;
            } else if (active == secondIndex) {
              active = firstIndex;
            }
          }
        });
        _refresh();
      },
      child: SizedBox(
        width: vertical ? 18 : double.infinity,
        height: vertical ? double.infinity : 18,
        child: Center(
          child: Container(
            width: vertical ? 3 : 42,
            height: vertical ? 42 : 3,
            decoration: BoxDecoration(
              color: Colors.white38,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        ),
      ),
    );
  }

  Widget _paneContent(int i) {
    final item = panes[i];
    final positions = book.positions(item.m, item.frame, replay);
    final limits = _paperLimits(item);
    final quote = _tradeQuote(item);
    final editable =
        !item.hideTrades &&
        !selectingCandle &&
        !book.reviewing &&
        (replay || !item.offline && book.canExecutePaper);
    Candle? markQuote() {
      final current = quote();
      if (current != null && !replay) {
        book.mark(item.m, item.frame, current, replay: false);
      }
      return current;
    }

    final sourceBars = _chartBars(item);
    final bars = item.style == 'Heikin Ashi'
        ? heikinAshiBars(sourceBars)
        : sourceBars;
    final displayFrame = _chartFrame(item);
    final replayId = book.activeReplayId,
        generation = item.replayViewGeneration;
    final guided =
        item.drawing &&
        !selectingCandle &&
        active == i &&
        !const {'path', 'brush', 'highlighter'}.contains(item.drawingTool) &&
        drawingPointCount(item.drawingTool) > 1;
    final selected =
        active == i && !selectingCandle && !item.drawing && !item.crosshair
        ? item.selectedDrawing
        : null;
    return Expanded(
      child: Listener(
        onPointerDown: (_) {
          if (active != i && !replay && !selectingCandle)
            change(() => active = i);
        },
        child: Container(
          margin: count == 1 ? EdgeInsets.zero : const EdgeInsets.all(1),
          decoration: BoxDecoration(
            color: Colors.white,
            border: count > 1 && i == active
                ? Border.all(color: Colors.blue, width: 2)
                : null,
          ),
          child: bars.isEmpty
              ? Center(
                  child: (item.replayViewError ?? item.error) == null
                      ? const CircularProgressIndicator(color: Colors.black)
                      : SingleChildScrollView(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.cloud_off_outlined,
                                color: Color(0xff626a79),
                                size: 32,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                '${item.m.symbol}  /  ${providerLabel(item.m.provider)}',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Colors.black,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                marketLabel(
                                  item.replayViewError ?? item.error!,
                                ),
                                textAlign: TextAlign.center,
                                maxLines: 4,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xff525966),
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 8),
                              FilledButton(
                                onPressed: () {
                                  setState(() => item.error = null);
                                  if (replay) {
                                    item.replayViewUntil = null;
                                    _loadReplayView(item);
                                  } else {
                                    load(item);
                                  }
                                },
                                child: const Text('Retry'),
                              ),
                              if (item.m.provider == 'Dukascopy')
                                TextButton(
                                  onPressed: () => importCandles(i),
                                  style: TextButton.styleFrom(
                                    foregroundColor: const Color(0xff224bae),
                                  ),
                                  child: const Text('Backtest from CSV'),
                                ),
                            ],
                          ),
                        ),
                )
              : _chartFade(
                  'chart-pane-$i',
                  Stack(
                    fit: StackFit.expand,
                    children: [
                      RepaintBoundary(
                        child: PricePane(
                          key: ValueKey('${item.m.key}$displayFrame$replay'),
                          instrument: item.m,
                          events: [
                            for (final event in _economicCalendarEvents)
                              ChartEventMarker(
                                id: event.id,
                                time: event.time.millisecondsSinceEpoch ~/ 1000,
                                title: event.title,
                                currency: event.currency,
                                impact: event.impact,
                                timezone: _economicCalendarTimezone,
                                actual: event.actual,
                                forecast: event.forecast,
                                previous: event.previous,
                                comment: event.comment,
                              ),
                          ],
                          onEventTap: _showChartEconomicEvent,
                          isActive: tab == 1,
                          frame: displayFrame,
                          timezone: item.timezone,
                          onTimeScaleMenu: chartSettings,
                          bars: bars,
                          candleEnd:
                              _live &&
                                  tab == 1 &&
                                  !item.offline &&
                                  item.error == null
                              ? barEnd(bars.last, item.frame)
                              : null,
                          volumeOpacity:
                              item.inputs['volume']?['opacity']?.toDouble() ??
                              42,
                          independentScales: item.scales,
                          series: item.plots,
                          panels: item.panelPlots,
                          study: item.study,
                          onQtAction: selectingCandle
                              ? null
                              : (action) => _qtAction(item, action),
                          drawings: item.hideDrawings
                              ? const []
                              : [
                                  for (final d in item.drawings)
                                    if ((!replay ||
                                            item != p ||
                                            d.sessionId ==
                                                book.activeReplayId) &&
                                        drawingVisibleOnFrame(d, displayFrame))
                                      d,
                                ],
                          style: item.style,
                          grid: item.grid,
                          monochrome: item.monochrome,
                          view: item.view,
                          positions: item.hideTrades || choosing
                              ? const []
                              : positions,
                          pendingLimits:
                              item.hideTrades || choosing || selectingCandle
                              ? const []
                              : limits,
                          onLimitCancel: (id) =>
                              unawaited(_cancelLimit(item, id)),
                          onPaneSizesChanged: save,
                          onPositionClose: !editable
                              ? null
                              : (id) {
                                  final current = markQuote();
                                  if (current == null) return;
                                  final position = book
                                      .positions(item.m, item.frame, replay)
                                      .where((entry) => entry['id'] == id)
                                      .firstOrNull;
                                  if (position == null) return;
                                  try {
                                    book.close(
                                      item.m,
                                      item.frame,
                                      current,
                                      replay: replay,
                                      positionId: id,
                                      quantity: (position['quantity'] as num)
                                          .toDouble(),
                                    );
                                    setState(() {});
                                  } catch (e) {
                                    message(tradeError(e));
                                  }
                                },
                          onBracketChanged: !editable
                              ? null
                              : (id, field, price) {
                                  try {
                                    final current = markQuote();
                                    if (current == null) return;
                                    book.amend(
                                      item.m,
                                      item.frame,
                                      current,
                                      replay: replay,
                                      positionId: id,
                                      stop: field == 'stopLossPrice'
                                          ? price
                                          : null,
                                      target: field == 'takeProfitPrice'
                                          ? price
                                          : null,
                                    );
                                    setState(() {});
                                  } catch (e) {
                                    message(tradeError(e));
                                  }
                                },
                          onPriceActions: selectingCandle
                              ? null
                              : (index, price) =>
                                    priceMenu(item, bars[index], price),
                          onContextMenu: selectingCandle
                              ? null
                              : (index, price) => chartMenu(
                                  item,
                                  bars[index],
                                  price,
                                  item.view.contextDrawing,
                                ),
                          selectedDrawing: selected,
                          onDeselect: () =>
                              setState(() => item.selectedDrawing = null),
                          trendGuide: guided
                              ? (step, confirm) => _DrawingGuide(
                                  item.drawingTool,
                                  step,
                                  confirm,
                                  exitTool,
                                  snap45: _toolSnap(item),
                                  onSnap45: (value) => change(() {
                                    final draft = _toolDefaults.apply(ChartDrawing(item.drawingTool, const []));
                                    _rememberStyle(draft.ownedBy(null, metadata: {...?draft.original, 'snap45': value}));
                                  }),
                                )
                              : null,
                          drawingDefaults: item.drawing ? _toolDefaults : null,
                          snap45: _toolSnap(item),
                          onEdit:
                              item.locked || selectingCandle || item.crosshair
                              ? null
                              : (d) => setState(() => item.selectedDrawing = d),
                          onMove: item.locked || selectingCandle
                              ? null
                              : (original, moved) {
                                  if (!item.drawings.contains(original) ||
                                      original.locked) {
                                    return;
                                  }
                                  final alertId = original.original?['alertId'];
                                  if (alertId is String &&
                                      moved.points.isNotEmpty) {
                                    try {
                                      book.amendAlert(
                                        item.m,
                                        item.frame,
                                        replay,
                                        alertId,
                                        visible(item).last,
                                        moved.points.first.price,
                                      );
                                    } catch (e) {
                                      message('$e');
                                      return;
                                    }
                                  }
                                  change(() {
                                    item.replaceDrawings([
                                      for (final d in item.drawings)
                                        d == original ? moved : d,
                                    ]);
                                    item.selectedDrawing = moved;
                                  });
                                },
                          onAutoScaleChanged: (enabled) =>
                              change(() => item.autoScale = enabled),
                          scaleMode: item.scaleMode,
                          autoScale: item.autoScale,
                          crosshair: item.crosshair && !selectingCandle,
                          magnet: item.magnet,
                          drawingTool:
                              item.drawing && !selectingCandle && active == i
                              ? item.drawingTool
                              : null,
                          onOlder: () {
                            if (replay &&
                                item == p &&
                                (item.dynamicClock ||
                                    !canAggregateReplay(
                                      item.frame,
                                      _chartFrame(item),
                                    ))) {
                              _loadReplayView(item, older: true);
                            } else {
                              load(item, older: true);
                            }
                          },
                          onDrawing:
                              item.drawing && !selectingCandle && active == i
                              ? (drawing) => commitDrawing(item, drawing)
                              : null,
                          choose: selectingCandle
                              ? (index) {
                                  if (!mounted ||
                                      p != item ||
                                      replayId != book.activeReplayId ||
                                      generation != item.replayViewGeneration ||
                                      !selectingCandle ||
                                      index < 0 ||
                                      index >= bars.length)
                                    return;
                                  if (replay) {
                                    _selectReplayBar(bars[index]);
                                  } else {
                                    startReplay(index);
                                  }
                                }
                              : null,
                        ),
                      ),
                      if (!guided && !selectingCandle) _legend(item, bars),
                      if (selected != null) _drawingOverlay(item, selected),
                      if (!selectingCandle &&
                          !_capturing &&
                          (positions.isNotEmpty ||
                              limits.isNotEmpty ||
                              item.hideTrades))
                        Positioned(
                          left: 0,
                          bottom: item.error == null ? 28 : 60,
                          child: IconButton(
                            tooltip: item.hideTrades
                                ? 'Show trades on chart'
                                : 'Hide trades on chart',
                            iconSize: 18,
                            color: const Color(0x59000000),
                            icon: Icon(
                              item.hideTrades
                                  ? Icons.visibility_off_outlined
                                  : Icons.visibility_outlined,
                            ),
                            onPressed: () => change(
                              () => item.hideTrades = !item.hideTrades,
                            ),
                          ),
                        ),
                      if (item.error != null)
                        Align(
                          alignment: Alignment.bottomLeft,
                          child: TextButton(
                            onPressed: () => load(item),
                            child: const Text(
                              'Stale data / Retry',
                              style: TextStyle(color: Colors.red),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  final _chartImage = GlobalKey();
  bool _capturing = false;

  Future<void> _saveChartImage() async {
    if (_capturing || p.bars.isEmpty) return;
    setState(() => _capturing = true);
    final symbol = p.m.symbol.replaceAll(RegExp('[^a-zA-Z0-9_-]'), '_');
    final name =
        'TVX-$symbol-${p.frame}-${DateTime.now().millisecondsSinceEpoch}.png';
    try {
      await WidgetsBinding.instance.endOfFrame;
      final boundary = _chartImage.currentContext?.findRenderObject();
      if (!mounted || boundary is! RenderRepaintBoundary) return;
      final png = await chartPng(boundary);
      if (!mounted) return;
      await saveChartToPictures(name, png.buffer.asUint8List());
      if (mounted) message('Chart image saved to Pictures');
    } catch (error) {
      if (mounted) message('Could not save chart image. $error');
    } finally {
      if (mounted) {
        setState(() => _capturing = false);
      } else {
        _capturing = false;
      }
    }
  }

  Future<void> moreChartTools() async {
    play?.cancel();
    final selected = await showTerminalSheet<VoidCallback>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      enableDrag: false,
      showDragHandle: false,
      sheetAnimationStyle: _sheetMotion,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        void pick(VoidCallback action) => Navigator.pop(ctx, action);
        Widget section(String title) => SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 16, 9),
            child: Text(
              title.toUpperCase(),
              style: const TextStyle(
                color: TerminalColors.muted,
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: .8,
              ),
            ),
          ),
        );
        Widget rows(List<_Action> actions) => SliverList.builder(
          itemCount: actions.length,
          itemBuilder: (context, index) {
            final action = actions[index];
            final callback = action.$3;
            return ListTile(
              minTileHeight: 54,
              leading: Icon(action.$2, size: 21),
              title: Text(action.$1),
              trailing: const Icon(Icons.chevron_right, size: 20),
              enabled: callback != null,
              onTap: callback == null ? null : () => pick(callback),
            );
          },
        );
        final quick = <_Action>[
          ('Layout', Icons.grid_view, chooseLayout),
          (
            full ? 'Exit fullscreen' : 'Fullscreen',
            full ? Icons.fullscreen_exit : Icons.fullscreen,
            () => setState(() => full = !full),
          ),
          (
            p.crosshair ? 'Crosshair on' : 'Crosshair',
            Icons.gps_fixed,
            toggleCrosshair,
          ),
          (
            p.grid ? 'Grid on' : 'Grid',
            Icons.grid_4x4,
            () => change(() => p.grid = !p.grid),
          ),
        ];
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: .84,
          minChildSize: .42,
          maxChildSize: .96,
          builder: (ctx, scroll) => Material(
            color: TerminalColors.panel,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            clipBehavior: Clip.antiAlias,
            child: CustomScrollView(
              controller: scroll,
              slivers: [
                SliverAppBar(
                  primary: false,
                  pinned: true,
                  automaticallyImplyLeading: false,
                  backgroundColor: TerminalColors.panel,
                  surfaceTintColor: Colors.transparent,
                  scrolledUnderElevation: 0,
                  toolbarHeight: 84,
                  titleSpacing: 20,
                  title: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('More chart tools'),
                      const SizedBox(height: 4),
                      Text(
                        '${p.m.symbol} · TVX · ${_chartFrame(p)}',
                        style: const TextStyle(
                          color: TerminalColors.muted,
                          fontSize: 12,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                  actions: [
                    IconButton(
                      tooltip: 'Close chart tools',
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close, size: 20),
                    ),
                    const SizedBox(width: 6),
                  ],
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 2),
                  sliver: SliverGrid.builder(
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 4,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                          childAspectRatio: .96,
                        ),
                    itemCount: quick.length,
                    itemBuilder: (context, index) {
                      final action = quick[index];
                      final isSelected =
                          index == 2 && p.crosshair || index == 3 && p.grid;
                      return Material(
                        color: TerminalColors.field,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                          side: BorderSide(
                            color: isSelected
                                ? TerminalColors.muted
                                : TerminalColors.line,
                          ),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => pick(action.$3!),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                action.$2,
                                size: 21,
                                color: isSelected
                                    ? TerminalColors.blue
                                    : TerminalColors.ink,
                              ),
                              const SizedBox(height: 8),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 3,
                                ),
                                child: Text(
                                  action.$1,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 11),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                section('Analysis & trading'),
                rows([
                  ('Pine Editor', Icons.code, editor),
                  if (!replay && !choosing)
                    (
                      'Start backtest',
                      Icons.fast_rewind_outlined,
                      selectReplay,
                    ),
                  (
                    'Paper dashboard',
                    Icons.account_balance_wallet_outlined,
                    paperDashboard,
                  ),
                  (
                    'Chart screenshot',
                    Icons.photo_camera_outlined,
                    _saveChartImage,
                  ),
                ]),
                section('Chart'),
                rows([
                  ('Add symbol', Icons.add_circle_outline, search),
                  ('Chart type', Icons.candlestick_chart_outlined, chartType),
                  ('Go to date', Icons.calendar_today_outlined, goToDate),
                  ('Date range', Icons.date_range_outlined, dateRange),
                  ('Object tree', Icons.layers_outlined, objectTree),
                  ('Chart settings', Icons.settings_outlined, chartSettings),
                  (
                    'Reset chart view',
                    Icons.settings_backup_restore,
                    resetChart,
                  ),
                  if (p.m.provider == 'Dukascopy' && !replay && !choosing)
                    (
                      'Backtest from CSV',
                      Icons.file_open_outlined,
                      () => importCandles(active),
                    ),
                ]),
                const SliverToBoxAdapter(child: SizedBox(height: 20)),
              ],
            ),
          ),
        );
      },
    );
    if (mounted && selected != null) selected();
  }

  Widget terminal(bool wide) {
    VoidCallback? historyAction(bool redo) =>
        p.locked || (redo ? p.redo : p.undo).isEmpty
        ? null
        : () => change(() {
            (redo ? p.undo : p.redo).add(p.drawings);
            p.drawings = (redo ? p.redo : p.undo).removeLast();
          });
    final editing = !choosing && !p.crosshair && p.selectedDrawing != null;
    final actions = p.drawing || editing
        ? <Widget>[
            if (p.drawing)
              tool('Exit tool', Icons.close, exitTool)
            else
              tool(
                'Drawing tools',
                _drawingIcon(p.selectedDrawing!.tool),
                draw,
              ),
            tool(
              'Magnet',
              Icons.gps_fixed,
              () => change(() => p.magnet = !p.magnet),
            ),
            tool(
              'Keep drawing',
              Icons.add_box_outlined,
              () => change(() => p.keepDrawing = !p.keepDrawing),
            ),
            tool(
              'Lock all',
              p.locked ? Icons.lock_outline : Icons.lock_open,
              () => change(() {
                p.locked = !p.locked;
                if (p.locked) p.selectedDrawing = null;
              }),
            ),
            tool(
              'Hide drawings',
              p.hideDrawings ? Icons.visibility_off : Icons.visibility,
              () => change(() {
                p.hideDrawings = !p.hideDrawings;
                if (p.hideDrawings) p.selectedDrawing = null;
              }),
            ),
            tool('Object tree', Icons.layers_outlined, objectTree),
            tool(
              'Fullscreen',
              full ? Icons.fullscreen_exit : Icons.fullscreen,
              () => setState(() => full = !full),
            ),
            if (editing) ...[
              tool('Undo drawing', Icons.undo, historyAction(false)),
              tool('Redo drawing', Icons.redo, historyAction(true)),
            ],
          ]
        : <Widget>[
            tool('Analysis Hub', Icons.hub_outlined, showAnalysisHub),
            tool('More chart tools', Icons.more_horiz, moreChartTools),
            _symbolRoller(),
            Tooltip(
              message: 'Timeframe',
              child: TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(40, 44),
                  padding: EdgeInsets.zero,
                  foregroundColor: Colors.white,
                ),
                onPressed: choosing ? null : frames,
                child: AnimatedSwitcher(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 160),
                  child: Text(
                    _chartFrame(p),
                    key: ValueKey(_chartFrame(p)),
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
            _starredItemsMenu(),
            if (!choosing) tool('Drawing tools', Icons.draw_outlined, draw),
            tool('Indicators', Icons.query_stats, indicators),
            if (!choosing)
              tool(
                replay ? 'Backtest order' : 'Trade',
                Icons.multiline_chart_rounded,
                order,
              ),

            tool('Undo drawing', Icons.undo, historyAction(false)),
            tool('Redo drawing', Icons.redo, historyAction(true)),
            const VerticalDivider(width: 13, indent: 12, endIndent: 12),
            tool('Chart type', Icons.candlestick_chart_outlined, chartType),
            tool('Crosshair', Icons.gps_fixed, toggleCrosshair),
            tool('Object tree', Icons.layers_outlined, objectTree),
            tool(
              'Chart screenshot',
              Icons.photo_camera_outlined,
              _saveChartImage,
            ),
            tool('Reset chart view', Icons.settings_backup_restore, resetChart),
            tool('Go to date', Icons.calendar_today_outlined, goToDate),
            tool('Chart settings', Icons.settings_outlined, chartSettings),
            tool(
              'Fullscreen',
              full ? Icons.fullscreen_exit : Icons.fullscreen,
              () => setState(() => full = !full),
            ),
          ];
    return Column(
      children: [
        Expanded(
          child: RepaintBoundary(
            key: _chartImage,
            child: replay || choosing
                ? Row(children: [pane(active)])
                : switch (layout) {
                    'Stacked' => Column(
                      children: [
                        pane(0),
                        _paneDivider(vertical: false, swaps: [(0, 1)]),
                        pane(1),
                      ],
                    ),
                    'Three charts' => Row(
                      children: [
                        pane(0),
                        _paneDivider(vertical: true, swaps: [(0, 1)]),
                        Expanded(
                          child: Column(
                            children: [
                              pane(1),
                              _paneDivider(vertical: false, swaps: [(1, 2)]),
                              pane(2),
                            ],
                          ),
                        ),
                      ],
                    ),
                    '2 x 2' => Column(
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              pane(0),
                              _paneDivider(vertical: true, swaps: [(0, 1)]),
                              pane(1),
                            ],
                          ),
                        ),
                        _paneDivider(vertical: false, swaps: [(0, 2), (1, 3)]),
                        Expanded(
                          child: Row(
                            children: [
                              pane(2),
                              _paneDivider(vertical: true, swaps: [(2, 3)]),
                              pane(3),
                            ],
                          ),
                        ),
                      ],
                    ),
                    _ => Row(
                      children: [
                        for (int i = 0; i < count; i++) ...[
                          if (i > 0)
                            _paneDivider(vertical: true, swaps: [(i - 1, i)]),
                          pane(i),
                        ],
                      ],
                    ),
                  },
          ),
        ),
        if (replay)
          LinearProgressIndicator(
            value: _extendingReplay || p.replayViewLoading
                ? null
                : cursor! / p.bars.length,
            minHeight: 2,
            color: accent,
            backgroundColor: surface,
          ),
        if (replay || choosing)
          ColoredBox(
            color: panel,
            child: Row(
              children: [
                const SizedBox(width: 12),
                Expanded(
                  child: selectingCandle
                      ? Text(
                          choosing
                              ? 'Tap the starting candle'
                              : 'Tap a candle to move replay',
                          maxLines: 1,
                        )
                      : p.drawing
                      ? Text(
                          '${drawingToolCatalog.firstWhere((tool) => tool.id == p.drawingTool).name}  /  ${p.drawingTool == 'brush' || p.drawingTool == 'highlighter'
                              ? 'Drag'
                              : p.drawingTool == 'path'
                              ? 'Repeat last point to finish'
                              : 'Tap anchors'}',
                          maxLines: 1,
                        )
                      : Tooltip(
                          message: 'Seek backtest',
                          child: InkWell(
                            onTap: _seekBacktest,
                            child: SizedBox(
                              height: 44,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    book.reviewing ? 'Review' : 'Backtest',
                                    style: const TextStyle(
                                      color: accent,
                                      fontSize: 12,
                                    ),
                                    maxLines: 1,
                                  ),
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      '$cursor / ${p.bars.length}',
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                ),
                if (choosing)
                  tool('Backtest settings', Icons.tune, _configureBacktest),
                if (replay) ...[
                  tool(
                    selectingReplayCandle
                        ? 'Cancel candle selection'
                        : 'Select candle',
                    selectingReplayCandle ? Icons.close : Icons.ads_click,
                    () {
                      if (selectingReplayCandle) {
                        setState(() {
                          selectingReplayCandle = false;
                          p.replayViewGeneration++;
                          p.replayViewLoading = false;
                        });
                      } else {
                        selectReplay();
                      }
                    },
                  ),
                  tool('Results', Icons.query_stats_rounded, dashboard),
                  tool('Previous bar', Icons.skip_previous, () {
                    play?.cancel();
                    if (selectingReplayCandle) return;
                    if (p.dynamicClock || _chartFrame(p) != p.frame) {
                      _stepDisplayed(-1);
                    } else {
                      _moveBacktest(cursor! - 1);
                    }
                  }),
                  tool(
                    'Play or pause',
                    play?.isActive == true ? Icons.pause : Icons.play_arrow,
                    togglePlay,
                  ),
                  tool('Next bar', Icons.skip_next, step),
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(40, 44),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () => setState(() {
                      play?.cancel();
                      speed = speed == 8 ? 1 : speed * 2;
                    }),
                    child: Text('${speed}x'),
                  ),
                ],
                tool('Exit backtest', Icons.close, exitReplay),
              ],
            ),
          ),
        SizedBox(
          height: 52,
          child: LayoutBuilder(
            builder: (_, c) => _chartFade(
              p.drawing || editing ? 'drawing-rail' : 'chart-rail',
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: c.maxWidth),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: actions,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget tool(String name, IconData icon, VoidCallback? fn) => IconButton(
    tooltip: name,
    onPressed: fn,
    iconSize: 24,
    style: IconButton.styleFrom(
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: EdgeInsets.zero,
      minimumSize: const Size(40, 44),
    ),
    color:
        (name == 'Drawing tools' && p.drawing ||
            name == 'Crosshair' && p.crosshair ||
            name == 'Backtest order')
        ? accent
        : null,
    icon: _railIcon(name, icon),
  );
  int speed = 1;
  Future<void> goToDate() async {
    final pane = p, id = book.activeReplayId;
    final bars = visible(pane);
    if (bars.isEmpty) return;
    play?.cancel();
    final remote =
        !pane.offline &&
        pane.m.provider == 'Dukascopy' &&
        widget.app.history == historyFor;
    var first = bars.first.time;
    try {
      if (remote && !replay)
        first = await dukascopyEarliest(pane.m, pane.frame);
    } catch (e) {
      if (mounted) message('History availability could not be loaded.');
      return;
    }
    if (!mounted || pane != p || id != book.activeReplayId) return;
    final selected = await showDatePicker(
      context: context,
      firstDate: chartDate(first, pane.timezone),
      lastDate: chartDate(
        replay || pane.offline
            ? bars.last.time
            : DateTime.now().millisecondsSinceEpoch ~/ 1000,
        pane.timezone,
      ),
    );
    if (!mounted || selected == null || pane != p || id != book.activeReplayId)
      return;
    final stamp = chartMidnight(
      selected.year,
      selected.month,
      selected.day,
      pane.timezone,
    );
    if (stamp < bars.first.time || stamp > bars.last.time) {
      if (!remote || replay) return;
      final frame = pane.frame;
      try {
        message('Loading the selected history window...');
        final page = await dukascopyHistoryPage(
          pane.m,
          frame,
          before: chartMidnight(
            selected.year,
            selected.month,
            selected.day + 1,
            pane.timezone,
          ),
        );
        if (!mounted ||
            pane != p ||
            id != book.activeReplayId ||
            pane.frame != frame)
          return;
        if (page.bars.isEmpty) {
          message('No candles in this window. Choose another date.');
          return;
        }
        if (_liveWorkspace == null) _prepareReplayPane();
        p.historyGeneration++;
        p.bars = page.bars;
        p.historyBefore = page.nextBefore;
        p.historyExhausted = page.exhausted;
        choosing = true;
        _indicators(p);
        setState(() => p.view.goTo(stamp));
        return;
      } catch (e) {
        if (mounted && pane == p)
          message('Could not load this history window.');
        return;
      }
    }
    if (mounted && pane == p) setState(() => pane.view.goTo(stamp));
  }

  Future<void> draw({String? group}) async {
    play?.cancel();
    final selected = await showTerminalSheet<String>(
      context: context,
      sheetAnimationStyle: _sheetMotion,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: false,
      backgroundColor: panel,
      shape: const RoundedRectangleBorder(),
      builder: (_) => FractionallySizedBox(
        heightFactor: .96,
        child: _DrawingPicker(
          p,
          change,
          starred: starredDrawingTools,
          onToggleFavorite: _toggleDrawingFavorite,
          initialGroup: group,
        ),
      ),
    );
    if (selected == null || !mounted) return;
    if (selected == 'objects') {
      if (p.drawings.isEmpty) {
        message('No drawings on this chart');
        return;
      }
      final index = await showTerminalSheet<int>(
        context: context,
        builder: (ctx) => ListView(
          shrinkWrap: true,
          children: [
            for (final (i, d) in p.drawings.indexed)
              ListTile(
                leading: _DrawingGlyph(d.tool, Color(d.color)),
                title: Text(
                  drawingToolCatalog.firstWhere((t) => t.id == d.tool).name,
                ),
                subtitle: Text(
                  '${d.points.first.price.toStringAsFixed(p.m.decimals)}  ${d.text}',
                ),
                onTap: () => Navigator.pop(ctx, i),
              ),
            if (!p.locked)
              ListTile(
                title: const Text('Clear unlocked drawings'),
                onTap: () => Navigator.pop(ctx, -1),
              ),
          ],
        ),
      );
      if (index == null || !mounted) return;
      if (p.locked) {
        message('Unlock all drawings to edit');
        return;
      }
      if (index < 0) {
        change(
          () => p.replaceDrawings(p.drawings.where((d) => d.locked).toList()),
        );
      } else {
        editDrawing(p, p.drawings[index], selectResult: true);
      }
      return;
    }
    _activateDrawingTool(selected);
  }

  void _activateDrawingTool(String selected) {
    if (choosing || (p.locked && selected != 'crosshair')) {
      message(
        choosing
            ? 'Select the starting candle first'
            : 'Unlock all drawings to draw',
      );
      return;
    }
    change(() {
      p.selectedDrawing = null;
      if (selected == 'crosshair') {
        p.crosshair = true;
        p.drawing = false;
      } else {
        p.crosshair = false;
        p.hideDrawings = false;
        p.drawingTool = selected;
        p.drawing = true;
      }
    });
  }

  IconData _drawingIcon(String id) => switch (id) {
    'crosshair' || 'crossline' => Icons.center_focus_strong,
    'trendline' || 'ray' || 'extended' || 'arrow' => Icons.trending_up,
    'info_line' => Icons.info_outline,
    'trend_angle' => Icons.architecture,
    'channel' || 'flat_top_bottom' || 'disjoint_channel' => Icons.linear_scale,
    'pitchfork' ||
    'schiff_pitchfork' ||
    'modified_schiff_pitchfork' ||
    'inside_pitchfork' => Icons.fork_right,
    'hline' || 'hray' => Icons.horizontal_rule,
    'vline' => Icons.vertical_align_center,
    'fib' ||
    'fib_ext' ||
    'fib_fan' ||
    'fib_channel' ||
    'fib_time_zone' ||
    'gann_box' ||
    'gann_fan' ||
    'gann_square' => Icons.stacked_line_chart,
    'rect' || 'triangle' || 'circle' => Icons.crop_square,
    'brush' || 'highlighter' || 'path' => Icons.gesture,
    'text' || 'callout' => Icons.title,
    'long_position' => Icons.trending_up,
    'short_position' => Icons.trending_down,
    'anchored_vp' || 'anchored_vwap' => Icons.bar_chart,
    'measure' || 'price_range' || 'date_range' => Icons.straighten,
    _ => Icons.insights,
  };

  Future<void> scaleMode() async {
    final selected = await options('Price scale', [
      'Regular',
      'Percent',
      'Logarithmic',
    ]);
    if (selected == null || !mounted) return;
    change(
      () => p.scaleMode = switch (selected) {
        'Percent' => ScaleMode.percent,
        'Logarithmic' => ScaleMode.log,
        _ => ScaleMode.regular,
      },
    );
  }

  void toggleCrosshair() => change(() {
    p.drawing = false;
    p.crosshair = !p.crosshair;
  });

  DrawingDefaults get _toolDefaults => DrawingDefaults(records[drawingDefaultsKey]);

  bool _toolSnap(_Pane item) {
    final saved = _toolDefaults.tools[item.drawingTool];
    return saved is Map ? saved['snap45'] == true : item.snap45;
  }

  void _rememberStyle(ChartDrawing drawing) {
    if (!_alertMarker(drawing.original ?? const {})) {
      records[drawingDefaultsKey] = _toolDefaults.save(drawing);
    }
  }

  Future<void> commitDrawing(
    _Pane pane,
    ChartDrawing drawing, {
    bool allowContext = false,
  }) async {
    final owner = replay ? book.activeReplayId : null;
    final market = pane.m.key, frame = pane.frame;
    if (drawing.tool == 'text' || drawing.tool == 'callout') {
      var note = drawing.text;
      final text = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(drawing.tool == 'text' ? 'Text note' : 'Callout'),
          content: TextField(
            onChanged: (value) => note = value,
            autofocus: true,
            maxLength: 500,
            decoration: const InputDecoration(labelText: 'Text'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, note.trim()),
              child: const Text('Save'),
            ),
          ],
        ),
      );
      if (text == null || text.isEmpty || !mounted) return;
      drawing = ChartDrawing(drawing.tool, drawing.points, text: text,
          color: drawing.color, width: drawing.width, style: drawing.style, original: drawing.original);
    }
    if (allowContext && !_alertMarker(drawing.original ?? const {})) drawing = _toolDefaults.apply(drawing);
    if (!mounted ||
        pane != p ||
        (!pane.drawing && !allowContext) ||
        pane.locked ||
        pane.hideDrawings ||
        pane.m.key != market ||
        pane.frame != frame ||
        (replay ? book.activeReplayId : null) != owner) {
      return;
    }
    change(() {
      final stored = drawing.ownedBy(
        owner,
        metadata: owner == null
            ? drawing.original
            : {
                ...?drawing.original,
                'id':
                    'draw-${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(1 << 30)}',
              },
      );
      pane.replaceDrawings([...pane.drawings, stored]);
      pane.drawing = allowContext ? false : pane.keepDrawing;
      pane.selectedDrawing = pane.keepDrawing ? null : stored;
      pane.crosshair = false;
    });
  }

  Future<void> editDrawing(
    _Pane item,
    ChartDrawing drawing, {
    bool selectResult = false,
  }) async {
    play?.cancel();
    final wasSelected = selectResult || item._selection == drawing;
    var result = await showTerminalSheet<Object>(
      context: context,
      sheetAnimationStyle: _sheetMotion,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: false,
      backgroundColor: Colors.black,
      shape: const RoundedRectangleBorder(),
      builder: (ctx) => DrawingSettings(
        drawing: drawing,
        frames: timeframesFor(item.m),
        bars: item.bars,
      ),
    );
    if (!mounted || result == null || item.locked) return;
    final next = [...item.drawings];
    final index = next.indexOf(drawing);
    if (index < 0) return;
    if (result is ChartDrawing) {
      final alertId = drawing.original?['alertId'];
      if (alertId is String && result.points.isNotEmpty) {
        try {
          book.amendAlert(
            item.m,
            item.frame,
            replay,
            alertId,
            visible(item).last,
            result.points.first.price,
          );
        } catch (e) {
          message('$e');
          return;
        }
      }
      if (drawing.original?['alertId'] is String && result.style != 'dotted') {
        result = ChartDrawing(
          result.tool,
          result.points,
          text: result.text,
          color: result.color,
          width: result.width,
          style: 'dotted',
          locked: result.locked,
          sessionId: result.sessionId,
          original: result.original,
        );
      }
      _rememberStyle(result);
      next[index] = result.ownedBy(
        drawing.sessionId,
        metadata: result.original,
      );
    } else if (result == 'delete') {
      final alertId = drawing.original?['alertId'];
      if (alertId is String) {
        try {
          book.cancelAction(item.m, item.frame, replay, alertId);
        } catch (e) {
          message('$e');
          return;
        }
      }
      next.removeAt(index);
    }
    change(() {
      item.replaceDrawings(next);
      if (wasSelected && result is ChartDrawing && !result.locked) {
        item.selectedDrawing = next[index];
      } else if (wasSelected) {
        item.selectedDrawing = null;
      }
    });
  }

  Future<void> chartType() async {
    final style = await options('Chart type', _chartStyles);
    if (style != null && mounted) change(() => p.style = style);
  }

  void dashboard() {
    play?.cancel();
    book.dashboard(
      context,
      onBackup: backupMenu,
      onResume: resumeSession,
      onDelete: (session) {
        if (session['id'] == book.activeReplayId) exitReplay();
        book.deleteSession(session['id']);
        setState(() {});
      },
      onStart: () async {
        if (replay || choosing) exitReplay();
        if (tab != 1) go(1);
        final pane = p;
        if (pane.bars.isEmpty || pane.error != null) await load(pane);
        if (mounted && pane == p && tab == 1) selectReplay();
      },
    );
  }

  List<Candle> _readReplayBars(dynamic raw) {
    if (raw is! List || raw.isEmpty)
      throw const FormatException('Session candles unavailable');
    final bars = <Candle>[];
    for (final row in raw) {
      if (row is! List ||
          row.length != 6 ||
          row[0] is! int ||
          row.any((v) => v is! num || !v.isFinite) ||
          bars.isNotEmpty && row[0] <= bars.last.time ||
          row[3] <= 0 ||
          row[3] > min(row[1], row[4]) ||
          row[2] < max(row[1], row[4]) ||
          row[5] < 0) {
        throw const FormatException('Invalid session candle snapshot');
      }
      bars.add(
        Candle(
          row[0],
          row[1].toDouble(),
          row[2].toDouble(),
          row[3].toDouble(),
          row[4].toDouble(),
          row[5].toDouble(),
        ),
      );
    }
    return bars;
  }

  void _restoreReplayExtras(RowData session, {_Pane? target}) {
    final item = target ?? p;
    final data = session['replayData'];
    item.dynamicClock = data is Map && data['dynamicClock'] == true;
    item.observationFrames.clear();
    if (data is Map && data['candleFrames'] is Map) {
      for (final e in (data['candleFrames'] as Map).entries) {
        final time = int.tryParse(e.key.toString());
        if (time != null &&
            e.value is String &&
            timeframesFor(item.m).contains(e.value))
          item.observationFrames[time] = e.value;
      }
    }
    final chart = session['chartState'];
    if (chart is! Map) return;
    item.historyBefore = chart['historyBefore'] as int?;
    item.historyExhausted = chart['historyExhausted'] == true;
    final comparisons = chart['comparisonBars'];
    if (comparisons is Map) {
      for (final e in comparisons.entries) {
        if (e.key is String && e.value is List && e.value.isNotEmpty) {
          item.comparisonBars[e.key] = _readReplayBars(e.value);
        }
      }
    }
    final cached = chart['replayView'];
    if (cached is Map &&
        cached['frame'] == (item.replayFrame ?? item.frame) &&
        (item.dynamicClock ||
            item.replayFrame != null &&
                !canAggregateReplay(item.frame, item.replayFrame!))) {
      // Optional display data must never compromise the execution snapshot.
      try {
        final until = cached['until'];
        final before = cached['before'];
        final latest = item.bars
            .where((b) => b.time == session['replayTime'])
            .firstOrNull;
        if (until is! int ||
            latest == null ||
            until >
                (session['replayCutoff'] as int? ??
                    barEnd(latest, item.frame)) ||
            before != null && before is! int) {
          throw const FormatException('Invalid display cache range');
        }
        List<Candle> readDisplay(dynamic raw) {
          final bars = raw is List && raw.isEmpty
              ? <Candle>[]
              : _readReplayBars(raw);
          if (bars.any(
            (b) => barEnd(b, item.replayFrame ?? item.frame) > until,
          )) {
            throw const FormatException('Display cache exceeds its cutoff');
          }
          return bars;
        }

        final bars = readDisplay(cached['bars']);
        if (before is int &&
            (before > until || bars.isNotEmpty && before > bars.first.time)) {
          throw const FormatException('Invalid display history cursor');
        }
        final restoredComparisons = <String, List<Candle>>{};
        final rawComparisons = cached['comparisons'];
        if (rawComparisons is! Map) {
          throw const FormatException('Invalid display comparisons');
        }
        for (final e in rawComparisons.entries) {
          if (e.key is String && item.comparisons.containsKey(e.key)) {
            restoredComparisons[e.key] = readDisplay(e.value);
          }
        }
        item.replayViewBars = bars;
        item.replayViewUntil = until;
        item.replayViewBefore = before as int?;
        item.replayViewExhausted = cached['exhausted'] == true;
        item.replayComparisons.addAll(restoredComparisons);
      } on FormatException {
        // Refetch only this cache; retain the saved ledger and execution bars.
      }
    }
    for (final (key, stack) in [
      ('undoDrawings', item.undo),
      ('redoDrawings', item.redo),
    ]) {
      stack.clear();
      for (final step in (chart[key] as List? ?? const []).take(80)) {
        stack.add([
          for (final d in step as List)
            if (d['backtestSessionId'] == session['id'])
              ChartDrawing.fromJson(Map<String, dynamic>.from(d)),
        ]);
      }
    }
  }

  void _restoreReview(RowData session, dynamic savedCursor, int latest) {
    book.resumeReplay(session['id'] as String);
    final data = session['replayData'];
    if (p.dynamicClock && data is Map && data['reviewCutoff'] is int) {
      final observation = data['reviewObservation'];
      try {
        var frame = _chartFrame(p);
        var bars = p.replayViewBars;
        if (observation != null) {
          if (observation is! Map ||
              observation['frame'] is! String ||
              !timeframesFor(p.m).contains(observation['frame']) ||
              observation['bars'] is! List ||
              (observation['bars'] as List).length > 200000) {
            throw const FormatException('Invalid review observation cache');
          }
          frame = observation['frame'];
          bars = _readReplayBars(observation['bars']);
          if (bars.any((b) => barEnd(b, frame) > data['reviewCutoff'])) {
            throw const FormatException('Review cache exceeds its clock');
          }
        }
        _projectReplay(p, bars, frame, data['reviewCutoff']);
      } on StateError {
        cursor = latest;
      } on FormatException {
        cursor = latest;
      }
      return;
    }
    if (savedCursor is! int || savedCursor < 1 || savedCursor >= latest) return;
    cursor = savedCursor;
    try {
      book.seekReplay(
        p.m,
        p.frame,
        p.bars,
        latest,
        savedCursor,
        datasetId: p.csvId,
      );
    } on StateError {
      // Older imports may not contain rewind checkpoints. Keep the ledger intact.
      cursor = latest;
    }
  }

  Future<void> resumeSession(RowData s) async {
    play?.cancel();
    if (s['id'] == book.activeReplayId && replay) {
      change(() => tab = 1);
      return;
    }
    final source = s['marketSource'];
    final frame = s['executionTimeframe'] ?? s['timeframe'];
    final instrument = catalog.values
        .where(
          (m) =>
              m.symbol == s['symbol'] &&
              m.id == source?['pair'] &&
              providerId(m) == source?['provider'] &&
              timeframesFor(m).contains(frame),
        )
        .firstOrNull;
    final saved = s['replayBar'];
    final time = s['replayTime'];
    if (instrument == null ||
        frame is! String ||
        saved is! Map ||
        time is! int ||
        saved['time'] != time ||
        (s['dataProvider'] ?? providerId(instrument)) !=
            providerId(instrument)) {
      message(
        'This backtest needs a matching market and saved candle. Its stored data is preserved.',
      );
      return;
    }
    final previous = p, startingTab = tab, previousId = book.activeReplayId;
    try {
      final savedBar = Candle(
        time,
        saved['open'].toDouble(),
        saved['high'].toDouble(),
        saved['low'].toDouble(),
        saved['close'].toDouble(),
        saved['volume'].toDouble(),
      );
      if (s['lastMarketPrice'] != null &&
          s['lastMarketPrice'] != savedBar.close) {
        throw const FormatException(
          'Saved price differs from the backtest candle',
        );
      }
      final data = s['replayData'];
      final dataset = source?['datasetId'] as String?;
      final offline = data is Map
          ? data['offline'] == true
          : dataset?.startsWith('tvx-csv-') == true ||
                (s['label'] as String? ?? '').startsWith('CSV / ');
      List<Candle> bars;
      if (data is Map && data['bars'] is List) {
        bars = _readReplayBars(data['bars']);
      } else if (offline) {
        if (dataset == null || !dataset.startsWith('tvx-csv-')) {
          throw const FormatException('Original CSV identity unavailable.');
        }
        message('Select the original CSV once to restore this older session.');
        final file = await FilePicker.platform.pickFiles(withData: true);
        if (file == null) return;
        final bytes = file.files.single.bytes!;
        if (bytes.length > 8000000 || await _csvId(bytes) != dataset) {
          throw const FormatException(
            'Select the original CSV for this backtest.',
          );
        }
        bars = await Isolate.run(() => readDukaCsv(utf8.decode(bytes), frame));
      } else {
        final cutoff = barEnd(savedBar, frame);
        final until = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000 + 1;
        final before = min(until, cutoff + (cutoff - time) * 120);
        message('Loading ' + instrument.symbol + ' at the saved candle...');
        bars = await widget.app.history(instrument, frame, before: before);
      }
      if (!mounted ||
          previous != p ||
          startingTab != tab ||
          previousId != book.activeReplayId ||
          !book.sessions.contains(s))
        return;
      final i = bars.indexWhere((b) => b.time == time);
      if (i < 0)
        throw const FormatException(
          'Saved candle is outside available history',
        );
      if (data is Map &&
          !_sameCandleRow(_candleRow(bars[i]), _candleRow(savedBar))) {
        throw const FormatException(
          'Session candles differ from its trading ledger',
        );
      }
      if (data is Map &&
          ((offline && data['csvId'] != dataset) ||
              (!offline && dataset != null))) {
        throw const FormatException(
          'Session dataset identity differs from its saved candles',
        );
      }
      if (!offline) {
        final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        bars = freezeReplayBars(
          bars,
          frame,
          data is Map && data['closedOnly'] != true
              ? min(now, bars.last.time)
              : now,
          executed: i + 1,
        );
      }
      final next = _Pane(instrument);
      final chart = s['chartState'];
      _restorePaneState(
        next,
        chart is Map ? Map<String, dynamic>.from(chart) : previous.json(),
      );
      next
        ..m = instrument
        ..frame = frame
        ..offline = offline
        ..csvId = offline ? dataset : null
        ..bars = [...bars.take(i), savedBar, ...bars.skip(i + 1)];
      _restoreAnnotations(savedSession: s, target: next);
      _restoreReplayExtras(s, target: next);
      _captureReplay();
      if (replay) {
        cursor = null;
        book.finishReplay(archive: false);
      }
      change(() {
        _forwardAfter = data is Map && data['forwardAfter'] is int
            ? data['forwardAfter']
            : null;
        _enterReplayPane(next);
        choosing = false;
        selectingReplayCandle = false;
        tab = 1;
        cursor = i + 1;
        replaySnapshot = [for (final b in next.bars) _candleRow(b)];
        speed = data is Map && const [1, 2, 4, 8].contains(data['speed'])
            ? data['speed']
            : 1;
        book.resumeReplay(s['id']);
        final reviewCursor = data is Map && data['portable'] == true
            ? bars.indexWhere((bar) => bar.time == data['reviewTime']) + 1
            : data is Map ? data['cursor'] : null;
        _restoreReview(s, reviewCursor, i + 1);
        _indicators(p);
      });
      message('Backtest restored and paused');
    } catch (e) {
      message('Could not resume backtest. $e');
    }
  }

  Instrument? _accountMarket(RowData a) => catalog.values
      .where(
        (m) =>
            m.symbol == a['symbol'] &&
            m.id == a['marketSource']?['pair'] &&
            providerId(m) == a['dataProvider'],
      )
      .firstOrNull;
  void paperDashboard() {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => PaperDashboard(
          book: book,
          paperPanel: _paperPanel(),
          onOpenChart: (a) {
            final market = _accountMarket(a);
            if (market != null) {
              open(market, frame: a['timeframe']);
            } else {
              message('Instrument unavailable');
            }
          },
          onTrade: () async {
            if (replay || choosing) {
              message('Exit the backtest to trade on live data.');
              return;
            }
            final pane = p;
            if (tab != 1 || pane.bars.isEmpty) {
              go(1);
              await pane.pending;
            }
            if (mounted && pane == p) order();
          },
        ),
      ),
    );
  }

  Candle? Function() _tradeQuote(_Pane pane, {bool limitRequest = false}) {
    final frame = pane.frame, market = pane.m, session = book.activeReplayId;
    final generation = cloudClient.sessionGeneration;
    final reset = cloudClient.resetGeneration;
    final isReplay = replay;
    final account = isReplay ? null : book.paperAccountId(market, frame);
    return () {
      if (!mounted ||
          paused ||
          selectingCandle ||
          pane != p ||
          frame != pane.frame ||
          market != pane.m ||
          session != book.activeReplayId ||
          generation != cloudClient.sessionGeneration ||
          reset != cloudClient.resetGeneration ||
          isReplay != replay ||
          book.reviewing ||
          isReplay && pane.error != null ||
          !isReplay &&
              (pane.offline ||
                  !limitRequest && !book.canExecutePaper ||
                  account != book.paperAccountId(market, frame)))
        return null;
      final displayed = visible(pane).lastOrNull;
      if (displayed == null ||
          !displayed.close.isFinite ||
          displayed.close <= 0)
        return null;
      return isReplay ? displayed : book.paperQuote(market, frame, displayed);
    };
  }

  void order() {
    if (!replay && !book.canExecutePaper) {
      message('Paper trading is read only. Check Paper trading controls.');
      return;
    }
    if (book.reviewing) {
      _seekBacktest();
      return;
    }
    final current = _tradeQuote(p);
    final initial = current();
    if (initial == null) {
      message('Load a chart and select a bar first.');
      return;
    }
    play?.cancel();
    if (!replay && p.m.provider == 'Dukascopy' && _dukaTimer != null) {
      _pollDuka();
    }
    book
        .order(
          context,
          p.m,
          p.frame,
          initial,
          replay: replay,
          updates: _priceUpdates,
          onDashboard: replay ? dashboard : paperDashboard,
          current: current,
        )
        .then((_) {
          if (mounted) setState(() {});
        });
  }

  Future<String> _csvId(List<int> bytes) async =>
      'tvx-csv-${base64Url.encode((await Sha256().hash(bytes)).bytes)}';

  Future<void> importCandles(int i) async {
    final pane = panes[i];
    if (replay || choosing || pane.m.provider != 'Dukascopy') return;
    final frame = pane.frame;
    final option = await options(
      'Choose a TVX GMT/UTC CSV for ${pane.m.symbol}. Use $frame OHLCV candles or ticks. Ticks are grouped into $frame bid candles.',
      ['Choose CSV', 'Cancel'],
    );
    if (option != 'Choose CSV' || !mounted) return;
    try {
      final file = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['csv'],
        withData: true,
      );
      if (file == null || !mounted) return;
      final bytes = file.files.single.bytes;
      if (bytes == null || bytes.length > 8000000) {
        throw const FormatException('Choose a CSV up to 8 MB.');
      }
      final csvId = await _csvId(bytes);
      final bars = await Isolate.run(
        () => readDukaCsv(utf8.decode(bytes), frame),
      );
      if (!mounted || panes[i] != pane || replay || choosing || tab != 1) {
        return;
      }
      setState(() {
        _enterReplayPane(_Pane(pane.m)
          ..frame = frame
          ..offline = true
          ..csvId = csvId
          ..bars = bars
          ..source = pane.source
          ..pineBars = pane.pineBars
          ..snap45 = pane.snap45
          ..pine = pane.pine
          ..inputs = {...pane.inputs}
          ..moved = {...pane.moved}
          ..activeIndicators = {...pane.activeIndicators}
          ..qt = pane.qt
          ..disabledQt = {...pane.disabledQt}
          ..comparisons = {...pane.comparisons}
          ..hidden = {if (pane.hidden.contains('pro-qt-kz')) 'pro-qt-kz'}
          ..timezone = pane.timezone
          ..scaleMode = pane.scaleMode
          ..style = pane.style);
        _backtestSettings = null;
        choosing = true;
        _indicators(p);
      });
    } catch (e) {
      message('CSV import failed. $e');
    }
  }

  ({String label, double balance})? _backtestSettings;

  Future<void> _configureBacktest() async {
    final pane = p;
    final result = await backtestSettings(
      context,
      label: _backtestSettings?.label ?? '',
      balance: _backtestSettings?.balance ?? 10000,
      csv: p.offline,
    );
    if (!mounted || !choosing || pane != p || result == null) return;
    _backtestSettings = result;
  }

  void _prepareReplayPane() {
    final next = _Pane(p.m);
    _restorePanePreferences(next, jsonDecode(jsonEncode(p.settingsJson())));
    next.source = p.source;
    next.bars = List.of(p.bars);
    next.view.restoreViewport(p.view.viewportJson());
    next.comparisonBars.addAll(p.comparisonBars);
    _enterReplayPane(next);
  }

  void selectReplay() {
    if (replay) {
      setState(() {
        play?.cancel();
        selectingReplayCandle = true;
        p.replayViewGeneration++;
        p.replayViewLoading = false;
        p.drawing = false;
        p.selectedDrawing = null;
      });
      return;
    }
    if (p.bars.length < 2 || p.error != null) {
      if (p.m.provider == 'Dukascopy') {
        importCandles(active);
        return;
      }
      message('Load at least two candles first.');
      return;
    }
    setState(() {
      _backtestSettings = null;
      _prepareReplayPane();
      _indicators(p);
      choosing = true;
      p.drawing = false;
      p.selectedDrawing = null;
    });
  }

  bool _canReplayBar(int index) =>
      index >= 0 &&
      index < p.bars.length &&
      (p.offline ||
          barEnd(
                p.bars[index],
                p.observationFrames[p.bars[index].time] ?? p.frame,
              ) <=
              DateTime.now().millisecondsSinceEpoch ~/ 1000);

  void _resetSessionClock(_Pane pane) {
    pane.dynamicClock = false;
    pane.observationFrames.clear();
    pane.reviewFrame = null;
    pane.reviewBars = [];
    pane.replayFrame = null;
  }

  void startReplay(int index) {
    if (index < 0 ||
        index >= p.bars.length ||
        !p.offline &&
            barEnd(p.bars[index], p.frame) >
                DateTime.now().millisecondsSinceEpoch ~/ 1000) {
      message('Choose an earlier candle.');
      return;
    }
    setState(() {
      if (_liveWorkspace == null) _prepareReplayPane();
      _resetSessionClock(p);
      if (!p.offline) {
        p.bars = freezeReplayBars(
          p.bars,
          p.frame,
          DateTime.now().millisecondsSinceEpoch ~/ 1000,
          executed: index + 1,
        );
      }
      cursor = index + 1;
      replaySnapshot = null;
      _forwardAfter = null;
      p.view.reset();
      p.undo.clear();
      p.redo.clear();
      choosing = false;
      selectingReplayCandle = false;
      book.startReplay(
        p.m,
        p.frame,
        p.bars[index],
        initialBalance: _backtestSettings?.balance ?? 10000,
        label: _backtestSettings?.label.isNotEmpty == true
            ? _backtestSettings!.label
            : p.offline
            ? 'CSV / ${p.m.symbol} ${p.frame}'
            : null,
        datasetId: p.offline ? p.csvId : null,
      );
      _indicators(p);
    });
  }

  String _bridgeFrame(_Pane pane, int start, int end, String preferred) {
    final anchor = Candle(start, 1, 1, 1, 1, 0);
    final frames =
        timeframesFor(pane.m).where((f) {
          if (!RegExp(r'^\d+[smhD]$').hasMatch(f)) return false;
          final span = barEnd(anchor, f) - start;
          return span > 0 &&
              span <= 86400 &&
              start % span == 0 &&
              end % span == 0;
        }).toList()..sort(
          (a, b) =>
              (barEnd(anchor, b) - start).compareTo(barEnd(anchor, a) - start),
        );
    if (frames.contains(preferred)) return preferred;
    if (frames.isEmpty)
      throw StateError('No supported candle interval covers this boundary.');
    return frames.first;
  }

  void _projectReplay(
    _Pane pane,
    List<Candle> observations,
    String frame,
    int end,
  ) {
    final oldFrame = pane.reviewFrame, oldBars = pane.reviewBars;
    final session = book.sessions.firstWhere(
      (s) => s['id'] == book.activeReplayId,
    );
    final reviewingTarget = end < (session['replayCutoff'] as int);
    pane.reviewFrame = reviewingTarget ? frame : null;
    pane.reviewBars = reviewingTarget
        ? observations.where((b) => barEnd(b, frame) <= end).toList()
        : [];
    try {
      book.reviewReplayObservations(
        pane.m,
        pane.frame,
        observations,
        observationFrame: frame,
        targetCutoff: end,
        datasetId: pane.csvId,
      );
    } catch (_) {
      pane.reviewFrame = oldFrame;
      pane.reviewBars = oldBars;
      rethrow;
    }
  }

  /// Fetch the whole overlap interval. Provider history is paged, so one
  /// response cannot safely stand in for a multi-day source candle window.
  Future<List<Candle>?> _bridgeHistory(
    _Pane pane,
    String frame,
    int start,
    int end,
    bool Function() current,
  ) async {
    var before = end + 1;
    final collected = <int, Candle>{};
    for (var pageNumber = 0; pageNumber < 1024; pageNumber++) {
      if (!current()) return null;
      List<Candle> rows;
      int? nextBefore;
      var exhausted = false;
      if (pane.m.provider == 'Dukascopy' && widget.app.history == historyFor) {
        final page = await dukascopyHistoryPage(pane.m, frame, before: before);
        rows = page.bars;
        nextBefore = page.nextBefore;
        exhausted = page.exhausted;
      } else {
        rows = await widget.app.history(pane.m, frame, before: before);
        if (rows.isNotEmpty) {
          nextBefore = rows.map((b) => b.time).reduce(min);
        }
      }
      if (!current()) return null;
      int? firstTime;
      for (final bar in rows) {
        if (bar.time >= before) continue;
        firstTime = firstTime == null ? bar.time : min(firstTime, bar.time);
        if (bar.time >= start && barEnd(bar, frame) <= end) {
          collected[bar.time] = bar;
        }
      }
      if (collected.length > 200000) {
        throw StateError('Replay interval exceeds the source history limit.');
      }
      if (firstTime != null && firstTime <= start ||
          nextBefore != null && nextBefore <= start ||
          exhausted) {
        final observations = collected.values.toList()
          ..sort((a, b) => a.time.compareTo(b.time));
        if (observations.isEmpty ||
            observations.first.time != start ||
            barEnd(observations.last, frame) != end) {
          throw StateError(
            'Complete fine candle history unavailable. Try again.',
          );
        }
        return observations;
      }
      if (nextBefore == null || nextBefore >= before) {
        throw StateError('Source history did not advance. Tap Next to retry.');
      }
      before = nextBefore;
    }
    throw StateError(
      'Replay history page limit reached. Choose a closer candle.',
    );
  }

  Future<bool> _reviewDisplayed(_Pane pane, List<Candle> bars, int end) async {
    final id = book.activeReplayId, generation = pane.replayViewGeneration;
    final clock = _replayClock(pane), frame = _chartFrame(pane);
    final session = book.sessions.firstWhere((s) => s['id'] == id);
    final canonical = session['replayCutoff'] as int;
    if (end == canonical) {
      _projectReplay(pane, bars, frame, end);
      return true;
    }
    final checkpoints =
        (session['replayCheckpoints'] as List? ?? const [])
            .whereType<Map>()
            .where((c) => c['replayCutoff'] is int && c['replayCutoff'] <= end)
            .toList()
          ..sort(
            (a, b) =>
                (b['replayCutoff'] as int).compareTo(a['replayCutoff'] as int),
          );
    final base = checkpoints.firstOrNull;
    final start = base?['replayCutoff'] as int?;
    // If the display candle overlaps an already executed checkpoint, project
    // only the unseen part from fine source candles instead of its whole OHLC.
    if (start != null &&
        start < end &&
        bars.any(
          (b) =>
              b.time < start &&
              barEnd(b, frame) > start &&
              barEnd(b, frame) <= end,
        )) {
      final fineFrame = _bridgeFrame(
        pane,
        start,
        end,
        base?['observationFrame'] ?? pane.frame,
      );
      final observations = await _bridgeHistory(
        pane,
        fineFrame,
        start,
        end,
        () =>
            mounted &&
            replay &&
            pane == p &&
            id == book.activeReplayId &&
            generation == pane.replayViewGeneration &&
            clock == _replayClock(pane),
      );
      if (observations == null) return false;
      _projectReplay(pane, observations, fineFrame, end);
    } else {
      _projectReplay(pane, bars, frame, end);
    }
    return true;
  }

  Future<void> _selectReplayBar(Candle bar) async {
    if (!replay) return;
    final pane = p,
        id = book.activeReplayId,
        generation = p.replayViewGeneration;
    try {
      if (p.dynamicClock) {
        final canonical = book.sessions.firstWhere(
          (s) => s['id'] == book.activeReplayId,
        );
        cursor =
            p.bars.indexWhere((b) => b.time == canonical['replayTime']) + 1;
        if (p.replayViewBars.isEmpty)
          throw StateError('Selected candle unavailable.');
        if (!await _reviewDisplayed(
          p,
          p.replayViewBars,
          barEnd(bar, _chartFrame(p)),
        ))
          return;
      } else {
        final end = barEnd(bar, _chartFrame(p));
        final index = p.bars.lastIndexWhere((b) => barEnd(b, p.frame) <= end);
        if (index < 0) throw StateError('Selected candle unavailable.');
        if (!_moveBacktest(index + 1)) return;
      }
      if (!mounted ||
          !replay ||
          p != pane ||
          id != book.activeReplayId ||
          generation != pane.replayViewGeneration)
        return;
      setState(() {
        selectingReplayCandle = false;
        _indicators(p);
      });
      save();
    } on StateError catch (e) {
      if (mounted && id == book.activeReplayId) message(e.message);
    } catch (_) {
      if (mounted && id == book.activeReplayId)
        message('Replay history unavailable. Select the candle to retry.');
    }
  }

  Future<void> _stepDisplayed(int direction) async {
    if (!replay || _extendingReplay || selectingReplayCandle) return;
    final pane = p, id = book.activeReplayId, frame = _chartFrame(p);
    final generation = pane.replayViewGeneration, clock = _replayClock(p);
    bool current() =>
        mounted &&
        replay &&
        p == pane &&
        id == book.activeReplayId &&
        generation == pane.replayViewGeneration &&
        frame == _chartFrame(pane) &&
        clock == _replayClock(pane);
    _extendingReplay = true;
    try {
      if (pane.offline) {
        final display = aggregateReplayView(pane.bars, frame);
        final candidates = display
            .where(
              (b) => direction < 0
                  ? barEnd(b, frame) < clock
                  : barEnd(b, frame) > clock,
            )
            .toList();
        if (candidates.isEmpty)
          throw StateError('Reached the available candle boundary.');
        final target = direction < 0 ? candidates.last : candidates.first;
        final index = pane.bars.lastIndexWhere(
          (b) => barEnd(b, pane.frame) <= barEnd(target, frame),
        );
        if (direction > 0 && index + 1 <= cursor!) {
          throw StateError('Reached the last available CSV candle.');
        }
        _moveBacktest(index + 1);
        return;
      }
      var bars = [...pane.replayViewBars];
      var candidates = bars
          .where(
            (b) => direction < 0
                ? barEnd(b, frame) < clock
                : barEnd(b, frame) > clock,
          )
          .toList();
      if (candidates.isEmpty) {
        List<Candle> fetched;
        if (pane.m.provider == 'Dukascopy' &&
            widget.app.history == historyFor &&
            direction > 0) {
          fetched = (await dukascopyForwardPage(
            pane.m,
            frame,
            after: bars.lastOrNull?.time ?? clock - 1,
          )).bars;
        } else {
          final anchor = bars.lastOrNull ?? visible(pane).last;
          final span = barEnd(anchor, frame) - anchor.time;
          fetched = await widget.app.history(
            pane.m,
            frame,
            before: direction < 0
                ? bars.firstOrNull?.time ?? clock
                : clock + span * 120 + 1,
          );
        }
        if (!current()) return;
        final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        bars = {
          for (final b in bars) b.time: b,
          for (final b in fetched)
            if (barEnd(b, frame) <= now) b.time: b,
        }.values.toList()..sort((a, b) => a.time.compareTo(b.time));
        candidates = bars
            .where(
              (b) => direction < 0
                  ? barEnd(b, frame) < clock
                  : barEnd(b, frame) > clock,
            )
            .toList();
      }
      if (candidates.isEmpty)
        throw StateError('No further closed candles available.');
      final target = direction < 0 ? candidates.last : candidates.first;
      final end = barEnd(target, frame);
      final session = book.sessions.firstWhere((s) => s['id'] == id);
      final canonical = session['replayCutoff'] as int;
      final latest =
          pane.bars.indexWhere((b) => b.time == session['replayTime']) + 1;
      if (end <= canonical) {
        cursor = latest;
        if (!await _reviewDisplayed(pane, bars, end)) return;
        if (!mounted ||
            !replay ||
            p != pane ||
            id != book.activeReplayId ||
            generation != pane.replayViewGeneration)
          return;
        pane.replayViewBars = bars
            .where((b) => barEnd(b, frame) <= canonical)
            .toList();
      } else {
        var observations = [target];
        var observationFrame = frame;
        if (target.time < canonical) {
          observationFrame = _bridgeFrame(
            pane,
            canonical,
            end,
            session['observationFrame'] ?? pane.frame,
          );
          final fetched = await _bridgeHistory(
            pane,
            observationFrame,
            canonical,
            end,
            current,
          );
          if (fetched == null) return;
          observations = fetched;
        }
        final nextTape = [...pane.bars.take(latest), ...observations];
        final frames = {
          ...pane.observationFrames,
          for (final b in observations) b.time: observationFrame,
        };
        final oldCursor = cursor,
            oldBars = pane.bars,
            oldFrames = {...pane.observationFrames};
        final oldView = pane.replayViewBars, oldUntil = pane.replayViewUntil;
        cursor = nextTape.length;
        pane.bars = nextTape;
        pane.observationFrames.addAll(frames);
        pane.replayViewBars = bars
            .where((b) => barEnd(b, frame) <= end)
            .toList();
        pane.replayViewUntil = end;
        replaySnapshot = null;
        try {
          book.seekReplay(
            pane.m,
            pane.frame,
            nextTape,
            latest,
            nextTape.length,
            datasetId: pane.csvId,
            candleFrames: frames,
          );
        } catch (_) {
          cursor = oldCursor;
          pane.bars = oldBars;
          pane.observationFrames
            ..clear()
            ..addAll(oldFrames);
          pane.replayViewBars = oldView;
          pane.replayViewUntil = oldUntil;
          replaySnapshot = null;
          rethrow;
        }
      }
      // Retain only revealed history. A rewind can safely retain later canonical
      // candles in the cache because _chartBars always filters the visible clock.
      pane.replayViewUntil = max(end, canonical);
      _indicators(pane);
      save();
    } on StateError catch (e) {
      if (mounted && id == book.activeReplayId) {
        play?.cancel();
        message(e.message);
      }
    } catch (_) {
      if (mounted && id == book.activeReplayId) {
        play?.cancel();
        message('Replay history unavailable. Tap Next to retry.');
      }
    } finally {
      _extendingReplay = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> step() async {
    if (!replay || _extendingReplay || selectingReplayCandle) return;
    if (p.dynamicClock || _chartFrame(p) != p.frame) {
      await _stepDisplayed(1);
      return;
    }
    if (!_canReplayBar(cursor!)) {
      final pane = p, id = book.activeReplayId;
      final generation = pane.replayViewGeneration;
      final canFetch =
          !pane.offline &&
          pane.m.provider == 'Dukascopy' &&
          widget.app.history == historyFor;
      if (!canFetch) {
        play?.cancel();
        setState(() {});
        message('Reached the last closed candle.');
        return;
      }
      final requestedTime = pane.bars[cursor! - 1].time;
      final session = book.sessions.firstWhere((s) => s['id'] == id);
      final requestedLedgerTime = session['replayTime'];
      setState(() => _extendingReplay = true);
      try {
        final page = await dukascopyForwardPage(
          pane.m,
          pane.frame,
          after: max(_forwardAfter ?? requestedTime, requestedTime),
        );
        if (!mounted ||
            !replay ||
            p != pane ||
            id != book.activeReplayId ||
            generation != pane.replayViewGeneration)
          return;
        // Rewind/seek can run during the fetch; older history can also shift
        // the cursor index. Only apply this page at its original visible time.
        if (cursor! < 1 ||
            cursor! > pane.bars.length ||
            pane.bars[cursor! - 1].time != requestedTime ||
            session['replayTime'] != requestedLedgerTime) {
          return;
        }
        _forwardAfter = page.nextAfter;
        final prefix = pane.bars.take(cursor!).toList();
        final extra = page.bars
            .where((b) => b.time > prefix.last.time)
            .toList();
        pane.bars = [...prefix, ...extra];
        replaySnapshot = null;
        save();
        if (!_canReplayBar(cursor!)) {
          play?.cancel();
          message(
            page.exhausted
                ? 'Reached the last closed candle.'
                : 'Scanned a market closure. Tap Next to continue loading.',
          );
          return;
        }
      } catch (e) {
        if (mounted && p == pane && id == book.activeReplayId) {
          play?.cancel();
          message('Could not load the next replay candles. Tap Next to retry.');
        }
        return;
      } finally {
        _extendingReplay = false;
        if (mounted) setState(() {});
      }
    }
    if (replay) _moveBacktest(cursor! + 1);
  }

  bool _moveBacktest(int target) {
    final from = cursor;
    if (from == null) return false;
    if (p.dynamicClock && target >= 1 && target <= p.bars.length) {
      final canonical = book.sessions.firstWhere(
        (s) => s['id'] == book.activeReplayId,
      );
      final latest =
          p.bars.indexWhere((b) => b.time == canonical['replayTime']) + 1;
      if (target <= latest) {
        final bar = p.bars[target - 1];
        final frame = p.observationFrames[bar.time] ?? p.frame;
        // Seek reviews the executed checkpoint without rewinding the canonical
        // tape cursor. Future displayed-frame steps can then extend it safely.
        cursor = latest;
        try {
          _projectReplay(p, [bar], frame, barEnd(bar, frame));
        } on StateError catch (e) {
          cursor = from;
          play?.cancel();
          message(e.message);
          return false;
        }
        setState(() {
          if (target != from) p.view.reset();
          _indicators(p);
        });
        save();
        return true;
      }
    }
    if (target == from) {
      if (p.dynamicClock && book.reviewing) {
        final canonical = book.sessions.firstWhere(
          (s) => s['id'] == book.activeReplayId,
        );
        _projectReplay(
          p,
          p.replayViewBars,
          _chartFrame(p),
          canonical['replayCutoff'] as int,
        );
        setState(() {
          _indicators(p);
        });
        save();
      }
      return true;
    }
    if (!_canReplayBar(target - 1)) {
      setState(() => play?.cancel());
      message('Choose a closed candle within the backtest.');
      return false;
    }
    var success = true;
    setState(() {
      // The book notifies the workspace saver synchronously.
      cursor = target;
      try {
        book.seekReplay(
          p.m,
          p.frame,
          p.bars,
          from,
          target,
          datasetId: p.csvId,
          candleFrames: p.observationFrames,
        );
      } on StateError catch (e) {
        success = false;
        cursor = from;
        play?.cancel();
        message(e.message);
        return;
      }
      if (target != from + 1) p.view.reset();
      _indicators(p);
    });
    if (success) save();
    return success;
  }

  Future<void> _seekBacktest() async {
    if (!replay) return;
    setState(() => play?.cancel());
    final pane = p, id = book.activeReplayId;
    final range = book.replayRange(p.bars);
    var last = p.bars.length;
    while (last > 0 && !_canReplayBar(last - 1)) {
      last--;
    }
    var selected = cursor!;
    if (range.first < 1 || selected < range.first || selected > last) {
      message('Saved candle unavailable.');
      return;
    }
    final target = await showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) {
          final date = DateTime.fromMillisecondsSinceEpoch(
            pane.bars[selected - 1].time * 1000,
            isUtc: true,
          );
          return AlertDialog(
            scrollable: true,
            title: const Text('Seek backtest'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Bar $selected / $last'),
                Text('${date.toString().substring(0, 19)} UTC'),
                if (last > range.first)
                  Slider(
                    min: range.first.toDouble(),
                    max: last.toDouble(),
                    value: selected.toDouble(),
                    onChanged: (v) => refresh(() => selected = v.round()),
                  ),
                Text(
                  selected < range.latest
                      ? 'Review only. Return to the latest saved bar to place orders.'
                      : 'Moving ahead checks every candle for stops and targets.',
                ),
                TextButton(
                  onPressed: () => Navigator.pop(ctx, range.latest),
                  child: const Text('Latest saved bar'),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, selected),
                child: const Text('Go'),
              ),
            ],
          );
        },
      ),
    );
    if (mounted && target != null && pane == p && id == book.activeReplayId) {
      _moveBacktest(target);
    }
  }

  void togglePlay() {
    setState(() {
      if (play?.isActive == true) {
        play!.cancel();
      } else {
        play = Timer.periodic(
          Duration(milliseconds: 1000 ~/ speed),
          (_) => step(),
        );
      }
    });
  }

  void exitTool() {
    setState(() {
      p.drawing = false;
      p.selectedDrawing = null;
    });
  }

  void exitReplay() {
    play?.cancel();
    _captureReplay();
    change(() {
      p.replayViewGeneration++;
      choosing = false;
      selectingReplayCandle = false;
      _restoreLivePanes();
      if (replay) {
        cursor = null;
        book.finishReplay(archive: false);
      }
    });
    _refresh();
  }

  Future<String?> options(String title, List<String> labels) =>
      showTerminalSheet<String>(
        context: context,
        sheetAnimationStyle: _sheetMotion,
        useSafeArea: true,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, update) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 8, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: Theme.of(ctx).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close options',
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
              ),
              const Divider(),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  children: [
                    for (final name in labels)
                      ListTile(
                        selected:
                            title == 'Timeframe' && name == p.frame ||
                            title == 'Chart type' && name == p.style,
                        selectedTileColor: TerminalColors.blue.withValues(
                          alpha: .08,
                        ),
                        title: Text(name),
                        onTap: () => Navigator.pop(ctx, name),
                        trailing: title == 'Timeframe' || title == 'Chart type'
                            ? IconButton(
                                tooltip: 'Star $name',
                                onPressed: () {
                                  final stars = title == 'Timeframe'
                                      ? p.starredFrames
                                      : p.starredStyles;
                                  if (!stars.add(name)) stars.remove(name);
                                  update(() {});
                                  _scheduleFavoriteSave();
                                },
                                icon: Icon(
                                  (title == 'Timeframe'
                                              ? p.starredFrames
                                              : p.starredStyles)
                                          .contains(name)
                                      ? Icons.star
                                      : Icons.star_border,
                                ),
                              )
                            : null,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
  Future<void> frames() async {
    final pane = p, id = book.activeReplayId;
    final choices = timeframesFor(p.m)
        .where((f) => !replay || !p.offline || canAggregateReplay(p.frame, f))
        .toList();
    final choice = await showTerminalSheet<String>(
      context: context,
      sheetAnimationStyle: _sheetMotion,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => TimeframePicker(
        choices: choices,
        current: _chartFrame(pane),
        starred: pane.starredFrames,
        onToggleStar: (frame) {
          if (!pane.starredFrames.add(frame)) pane.starredFrames.remove(frame);
          _scheduleFavoriteSave();
        },
      ),
    );
    if (choice == null || !mounted || pane != p || id != book.activeReplayId)
      return;
    if (!replay) {
      open(p.m, frame: choice);
      return;
    }
    play?.cancel();
    selectingReplayCandle = false;
    change(() {
      p.dynamicClock = !p.offline;
      p.replayViewGeneration++;
      p.replayViewLoading = false;
      p.replayViewBefore = null;
      p.replayViewExhausted = false;
      p.replayComparisons.clear();
      p.replayFrame = choice == p.frame ? null : choice;
      p.replayViewBars = [];
      p.replayViewUntil = null;
      p.replayViewError = null;
      p.view.reset();
      _indicators(p);
    });
  }

  Widget _starredItemsMenu() => PopupMenuButton<String>(
    key: const ValueKey('starred-items-menu'),
    popUpAnimationStyle: TerminalMotion.popup(context),
    tooltip: 'Starred items',
    enabled: !replay && !choosing,
    icon: const Icon(Icons.star_border),
    onSelected: (selection) {
      if (selection.startsWith('frame:')) {
        open(p.m, frame: selection.substring(6));
      } else if (selection.startsWith('style:')) {
        final style = selection.substring(6);
        change(() => p.style = style);
      } else if (selection.startsWith('drawing:')) {
        _activateDrawingTool(selection.substring('drawing:'.length));
      }
    },
    itemBuilder: (_) => [
      if (p.starredFrames.isNotEmpty) ...[
        const PopupMenuItem<String>(
          enabled: false,
          height: 32,
          child: Text('TIMEFRAMES'),
        ),
        for (final frame in p.starredFrames.where(timeframesFor(p.m).contains))
          PopupMenuItem(
            value: 'frame:$frame',
            child: Row(
              children: [
                const Icon(Icons.schedule, size: 18),
                const SizedBox(width: 10),
                Text(frame),
                if (frame == p.frame) ...[
                  const Spacer(),
                  const Icon(Icons.check, size: 18),
                ],
              ],
            ),
          ),
      ],
      if (p.starredFrames.isNotEmpty && p.starredStyles.isNotEmpty)
        const PopupMenuDivider(),
      if (p.starredStyles.isNotEmpty) ...[
        const PopupMenuItem<String>(
          enabled: false,
          height: 32,
          child: Text('CHART TYPES'),
        ),
        for (final style in p.starredStyles)
          PopupMenuItem(
            value: 'style:$style',
            child: Row(
              children: [
                const Icon(Icons.candlestick_chart_outlined, size: 18),
                const SizedBox(width: 10),
                Text(style),
                if (style == p.style) ...[
                  const Spacer(),
                  const Icon(Icons.check, size: 18),
                ],
              ],
            ),
          ),
      ],
      if (starredDrawingTools.isNotEmpty) ...[
        if (p.starredFrames.isNotEmpty || p.starredStyles.isNotEmpty)
          const PopupMenuDivider(),
        const PopupMenuItem<String>(
          enabled: false,
          height: 32,
          child: Text('DRAWING TOOLS'),
        ),
        for (final tool in drawingToolCatalog)
          if (starredDrawingTools.contains(tool.id))
            PopupMenuItem(
              value: 'drawing:${tool.id}',
              child: Row(
                children: [
                  Icon(_drawingIcon(tool.id), size: 18),
                  const SizedBox(width: 10),
                  Flexible(child: Text(tool.name)),
                ],
              ),
            ),
      ],
      if (p.starredFrames.isEmpty &&
          p.starredStyles.isEmpty &&
          starredDrawingTools.isEmpty)
        const PopupMenuItem<String>(
          enabled: false,
          child: Text('Star items to add them'),
        ),
    ],
  );

  Future<void> chooseLayout() async {
    if (replay || choosing) {
      message('Exit the backtest before changing layout.');
      return;
    }
    final choice = await options('Chart layouts', layouts.keys.toList());
    if (choice == null || !mounted) return;
    change(() {
      layout = choice;
      _hasLocalView = true;
      while (panes.length < count) {
        panes.add(_Pane(overview[panes.length % overview.length]));
      }
      active = min(active, count - 1);
    });
    _refresh();
  }

  void _qtAction(_Pane item, QtAction action) {
    if (action == QtAction.settings) {
      qtSettings(item);
      return;
    }
    change(() {
      switch (action) {
        case QtAction.settings:
          return;
        case QtAction.hide:
          item.hidden.add('pro-qt-kz');
        case QtAction.remove:
          item.activeIndicators.remove('pro-qt-kz');
        case QtAction.labels:
          item.qt.labels = !item.qt.labels;
        case QtAction.reverse:
          item.qt.longestAtTop = !item.qt.longestAtTop;
      }
      _indicators(item);
    });
  }

  Future<void> qtSettings([_Pane? target]) async {
    play?.cancel();
    final item = target ?? p;
    final result = await showTerminalSheet<QtChanges>(
      context: context,
      sheetAnimationStyle: _sheetMotion,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: false,
      builder: (_) => FractionallySizedBox(
        heightFactor: .95,
        child: QtSettings(
          initial: (
            display: item.qt,
            disabled: item.disabledQt,
            comparisons: item.comparisons,
            visible: !item.hidden.contains('pro-qt-kz'),
          ),
          instrument: item.m,
          frame: item.frame,
          catalog: catalog.values.toList(),
          pinned: pinned,
        ),
      ),
    );
    if (result == null || !mounted || !panes.contains(item)) return;
    change(() {
      item.qt = result.display;
      item.disabledQt = result.disabled;
      item.comparisons = result.comparisons;
      item.comparisonBars.removeWhere(
        (key, _) => !item.comparisons.containsKey(key),
      );
      if (result.visible) {
        item.hidden.remove('pro-qt-kz');
      } else {
        item.hidden.add('pro-qt-kz');
      }
      _indicators(item);
    });
    if (item.activeIndicators.contains('pro-qt-kz')) {
      _loadComparisons(item);
    }
  }

  Future<void> indicators() async {
    play?.cancel();
    await showTerminalSheet<void>(
      context: context,
      sheetAnimationStyle: _sheetMotion,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => _IndicatorPicker(
        symbol: p.m.symbol,
        timeframe: _chartFrame(p),
        onSettings: qtSettings,
        onStudy: (id) => studySettings(p, id),
        selected: {...p.activeIndicators},
        pine: p.pine,
        onToggle: (id) => change(() {
          p.hidden.remove(id);
          if (!p.activeIndicators.add(id)) p.activeIndicators.remove(id);
          if (id == 'pro-qt-kz' && p.activeIndicators.contains(id)) {
            _loadComparisons(p);
          }
          _indicators(p);
        }),
        onEditor: () {
          Navigator.pop(ctx);
          editor();
        },
        onRemovePine: () => change(() {
          p.pine = false;
          _indicators(p);
        }),
      ),
    );
  }

  Future<void> editor() async {
    play?.cancel();
    final source = await editPine(
      context,
      p.source,
      visible(p),
      symbol: p.m.indicatorSymbol,
      timeframe: p.frame,
      decimals: p.m.decimals,
      barLimit: p.pineBars,
      onBarLimitChanged: (value) => change(() => p.pineBars = value),
      scripts: scripts,
      onSave: (name, source) async {
        if (mounted) change(() => scripts[name] = source);
      },
    );
    if (source != null && mounted) {
      change(() {
        p.source = source;
        p.hidden.remove('pine');
        p.pine = true;
        _indicators(p);
      });
    }
  }

  Future<void> displayScale() async {
    play?.cancel();
    await showTerminalSheet<void>(
      context: context,
      sheetAnimationStyle: _sheetMotion,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => DisplayScaleSettings(
        onCommitted: (scale) {
          records[displayScaleRecordKey] = scale.toString();
          save();
        },
      ),
    );
  }

  Future<void> pineInputs([_Pane? target]) async {
    final item = target ?? p;
    try {
      final source = await editPineInputs(context, item.source);
      if (!mounted || source == null || !panes.contains(item)) return;
      change(() {
        item.source = source;
        item.pine = true;
        item.hidden.remove('pine');
        _indicators(item);
      });
    } catch (error) {
      if (mounted) message('$error');
    }
  }

  Future<void> hub() async {
    play?.cancel();
    final tools = <(String, IconData, VoidCallback)>[
      ('Layout setup', Icons.grid_view, chooseLayout),
      ('Chart type', Icons.candlestick_chart_outlined, chartType),
      ('Timeframe', Icons.schedule, frames),
      ('Indicators', Icons.insights, indicators),
      ('Drawing tools', Icons.edit_outlined, draw),
      ('Start backtest', Icons.fast_rewind_outlined, selectReplay),
      (replay ? 'Backtest order' : 'Trade', Icons.swap_vert, order),
      ('Price scale', Icons.straighten, scaleMode),
      ('Crosshair', Icons.center_focus_strong, toggleCrosshair),
      ('Backtest dashboard', Icons.bar_chart, dashboard),
      ('Pine Editor', Icons.code, editor),
      ('Local data', Icons.storage, backupMenu),
    ];
    final result = await showTerminalSheet<int>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      showDragHandle: false,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: .68,
        minChildSize: .32,
        maxChildSize: 1,
        expand: false,
        builder: (ctx, controller) => Material(
          color: panel,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          clipBehavior: Clip.antiAlias,
          child: CustomScrollView(
            controller: controller,
            slivers: [
              SliverAppBar(
                pinned: true,
                automaticallyImplyLeading: false,
                toolbarHeight: 82,
                backgroundColor: panel,
                title: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        height: 4,
                        width: 34,
                        decoration: BoxDecoration(
                          color: Colors.white24,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                    const SizedBox(height: 19),
                    const Text(
                      'Analysis hub',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              for (final (start, end, n) in [
                (0, 3, 3),
                (3, 9, 2),
                (9, tools.length, 2),
              ])
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: n,
                      mainAxisSpacing: 9,
                      crossAxisSpacing: 9,
                      mainAxisExtent: 90,
                    ),
                    delegate: SliverChildListDelegate([
                      for (int i = start; i < end; i++)
                        Material(
                          color: start == 0 ? Colors.transparent : surface,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(13),
                            side: BorderSide(
                              color: start == 0
                                  ? Colors.white24
                                  : Colors.transparent,
                            ),
                          ),
                          child: InkWell(
                            onTap: () => Navigator.pop(ctx, i),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  tools[i].$2,
                                  color: start == 0 ? accent : Colors.white,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  tools[i].$1,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: start == 0 ? 12 : 14,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ]),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (mounted && result != null) tools[result].$3();
  }

  Widget menu() => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      const Text(
        'Menu',
        style: TextStyle(fontSize: 25, fontWeight: FontWeight.w600),
      ),
      const SizedBox(height: 24),
      Card(
        color: surface,
        child: ListTile(
          contentPadding: EdgeInsets.all(20),
          leading: AccountAvatar(
            style: avatarStyle,
            name: cloudUser?['name'] as String?,
            radius: 21,
          ),
          title: Text(
            cloudUser?['name'] as String? ?? 'Guest',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
          subtitle: Text(
            cloudUser?['email'] as String? ?? 'TVX PRO   /   On this device',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: cloudAccount,
        ),
      ),
      for (final (name, icon, action) in <(String, IconData, VoidCallback)>[
        ('Backtest dashboard', Icons.bar_chart, dashboard),
        ('Market providers', Icons.manage_search, search),
        ('TVX account & cloud', Icons.cloud_outlined, cloudAccount),
        (
          'TVX Telegram channel',
          Icons.send_rounded,
          () => _openExternalLink(_telegramChannelUrl),
        ),
      ])
        ListTile(
          leading: Icon(icon),
          title: Text(name),
          trailing: const Icon(Icons.chevron_right),
          onTap: action,
        ),
      ListTile(
        leading: const Icon(Icons.settings_outlined),
        title: const Text('Settings & local data'),
        trailing: const Icon(Icons.chevron_right),
        onTap: backupMenu,
      ),
      ListTile(
        leading: const Icon(Icons.format_size),
        title: const Text('Interface size'),
        trailing: const Icon(Icons.chevron_right),
        onTap: displayScale,
      ),
      const SizedBox(height: 20),
      const Center(
        child: Text(
          'Manifested By Srijan 😍',
          style: TextStyle(color: muted, fontSize: 13),
        ),
      ),
    ],
  );
  _Pane _importPane(
    RowData v,
    Map<String, Instrument> catalog, {
    bool windowsDrawings = false,
  }) {
    final m = catalog[v['key']];
    if (m == null || !timeframesFor(m).contains(v['frame'])) {
      throw const FormatException('Unknown market or interval');
    }
    List<ChartDrawing> decode(String key, List values) {
      final market = catalog[key]!;
      final out = <ChartDrawing>[];
      for (final raw in values) {
        if (raw['backtestSessionId'] != null) {
          throw const FormatException('Unexpected backtest drawing');
        }
        final d = windowsDrawings
            ? ChartDrawing.fromWindowsJson(raw)
            : ChartDrawing.fromJson(raw);
        validateSharedDrawing(d.windows('mobile', market.symbol, v['frame']));
        if (d.points.length < drawingPointCount(d.tool)) {
          throw const FormatException('Incomplete drawing');
        }
        out.add(d);
      }
      return out;
    }

    return _Pane(
        m,
        syncId: v['syncId'] is String ? v['syncId'] as String : null,
      )
      ..frame = v['frame']
      ..style = v['style'] ?? 'Candles'
      ..grid = v['grid'] == true
      ..monochrome = v['monochrome'] != false
      ..hidden = (v['hidden'] as List? ?? []).cast<String>().toSet()
      ..locked = v['locked'] == true
      ..hideDrawings = v['hideDrawings'] == true
      ..drawingTool = v['drawingTool'] is String
          ? v['drawingTool'] as String
          : 'trendline'
      ..hideTrades = v['hideTrades'] == true
      ..starredStyles = (v['starredStyles'] as List? ?? const [])
          .whereType<String>()
          .where(_chartStyles.contains)
          .toSet()
      ..starredFrames = (v['starredFrames'] as List? ?? const [])
          .whereType<String>()
          .where(timeframesFor(m).contains)
          .toSet()
      ..view.restorePaneFractions(v['paneSizes'])
      ..view.restoreViewport(v['viewport'])
      ..pineBars = readPineBarLimit(v['pineBars'])
      ..snap45 = v['snap45'] == true
      ..crosshair = v['crosshair'] == true
      ..magnet = v['magnet'] == true
      ..keepDrawing = v['keepDrawing'] == true
      ..scaleMode = ScaleMode.values.firstWhere(
        (s) => s.name == v['scaleMode'],
        orElse: () => ScaleMode.regular,
      )
      ..autoScale = v['autoScale'] != false
      ..inputs = readStudyInputs(v['studyInputs'])
      ..moved = (v['movedStudies'] as List? ?? []).whereType<String>().toSet()
      ..activeIndicators = {
        for (final d in indicatorCatalog)
          if ((v['indicators'] as List).contains(d.id)) d.id,
      }
      ..disabledQt = (v['disabledQt'] as List? ?? []).cast<String>().toSet()
      ..timezone = validChartTimezone(v['timezone'])
      ..qt = QtDisplay.fromJson(v['qtDisplay'])
      ..comparisons = (Map<String, bool>.from(v['comparisonSymbols'] ?? {})
        ..removeWhere((k, _) => !catalog.containsKey(k)))
      ..source = v['source'] ?? defaultPine
      ..pine = v['pineEnabled'] == true
      ..drawings = decode(m.key, v['drawings'])
      ..savedDrawings = {
        for (final e in (v['savedDrawings'] as Map? ?? {}).entries)
          if (catalog.containsKey(e.key)) e.key: decode(e.key, e.value),
      };
  }

  Future<void> backupMenu() async {
    final option = await options('Local data', [
      'Export database',
      'Import database',
      'Clear TVX cache',
    ]);
    if (option == null || !mounted) return;
    try {
      if (option.startsWith('Clear')) {
        await clearDukascopyCache();
        message('Cache cleared');
        return;
      }
      if (option.startsWith('Export')) {
        play?.cancel();
        _captureReplay();
        final sessions = (book.toJson()['sessions'] as List).cast<RowData>();
        final generated = {
          ...chartRecords(
            panes.map((v) => v.json()).toList(),
            active,
            layout,
            catalog,
            watch,
            book.paper,
            records,
            customMarkets: customMarkets.values,
            watchlists: watchlists,
            listName: listName,
          ),
          'tv_watchlist': jsonEncode(
            watch.map((m) => m.symbol).toSet().toList(),
          ),
          'tv_ultra_market_providers_v1': jsonEncode({
            'defaultProvider': 'auto',
            'symbolProviders': {for (final m in watch) m.symbol: providerId(m)},
          }),
          'tv_last_symbol_v1': p.m.symbol,
          'tv_last_timeframe_v1': p.frame,
          'tv_theme': 'dark',
          if (!records.containsKey('tv_pine_scripts_v1') ||
              scripts.isNotEmpty ||
              panes.any((v) => v.source != defaultPine))
            'tv_pine_scripts_v1': jsonEncode({
              'version': 1,
              'documents': [
                for (final entry in scripts.entries)
                  {
                    'id': 'script-${base64Url.encode(utf8.encode(entry.key))}',
                    'name': entry.key,
                    'source': entry.value,
                    'version': 1,
                    'revisions': [],
                  },
                for (final (i, item) in panes.indexed)
                  if (item.source != defaultPine)
                    {
                      'id': 'mobile-$i',
                      'name': '${item.m.symbol} indicator',
                      'source': item.source,
                      'version': 1,
                      'revisions': [],
                    },
              ],
              'instances': [],
            }),
        };
        final data = await exportBackup(
          await mergeRecords(generated, records),
          sessions,
        );
        if (await saveDocument(
          'tvx-${DateTime.now().millisecondsSinceEpoch}.duckdb',
          data,
        )) {
          message('Backup exported');
        }
        return;
      }
      final file = await FilePicker.platform.pickFiles(withData: true);
      if (file == null || !mounted) return;
      final data = await importBackup(file.files.single.bytes!);
      if (!mounted) return;
      final keys = {...pinned};
      final prefs = jsonDecode(
        data.records['tv_ultra_market_providers_v1'] ?? '{}',
      );
      final lists = jsonDecode(data.records['tv_watchlist'] ?? '[]');
      final symbols = lists is List
          ? lists
          : [for (final l in lists['lists']) ...l['tickers']];
      for (final symbol in symbols) {
        final selected = prefs['symbolProviders']?[symbol];
        final found = catalog.values
            .where(
              (m) =>
                  m.symbol == symbol &&
                  (selected == null || selected == providerId(m)) &&
                  timeframesFor(m).isNotEmpty,
            )
            .firstOrNull;
        if (found != null) keys.add(found.key);
      }
      final additions = book.previewSessions(data.sessions);
      final merged = await mergeRecords(records, data.records);
      final envelope = jsonDecode(
        data.records['tv_ultra_chart_quick_access_v1'] ?? '{}',
      );
      final mobile = envelope is Map ? envelope['tvx'] : null;
      final imported = <String, Instrument>{};
      for (final raw in mobile?['customMarkets'] ?? const []) {
        final m = Instrument.fromJson(raw);
        if (m == null) throw const FormatException('Invalid custom symbol');
        if (!catalog.containsKey(m.key)) imported[m.key] = m;
      }
      final available = {...catalog, ...imported};
      final importedWatchlists = <String, Set<String>>{};
      final sourceWatchlists = mobile?['watchlists'];
      if (sourceWatchlists is Map) {
        for (final entry in sourceWatchlists.entries) {
          if (entry.key is String && entry.value is List) {
            importedWatchlists[entry.key as String] = (entry.value as List)
                .cast<String>()
                .where(available.containsKey)
                .toSet();
          }
        }
      } else if (mobile?['watch'] is List) {
        importedWatchlists[mobile?['listName'] as String? ??
            'Watchlist'] = (mobile!['watch'] as List)
            .cast<String>()
            .where(available.containsKey)
            .toSet();
      }
      final importedListName = mobile?['listName'] as String?;
      String? restoredListName;
      final resolvedWatchlists = <String, Set<String>>{};
      for (final entry in importedWatchlists.entries) {
        var name = entry.key;
        for (
          var suffix = 2;
          watchlists.containsKey(name) &&
              (watchlists[name]!.length != entry.value.length ||
                  !watchlists[name]!.containsAll(entry.value));
          suffix++
        ) {
          name = '${entry.key} ($suffix)';
        }
        if (entry.key == importedListName) restoredListName = name;
        resolvedWatchlists[name] = entry.value;
      }
      final docs = jsonDecode(data.records['tv_pine_scripts_v1'] ?? '{}');
      final documents = docs['documents'] as List? ?? [];
      final library = {...scripts};
      for (final doc in documents) {
        if (doc is! Map || doc['source'] is! String || doc['name'] is! String) {
          continue;
        }
        String name = doc['name'];
        for (
          int i = 2;
          library.containsKey(name) && library[name] != doc['source'];
          i++
        ) {
          name = '${doc['name']} ($i)';
        }
        library[name] = doc['source'];
      }
      final incoming = <_Pane>[];
      final paper = <RowData>[];
      String nextLayout = 'Single';
      int nextActive = 0;
      if (mobile != null) {
        nextLayout = mobile['layout'];
        nextActive = mobile['active'];
        if (!layouts.containsKey(nextLayout) ||
            nextActive < 0 ||
            nextActive >= layouts[nextLayout]! ||
            mobile['panes'].length != panes.length) {
          throw const FormatException('Invalid mobile layout');
        }
        for (final v in mobile['panes']) {
          incoming.add(_importPane(v, available));
        }
        keys.addAll(
          (mobile['watch'] as List).cast<String>().where(available.containsKey),
        );
        if (book.paper.isEmpty) paper.addAll(readPaperLedger(mobile['paper']));
      } else {
        final symbol = data.records['tv_last_symbol_v1'];
        final provider = prefs['symbolProviders']?[symbol];
        final matches = catalog.values
            .where(
              (m) =>
                  m.symbol == symbol &&
                  (provider == null || providerId(m) == provider) &&
                  timeframesFor(m).isNotEmpty,
            )
            .toList();
        if (matches.length == 1) {
          final m = matches.single;
          final studies = jsonDecode(
            data.records['tv_ultra_indicators_v1'] ?? '{}',
          );
          final ds = jsonDecode(data.records['tv_ultra_drawings_v1'] ?? '[]');
          incoming.add(
            _importPane(
              {
                'key': m.key,
                'frame': data.records['tv_last_timeframe_v1'] ?? '5m',
                'source': documents.firstOrNull?['source'],
                'studyInputs': {
                  for (final d in indicatorCatalog)
                    for (final study in studies['indicators'] as List? ?? [])
                      if (study['id'] == _studyId(d.id)) d.id: study['params'],
                },
                'movedStudies': [
                  for (final d in indicatorCatalog)
                    for (final study in studies['indicators'] as List? ?? [])
                      if (study['id'] == _studyId(d.id) &&
                          study['pane'] != null &&
                          (study['pane'] == 'main') !=
                              (d.pane == IndicatorPane.overlay))
                        d.id,
                ],
                'indicators': [
                  for (final d in indicatorCatalog)
                    if ((studies['indicators'] as List? ?? []).any(
                      (s) => s['id'] == _studyId(d.id) && s['visible'] == true,
                    ))
                      d.id,
                ],
                'drawings': [
                  for (final d in (ds is List ? ds : ds['drawings']))
                    if (d['symbol'] == symbol &&
                        d['visible'] == true &&
                        d['backtestSessionId'] == null)
                      d,
                ],
              },
              available,
              windowsDrawings: true,
            ),
          );
        }
      }
      if (!mounted) return;
      const restore = 'Import and replace chart layout';
      final confirmed = await options(
        'Add ${additions.length} sessions, ${keys.length - pinned.length} instruments and ${merged.length - records.length} records? Conflicts are copied. Layout restore replaces chart drawings and scripts, leaves Pine off and restores ${paper.length} paper ledgers.',
        [
          'Import',
          if (incoming.isNotEmpty && !replay && !choosing) restore,
          'Cancel',
        ],
      );
      if ((confirmed != 'Import' && confirmed != restore) || !mounted) return;
      if (confirmed == restore) {
        final previous = chartRecords(
          panes.map((v) => v.json()).toList(),
          active,
          layout,
          catalog,
          watch,
          book.paper,
          records,
          customMarkets: customMarkets.values,
          watchlists: watchlists,
          listName: listName,
        );
        merged.addAll(await mergeRecords(merged, previous));
        if (!mounted || replay || choosing) return;
      }
      change(() {
        catalog.addAll(imported);
        customMarkets.addAll(imported);
        scripts.addAll(library);
        watchlists.addAll(resolvedWatchlists);
        for (final entry in watchlists.entries.toList()) {
          watchlists[entry.key] = entry.value
              .map((key) => _primaryFeed(catalog[key]!).key)
              .toSet();
        }
        final restored = restoredListName;
        if (confirmed == restore && restored != null) {
          listName = restored;
        } else {
          pinned.addAll(keys.map((key) => _primaryFeed(catalog[key]!).key));
        }
        book.sessions.addAll(additions);
        records.addAll(merged);
        if (confirmed == restore) {
          panes.setRange(0, incoming.length, incoming);
          _bindStars(restore: true);
          active = nextActive;
          layout = nextLayout;
          if (book.paper.isEmpty) book.paper.addAll(paper);
        }
      });
      _refresh();
      message('Imported. Resume unfinished sessions in Backtest dashboard.');
    } catch (e) {
      message('Local data error: $e');
    }
  }
}

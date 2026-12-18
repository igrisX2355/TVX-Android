import 'dart:collection';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'markets.dart';
import 'terminal_ui.dart';

const String defaultPine = '''//@version=6
indicator("Moving average", overlay=true)
length = input.int(20, "Length", minval=1)
plot(ta.sma(close, length), "SMA")''';
const int defaultPineBarLimit = 500;
const int maxPineBarLimit = 40000;

int readPineBarLimit(Object? value) =>
    value is num &&
        value.isFinite &&
        value == value.roundToDouble() &&
        value >= 1 &&
        value <= maxPineBarLimit
    ? value.toInt()
    : defaultPineBarLimit;

List<Candle> pineBarsFor(List<Candle> bars, int limit) =>
    bars.length <= limit ? bars : bars.sublist(bars.length - limit);

/// One calculation at a time; live bursts replace waiting work with the latest state.
class PineWorkQueue {
  Future<void> Function()? _pending;
  bool _running = false;

  void schedule(Future<void> Function() calculate) {
    _pending = calculate;
    if (!_running) _drain();
  }

  Future<void> _drain() async {
    _running = true;
    try {
      while (_pending != null) {
        final calculate = _pending!;
        _pending = null;
        await calculate();
      }
    } finally {
      _running = false;
    }
  }
}

const _channel = MethodChannel('tvx/pine');

Color? _color(Object? value) {
  if (value is! String || !value.startsWith('#')) return null;
  final hex = value.substring(1);
  if (hex.length != 6 && hex.length != 8) return null;
  final argb = int.tryParse(
    '${hex.length == 6 ? 'ff' : hex.substring(6)}${hex.substring(0, 6)}',
    radix: 16,
  );
  return argb == null ? null : Color(argb);
}

class PineSeries extends ListBase<double?> {
  PineSeries(this._values, this.title, Map options)
    : overlay = options['overlay'] != false,
      style = options['style'] as String? ?? 'line',
      color = _color(options['color']),
      marker = options['marker'] as String?,
      lineWidth = (options['lineWidth'] as num? ?? 2).clamp(1, 4).toDouble(),
      histBase = (options['histBase'] as num? ?? 0).toDouble(),
      _colors = (options['colors'] as List?)
          ?.map(_color)
          .toList(growable: false),
      _markers = (options['markers'] as List?)?.cast<String?>();

  final List<double?> _values;
  final String title, style;
  final bool overlay;
  final Color? color;
  final String? marker;
  final double lineWidth, histBase;
  final List<Color?>? _colors;
  final List<String?>? _markers;
  Color? colorAt(int index) => _colors?.elementAtOrNull(index) ?? color;
  String? markerAt(int index) => _markers?.elementAtOrNull(index) ?? marker;
  @override
  int get length => _values.length;
  @override
  set length(int value) => _values.length = value;
  @override
  double? operator [](int index) => _values[index];
  @override
  void operator []=(int index, double? value) => _values[index] = value;
}

const _settings = '\n// TVX-inputs: ';

({String code, Map<String, dynamic> inputs}) _split(String source) {
  final index = source.lastIndexOf(_settings);
  if (index >= 0) {
    try {
      final inputs = jsonDecode(source.substring(index + _settings.length));
      if (inputs is Map<String, dynamic> &&
          inputs.values.every(
            (v) => v is String || v is bool || v is num && v.isFinite,
          )) {
        return (code: source.substring(0, index), inputs: inputs);
      }
    } on FormatException {
      // A hand-edited comment remains part of the draft.
    }
  }
  return (code: source, inputs: <String, dynamic>{});
}

/// Pass only bars visible at the current replay position, in ascending order.
Future<Map<String, List<double?>>> runPine(
  String source,
  List<Candle> bars, {
  String? symbol,
  String? timeframe,
  int? decimals,
  int barLimit = defaultPineBarLimit,
  List<String>? warnings,
}) async {
  final calculationBars = pineBarsFor(bars, readPineBarLimit(barLimit));
  final result = await _execute(
    source,
    calculationBars,
    symbol: symbol,
    timeframe: timeframe,
    decimals: decimals,
  );
  const invalid = FormatException('Invalid Pine plot data.');
  final plots = result['plots'];
  if (plots is! Map || plots.isEmpty || plots.length > 32) throw invalid;
  final output = <String, List<double?>>{};
  try {
    for (final entry in plots.entries) {
      final points = entry.value;
      if (points is! List || points.length != calculationBars.length) {
        throw invalid;
      }
      final calculated = points
          .map<double?>((value) {
            if (value == null) return null;
            if (value is! num || !value.isFinite) throw invalid;
            return value.toDouble();
          })
          .toList(growable: false);
      final values = List<double?>.filled(bars.length, null)
        ..setRange(bars.length - calculated.length, bars.length, calculated);
      output[entry.key as String] = PineSeries(
        values,
        result['title'] ?? 'Pine',
        result['styles']?[entry.key] ?? const {},
      );
    }
    warnings?.addAll((result['warnings'] as List? ?? []).whereType<String>());
  } on TypeError {
    throw invalid;
  }
  return output;
}

Future<Map> _execute(
  String source,
  List<Candle> bars, {
  String? symbol,
  String? timeframe,
  int? decimals,
  bool compile = false,
}) async {
  if (source.trim().isEmpty) throw const FormatException('Enter an indicator.');
  if (source.length > 128000) {
    throw const FormatException('Limit the script to 128,000 characters.');
  }
  if (!compile && bars.isEmpty) {
    throw const FormatException('Load chart bars to validate.');
  }
  if (bars.length > 40000) {
    throw const FormatException('Limit the Pine chart to 40,000 bars.');
  }
  final data = <List<num>>[];
  for (final bar in bars) {
    final row = [bar.time, bar.open, bar.high, bar.low, bar.close, bar.volume];
    if ((data.isNotEmpty && bar.time <= data.last.first) ||
        row.any((value) => !value.isFinite)) {
      throw const FormatException('Check for invalid or unordered chart bars.');
    }
    data.add(row);
  }
  final script = _split(source);
  final payload = jsonEncode({
    'source': script.code,
    'bars': data,
    if (compile) 'action': 'compile',
    if (script.inputs.isNotEmpty) 'inputs': script.inputs,
    if (symbol != null) 'symbol': symbol,
    if (timeframe != null) 'timeframe': timeframe,
    if (decimals != null) 'decimals': decimals,
  });
  final String? reply;
  try {
    reply = await _channel.invokeMethod<String>('run', payload);
  } on MissingPluginException {
    throw const FormatException('Pine requires the Android sandbox plugin.');
  } on PlatformException catch (error) {
    throw FormatException(error.message ?? 'Pine sandbox failed.');
  }
  const invalid = FormatException('Invalid Pine plot data.');
  if (reply == null || reply.isEmpty) throw invalid;
  final result = jsonDecode(reply);
  if (result is! Map) throw invalid;
  if (result['error'] case final String message) throw FormatException(message);
  return result;
}

Future<String?> editPine(
  BuildContext context,
  String source,
  List<Candle> bars, {
  String? symbol,
  String? timeframe,
  int? decimals,
  int barLimit = defaultPineBarLimit,
  ValueChanged<int>? onBarLimitChanged,
  Map<String, String> scripts = const {},
  Future<void> Function(String name, String source)? onSave,
}) {
  return Navigator.of(context).push<String>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => _PineEditor(
        source,
        bars,
        symbol,
        timeframe,
        decimals,
        barLimit,
        onBarLimitChanged,
        scripts,
        onSave,
      ),
    ),
  );
}

/// Opens the Pine input form and returns a script with those values preserved.
Future<String?> editPineInputs(BuildContext context, String source) async {
  final script = _split(source);
  final reply = await _execute(script.code, const [], compile: true);
  if (!context.mounted) return null;
  final raw = reply['inputs'];
  if (raw is! List) throw const FormatException('Pine inputs are unavailable.');
  final fields = raw.cast<Map>();
  if (fields.isEmpty) {
    throw const FormatException('This Pine indicator has no input fields.');
  }
  final values = await showDialog<Map<String, dynamic>>(
    context: context,
    builder: (_) => _InputDialog(fields, script.inputs),
  );
  if (values == null) return null;
  return values.isEmpty
      ? script.code
      : script.code + _settings + jsonEncode(values);
}

class _InputDialog extends StatefulWidget {
  const _InputDialog(this.fields, this.values);
  final List<Map> fields;
  final Map<String, dynamic> values;

  @override
  State<_InputDialog> createState() => _InputDialogState();
}

class _InputDialogState extends State<_InputDialog> {
  final _form = GlobalKey<FormState>();
  final _values = <String, dynamic>{};

  Widget _field(Map field) {
    final String key = field['varId'] ?? field['id'];
    final String label = field['title'] ?? field['name'] ?? key;
    final type = field['type'];
    final initial =
        widget.values[key] ??
        widget.values[field['id']] ??
        widget.values[label] ??
        field['defval'];
    final options = (field['options'] as List? ?? []).toSet();
    final enabled = field['active'] != false;
    final numeric = ['int', 'time', 'price', 'float'].contains(type);
    final integer = type == 'int' || type == 'time';
    void save(dynamic value) {
      if (value != null && value != field['defval'] && enabled) {
        _values[key] = value;
      }
    }

    final hints = [
      if (type == 'time') 'Unix milliseconds',
      if (type == 'color') '#RRGGBB or #RRGGBBAA',
      if (type == 'session') 'HHMM-HHMM or 24x7',
      if (field['minval'] != null) 'Min ${field['minval']}',
      if (field['maxval'] != null) 'Max ${field['maxval']}',
      if (field['step'] != null) 'Step ${field['step']}',
      if (field['tooltip'] != null) field['tooltip'],
    ];
    final decoration = InputDecoration(
      labelText: label,
      helperText: hints.isEmpty ? null : hints.join('  /  '),
      helperMaxLines: 4,
    );
    if (type == 'bool') {
      return FormField<bool>(
        initialValue: initial == true,
        onSaved: save,
        builder: (state) => SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(label),
          subtitle: field['tooltip'] == null ? null : Text(field['tooltip']),
          value: state.value!,
          onChanged: enabled ? state.didChange : null,
        ),
      );
    }
    if (options.isNotEmpty) {
      return DropdownButtonFormField<dynamic>(
        decoration: decoration,
        isExpanded: true,
        initialValue: options.contains(initial) ? initial : null,
        items: [
          for (final value in options)
            DropdownMenuItem(
              value: value,
              child: Text('$value', overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: enabled ? (_) {} : null,
        onSaved: save,
      );
    }
    return TextFormField(
      initialValue: initial?.toString() ?? '',
      enabled: enabled,
      decoration: decoration,
      maxLines: type == 'text_area' ? 4 : 1,
      keyboardType: numeric
          ? TextInputType.numberWithOptions(signed: true, decimal: !integer)
          : null,
      validator: (text) {
        if (!enabled || text == null || (text.isEmpty && initial == null)) {
          return null;
        }
        if (numeric) {
          final number = num.tryParse(text);
          if (number == null || !number.isFinite) {
            return 'Enter a finite number';
          }
          if (integer && number is! int) return 'Enter a whole number';
          if (field['minval'] != null && number < field['minval']) {
            return 'Minimum ${field['minval']}';
          }
          if (field['maxval'] != null && number > field['maxval']) {
            return 'Maximum ${field['maxval']}';
          }
        }
        if (type == 'color' && _color(text) == null) return 'Enter a hex color';
        return null;
      },
      onSaved: (text) => save(numeric ? num.tryParse(text ?? '') : text),
    );
  }

  @override
  Widget build(BuildContext context) {
    const charcoal = TerminalColors.panel;
    const tile = TerminalColors.field;
    const ink = TerminalColors.ink;
    final base = Theme.of(context);
    return Theme(
      data: base.copyWith(
        colorScheme: base.colorScheme.copyWith(
          primary: TerminalColors.blue,
          onPrimary: const Color(0xff081a39),
          surface: tile,
          onSurface: ink,
        ),
      ),
      child: AlertDialog(
        backgroundColor: charcoal,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Inputs'),
        scrollable: true,
        content: SizedBox(
          width: 400,
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (i, field) in widget.fields.indexed) ...[
                  if (field['group'] != null &&
                      (i == 0 ||
                          field['group'] != widget.fields[i - 1]['group']))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(field['group']),
                    ),
                  _field(field),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, <String, dynamic>{}),
            child: const Text('Reset'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (!_form.currentState!.validate()) return;
              _form.currentState!.save();
              Navigator.pop(context, _values);
            },
            child: const Text('Update'),
          ),
        ],
      ),
    );
  }
}

class _PineEditor extends StatefulWidget {
  const _PineEditor(
    this.source,
    this.bars,
    this.symbol,
    this.timeframe,
    this.decimals,
    this.barLimit,
    this.onBarLimitChanged,
    this.scripts,
    this.onSave,
  );
  final String source;
  final List<Candle> bars;
  final String? symbol, timeframe;
  final int? decimals;
  final int barLimit;
  final ValueChanged<int>? onBarLimitChanged;
  final Map<String, String> scripts;
  final Future<void> Function(String, String)? onSave;

  @override
  State<_PineEditor> createState() => _PineEditorState();
}

class _PineEditorState extends State<_PineEditor> {
  late final _initial = _split(widget.source);
  late final _text = TextEditingController(text: _initial.code);
  late final _barLimitText = TextEditingController(
    text: readPineBarLimit(widget.barLimit).toString(),
  );
  late int _barLimit = readPineBarLimit(widget.barLimit);
  late Map<String, dynamic> _inputs = _initial.inputs;
  late final _scripts = Map.of(widget.scripts);
  late String? _name = _scripts.keys
      .where((name) => _scripts[name] == widget.source)
      .firstOrNull;
  final _undo = UndoHistoryController();
  final _focus = FocusNode();
  String get _source => _inputs.isEmpty
      ? _text.text
      : '${_text.text}$_settings${jsonEncode(_inputs)}';
  String? _validated;
  int? _validatedBarLimit;
  bool _busy = false;
  String? _error;
  String? _status;

  @override
  void dispose() {
    _focus.dispose();
    _barLimitText.dispose();
    _undo.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _check({
    bool apply = false,
    bool compile = false,
    bool inputs = false,
  }) async {
    final source = _source;
    if (apply &&
        source == _validated &&
        int.tryParse(_barLimitText.text.trim()) == _validatedBarLimit) {
      Navigator.pop(context, source);
      return;
    }
    setState(() {
      _busy = true;
      _error = _status = null;
    });
    try {
      _commitBarLimit();
      if (compile || inputs) {
        final reply = await _execute(_text.text, const [], compile: true);
        if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
        if (reply['inputs'] is! List) {
          throw const FormatException('Missing input descriptors.');
        }
        final fields = (reply['inputs'] as List).cast<Map>();
        _status = 'Compiled / ${fields.length} inputs';
        if (inputs && (fields.isNotEmpty || _inputs.isNotEmpty)) {
          setState(() => _busy = false);
          final values = await showDialog<Map<String, dynamic>>(
            context: context,
            builder: (_) => _InputDialog(fields, _inputs),
          );
          if (values != null) {
            _inputs = values;
            _status = 'Inputs updated. Validate or apply to run.';
          }
        }
        return;
      }
      final warnings = <String>[];
      final plots = await runPine(
        source,
        pineBarsFor(widget.bars, _barLimit),
        symbol: widget.symbol,
        timeframe: widget.timeframe,
        decimals: widget.decimals,
        barLimit: _barLimit,
        warnings: warnings,
      );
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (apply) {
        Navigator.pop(context, source);
      } else {
        _validated = source;
        _validatedBarLimit = _barLimit;
        final count = plots.length;
        _status = [
          '$count ${count == 1 ? 'plot' : 'plots'} on ${widget.bars.length < _barLimit ? widget.bars.length : _barLimit} calculated bars',
          ...warnings,
          plots.entries
              .map((e) => '${e.key} ${e.value.last ?? 'na'}')
              .join('  /  '),
        ].join('\n');
      }
    } on FormatException catch (error) {
      _error = error.message;
      final position = RegExp(r'at (\d+):(\d+)').firstMatch(error.message);
      if (position != null && mounted) {
        final lines = _text.text.split('\n');
        final line = int.parse(position[1]!) - 1;
        if (line >= 0 && line < lines.length) {
          final start = lines
              .take(line)
              .fold<int>(0, (sum, s) => sum + s.length + 1);
          _focus.requestFocus();
          _text.selection = TextSelection.collapsed(
            offset:
                start +
                (int.parse(position[2]!) - 1).clamp(0, lines[line].length),
          );
        }
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _commitBarLimit() {
    final value = int.tryParse(_barLimitText.text.trim());
    if (value == null || value < 1 || value > maxPineBarLimit) {
      throw const FormatException('Choose between 1 and 40,000 Pine bars.');
    }
    _barLimit = value;
    widget.onBarLimitChanged?.call(value);
  }

  void _selectBarLimit(int value) {
    _barLimitText.value = TextEditingValue(
      text: value.toString(),
      selection: TextSelection.collapsed(offset: value.toString().length),
    );
    setState(() => _status = _error = null);
  }

  Future<void> _file(String action) async {
    _focus.unfocus();
    try {
      if (action == 'Save' && widget.onSave != null) {
        var name = _name ?? '';
        final selected = await showDialog<String>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Save script'),
            content: TextFormField(
              initialValue: name,
              autofocus: true,
              maxLength: 80,
              decoration: const InputDecoration(labelText: 'Script name'),
              onChanged: (value) => name = value,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  if (name.trim().isNotEmpty) {
                    Navigator.pop(context, name.trim());
                  }
                },
                child: const Text('Save'),
              ),
            ],
          ),
        );
        if (selected == null || !mounted) return;
        if (_scripts.containsKey(selected) &&
            _scripts[selected] != _source &&
            !await _confirm('Overwrite $selected?')) {
          return;
        }
        if (!mounted) return;
        final source = _source;
        if (source.length > 128000) {
          throw const FormatException(
            'Limit the script to 128,000 characters.',
          );
        }
        setState(() => _busy = true);
        await widget.onSave!(selected, source);
        _scripts[selected] = source;
        _name = selected;
        _status = 'Saved $selected';
      } else if (action == 'Export' || action == 'Save') {
        final filename = (_name ?? 'indicator').replaceAll(
          RegExp(r'[\\/:*?"<>|]'),
          '_',
        );
        final saved = await FilePicker.platform.saveFile(
          fileName: '$filename.pine',
          bytes: utf8.encode(_source),
        );
        if (saved == null) return;
        _status = 'Exported $filename.pine';
      } else {
        String? name;
        String source;
        if (action == 'Open' && _scripts.isNotEmpty) {
          name = await showDialog<String>(
            context: context,
            builder: (context) => SimpleDialog(
              title: const Text('Open script'),
              children: [
                for (final key in _scripts.keys)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(context, key),
                    child: Text(key),
                  ),
              ],
            ),
          );
          if (name == null) return;
          source = _scripts[name]!;
        } else if (action == 'New') {
          source = defaultPine;
        } else {
          final picked = await FilePicker.platform.pickFiles(
            withReadStream: true,
            withData: false,
          );
          if (picked == null) return;
          final file = picked.files.single;
          if (file.size > 512000 || file.readStream == null) {
            throw const FormatException(
              'Choose a UTF-8 Pine script under 512 KB.',
            );
          }
          source = await utf8.decoder.bind(file.readStream!).join();
        }
        if (source.length > 128000 || source.contains('\x00')) {
          throw const FormatException(
            'Choose a Pine script of up to 128,000 characters.',
          );
        }
        if (!mounted) return;
        if (_source != widget.source &&
            _scripts[_name] != _source &&
            !await _confirm('Replace unsaved changes?')) {
          return;
        }
        if (!mounted) return;
        final script = _split(source);
        _text.text = script.code;
        _inputs = script.inputs;
        _name = name;
        _status = null;
      }
      _error = null;
    } catch (e) {
      _error = 'Could not complete $action. $e';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String title) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Replace'),
            ),
          ],
        ),
      ) ??
      false;

  void _insert(String value) {
    final selection = _text.selection;
    final start = selection.isValid ? selection.start : _text.text.length;
    _text.value = TextEditingValue(
      text: _text.text.replaceRange(
        start,
        selection.isValid ? selection.end : start,
        value,
      ),
      selection: TextSelection.collapsed(offset: start + value.length),
    );
    _focus.requestFocus();
    setState(() => _status = _error = null);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final compact =
        MediaQuery.sizeOf(context).height -
            MediaQuery.viewInsetsOf(context).bottom <
        560;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Cancel',
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.pop(context),
        ),
        title: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Pine Editor', maxLines: 1),
            Text(
              [
                _name ?? 'Untitled script',
                if (widget.symbol != null) widget.symbol!,
                if (widget.timeframe != null) widget.timeframe!,
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: TerminalColors.muted,
                fontWeight: FontWeight.w400,
              ),
            ),
          ],
        ),
        titleSpacing: 0,
        toolbarHeight: 62,
        actions: [
          TextButton(
            onPressed: _busy ? null : () => _check(apply: false),
            child: const Text('Validate'),
          ),
          FilledButton(
            onPressed: _busy ? null : () => _check(apply: true),
            child: const Text('Apply'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                12,
                compact ? 6 : 10,
                12,
                compact ? 4 : 8,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: theme.dividerColor),
                ),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    12,
                    compact ? 6 : 10,
                    12,
                    compact ? 6 : 8,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.history, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Calculation history',
                              style: theme.textTheme.titleSmall,
                            ),
                          ),
                          SizedBox(
                            width: 90,
                            child: TextField(
                              key: const ValueKey('pine-bar-limit'),
                              controller: _barLimitText,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              textAlign: TextAlign.center,
                              decoration: const InputDecoration(
                                labelText: 'Bars',
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 9,
                                ),
                              ),
                              onChanged: (_) => setState(() {
                                _error = _status = null;
                              }),
                            ),
                          ),
                        ],
                      ),
                      if (!compact) const SizedBox(height: 8),
                      if (!compact)
                        Wrap(
                          spacing: 7,
                          runSpacing: 0,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              'Quick set',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            for (final value in [500, 1000, 5000])
                              ChoiceChip(
                                label: Text(switch (value) {
                                  1000 => '1k',
                                  5000 => '5k',
                                  _ => '500',
                                }),
                                selected:
                                    int.tryParse(_barLimitText.text.trim()) ==
                                    value,
                                visualDensity: VisualDensity.compact,
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                                onSelected: _busy
                                    ? null
                                    : (_) => _selectBarLimit(value),
                              ),
                          ],
                        ),
                      if (!compact)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(
                            'Bars used for calculations · choose 1–40,000',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    onPressed: _busy ? null : () => _check(compile: true),
                    icon: const Icon(Icons.build_outlined, size: 18),
                    label: const Text('Compile'),
                  ),
                  TextButton.icon(
                    onPressed: _busy ? null : () => _check(inputs: true),
                    icon: const Icon(Icons.tune, size: 18),
                    label: const Text('Inputs'),
                  ),
                  for (final (action, icon) in [
                    ('Save', Icons.save_outlined),
                    ('Open', Icons.folder_open_outlined),
                  ])
                    TextButton.icon(
                      onPressed: _busy ? null : () => _file(action),
                      icon: Icon(icon, size: 18),
                      label: Text(action),
                    ),
                  PopupMenuButton<String>(
                    popUpAnimationStyle: TerminalMotion.popup(context),
                    enabled: !_busy,
                    tooltip: 'More script actions',
                    icon: const Icon(Icons.more_horiz),
                    onSelected: _file,
                    itemBuilder: (_) => [
                      for (final action in ['New', 'Import', 'Export'])
                        PopupMenuItem(value: action, child: Text(action)),
                    ],
                  ),
                  const SizedBox(width: 8),
                ],
              ),
            ),
            if (!compact)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
                child: Row(
                  children: [
                    const Icon(Icons.code, size: 16),
                    const SizedBox(width: 6),
                    Text(
                      'EDITOR',
                      style: theme.textTheme.labelSmall?.copyWith(
                        letterSpacing: 1.1,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surface,
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        child: Text(
                          'Pine v5 / v6',
                          style: theme.textTheme.labelSmall,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: Container(
                margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                decoration: BoxDecoration(
                  color: TerminalColors.background,
                  border: Border.all(color: theme.dividerColor),
                  borderRadius: BorderRadius.circular(10),
                ),
                clipBehavior: Clip.antiAlias,
                child: TextField(
                  key: const ValueKey('pine-source-code'),
                  controller: _text,
                  focusNode: _focus,
                  undoController: _undo,
                  readOnly: _busy,
                  autocorrect: false,
                  enableSuggestions: false,
                  smartQuotesType: SmartQuotesType.disabled,
                  smartDashesType: SmartDashesType.disabled,
                  expands: true,
                  minLines: null,
                  maxLines: null,
                  textAlignVertical: TextAlignVertical.top,
                  keyboardType: TextInputType.multiline,
                  style: const TextStyle(
                    color: TerminalColors.ink,
                    fontFamily: 'monospace',
                    fontSize: 14,
                    height: 1.55,
                  ),
                  cursorColor: TerminalColors.blue,
                  decoration: const InputDecoration(
                    hintText: 'Enter a Pine v5 or v6 indicator',
                    hintStyle: TextStyle(color: Color(0xff686d78)),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    fillColor: TerminalColors.background,
                    contentPadding: EdgeInsets.all(14),
                  ),
                  onChanged: (_) {
                    if (_error != null || _status != null) {
                      setState(() => _error = _status = null);
                    }
                  },
                ),
              ),
            ),
            if (MediaQuery.viewInsetsOf(context).bottom > 0)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Undo',
                      onPressed: _busy ? null : _undo.undo,
                      icon: const Icon(Icons.undo),
                    ),
                    IconButton(
                      tooltip: 'Redo',
                      onPressed: _busy ? null : _undo.redo,
                      icon: const Icon(Icons.redo),
                    ),
                    for (final token in [
                      '    ',
                      '// ',
                      ':=',
                      '=>',
                      '[',
                      ']',
                      '(',
                      ')',
                      'ta.',
                      'input.',
                      'plot(',
                    ])
                      TextButton(
                        onPressed: _busy ? null : () => _insert(token),
                        child: Text(token.trim().isEmpty ? 'Tab' : token),
                      ),
                  ],
                ),
              ),
            if (_busy)
              const LinearProgressIndicator()
            else
              const Divider(height: 1),
            Container(
              width: double.infinity,
              alignment: Alignment.centerLeft,
              constraints: BoxConstraints(maxHeight: compact ? 52 : 80),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                border: Border(top: BorderSide(color: theme.dividerColor)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2, right: 8),
                    child: Icon(
                      _busy
                          ? Icons.sync
                          : _error != null
                          ? Icons.error_outline
                          : Icons.check_circle_outline,
                      size: 16,
                      color: _error != null
                          ? theme.colorScheme.error
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Text(
                        _busy
                            ? 'Running on device…'
                            : _error ??
                                  _status ??
                                  'PineTS 0.13.1  ·  Indicators only  ·  last $_barLimit bars',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: _error == null
                              ? theme.colorScheme.onSurfaceVariant
                              : theme.colorScheme.error,
                        ),
                      ),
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

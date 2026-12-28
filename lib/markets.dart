import 'dart:convert';

import 'package:flutter/services.dart';

class Instrument {
  const Instrument(
    this.symbol,
    this.name,
    this.provider,
    this.id,
    this.category,
    this.decimals, {
    this.code,
  });
  final String? code;
  final String symbol, name, provider, id, category;
  final int decimals;
  String get key => '$provider:$id';
  String get indicatorSymbol =>
      provider == 'Dukascopy' ? 'TVX:${symbol.toUpperCase()}' : symbol;

  Map<String, dynamic> toJson() => {
    'symbol': symbol,
    'name': name,
    'provider': provider,
    'id': id,
    'category': category,
    'decimals': decimals,
  };

  // Only custom instruments are restored here. Dukascopy codes come from assets.
  static Instrument? fromJson(dynamic raw) {
    if (raw case {
      'symbol': String symbol,
      'name': String name,
      'provider': String provider,
      'id': String id,
      'category': String category,
      'decimals': int decimals,
    }) {
      final ticker = id.trim().toUpperCase();
      final display = symbol.trim().toUpperCase();
      if (!validTicker(provider, ticker) ||
          !validSymbol(display) ||
          !validName(name.trim()) ||
          !categories.contains(category) ||
          decimals < 0 ||
          decimals > maxDecimals) {
        return null;
      }
      return Instrument(
        display,
        name.trim(),
        provider,
        ticker,
        category,
        decimals,
      );
    }
    return null;
  }

  static const maxDecimals = 10;
  static final _symbolPattern = RegExp(
    r'^\^?[\p{L}\p{N}]+(?:[.&_+=-][\p{L}\p{N}]+)*$',
    unicode: true,
  );
  static final _binance = RegExp(r'^[\p{L}\p{N}]{2,}$', unicode: true);
  static final _control = RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029]');

  static bool validTicker(String provider, String ticker) =>
      ticker.length <= 64 &&
      switch (provider) {
        'Binance' =>
          _binance.hasMatch(ticker) && ticker == ticker.toUpperCase(),
        _ => false,
      };

  static bool validSymbol(String symbol) =>
      symbol.length <= 64 &&
      _symbolPattern.hasMatch(symbol.replaceAll('/', '-'));

  static bool validName(String name) =>
      name.isNotEmpty && name.length <= 100 && !_control.hasMatch(name);
}

class Candle {
  const Candle(
    this.time,
    this.open,
    this.high,
    this.low,
    this.close,
    this.volume, {
    this.tickMs,
  });
  final int time;
  final int? tickMs;
  final double open, high, low, close, volume;
}

const providers = ['Dukascopy', 'Binance'];
double roundedPnl(num value) => value.abs() < .005 ? 0 : value.toDouble();

final _internalProvider = RegExp(
  r'dukascopy(?::([\w.\-]+))?',
  caseSensitive: false,
);
String marketLabel(String value) => value.replaceAllMapped(
  _internalProvider,
  (match) => match[1] == null ? 'TVX' : 'TVX:${match[1]!.toUpperCase()}',
);

String providerLabel(String provider) => switch (provider.toLowerCase()) {
  'dukascopy' => 'TVX',
  'binance' => 'Binance',
  _ => provider,
};
const categories = [
  'Indices',
  'Forex',
  'Metals',
  'Crypto',
  'Commodities',
  'Stocks',
];
const aliases = {
  'XAUUSD': ['GOLD'],
  'XAGUSD': ['SILVER'],
  'GBPUSD': ['CABLE'],
  'EURUSD': ['FIBER'],
  'GBPJPY': ['DRAGON'],
  'NZDUSD': ['KIWI'],
  'USDJPY': ['GOPHER'],
  'NAS100': [
    'NASDAQ100',
    'US100',
    'USTEC',
    'USATECH',
    'NDX',
    'NDQ',
    'NAS100USD',
  ],
  'SPX500': ['SPX', 'SP500', 'USA500', 'US500', 'GSPC', 'SPX500USD'],
  'US30': ['DJ30', 'DJI', 'DOW', 'DOWJONES', 'WALLSTREET30', 'US30USD'],
  'DXY': ['USDX', 'DOLLARINDEX'],
  'GER40': ['DAX', 'DE40', 'DAX40'],
  'UK100': ['FTSE', 'FTSE100'],
  'JP225': ['NIKKEI', 'NIKKEI225'],
  'LIGHT': ['USOIL', 'WTI', 'WTIUSD', 'XTIUSD', 'CL', 'CLF', 'CRUDEOIL'],
  'BRENT': ['UKOIL', 'XBRUSD', 'BRENTUSD', 'UKBRENT'],
  'GAS': ['NATGAS', 'NATURALGAS', 'NGAS', 'NATGASUSD'],
  'COPPER': ['HG', 'HGF', 'COPPERUSD'],
  'XPT': ['PLATINUM'],
  'XPD': ['PALLADIUM'],
};

Future<List<Instrument>> loadMarkets() async {
  final rows =
      jsonDecode(await rootBundle.loadString('assets/catalog.json')) as List;
  final list = <Instrument>[];
  const indexSymbols = {
    'usa500idxusd': 'SPX500',
    'usa30idxusd': 'US30',
    'usatechidxusd': 'NAS100',
    'dollaridxusd': 'DXY',
    'deuidxeur': 'GER40',
    'gbridxgbp': 'UK100',
    'jpnidxjpy': 'JP225',
  };
  const cryptos = {
    'ADA',
    'AVE',
    'BAT',
    'BCH',
    'BTC',
    'CMP',
    'DSH',
    'ETH',
    'EUS',
    'LNK',
    'LTC',
    'TRX',
    'UNI',
    'USC',
    'XLM',
    'YFI',
  };
  for (final row in rows) {
    final String id = row[0], raw = row[1], name = row[3];
    final base = raw.split('/').first;
    final category = raw.contains('.IDX/')
        ? 'Indices'
        : raw.contains('.CMD/')
        ? 'Commodities'
        : raw.contains('.')
        ? 'Stocks'
        : cryptos.contains(base)
        ? 'Crypto'
        : const {'XAU', 'XAG', 'XPT', 'XPD'}.contains(base)
        ? 'Metals'
        : 'Forex';
    final symbol =
        indexSymbols[id] ??
        (base.contains('.')
            ? base.replaceFirst(RegExp(r'\.(US|CMD|IDX)$'), '')
            : raw.replaceAll('/', ''));
    final digits = category == 'Forex'
        ? (symbol.endsWith('JPY') ? 3 : 5)
        : symbol == 'XAGUSD'
        ? 3
        : 2;
    list.add(
      Instrument(symbol, name, 'Dukascopy', id, category, digits, code: row[2]),
    );
  }
  for (final (coin, name) in [
    ('BTC', 'Bitcoin'),
    ('ETH', 'Ethereum'),
    ('SOL', 'Solana'),
  ]) {
    list.add(
      Instrument(
        '${coin}USDT',
        '$name / TetherUS',
        'Binance',
        '${coin}USDT',
        'Crypto',
        2,
      ),
    );
  }
  return list;
}

/// Prefer a real catalog instrument; never manufacture a provider ID or code.
Instrument primaryMarket(Instrument market, Iterable<Instrument> catalog) {
  if (market.provider == 'Dukascopy') return market;
  final symbol = market.category == 'Crypto'
      ? market.symbol.replaceFirst(RegExp(r'USDT$'), 'USD')
      : market.symbol;
  return catalog
          .where(
            (candidate) =>
                candidate.provider == 'Dukascopy' &&
                candidate.symbol == symbol &&
                candidate.category == market.category,
          )
          .firstOrNull ??
      market;
}

final _separators = RegExp(r'[^\p{L}\p{N}]', unicode: true);
String _norm(String text) => text.toUpperCase().replaceAll(_separators, '');
List<Instrument> searchMarkets(List<Instrument> markets, String query) {
  final q = _norm(query);
  if (q.isEmpty) return markets;
  final groups = List.generate(3, (_) => <Instrument>[]);
  for (final m in markets) {
    final codes = [_norm(m.symbol), _norm(m.id), ...?aliases[m.symbol]];
    if (codes.contains(q)) {
      groups[0].add(m);
    } else if (codes.any((s) => s.startsWith(q))) {
      groups[1].add(m);
    } else if (_norm(m.name).contains(q) || codes.any((s) => s.contains(q))) {
      groups[2].add(m);
    }
  }
  return groups.expand((g) => g).toList();
}

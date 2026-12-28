import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/cloud_workspace_sync.dart';

Map<String, dynamic> drawing(String id, String text) => {
  'id': id,
  'tool': 'text',
  'text': text,
};

Map<String, dynamic> chart(String key, List<Map<String, dynamic>> drawings) => {
  'key': key,
  'frame': '5m',
  'style': 'Candles',
  'drawings': drawings,
};

Map<String, dynamic> snapshot({
  List<Map<String, dynamic>> charts = const [],
  Map<String, List<String>> watchlists = const {},
  String setting = 'old',
  Map<String, dynamic>? metadata,
}) => {
  'charts': charts,
  'watchlists': watchlists,
  'scripts': {'main': setting},
  if (metadata != null) cloudSyncMetadataKey: metadata,
};

void main() {
  test('backtests retain independent additions and respect deletion', () {
    final first = {'id': 'first'};
    final second = {'id': 'second'};
    final removed = {'id': 'removed'};
    final merged = reconcileWorkspace(
      {'backtests': [first]},
      {'backtests': [removed, second]},
      {'backtests': [removed]},
    );
    expect(merged['backtests'], [second, first]);
  });

  test('divergent backtest ledgers never merge trade fields', () {
    Map state(int cursor) => {
      'backtests': [
        {'id': 'shared', 'cursor': cursor},
      ],
    };
    expect(() => reconcileWorkspace(state(2), state(3), state(1)), throwsStateError);
  });

  test('remote reorder survives a concurrent drawing edit and deletion', () {
    Map pane(String id, String text) => {
      'syncId': id, ...chart('BTC', [drawing('d', text)]),
    };
    final merged = reconcileWorkspace(
      {'charts': [pane('a', 'edited'), pane('b', 'old')]},
      {'charts': [pane('b', 'old'), pane('c', 'old'), pane('a', 'old')]},
      {'charts': [pane('a', 'old'), pane('b', 'old'), pane('c', 'old')]},
    );
    expect(merged['charts'], [pane('b', 'old'), pane('a', 'edited')]);
  });

  test('local reorder survives remote drawing edits', () {
    final merged = reconcileWorkspace(
      {'drawings': [drawing('b', 'old'), drawing('a', 'old')]},
      {'drawings': [drawing('a', 'new'), drawing('b', 'old')]},
      {'drawings': [drawing('a', 'old'), drawing('b', 'old')]},
    );
    expect(merged['drawings'], [drawing('b', 'old'), drawing('a', 'new')]);
  });

  test('watchlist preserves remote reorder and independent additions', () {
    final merged = reconcileWorkspace(
      {'Main': ['BTC', 'ETH', 'SOL']},
      {'Main': ['ETH', 'BTC', 'XAU']},
      {'Main': ['BTC', 'ETH']},
    );
    expect(merged['Main'], ['ETH', 'BTC', 'XAU', 'SOL']);
  });

  test(
    'legacy migration keeps cloud settings and adds local drawings/watchlist',
    () {
      final merged = mergeCloudWorkspaceSnapshots(
        local: snapshot(
          charts: [
            chart('BTC', [drawing('local', 'local addition')]),
          ],
          watchlists: {
            'Main': ['BTC', 'ETH'],
          },
          setting: 'device default',
        ),
        cloud: snapshot(
          charts: [
            chart('BTC', [drawing('cloud', 'cloud drawing')]),
          ],
          watchlists: {
            'Main': ['BTC'],
          },
          setting: 'cloud code',
        ),
        base: snapshot(
          charts: [
            chart('BTC', [drawing('cloud', 'cloud drawing')]),
          ],
          watchlists: {
            'Main': ['BTC'],
          },
          setting: 'cloud code',
        ),
        now: 100,
        legacyCloudBaseline: true,
      );
      expect((merged['scripts'] as Map)['main'], 'cloud code');
      expect(
        (merged['watchlists'] as Map)['Main'],
        containsAll(['BTC', 'ETH']),
      );
      expect((merged['charts'] as List).single['drawings'], hasLength(2));
    },
  );

  test(
    'deleted drawing tombstone removes stale cloud copy and survives the next merge',
    () {
      final base = snapshot(
        charts: [
          chart('BTC', [drawing('d1', 'line')]),
        ],
        watchlists: {
          'Main': ['BTC', 'ETH'],
        },
      );
      final first = mergeCloudWorkspaceSnapshots(
        local: snapshot(
          charts: [chart('BTC', [])],
          watchlists: {
            'Main': ['BTC'],
          },
        ),
        cloud: base,
        base: base,
        now: 200,
      );
      expect((first['charts'] as List).single['drawings'], isEmpty);
      expect((first['watchlists'] as Map)['Main'], ['BTC']);
      final second = mergeCloudWorkspaceSnapshots(
        local: snapshot(
          charts: [chart('BTC', [])],
          watchlists: {
            'Main': ['BTC'],
          },
        ),
        cloud: base,
        base: first,
        now: 300,
      );
      expect((second['charts'] as List).single['drawings'], isEmpty);
      expect((second['watchlists'] as Map)['Main'], ['BTC']);
      expect((second[cloudSyncMetadataKey] as Map)['tombstones'], isNotEmpty);
    },
  );

  test(
    'new local drawing and symbol upload while retaining cloud-only items',
    () {
      final base = snapshot(
        charts: [
          chart('BTC', [drawing('cloud', 'remote')]),
        ],
        watchlists: {
          'Main': ['BTC'],
        },
      );
      final merged = mergeCloudWorkspaceSnapshots(
        local: snapshot(
          charts: [
            chart('BTC', [drawing('cloud', 'remote'), drawing('new', 'added')]),
          ],
          watchlists: {
            'Main': ['BTC', 'ETH'],
          },
        ),
        cloud: base,
        base: base,
        now: 500,
      );
      expect((merged['charts'] as List).single['drawings'], hasLength(2));
      expect(
        (merged['watchlists'] as Map)['Main'],
        containsAll(['BTC', 'ETH']),
      );
    },
  );

  test('same-symbol panes stay distinct using pane sync ids', () {
    final base = snapshot(
      charts: [
        {'syncId': 'one', ...chart('BTC', [])},
        {'syncId': 'two', ...chart('BTC', [])},
      ],
    );
    final merged = mergeCloudWorkspaceSnapshots(
      local: snapshot(
        charts: [
          {
            'syncId': 'one',
            ...chart('BTC', [drawing('a', 'one')]),
          },
          {
            'syncId': 'two',
            ...chart('BTC', [drawing('b', 'two')]),
          },
        ],
      ),
      cloud: base,
      base: base,
      now: 10,
    );
    expect(merged['charts'], hasLength(2));
    expect((merged['charts'] as List).map((row) => row['syncId']).toSet(), {
      'one',
      'two',
    });
  });
}

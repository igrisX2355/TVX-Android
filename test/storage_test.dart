import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/storage.dart';

void main() {
  test(
    'steps persist only the cursor and reopen the same immutable bars',
    () async {
      final temp = await Directory.systemTemp.createTemp('tvx_replay');
      addTearDown(() => temp.delete(recursive: true));
      final file = File('${temp.path}/workspace.json');
      final store = Workspace(file);
      final bars = List.generate(100, (i) => [i, 1, 2, 1, 2, 10]);
      for (final cursor in [1, 2]) {
        await store.write({
          'replay': {'cursor': cursor, 'bars': bars},
        });
      }
      expect(await file.length(), lessThan(512));
      final state = await Workspace(file).read();
      expect(state['replay']['cursor'], 2);
      expect(state['replay']['bars'], bars);
      await store.write({});
      expect(await Workspace(file).read(), isEmpty);
      expect(await temp.list().length, 1);
    },
  );
}

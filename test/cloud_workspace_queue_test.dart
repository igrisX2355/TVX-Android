import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/cloud_workspace_sync.dart';

void main() {
  testWidgets('scheduler bounds continuous bursts to two seconds', (
    tester,
  ) async {
    var calls = 0;
    final scheduler = CloudWorkspaceSyncScheduler(
      sync: (manual, hydrate) async {
        calls++;
      },
      canSync: (manual) => true,
    )..activate('a');
    addTearDown(scheduler.dispose);
    for (var elapsed = 0; elapsed < 2000; elapsed += 400) {
      scheduler.schedule();
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(calls, 1);
  });

  testWidgets('scheduler coalesces short bursts until quiet', (tester) async {
    var calls = 0;
    final scheduler = CloudWorkspaceSyncScheduler(
      sync: (manual, hydrate) async {
        calls++;
      },
      canSync: (manual) => true,
    )..activate('a');
    addTearDown(scheduler.dispose);
    scheduler.schedule();
    await tester.pump(const Duration(milliseconds: 400));
    scheduler.schedule();
    await tester.pump(const Duration(milliseconds: 499));
    expect(calls, 0);
    await tester.pump(const Duration(milliseconds: 1));
    expect(calls, 1);
    await tester.pump(const Duration(seconds: 2));
    expect(calls, 1);
  });

  testWidgets('delayed A request hands pending hydration and mutation to B', (
    tester,
  ) async {
    final delayed = Completer<void>();
    final calls = <String>[];
    var account = 'a';
    var running = 0;
    var overlapped = false;
    final scheduler = CloudWorkspaceSyncScheduler(
      sync: (manual, hydrate) async {
        if (running++ != 0) overlapped = true;
        calls.add('$account:$manual:$hydrate');
        if (calls.length == 1) await delayed.future;
        running--;
      },
      canSync: (manual) => true,
    )..activate('a');
    addTearDown(scheduler.dispose);
    final outgoing = scheduler.request();
    await tester.pump();
    account = 'b';
    scheduler.activate('b');
    var completed = false;
    final incoming = scheduler.request(hydrate: true).then((_) {
      completed = true;
    });
    scheduler.schedule();
    await tester.pump();
    expect(completed, isFalse);
    expect(calls, ['a:false:false']);
    delayed.complete();
    await tester.pump();
    await outgoing;
    await incoming;
    expect(calls, ['a:false:false', 'b:false:true']);
    expect(completed, isTrue);
    expect(overlapped, isFalse);
  });

  testWidgets('switch-time manual flush waits for actual queued completion', (
    tester,
  ) async {
    final delayed = Completer<void>();
    final calls = <bool>[];
    final scheduler = CloudWorkspaceSyncScheduler(
      sync: (manual, hydrate) async {
        calls.add(manual);
        if (calls.length == 1) await delayed.future;
      },
      canSync: (manual) => true,
    )..activate('a');
    addTearDown(scheduler.dispose);
    final first = scheduler.request();
    var switched = false;
    final flush = scheduler.request(manual: true).then((_) {
      switched = true;
    });
    await tester.pump();
    expect(switched, isFalse);
    delayed.complete();
    await tester.pump();
    await first;
    await flush;
    expect(calls, [false, true]);
    expect(switched, isTrue);
  });

  test('auto-sync off blocks implicit writes but allows manual sync', () {
    expect(
      shouldRunCloudWorkspaceSync(
        manual: false,
        autoSyncEnabled: false,
        signedIn: true,
        replay: false,
      ),
      isFalse,
    );
    expect(
      shouldRunCloudWorkspaceSync(
        manual: true,
        autoSyncEnabled: false,
        signedIn: true,
        replay: false,
      ),
      isTrue,
    );
    expect(
      shouldRunCloudWorkspaceSync(
        manual: true,
        autoSyncEnabled: true,
        signedIn: true,
        replay: true,
      ),
      isFalse,
    );
  });

  test('pending work survives restart and is scoped to its account', () {
    final queue = CloudWorkspaceSyncQueue();
    queue.activate('a');
    queue.markDirty('a');
    final restarted = CloudWorkspaceSyncQueue();
    restarted.restore('a', queue.isDirty('a'));
    restarted.activate('b');
    expect(restarted.isDirty('a'), isTrue);
    expect(restarted.isDirty('b'), isFalse);
    restarted.activate('a');
    expect(restarted.acknowledge(restarted.begin('a')), isTrue);
    expect(restarted.isDirty('a'), isFalse);
  });

  test('an old acknowledgement cannot clear a newer edit', () {
    final queue = CloudWorkspaceSyncQueue()..activate('a');
    queue.markDirty('a');
    final ticket = queue.begin('a');
    queue.markDirty('a');
    expect(queue.hasNewEdits(ticket), isTrue);
    expect(queue.acknowledge(ticket), isFalse);
    expect(queue.isDirty('a'), isTrue);
    expect(queue.acknowledge(queue.begin('a')), isTrue);
  });

  test('A to B to A fences old completions even with matching identity', () {
    final queue = CloudWorkspaceSyncQueue()..activate('a');
    queue.markDirty('a');
    final ticket = queue.begin('a');
    queue.activate('b');
    queue.activate('a');
    expect(queue.isCurrent(ticket), isFalse);
    expect(queue.acknowledge(ticket), isFalse);
    expect(queue.isDirty('a'), isTrue);
  });

  test('failed work stays pending without automatic acknowledgement', () {
    final queue = CloudWorkspaceSyncQueue()..activate('a');
    queue.markDirty('a');
    queue.begin('a');
    queue.activate(null);
    expect(queue.isDirty('a'), isTrue);
    queue.activate('a');
    expect(queue.isDirty('a'), isTrue);
  });

  test('repeated activation does not invalidate work', () {
    final queue = CloudWorkspaceSyncQueue()..activate('a');
    final ticket = queue.begin('a');
    queue.activate('a');
    expect(queue.isCurrent(ticket), isTrue);
  });
}

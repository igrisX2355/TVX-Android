import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/terminal_ui.dart';

void main() {
  testWidgets('theme renders single line fields in unbounded scroll content', (
    t,
  ) async {
    await t.pumpWidget(
      MaterialApp(
        theme: terminalTheme(),
        home: Scaffold(
          body: ListView(
            children: const [
              TextField(
                style: TextStyle(fontSize: 16),
                decoration: InputDecoration(
                  hintText: 'Search',
                  prefixIcon: Icon(Icons.search),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
}

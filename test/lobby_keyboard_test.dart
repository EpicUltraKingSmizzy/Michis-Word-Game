// The lobby chat's message box stays visible above the on-screen keyboard.
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:michis_word_game/net/fake_link.dart';
import 'package:michis_word_game/state/app_state.dart';
import 'package:michis_word_game/state/session.dart';
import 'package:michis_word_game/ui/screens/host_screen.dart';
import 'package:michis_word_game/ui/screens/waiting_screen.dart';

import 'test_helpers.dart';

Future<void> _loadFonts() async {
  final fams = {
    'Fredoka': ['Medium', 'SemiBold', 'Bold'],
    'Montserrat': ['ExtraBold', 'Black'],
  };
  for (final e in fams.entries) {
    final l = FontLoader(e.key);
    for (final w in e.value) {
      final bytes = File('assets/fonts/${e.key}-$w.ttf').readAsBytesSync();
      l.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await l.load();
  }
}

const _screen = Size(390, 780);
const _keyboard = 320.0;

/// Focuses the chat box, opens a [_keyboard]-tall keyboard, and checks the
/// box ends up fully on screen above it.
Future<void> _expectInputClearsKeyboard(WidgetTester tester, Widget screen) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = _screen;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: Material(child: screen)));
  await tester.pump();

  final input = find.byKey(const ValueKey('chat-input'));
  // The lobby is a long list; scroll down to the chat first.
  await tester.scrollUntilVisible(input, 200, scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
  await tester.tap(input);
  await tester.pump();
  expect(tester.testTextInput.isVisible, isTrue, reason: 'the keyboard was asked for');

  // The keyboard slides up.
  for (final h in [80.0, 200.0, _keyboard]) {
    tester.view.viewInsets = FakeViewPadding(bottom: h);
    await tester.pump(const Duration(milliseconds: 60));
  }
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pumpAndSettle();

  final box = tester.getRect(input);
  final keyboardTop = _screen.height - _keyboard;
  expect(box.top, greaterThanOrEqualTo(0), reason: 'not scrolled off the top');
  expect(box.bottom, lessThanOrEqualTo(keyboardTop), reason: 'message box is above the keyboard');
  expect(tester.takeException(), isNull, reason: 'no layout overflow with the keyboard open');

  // Typing still works with the keyboard up.
  await tester.enterText(input, 'hello');
  await tester.pump();
  expect(find.text('hello'), findsOneWidget);
}

void main() {
  setUpAll(_loadFonts);
  final dict = realDictionary();

  testWidgets('host lobby: chat box stays above the keyboard', (tester) async {
    final host = (await tester.runAsync(() => HostSession.create(
          dictionary: dict,
          linkFactory: () => FakeHostLink(FakeNetwork()),
          name: 'Michi',
          avatar: 2,
          random: Random(1),
        )))!;
    await _expectInputClearsKeyboard(
        tester, ListenableBuilder(listenable: host, builder: (_, _) => HostScreen(app: AppState(), session: host)));
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(host.leave);
  });

  testWidgets("player's waiting room: chat box stays above the keyboard", (tester) async {
    final net = FakeNetwork();
    final host = (await tester.runAsync(() => HostSession.create(
          dictionary: dict,
          linkFactory: () => FakeHostLink(net),
          name: 'Michi',
          avatar: 2,
          random: Random(1),
        )))!;
    final me = (await tester.runAsync(() => ClientSession.join(
          dictionary: dict,
          linkFactory: () => FakeClientLink(net, 'c1'),
          roomCode: host.roomCode,
          name: 'Ann',
          avatar: 1,
        )))!;
    await _expectInputClearsKeyboard(
        tester, ListenableBuilder(listenable: me, builder: (_, _) => WaitingScreen(app: AppState(), session: me)));
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(me.leave);
    await tester.runAsync(host.leave);
  });
}

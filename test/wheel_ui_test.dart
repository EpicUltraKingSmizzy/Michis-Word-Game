// Widget tests for the Wheel game: the host's Grid / Wheel options, the
// joiners' summary, and a whole solo game and a multiplayer between-rounds
// flow on the Wheel screen.
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:michis_word_game/logic/models.dart';
import 'package:michis_word_game/logic/wheel.dart';
import 'package:michis_word_game/logic/wheel_state.dart';
import 'package:michis_word_game/net/fake_link.dart';
import 'package:michis_word_game/state/app_state.dart';
import 'package:michis_word_game/state/profile_store.dart';
import 'package:michis_word_game/state/session.dart';
import 'package:michis_word_game/ui/screens/host_screen.dart';
import 'package:michis_word_game/ui/screens/wheel_screen.dart';
import 'package:michis_word_game/ui/widgets/mascot.dart';
import 'package:michis_word_game/ui/widgets/common.dart';
import 'package:michis_word_game/ui/theme.dart';
import 'package:michis_word_game/ui/sfx.dart';
import 'package:michis_word_game/ui/widgets/player_list.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'longest_word_ui_test.dart' show loadFonts;
import 'test_helpers.dart';
import 'wheel_test.dart' show findPath, pathForWord;

final dict = realDictionary();
const wheelSettings = GameSettings(mode: GameMode.wheel, wheelSize: 5, wheelRounds: 2);

Future<HostSession> makeHost(WidgetTester tester, FakeNetwork net, {String name = 'Host'}) async =>
    (await tester.runAsync(() => HostSession.create(
          dictionary: dict,
          linkFactory: () => FakeHostLink(net),
          name: name,
          avatar: 2,
          random: Random(21),
        )))!;

Finder key(String k) => find.byKey(ValueKey(k));

/// Swipes across the wheel tiles [ids] in order.
Future<void> swipe(WidgetTester tester, List<int> ids) async {
  final g = await tester.startGesture(tester.getCenter(key('wheel-tile-${ids.first}')));
  await tester.pump(const Duration(milliseconds: 16));
  for (final id in ids.skip(1)) {
    final to = tester.getCenter(key('wheel-tile-$id'));
    await g.moveTo(to);
    await tester.pump(const Duration(milliseconds: 16));
  }
  await g.up();
  await tester.pump(const Duration(milliseconds: 16));
}

/// Pumps until [ok] holds (at most [max]).
Future<void> pumpUntil(WidgetTester tester, bool Function() ok, {Duration max = const Duration(seconds: 40)}) async {
  var waited = Duration.zero;
  while (!ok()) {
    if (waited > max) fail('timed out');
    await tester.pump(const Duration(milliseconds: 50));
    waited += const Duration(milliseconds: 50);
  }
}

Future<void> setSlider(WidgetTester tester, String k, {required bool max}) async {
  final r = tester.getRect(key(k));
  await tester.tapAt(Offset(max ? r.right - 2 : r.left + 2, r.center.dy));
  await tester.pump();
}

/// Pumps [total] in steps so the screen's ticker and the host's timers run.
Future<void> advance(WidgetTester tester, Duration total) async {
  var left = total;
  const step = Duration(milliseconds: 100);
  while (left > Duration.zero) {
    final d = left < step ? left : step;
    await tester.pump(d);
    left -= d;
  }
}

Widget screen(AppState app, GameSession s) => MaterialApp(
      home: Material(
        child: ListenableBuilder(
          listenable: s,
          builder: (_, _) => s.wheel == null
              ? const SizedBox(key: ValueKey('no-wheel'))
              : WheelScreen(key: ValueKey('wheel-${s.myId}-${s.wheel!.gameId}'), app: app, session: s),
        ),
      ),
    );

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('host screen: Grid / Wheel tiles under the QR code switch the options', (tester) async {
    final host = await makeHost(tester, FakeNetwork());
    await tester.binding.setSurfaceSize(const Size(400, 2600));
    await tester.pumpWidget(MaterialApp(
        home: Material(
            child: ListenableBuilder(listenable: host, builder: (_, _) => HostScreen(app: AppState(), session: host)))));
    expect(key('mode-grid'), findsOneWidget);
    expect(key('mode-wheel'), findsOneWidget);
    final qrBottom = tester.getBottomLeft(find.byType(QrImageView)).dy;
    expect(tester.getTopLeft(key('mode-grid')).dy, greaterThan(qrBottom), reason: 'under the QR code');
    expect(tester.getTopLeft(key('mode-grid')).dy, tester.getTopLeft(key('mode-wheel')).dy, reason: 'side by side');
    expect(find.text('Grid Size'), findsOneWidget);
    expect(find.text('Starting Wheel Size'), findsNothing);

    await tester.tap(key('mode-wheel'));
    await tester.pump();
    expect(host.settings.isWheel, isTrue);
    for (final t in ['Grid Size', 'Shortest Word', 'Longest word only', 'Game Duration']) {
      expect(find.text(t), findsNothing, reason: '$t is a Grid option');
    }
    expect(find.text('Starting Wheel Size'), findsOneWidget);
    expect(find.text('Number of Rounds'), findsOneWidget);
    expect(find.text('7 letters'), findsOneWidget, reason: 'default 7');
    expect(host.settings.wheelRounds, 3, reason: 'default 3');

    // Drag both sliders all the way: 9 letters and 5 rounds; then all the way back.
    await setSlider(tester, 'wheel-size-slider', max: true);
    await setSlider(tester, 'wheel-rounds-slider', max: true);
    expect(host.settings.wheelSize, 9);
    expect(host.settings.wheelRounds, 5);
    await setSlider(tester, 'wheel-size-slider', max: false);
    await setSlider(tester, 'wheel-rounds-slider', max: false);
    expect(host.settings.wheelSize, 4);
    expect(host.settings.wheelRounds, 2);

    await tester.tap(key('mode-grid'));
    await tester.pump();
    expect(host.settings.isWheel, isFalse);
    expect(find.text('Grid Size'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(host.leave);
  });

  testWidgets("joiners' \"Host's options\" card shows the Wheel options", (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Material(
            child: SettingsSummary(settings: GameSettings(mode: GameMode.wheel, wheelSize: 6, wheelRounds: 4)))));
    expect(key('summary-wheel'), findsOneWidget);
    expect(find.text('Wheel'), findsOneWidget);
    expect(find.text('6'), findsOneWidget);
    expect(find.text('4'), findsOneWidget);
    expect(find.text('rounds'), findsOneWidget);
    expect(find.text('4x4'), findsNothing);
  });

  test('Wheel personal bests are kept per wheel size and rounds', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await ProfileStore.load();
    const a = GameSettings(mode: GameMode.wheel, wheelSize: 5, wheelRounds: 3);
    const b = GameSettings(mode: GameMode.wheel, wheelSize: 6, wheelRounds: 3);
    expect(await store.recordWheelScore(a, 10), isFalse, reason: 'first game sets the bar');
    expect(await store.recordWheelScore(a, 9), isFalse);
    expect(await store.recordWheelScore(a, 12), isTrue);
    expect(await store.recordWheelScore(b, 30), isFalse, reason: 'other options keep their own best');
    expect(await store.recordWheelScore(a, 12), isFalse, reason: 'a tie is not a new best');
    final r = await store.recordScore(const GameSettings(), 5);
    expect(r.firstGame, isTrue, reason: 'Wheel games never touch the grid bests');
  });

  testWidgets('solo Wheel game, start to finish', (tester) async {
    SharedPreferences.setMockInitialValues({WheelRecords.key(5, 2): 0});
    final app = AppState();
    await tester.runAsync(() => app.init(loadDictionary: () async => dict));
    Sfx.fanfarePlays = 0;
    final host = await makeHost(tester, FakeNetwork());
    host.updateSettings(wheelSettings);
    await tester.binding.setSurfaceSize(const Size(400, 800));
    host.startGame();
    await tester.pumpWidget(screen(app, host));
    await tester.pump();

    // 3, 2, 1.
    expect(key('wheel-countdown-3'), findsOneWidget);
    expect(find.text('Round 1 of 2'), findsOneWidget);
    await advance(tester, const Duration(milliseconds: 1100));
    expect(key('wheel-countdown-2'), findsOneWidget);
    await advance(tester, const Duration(milliseconds: 2000));
    expect(host.wheel!.stage, WheelStage.playing);

    // The letters sit evenly around the inside of the wheel, in its bottom half.
    final circle = tester.getRect(key('wheel-circle'));
    expect(circle.top, greaterThan(800 * 0.4), reason: 'bottom half');
    expect(circle.left, greaterThan(10), reason: 'away from the edges');
    expect(circle.right, lessThan(390));
    final ids = [for (final t in host.wheel!.ring) t.id];
    final dists = [for (final id in ids) (tester.getCenter(key('wheel-tile-$id')) - circle.center).distance];
    for (final d in dists) {
      expect(d, closeTo(dists.first, 1.5), reason: 'on one circle');
      expect(d, lessThan(circle.width / 2), reason: 'inside the wheel');
    }
    final text = tester.widget<Text>(find.descendant(of: key('wheel-tile-${ids.first}'), matching: find.byType(Text)));
    expect(text.style!.fontFamily, 'Montserrat');
    expect(text.style!.fontWeight, FontWeight.w900);
    expect(text.style!.color, Colors.white);

    // Swipe a word: the highlight flashes green, and the word pops up large.
    final path = findPath(host)!;
    await swipe(tester, path);
    expect(host.foundOrder.length, 1);
    final word = host.foundOrder.single;
    expect(key('wheel-feedback-added'), findsOneWidget);
    expect(key('wheel-flash-success'), findsOneWidget, reason: 'the selection flashes green');
    final popup = tester.widget<BubbleText>(
        find.descendant(of: key('wheel-feedback-added'), matching: find.byType(BubbleText)));
    expect(popup.size, 40, reason: 'same size as "Time\'s up!"');
    expect(popup.fill, MwgColors.mint);
    expect(tester.widget(key('wheel-feedback-added')), isA<FittedBox>());

    // Starting a new swipe cancels the flash.
    final cancelAt = tester.getCenter(key('wheel-tile-${ids.first}'));
    final cancel = await tester.startGesture(cancelAt);
    await tester.pump(const Duration(milliseconds: 16));
    expect(key('wheel-flash-success'), findsNothing, reason: 'a new swipe cancels the flash');
    await cancel.up();
    await tester.pump();

    // On a narrow phone the large popup still fits.
    await tester.binding.setSurfaceSize(const Size(320, 640));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.binding.setSurfaceSize(const Size(400, 800));
    await tester.pump();

    await advance(tester, const Duration(milliseconds: 1200));
    expect(key('wheel-word-$word'), findsOneWidget, reason: 'listed in the top half');
    expect(tester.getCenter(key('wheel-word-$word')).dy, lessThan(circle.top));
    // Sliding back over the same letter doesn't reuse it.
    await swipe(tester, [path[0], path[1], path[0]]);
    expect(host.foundOrder.length, 1);

    // Time's up, then the words smash into the round total.
    await pumpUntil(tester, () => host.wheel!.stage == WheelStage.timeUp);
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text("Time's up!"), findsWidgets);
    await pumpUntil(tester, () => host.wheel!.stage == WheelStage.scoring);
    await advance(tester, const Duration(milliseconds: 1100));
    expect(key('wheel-round-total'), findsOneWidget);
    expect(find.text('+${wheelWordPoints(word)}'), findsWidgets);
    await advance(tester, const Duration(milliseconds: 1000));
    expect(key('wheel-standing-host'), findsOneWidget, reason: 'nameplates');

    // Solo: a random core, and only the "Words must contain…" line.
    await advance(tester, const Duration(milliseconds: 4600));
    expect(host.wheel!.stage, WheelStage.pickCore);
    final core = host.wheel!.core!;
    expect(find.textContaining('is picking'), findsNothing);
    expect(find.text('Words must contain the letter "${wheelLetterLabel(core.letter)}"!'), findsWidgets);
    await advance(tester, const Duration(milliseconds: 700));
    final coreAt = tester.getCenter(key('wheel-tile-${core.id}'));
    expect((coreAt - circle.center).distance, closeTo(dists.first, 2), reason: 'the core stays on the rim');
    final afterIds = [for (final t in host.wheel!.ring) t.id];
    expect(afterIds, contains(core.id));
    expect(afterIds.length, 5, reason: 'every letter stays on the wheel');
    final afterDists = [for (final id in afterIds) (tester.getCenter(key('wheel-tile-$id')) - circle.center).distance];
    for (final d in afterDists) {
      expect(d, closeTo(afterDists.first, 1.5), reason: 'letters stay evenly spaced');
    }
    expect(key('wheel-core-filled'), findsOneWidget, reason: 'solo players must use the core, so it is filled');
    expect(key('wheel-core-outline'), findsNothing);

    // Add a letter: tap one of the 9 and it flies into the wheel.
    await advance(tester, const Duration(milliseconds: 2400));
    expect(host.wheel!.stage, WheelStage.addLetter);
    expect(find.text('Add a letter!'), findsWidgets);
    for (var i = 0; i < 9; i++) {
      expect(key('wheel-choice-$i'), findsOneWidget);
    }
    final from = tester.getCenter(key('wheel-choice-4'));
    await tester.tap(key('wheel-choice-4'));
    await tester.pump();
    final added = host.wheel!.addedTileId!;
    expect(host.wheel!.chosen, 4);
    expect((tester.getCenter(key('wheel-tile-$added')) - from).distance, lessThan(2), reason: 'starts on its tile');
    await advance(tester, const Duration(milliseconds: 900));
    final landed = tester.getCenter(key('wheel-tile-$added'));
    expect((landed - circle.center).distance, closeTo(dists.first, 25), reason: 'fitted into the ring');

    // Round 2: words must use the core.
    await advance(tester, const Duration(milliseconds: 900));
    expect(host.wheel!.stage, WheelStage.countdown);
    expect(find.text('Round 2 of 2'), findsOneWidget);
    expect(find.text('Words must contain the letter "${wheelLetterLabel(core.letter)}"!'), findsWidgets);
    await advance(tester, const Duration(milliseconds: 3100));
    expect(host.wheel!.stage, WheelStage.playing);
    expect(key('wheel-core-rule'), findsOneWidget, reason: "Michi's core message stays up for the whole round");
    expect(find.text('Words must contain the letter "${wheelLetterLabel(core.letter)}"!'), findsOneWidget);
    expect(key('wheel-core-reminder'), findsNothing);
    expect(find.textContaining('in every word'), findsNothing, reason: "the helper line is gone; Michi's message is enough");
    final michi = tester.widget<MascotBubble>(key('wheel-core-rule'));
    expect(michi.fontSize, 22);
    final again = pathForWord(host, word);
    expect(again, isNotNull);
    await swipe(tester, again!);
    expect(host.foundOrder, isEmpty, reason: 'a word from an earlier round does not score again');
    expect(key('wheel-feedback-alreadyFound'), findsOneWidget);
    await advance(tester, const Duration(milliseconds: 1200));
    final noCore = findPath(host, useCore: false, skip: {
      word,
      for (final x in wheelWords([for (final t in host.wheel!.tiles) t.letter], dict))
        if (x.contains(wheelLetterText(core.letter))) x,
    });
    if (noCore != null) {
      await swipe(tester, noCore);
      expect(host.foundOrder, isEmpty);
      expect(key('wheel-feedback-missingCore'), findsOneWidget, reason: 'the core flashes red and shakes');
    }
    final withCore = findPath(host, skip: {word});
    if (withCore != null) {
      await advance(tester, const Duration(milliseconds: 1200));
      await swipe(tester, withCore);
      expect(host.foundOrder.length, 1);
      expect(key('wheel-flash-success'), findsOneWidget);
      expect(key('wheel-feedback-added'), findsOneWidget);
      expect(key('wheel-core-rule'), findsOneWidget, reason: 'Michi stays up after a word is found');
      await tester.pump(const Duration(milliseconds: 350));
      expect(key('wheel-flash-success'), findsNothing, reason: 'the green flash lasts about 300ms');
    }

    // Final round: no steps between rounds, straight to the finale.
    await pumpUntil(tester, () => host.wheel!.stage == WheelStage.finale);
    expect(host.phase, SessionPhase.results);
    await advance(tester, const Duration(milliseconds: 1900));
    expect(key('wheel-trivia-longest'), findsOneWidget);
    expect(key('wheel-trivia-unique'), findsNothing, reason: 'not in a solo game');
    await advance(tester, const Duration(milliseconds: 2400));
    expect(key('wheel-trivia-most'), findsOneWidget);
    await advance(tester, const Duration(milliseconds: 2500));
    expect(key('wheel-final-standings'), findsOneWidget, reason: 'nameplates move to the centre');
    await advance(tester, const Duration(milliseconds: 3000));
    expect(Sfx.fanfarePlays, 1, reason: 'victory fanfare');
    expect(key('wheel-winner'), findsOneWidget);
    expect(key('wheel-pb'), findsOneWidget, reason: 'beat the stored 0');
    expect(key('wheel-back'), findsNothing, reason: 'the button waits 2 s');
    await advance(tester, const Duration(milliseconds: 2100));
    expect(key('wheel-back'), findsOneWidget);
    await tester.tap(key('wheel-back'));
    await tester.pump();
    expect(host.phase, SessionPhase.lobby);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(host.leave);
  });

  testWidgets('multiplayer: picking the core and adding a letter, as the picker and as everyone else',
      (tester) async {
    final net = FakeNetwork();
    final app = AppState();
    final host = await makeHost(tester, net, name: 'Host');
    final amy = (await tester.runAsync(() async {
      final c = await ClientSession.join(
          dictionary: dict, linkFactory: () => FakeClientLink(net, 'c1'), roomCode: host.roomCode, name: 'Amy', avatar: 1);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      return c;
    }))!;
    host.updateSettings(wheelSettings);
    await tester.binding.setSurfaceSize(const Size(400, 800));
    await advance(tester, const Duration(milliseconds: 200));
    expect(amy.settings.isWheel, isTrue);
    host.startGame();
    await advance(tester, const Duration(milliseconds: 3200));
    expect(amy.wheel!.stage, WheelStage.playing);

    // Amy scores, the host doesn't: the host is last and picks the core.
    expect(amy.wheelSubmit(findPath(amy)!), WheelWordResult.added);
    await pumpUntil(tester, () => host.wheel!.stage == WheelStage.scoring);
    await tester.pumpWidget(screen(app, amy));
    await advance(tester, const Duration(milliseconds: 2000));
    expect(key('wheel-standing-host'), findsOneWidget);
    expect(key('wheel-standing-${amy.myId}'), findsOneWidget);
    // Alphabetical to start (Amy, Host), so Amy is on top either way.
    expect(tester.getTopLeft(key('wheel-standing-${amy.myId}')).dy,
        lessThan(tester.getTopLeft(key('wheel-standing-host')).dy));
    await advance(tester, const Duration(milliseconds: 4600));
    expect(host.wheel!.stage, WheelStage.pickCore);
    expect(find.text('Host is picking a new core.'), findsWidgets);

    await tester.pumpWidget(screen(app, host));
    await tester.pump();
    expect(find.text('Pick a letter to be the core. Everyone must use the core when forming words.'),
        findsOneWidget);
    // Tap a letter to make it the core. It stays where it is on the rim.
    final tile = host.wheel!.ring[2];
    final before = tester.getCenter(key('wheel-tile-${tile.id}'));
    await tester.tap(key('wheel-tile-${tile.id}'));
    await tester.pump();
    expect(host.wheel!.core, tile);
    expect(host.wheel!.ring.any((t) => t.id == tile.id), isTrue);
    expect((tester.getCenter(key('wheel-tile-${tile.id}')) - before).distance, lessThan(2),
        reason: 'the core stays in its spot');
    expect(key('wheel-core-filled'), findsOneWidget, reason: 'the picker must use the core, so it is filled');
    expect(key('wheel-core-outline'), findsNothing);
    await advance(tester, const Duration(milliseconds: 100));
    expect(amy.wheel!.core, tile);
    expect(find.text(wheelCoreRuleMessage(wheelLetterLabel(tile.letter))), findsWidgets);
    expect(find.textContaining('Everyone else has to use it'), findsNothing);

    await tester.pumpWidget(screen(app, amy));
    await tester.pump();
    expect(find.text('Words must contain the letter "${wheelLetterLabel(tile.letter)}"!'), findsWidgets);
    expect(key('wheel-core-filled'), findsOneWidget, reason: 'everyone else sees a filled blue circle');
    expect(key('wheel-core-outline'), findsNothing);

    // Amy (1st) adds a letter; the host watches.
    await advance(tester, const Duration(milliseconds: 3000));
    expect(amy.wheel!.stage, WheelStage.addLetter);
    expect(amy.wheel!.picker, amy.myId);
    expect(find.text('Add a letter!'), findsWidgets);
    await tester.pumpWidget(screen(app, host));
    await tester.pump();
    expect(find.text('Amy is picking a letter to add to the wheel!'), findsWidgets);
    await tester.tap(key('wheel-choice-1'), warnIfMissed: false);
    await tester.pump();
    expect(host.wheel!.chosen, isNull, reason: 'only Amy can pick');
    await tester.pumpWidget(screen(app, amy));
    await tester.pump();
    final choice = amy.wheel!.choices[6];
    await tester.drag(key('wheel-choice-6'), tester.getCenter(key('wheel-circle')) - tester.getCenter(key('wheel-choice-6')));
    await advance(tester, const Duration(milliseconds: 200));
    expect(host.wheel!.chosen, 6);
    expect(amy.wheel!.ring.any((t) => t.id == amy.wheel!.addedTileId && t.letter == choice), isTrue);
    expect(find.textContaining('added'), findsNothing, reason: 'no message, the letter just flies in');

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(host.leave);
    host.dispose();
    amy.dispose();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('hidden exemption: the picker sees an outline and is allowed to skip the core', (tester) async {
    final net = FakeNetwork();
    final app = AppState();
    final host = await makeHost(tester, net, name: 'Host');
    final amy = (await tester.runAsync(() async {
      final c = await ClientSession.join(
          dictionary: dict, linkFactory: () => FakeClientLink(net, 'c1'), roomCode: host.roomCode, name: 'Amy', avatar: 1);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      return c;
    }))!;
    host.updateSettings(wheelSettings.copyWith(corePickerMustUseCore: false));
    await tester.binding.setSurfaceSize(const Size(400, 800));
    await advance(tester, const Duration(milliseconds: 200));
    expect(amy.settings.corePickerMustUseCore, isFalse, reason: 'the hidden option is synced');
    host.startGame();
    await advance(tester, const Duration(milliseconds: 3200));
    expect(amy.wheelSubmit(findPath(amy)!), WheelWordResult.added);
    await pumpUntil(tester, () => host.wheel!.stage == WheelStage.pickCore);
    await tester.pumpWidget(screen(app, host));
    await tester.pump();
    expect(find.text('Pick a letter to be the core. Everyone except you must use the core when forming words.'),
        findsOneWidget);
    final tile = host.wheel!.ring[1];
    await tester.tap(key('wheel-tile-${tile.id}'));
    await tester.pump();
    expect(host.wheel!.mustUseCore('host'), isFalse);
    expect(key('wheel-core-outline'), findsOneWidget, reason: 'exempt picker sees an outline');
    expect(key('wheel-core-filled'), findsNothing);
    expect(find.text(wheelCoreExemptMessage(wheelLetterLabel(tile.letter))), findsWidgets);
    await tester.pumpWidget(screen(app, amy));
    await tester.pump();
    expect(key('wheel-core-filled'), findsOneWidget, reason: 'everyone else still sees a filled circle');
    expect(find.text(wheelCoreRuleMessage(wheelLetterLabel(tile.letter))), findsWidgets);
    await pumpUntil(tester, () => host.wheel?.stage == WheelStage.playing);
    await tester.pump();
    expect(key('wheel-core-rule'), findsOneWidget, reason: "Amy still sees Michi's rule for the whole round");
    expect(find.text(wheelCoreRuleMessage(wheelLetterLabel(tile.letter))), findsOneWidget);
    expect(find.textContaining('in every word'), findsNothing);
    await tester.pumpWidget(screen(app, host));
    await tester.pump();
    expect(key('wheel-core-free'), findsOneWidget, reason: 'the exempt picker keeps their own line');
    expect(find.text(wheelCoreExemptMessage(wheelLetterLabel(tile.letter))), findsOneWidget);
    expect(find.textContaining('in every word'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(host.leave);
    host.dispose();
    amy.dispose();
    await tester.pump(const Duration(seconds: 1));
  });
}

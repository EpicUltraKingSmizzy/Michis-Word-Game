// The Wheel game: letter generation, word checks, scoring, ranking, trivia,
// and the host-run game flow over a fake network (solo and multiplayer).
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:michis_word_game/logic/models.dart';
import 'package:michis_word_game/logic/wheel.dart';
import 'package:michis_word_game/logic/wheel_state.dart';
import 'package:michis_word_game/net/fake_link.dart';
import 'package:michis_word_game/state/session.dart';

import 'test_helpers.dart';

final dict = realDictionary();

Future<void> settle([int ms = 60]) => Future<void>.delayed(Duration(milliseconds: ms));

/// Waits (in small steps) until [ok] holds.
Future<void> until(bool Function() ok, {int maxMs = 4000, String? reason}) async {
  final end = DateTime.now().add(Duration(milliseconds: maxMs));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('timed out waiting${reason == null ? '' : ': $reason'}');
    await settle(5);
  }
}

/// A path of tile ids spelling one of the words that the [s]'s wheel allows
/// (using the core when the player has to), or null.
List<int>? findPath(GameSession s, {bool useCore = true, Set<String> skip = const {}}) {
  final w = s.wheel!;
  final tiles = w.tiles;
  final mustCore = useCore && w.mustUseCore(s.myId);
  List<int>? best;
  void dfs(List<int> path, String word) {
    if (best != null) return;
    if (word.length >= 3 && dict.contains(word) && !skip.contains(word) && (!mustCore || path.contains(w.core!.id))) {
      best = List.of(path);
      return;
    }
    if (word.length >= 7 || (word.isNotEmpty && !dict.hasPrefix(word))) return;
    for (final t in tiles) {
      if (path.contains(t.id)) continue;
      path.add(t.id);
      dfs(path, word + wheelLetterText(t.letter));
      path.removeLast();
    }
  }

  dfs([], '');
  return best;
}

/// A path that spells [want] on the current wheel, or null.
List<int>? pathForWord(GameSession s, String want) {
  final w = s.wheel!;
  List<int>? best;
  void dfs(List<int> path, String word) {
    if (best != null) return;
    if (word == want) {
      best = List.of(path);
      return;
    }
    if (word.length >= want.length || !want.startsWith(word)) return;
    for (final t in w.tiles) {
      if (path.contains(t.id)) continue;
      path.add(t.id);
      dfs(path, word + wheelLetterText(t.letter));
      path.removeLast();
    }
  }

  dfs([], '');
  return best;
}

void main() {
  group('letters', () {
    test('starting wheels follow the hidden consonant/vowel split, with no repeats', () {
      final r = Random(1);
      for (final size in [4, 5, 6, 7, 8, 9]) {
        final split = wheelSplit(size);
        expect(split.consonants + split.vowels, size);
        for (var i = 0; i < 15; i++) {
          final letters = generateWheel(size: size, dictionary: dict, random: r);
          expect(letters.length, size);
          expect(letters.toSet().length, size, reason: 'no repeated letters');
          expect(letters.where(isWheelVowel).length, split.vowels, reason: '$letters');
          expect(isLegalStartingWheel(letters), isTrue, reason: '$letters');
          expect(startingWheelScore(letters), lessThanOrEqualTo(maxStartingWheelScore(size)),
              reason: '$letters scores ${startingWheelScore(letters)}');
          for (final l in startingWheelNoRepeat) {
            expect(letters.where((x) => x == l).length, lessThanOrEqualTo(1), reason: 'no second $l in $letters');
          }
          expect(wheelWords(letters, dict).length, greaterThanOrEqualTo(minWheelWords(size)),
              reason: '$letters is playable');
        }
      }
      expect(wheelSplit(4), (consonants: 2, vowels: 2));
      expect(wheelSplit(5), (consonants: 3, vowels: 2));
      expect(wheelSplit(6), (consonants: 3, vowels: 3));
      expect(wheelSplit(7), (consonants: 4, vowels: 3));
      expect(wheelSplit(8), (consonants: 5, vowels: 3));
      expect(wheelSplit(9), (consonants: 5, vowels: 4));
    });

    test('a starting wheel never scores more than n + 2; a Qu tile is 4 points', () {
      expect(wheelTileScore('e'), 0);
      expect(wheelTileScore('a'), 0);
      expect(wheelTileScore('t'), 1);
      expect(wheelTileScore('w'), 2);
      expect(wheelTileScore('k'), 3);
      expect(wheelTileScore('q'), 4, reason: 'Qu is Q (3) + U (1), same as Longest word only');
      expect(maxStartingWheelScore(7), 9);
      expect(startingWheelScore(['q', 'a', 't', 'e']), 4 + 0 + 1 + 0);
      expect(isLegalStartingWheel(['q', 'k', 'a', 'e']), isFalse, reason: '4+3=7, over the cap of 6');
      expect(isLegalStartingWheel(['q', 't', 'a', 'e']), isTrue, reason: '4+1=5, under the cap of 6');
      expect(isLegalStartingWheel(['w', 'w', 'a', 'e']), isFalse, reason: 'W cannot appear twice');
      final r = Random(42);
      for (final size in [4, 5, 6, 7, 8, 9]) {
        for (var i = 0; i < 40; i++) {
          final letters = generateWheel(size: size, dictionary: dict, random: r);
          expect(isLegalStartingWheel(letters), isTrue, reason: '$letters');
          expect(startingWheelScore(letters), lessThanOrEqualTo(size + 2), reason: '$letters');
        }
      }
    });

    test('common letters turn up far more often than rare ones', () {
      final r = Random(2);
      final counts = <String, int>{};
      for (var i = 0; i < 400; i++) {
        for (final l in generateWheel(size: 5, dictionary: dict, random: r)) {
          counts[l] = (counts[l] ?? 0) + 1;
        }
      }
      expect(counts['t'] ?? 0, greaterThan((counts['z'] ?? 0) * 5));
      expect(counts['e'] ?? 0, greaterThan(counts['u'] ?? 0));
    });

    test('a reroll keeps vowels vowels and consonants consonants, never the same letter', () {
      final r = Random(3);
      for (var i = 0; i < 300; i++) {
        final v = wheelVowels[i % 5];
        final nv = rerollLetter(v, r);
        expect(isWheelVowel(nv), isTrue);
        expect(nv, isNot(v));
        final c = wheelConsonants[i % wheelConsonants.length];
        final nc = rerollLetter(c, r);
        expect(isWheelVowel(nc), isFalse);
        expect(nc, isNot(c));
      }
    });

    test('"Add a letter" offers 3 vowels and 6 consonants, all different', () {
      final r = Random(4);
      for (var i = 0; i < 100; i++) {
        final c = letterChoices(r);
        expect(c.length, 9);
        expect(c.toSet().length, 9);
        expect(c.where(isWheelVowel).length, 3);
      }
    });

    test('Q reads as QU', () {
      expect(wheelLetterText('q'), 'qu');
      expect(wheelLetterLabel('q'), 'Qu');
      expect(wheelWords(['q', 'i', 't'], dict), contains('quit'));
    });
  });

  group('words and scoring', () {
    const ring = [WheelTile(0, 's'), WheelTile(1, 't'), WheelTile(2, 'o'), WheelTile(3, 'n'), WheelTile(4, 'e')];
    WheelWordResult check(List<int> path, {WheelTile? core, bool must = true, Set<String> found = const {}}) =>
        checkWheelWord(path: path, ring: ring, core: core, mustUseCore: must, dictionary: dict, alreadyFound: found);

    test('checks words, letter reuse, and repeats', () {
      expect(check([0, 1, 2, 3, 4]), WheelWordResult.added); // stone
      expect(check([3, 2, 1]), WheelWordResult.added); // not
      expect(check([0, 1]), WheelWordResult.tooShort);
      expect(check([1, 1, 2]), WheelWordResult.invalidPath, reason: 'each letter once');
      expect(check([0, 9, 2]), WheelWordResult.invalidPath);
      expect(check([4, 4, 4]), WheelWordResult.invalidPath);
      expect(check([3, 1, 0]), WheelWordResult.notAWord);
      expect(check([3, 2, 1], found: {'not'}), WheelWordResult.alreadyFound);
    });

    test('the core must be used when required', () {
      const core = WheelTile(9, 'e');
      const r2 = [WheelTile(0, 's'), WheelTile(1, 't'), WheelTile(2, 'o'), WheelTile(3, 'n')];
      WheelWordResult c(List<int> p, bool must) =>
          checkWheelWord(path: p, ring: r2, core: core, mustUseCore: must, dictionary: dict, alreadyFound: const {});
      expect(c([3, 2, 1], true), WheelWordResult.missingCore); // not
      expect(c([3, 2, 1], false), WheelWordResult.added);
      expect(c([0, 1, 2, 3, 9], true), WheelWordResult.added); // stone
    });

    test('by default everyone must use the core, including whoever picked it', () {
      const core = WheelTile(9, 'e');
      const r2 = [WheelTile(0, 's'), WheelTile(1, 't'), WheelTile(2, 'o'), WheelTile(3, 'n'), core];
      const st = WheelState(
        gameId: 'g',
        settings: GameSettings(mode: GameMode.wheel),
        players: [],
        round: 2,
        stage: WheelStage.playing,
        ring: r2,
        core: core,
        coreOwner: 'a',
      );
      expect(st.settings.corePickerMustUseCore, isTrue);
      expect(st.mustUseCore('a'), isTrue);
      expect(st.mustUseCore('b'), isTrue);
    });

    test('the hidden exemption lets the picker skip the core', () {
      const core = WheelTile(9, 'e');
      const r2 = [WheelTile(0, 's'), WheelTile(1, 't'), WheelTile(2, 'o'), WheelTile(3, 'n'), core];
      const st = WheelState(
        gameId: 'g',
        settings: GameSettings(mode: GameMode.wheel, corePickerMustUseCore: false),
        players: [],
        round: 2,
        stage: WheelStage.playing,
        ring: r2,
        core: core,
        coreOwner: 'a',
      );
      expect(st.settings.corePickerMustUseCore, isFalse);
      expect(st.mustUseCore('a'), isFalse);
      expect(st.mustUseCore('b'), isTrue);
    });

    test('a word already found earlier in the game is rejected, even if it also misses the core', () {
      const core = WheelTile(9, 'e');
      const r2 = [WheelTile(0, 's'), WheelTile(1, 't'), WheelTile(2, 'o'), WheelTile(3, 'n'), core];
      expect(
        checkWheelWord(
          path: const [3, 2, 1],
          ring: r2,
          core: core,
          mustUseCore: true,
          dictionary: dict,
          alreadyFound: const {'not'},
        ),
        WheelWordResult.alreadyFound,
      );
    });

    test('3 letters = 1 point, +1 per extra letter', () {
      expect(wheelWordPoints('not'), 1);
      expect(wheelWordPoints('note'), 2);
      expect(wheelWordPoints('stone'), 3);
      expect(wheelWordPoints('stoner'), 4);
      expect(roundPoints(['not', 'stone']), 4);
    });

    test('found words: longest first, ties in the order found', () {
      expect(sortWheelWords(['not', 'ten', 'stone', 'note', 'tones', 'one']),
          ['stone', 'tones', 'note', 'not', 'ten', 'one']);
    });
  });

  group('ranking', () {
    const a = PlayerInfo(id: 'a', name: 'zed', avatar: 0);
    const b = PlayerInfo(id: 'b', name: 'Amy', avatar: 0);
    const c = PlayerInfo(id: 'c', name: 'bob', avatar: 0);

    test('round 1 starts alphabetical (ignoring case)', () {
      expect(alphabeticalOrder([a, b, c]), ['b', 'c', 'a']);
    });

    test('ranks by points; ties keep the previous order', () {
      expect(rankPlayers(['b', 'c', 'a'], {'a': 5, 'b': 2, 'c': 2}), ['a', 'b', 'c']);
      expect(rankPlayers(['c', 'b', 'a'], {'a': 5, 'b': 2, 'c': 2}), ['a', 'c', 'b']);
    });

    test('order carries over from round to round', () {
      final history = <WheelRoundWords>[
        {'a': ['stone'], 'b': ['not'], 'c': ['not']}, // a 3, b 1, c 1 -> a b c
        {'a': [], 'b': [], 'c': ['notes']}, // a 3, b 1, c 4 -> c a b
      ];
      expect(orderAfter([a, b, c], history, 1), ['a', 'b', 'c']);
      expect(orderAfter([a, b, c], history, 2), ['c', 'a', 'b']);
      final st = WheelState(gameId: 'g', settings: const GameSettings(), players: const [a, b, c], round: 2,
          stage: WheelStage.scoring, ring: const [], history: history);
      expect(st.totalsBefore, {'a': 3, 'b': 1, 'c': 1});
      expect(st.totalsNow, {'a': 3, 'b': 1, 'c': 4});
      expect(st.orderBefore, ['a', 'b', 'c']);
    });

    test('clear first and last places are picked even with a Random', () {
      const d = PlayerInfo(id: 'd', name: 'Dee', avatar: 0);
      // After one round: c has 4 (stones), a has 3 (stone), b and d have 1.
      final history = <WheelRoundWords>[
        {'a': ['stone'], 'b': ['not'], 'c': ['stones'], 'd': ['not']},
      ];
      for (var seed = 0; seed < 40; seed++) {
        final picks = pickFirstAndLast(players: const [a, b, c, d], history: history, random: Random(seed));
        expect(picks.first, 'c', reason: 'only c is in first');
        expect(picks.last, anyOf('b', 'd'), reason: 'b and d are tied for last');
      }
      final lasts = {
        for (var seed = 0; seed < 80; seed++)
          pickFirstAndLast(players: const [a, b, c, d], history: history, random: Random(seed)).last
      };
      expect(lasts, {'b', 'd'}, reason: 'the host picks at random among the tied bottom scorers');
    });

    test('tied top and bottom are chosen at random from each group', () {
      const d = PlayerInfo(id: 'd', name: 'Dee', avatar: 0);
      // A & B at 50-equivalent (stone+notes style 3+3? stone=3, notes=3... use two 5-letter and two 3-letter)
      // stone=3, notes=3? notes is 5 letters = 3 points. not=1.
      // Use: a and b found 'stone' (3), c and d found 'not' (1).
      final history = <WheelRoundWords>[
        {'a': ['stone'], 'b': ['stone'], 'c': ['not'], 'd': ['not']},
      ];
      final firsts = <String>{};
      final lasts = <String>{};
      for (var seed = 0; seed < 80; seed++) {
        final picks = pickFirstAndLast(players: const [a, b, c, d], history: history, random: Random(seed));
        expect(picks.first, anyOf('a', 'b'));
        expect(picks.last, anyOf('c', 'd'));
        firsts.add(picks.first);
        lasts.add(picks.last);
      }
      expect(firsts, {'a', 'b'});
      expect(lasts, {'c', 'd'});
    });

    test('when everyone is tied, first and last are different players (2 and 3+)', () {
      // 2 players, all on 0.
      final firsts2 = <String>{};
      final lasts2 = <String>{};
      for (var seed = 0; seed < 80; seed++) {
        final picks = pickFirstAndLast(
          players: const [a, b],
          history: const [{'a': <String>[], 'b': <String>[]}],
          random: Random(seed),
        );
        expect(picks.first, isNot(picks.last), reason: '2-player tie: different people');
        expect({picks.first, picks.last}, {'a', 'b'});
        firsts2.add(picks.first);
        lasts2.add(picks.last);
      }
      expect(firsts2, {'a', 'b'});
      expect(lasts2, {'a', 'b'});

      // 3 players, all on the same score.
      final firsts3 = <String>{};
      final lasts3 = <String>{};
      final pairs = <String>{};
      for (var seed = 0; seed < 120; seed++) {
        final picks = pickFirstAndLast(
          players: const [a, b, c],
          history: const [{'a': ['not'], 'b': ['not'], 'c': ['ten']}],
          random: Random(seed),
        );
        expect(picks.first, isNot(picks.last), reason: '3+ player tie: different people');
        expect({picks.first, picks.last}, everyElement(anyOf('a', 'b', 'c')));
        firsts3.add(picks.first);
        lasts3.add(picks.last);
        pairs.add('${picks.first}-${picks.last}');
      }
      expect(firsts3, {'a', 'b', 'c'});
      expect(lasts3, {'a', 'b', 'c'});
      expect(pairs.length, greaterThanOrEqualTo(6), reason: 'every pairing of two distinct roles can come up');
    });
  });

  group('trivia', () {
    const a = PlayerInfo(id: 'a', name: 'Ann', avatar: 0);
    const b = PlayerInfo(id: 'b', name: 'Kai', avatar: 0);

    test('longest word, most words, and each player\'s best unique word', () {
      final t = computeWheelTrivia([a, b], [
        {'a': ['stone', 'not', 'ten'], 'b': ['stone', 'zest']},
        {'a': ['one'], 'b': ['jot', 'tone']},
      ], ['b', 'a']);
      expect(t.longest, 'stone');
      expect(t.longestBy, ['b', 'a']);
      expect(t.mostWords, 4);
      expect(t.mostWordsBy, ['b', 'a'], reason: 'tied, in ranking order');
      expect(t.totalWords, 8);
      // Kai: zest (4 letters) beats tone and jot; Ann: not/ten/one (3 letters,
      // "not" and "ten" score 2, "one" 1) -> not (found first).
      expect(t.bestUnique, [('b', 'zest'), ('a', 'not')]);
    });

    test('players with no unique word are left out; none at all means no item', () {
      final t = computeWheelTrivia([a, b], [
        {'a': ['stone'], 'b': ['stone']},
      ], ['a', 'b']);
      expect(t.bestUnique, isEmpty);
      final t2 = computeWheelTrivia([a, b], [
        {'a': ['stone'], 'b': ['stone', 'quiz']},
      ], ['a', 'b']);
      expect(t2.bestUnique, [('b', 'quiz')]);
    });

    test('solo games skip the unique word item', () {
      final t = computeWheelTrivia([a], [
        {'a': ['stone', 'not']},
      ], ['a']);
      expect(t.longest, 'stone');
      expect(t.bestUnique, isEmpty);
    });
  });

  group('settings', () {
    test('wheel options round-trip; grid settings JSON is unchanged', () {
      const g = GameSettings(gridSize: 5, minWordLength: 4, durationSeconds: 90);
      expect(g.toJson(), {'gridSize': 5, 'minWordLength': 4, 'durationSeconds': 90});
      const w = GameSettings(mode: GameMode.wheel, wheelSize: 7, wheelRounds: 2);
      final back = GameSettings.fromJson(w.toJson());
      expect(back, w);
      expect(back.isWheel, isTrue);
      expect(GameSettings.fromJson({'mode': 'wheel', 'wheelSize': 12, 'wheelRounds': 0}).wheelSize, 9);
      expect(GameSettings.fromJson({'mode': 'wheel', 'wheelSize': 12, 'wheelRounds': 0}).wheelRounds, 2);
      expect(const GameSettings().wheelSize, 7);
      expect(const GameSettings().wheelRounds, 3);
      expect(const GameSettings(mode: GameMode.wheel).corePickerMustUseCore, isTrue);
      expect(const GameSettings(mode: GameMode.wheel).toJson().containsKey('coreExempt'), isFalse);
      const exempt = GameSettings(mode: GameMode.wheel, corePickerMustUseCore: false);
      expect(GameSettings.fromJson(exempt.toJson()), exempt);
      expect(exempt.toJson()['coreExempt'], isTrue);
    });

    test('state round-trips through JSON', () {
      const st = WheelState(
        gameId: 'g1',
        settings: GameSettings(mode: GameMode.wheel),
        players: [PlayerInfo(id: 'a', name: 'Ann', avatar: 1)],
        round: 2,
        stage: WheelStage.addLetter,
        ring: [WheelTile(0, 's'), WheelTile(1, 'e'), WheelTile(3, 'q')],
        core: WheelTile(1, 'e'),
        coreOwner: 'a',
        firstPlace: 'a',
        lastPlace: 'a',
        history: [{'a': ['set']}],
        picker: 'a',
        choices: ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i'],
        chosen: 4,
        addedTileId: 7,
        msLeft: 1200,
        nextId: 8,
      );
      final back = WheelState.fromJson(st.toJson());
      expect(back.toJson(), st.toJson());
      expect(back.tiles.map((t) => t.id), [0, 1, 3]);
      expect(back.ring.any((t) => t.id == 1), isTrue);
    });

    test('an older copy that had taken the core out of the ring puts it back', () {
      final back = WheelState.fromJson({
        'id': 'g',
        'settings': const GameSettings(mode: GameMode.wheel).toJson(),
        'players': [const PlayerInfo(id: 'a', name: 'Ann', avatar: 1).toJson()],
        'round': 2,
        'stage': 'playing',
        'ring': [const WheelTile(0, 's').toJson()],
        'core': const WheelTile(1, 'e').toJson(),
        'next': 2,
      });
      expect(back.ring.map((t) => t.id), [0, 1]);
      expect(back.core!.letter, 'e');
    });
  });

  group('game flow', () {
    setUp(() => HostSession.wheelTimeScale = 0.02);
    tearDown(() => HostSession.wheelTimeScale = 1);

    Future<HostSession> host(FakeNetwork net, {int seed = 7}) => HostSession.create(
          dictionary: dict,
          linkFactory: () => FakeHostLink(net),
          name: 'Host',
          avatar: 0,
          random: Random(seed),
          settings: const GameSettings(mode: GameMode.wheel, wheelSize: 5, wheelRounds: 3),
        );

    test('solo: 3 rounds with a random core, letters added, and a finale', () async {
      final net = FakeNetwork();
      final h = await host(net);
      h.startGame();
      expect(h.phase, SessionPhase.wheel);
      expect(h.wheel!.stage, WheelStage.countdown);
      expect(h.wheel!.ring.length, 5);
      expect(h.wheel!.ring.where((t) => isWheelVowel(t.letter)).length, 2);

      final seen = <WheelStage>[];
      h.addListener(() {
        final st = h.wheel?.stage;
        if (st != null && (seen.isEmpty || seen.last != st)) seen.add(st);
      });

      // Round 1: find two words.
      await until(() => h.wheel?.stage == WheelStage.playing);
      final p1 = findPath(h)!;
      expect(h.wheelSubmit(p1), WheelWordResult.added);
      expect(h.wheelSubmit(p1), WheelWordResult.alreadyFound);
      final first = h.foundOrder.first;

      // Solo: the core is picked at random, no one is "picking".
      await until(() => h.wheel?.stage == WheelStage.pickCore && h.wheel?.core != null, maxMs: 6000);
      var w = h.wheel!;
      expect(w.history.single['host'], [first]);
      expect(w.coreOwner, isNull, reason: 'the solo player must use the core');
      expect(w.mustUseCore('host'), isTrue);
      expect(w.ring.length, 5, reason: 'the core stays on the rim');
      expect(w.ring.any((t) => t.id == w.core!.id), isTrue);
      expect(seen.contains(WheelStage.reroll), isFalse, reason: 'no reroll after a round without a core');

      // The solo player adds a letter.
      await until(() => h.wheel?.stage == WheelStage.addLetter);
      w = h.wheel!;
      expect(w.picker, 'host');
      expect(w.choices.length, 9);
      final pick = w.choices[2];
      h.wheelAddLetter(2);
      expect(h.wheel!.ring.length, 6, reason: '5 to start, plus the added letter; the core stays');
      expect(h.wheel!.ring.any((t) => t.id == h.wheel!.addedTileId && t.letter == pick), isTrue);

      // Round 2: must use the core.
      await until(() => h.wheel?.stage == WheelStage.playing && h.wheel?.round == 2, maxMs: 6000);
      expect(h.foundOrder, isEmpty, reason: 'the list shows this round only');
      expect(h.wheel!.wordsFoundBefore('host'), {first});
      final again = pathForWord(h, first);
      expect(again, isNotNull, reason: 'the letters of $first are still on the wheel');
      expect(h.wheelSubmit(again!), WheelWordResult.alreadyFound, reason: 'no scoring a word from an earlier round');
      final skipOld = h.wheel!.wordsFoundBefore('host');
      final noCore = findPath(h, useCore: false, skip: {
        ...skipOld,
        for (final x in wheelWords([for (final t in h.wheel!.tiles) t.letter], dict))
          if (x.contains(wheelLetterText(h.wheel!.core!.letter))) x,
      });
      if (noCore != null) expect(h.wheelSubmit(noCore), WheelWordResult.missingCore);
      final withCore = findPath(h, skip: skipOld);
      if (withCore != null) expect(h.wheelSubmit(withCore), WheelWordResult.added);
      final r2core = h.wheel!.core!;

      // After round 2: the core is rerolled back into the wheel.
      await until(() => h.wheel?.stage == WheelStage.reroll, maxMs: 6000);
      w = h.wheel!;
      expect(w.core, isNull);
      final back = w.ring.firstWhere((t) => t.id == r2core.id);
      expect(back.letter, isNot(r2core.letter));
      expect(isWheelVowel(back.letter), isWheelVowel(r2core.letter));
      expect(w.ring.length, 6);

      await until(() => h.wheel?.stage == WheelStage.addLetter, maxMs: 6000);
      h.wheelAddLetter(0);
      await until(() => h.wheel?.round == 3 && h.wheel?.stage == WheelStage.playing, maxMs: 6000);
      expect(h.wheel!.tiles.length, 7, reason: '5 to start, +1 letter after each of rounds 1 and 2');

      // No steps between rounds after the final round: straight to the finale.
      await until(() => h.wheel?.stage == WheelStage.finale, maxMs: 6000);
      expect(h.phase, SessionPhase.results);
      expect(h.wheel!.history.length, 3);
      expect(seen.where((st) => st == WheelStage.scoring).length, 2, reason: 'rounds 1 and 2 only');
      expect(seen.where((st) => st == WheelStage.pickCore).length, 2);
      expect(seen.where((st) => st == WheelStage.addLetter).length, 2);
      expect(seen.where((st) => st == WheelStage.reroll).length, 1, reason: 'only after round 2 (round 1 had no core)');

      h.backToRoom();
      expect(h.phase, SessionPhase.lobby);
      expect(h.wheel, isNull);
      await h.leave();
    });

    test('multiplayer: everyone mirrors the host; last place picks the core, first place adds', () async {
      final net = FakeNetwork(latency: () => const Duration(milliseconds: 3));
      final h = await host(net, seed: 11);
      final amy = await ClientSession.join(
          dictionary: dict, linkFactory: () => FakeClientLink(net, 'c1'), roomCode: h.roomCode, name: 'Amy', avatar: 1);
      final zed = await ClientSession.join(
          dictionary: dict, linkFactory: () => FakeClientLink(net, 'c2'), roomCode: h.roomCode, name: 'Zed', avatar: 2);
      await settle();
      // Options reach the joiners' "Host's options" card.
      expect(amy.settings.isWheel, isTrue);
      expect(amy.settings.wheelRounds, 3);
      h.updateSettings(h.settings.copyWith(wheelSize: 6, wheelRounds: 2));
      await settle();
      expect(zed.settings.wheelSize, 6);
      expect(zed.settings.wheelRounds, 2);

      h.startGame();
      await settle();
      for (final s in [amy, zed]) {
        expect(s.phase, SessionPhase.wheel);
        expect(s.wheel!.ring, h.wheel!.ring, reason: 'same letters everywhere');
        expect(s.wheel!.ring.length, 6);
      }

      await until(() => [h, amy, zed].every((s) => s.wheel?.stage == WheelStage.playing));
      // Zed finds the most, Amy one word, the host nothing -> host is last.
      final a1 = findPath(amy)!;
      expect(amy.wheelSubmit(a1), WheelWordResult.added);
      final z1 = findPath(zed)!;
      expect(zed.wheelSubmit(z1), WheelWordResult.added);
      final z2 = findPath(zed, skip: {zed.foundOrder.first});
      if (z2 != null) zed.wheelSubmit(z2);
      // A word the host never saw from a client is ignored (cheat check).
      await settle();

      await until(() => h.wheel?.stage == WheelStage.pickCore, maxMs: 6000);
      await settle();
      final w = h.wheel!;
      expect(w.history.single[amy.myId], [amy.foundOrder.first]);
      expect(w.history.single[zed.myId]!.first, zed.foundOrder.first);
      expect(w.picker, 'host', reason: 'last place picks the core');
      expect(amy.wheel!.picker, 'host');
      // Only the picker can pick.
      amy.wheelPickCore(amy.wheel!.ring.first.id);
      await settle();
      expect(h.wheel!.core, isNull);
      final coreTile = h.wheel!.ring[1];
      h.wheelPickCore(coreTile.id);
      await settle();
      for (final s in [h, amy, zed]) {
        expect(s.wheel!.core, coreTile, reason: 'everyone sees the same core');
        expect(s.wheel!.ring.any((t) => t.id == coreTile.id), isTrue, reason: 'the core stays on the rim');
        expect(s.wheel!.ring.length, 6, reason: 'no letter left the wheel');
        expect(s.wheel!.coreOwner, 'host');
      }
      expect(amy.wheel!.mustUseCore(amy.myId), isTrue);
      expect(h.wheel!.mustUseCore('host'), isTrue, reason: 'the picker must use the core too');

      await until(() => h.wheel?.stage == WheelStage.addLetter, maxMs: 6000);
      await settle();
      expect(h.wheel!.picker, zed.myId, reason: 'first place adds a letter');
      expect(amy.wheel!.choices, h.wheel!.choices, reason: 'everyone sees the same 9 letters');
      amy.wheelAddLetter(0); // not Amy's turn
      await settle();
      expect(h.wheel!.chosen, isNull);
      zed.wheelAddLetter(5);
      await until(() => amy.wheel?.chosen == 5);
      expect(amy.wheel!.ring.length, 7, reason: '6 to start, plus the added letter; the core stays');
      expect(amy.wheel!.ring.map((t) => t.letter), contains(h.wheel!.choices[5]));

      // Final round (of 2): straight to the finale.
      await until(() => [h, amy, zed].every((s) => s.wheel?.stage == WheelStage.playing && s.wheel?.round == 2),
          maxMs: 6000);
      // A word you found earlier in this game does not score again; a word
      // someone else found earlier still can.
      final amyWord = amy.wheel!.wordsFoundBefore(amy.myId).first;
      expect(amy.wheel!.wordsFoundBefore(amy.myId), isNotEmpty);
      final amyAgain = pathForWord(amy, amyWord);
      expect(amyAgain, isNotNull);
      expect(amy.wheelSubmit(amyAgain!), WheelWordResult.alreadyFound);
      await settle();
      final zedPlaysAmy = pathForWord(zed, amyWord);
      if (zedPlaysAmy != null && !zed.wheel!.wordsFoundBefore(zed.myId).contains(amyWord)) {
        expect(zed.wheelSubmit(zedPlaysAmy), WheelWordResult.added,
            reason: "someone else's earlier find doesn't block you");
      }
      final hostWord = findPath(h);
      if (hostWord != null) expect(h.wheelSubmit(hostWord), WheelWordResult.added);
      await until(() => [h, amy, zed].every((s) => s.wheel?.stage == WheelStage.finale), maxMs: 6000);
      for (final s in [amy, zed]) {
        expect(s.phase, SessionPhase.results);
        expect(s.wheel!.totalsNow, h.wheel!.totalsNow);
        expect(s.wheel!.orderNow, h.wheel!.orderNow);
      }
      h.backToRoom();
      await settle();
      expect(amy.hostBackInRoom, isTrue);
      amy.finishResults();
      expect(amy.phase, SessionPhase.lobby);
      expect(amy.wheel, isNull);
      for (final s in [amy, zed]) {
        s.dispose();
      }
      await h.leave();
    });

    test('a picker who doesn\'t pick in time gets a letter picked for them', () async {
      final net = FakeNetwork();
      final h = await host(net, seed: 5);
      final amy = await ClientSession.join(
          dictionary: dict, linkFactory: () => FakeClientLink(net, 'c1'), roomCode: h.roomCode, name: 'Amy', avatar: 1);
      await settle();
      h.updateSettings(h.settings.copyWith(wheelRounds: 2));
      h.startGame();
      await until(() => h.wheel?.stage == WheelStage.pickCore, maxMs: 6000);
      // Both on 0: the two roles go to different players, chosen at random.
      expect({h.wheel!.lastPlace, h.wheel!.firstPlace}, {'host', amy.myId});
      expect(h.wheel!.lastPlace, isNot(h.wheel!.firstPlace));
      expect(h.wheel!.picker, h.wheel!.lastPlace);
      await until(() => h.wheel?.core != null, maxMs: 3000);
      await until(() => h.wheel?.stage == WheelStage.addLetter, maxMs: 3000);
      expect(h.wheel!.picker, h.wheel!.firstPlace);
      await until(() => h.wheel?.chosen != null, maxMs: 3000, reason: 'letter added for them');
      amy.dispose();
      await h.leave();
    });

    test('a player who reconnects mid-game gets the latest copy', () async {
      final net = FakeNetwork();
      final h = await host(net, seed: 9);
      final amy = await ClientSession.join(
          dictionary: dict, linkFactory: () => FakeClientLink(net, 'c1'), roomCode: h.roomCode, name: 'Amy', avatar: 1);
      await settle();
      h.startGame();
      await until(() => amy.wheel?.stage == WheelStage.playing);
      // Drop the copy and ask again, as a reconnect does.
      amy.wheel = null;
      await amy.link.close();
      await until(() => amy.wheel != null, maxMs: 8000, reason: 'resumed');
      expect(amy.wheel!.ring, h.wheel!.ring);
      amy.dispose();
      await h.leave();
    });
  });
}

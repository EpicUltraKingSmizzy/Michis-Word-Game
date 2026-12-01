/// Rules for the Wheel game: making the starting wheel, the letters that can
/// be added or rerolled, checking a swiped word, scoring, ranking and the
/// end-of-game trivia. Everything here is pure so the host and the tests can
/// share it.
library;

import 'dart:math';

import 'dictionary.dart';
import 'longest_word.dart';
import 'models.dart';

/// Seconds in one Wheel round.
const wheelRoundSeconds = 30;

const wheelVowels = ['a', 'e', 'i', 'o', 'u'];

/// Rough English letter frequencies (per 1000 letters), so common letters
/// turn up far more often than rare ones. Y counts as a consonant.
const Map<String, double> wheelLetterWeights = {
  'e': 127, 'a': 82, 'o': 75, 'i': 70, 'u': 28, //
  't': 91, 'n': 67, 's': 63, 'r': 60, 'h': 61, 'd': 43, 'l': 40, 'c': 28,
  'm': 24, 'w': 24, 'f': 22, 'g': 20, 'y': 20, 'p': 19, 'b': 15, 'v': 10,
  'k': 8, 'j': 2, 'x': 2, 'q': 1.5, 'z': 1,
};

final List<String> wheelConsonants =
    wheelLetterWeights.keys.where((l) => !wheelVowels.contains(l)).toList();

bool isWheelVowel(String letter) => wheelVowels.contains(letter.toLowerCase());

/// The hidden consonant / vowel split of a starting wheel: 4 = 2C 2V,
/// 5 = 3C 2V, 6 = 3C 3V, 7 = 4C 3V, 8 = 5C 3V, 9 = 5C 4V.
({int consonants, int vowels}) wheelSplit(int size) => switch (size) {
      <= 4 => (consonants: 2, vowels: 2),
      5 => (consonants: 3, vowels: 2),
      6 => (consonants: 3, vowels: 3),
      7 => (consonants: 4, vowels: 3),
      8 => (consonants: 5, vowels: 3),
      _ => (consonants: 5, vowels: 4),
    };

/// 2-point and 3-point letters. A starting wheel may not have more than one
/// of each of these.
const startingWheelNoRepeat = ['w', 'p', 'g', 'j', 'v', 'z', 'x', 'q', 'k'];

/// Tie-breaker points for one wheel tile. A Qu tile counts as Q (3) + U (1) = 4,
/// the same way a QU tile is scored in "Longest word only".
int wheelTileScore(String letter) => letterScore(wheelLetterText(letter));

/// Sum of [wheelTileScore] over the letters on a starting wheel.
int startingWheelScore(Iterable<String> letters) =>
    letters.fold(0, (s, l) => s + wheelTileScore(l));

/// A starting wheel of [size] letters may not score more than this.
int maxStartingWheelScore(int size) => size + 2;

/// Whether [letters] are legal for a starting wheel of that size: no letter
/// is repeated, the 2- and 3-point letters appear at most once (already
/// implied by no repeats), and the total letter score is at most n + 2.
bool isLegalStartingWheel(List<String> letters) {
  if (letters.toSet().length != letters.length) return false;
  for (final l in startingWheelNoRepeat) {
    if (letters.where((x) => x == l).length > 1) return false;
  }
  return startingWheelScore(letters) <= maxStartingWheelScore(letters.length);
}

/// How a letter reads in a word: Q is always "qu", as on the grid's Qu tile.
String wheelLetterText(String letter) => letter == 'q' ? 'qu' : letter;

/// How a letter is shown on its tile.
String wheelLetterLabel(String letter) => letter == 'q' ? 'Qu' : letter.toUpperCase();

/// 3 letters = 1 point, +1 for every extra letter.
int wheelWordPoints(String word) => word.length < 3 ? 0 : word.length - 2;

/// Picks one letter from [pool] weighted by [wheelLetterWeights].
String weightedLetter(Random r, Iterable<String> pool) {
  final list = pool.toList();
  final total = list.fold<double>(0, (s, l) => s + (wheelLetterWeights[l] ?? 1));
  var x = r.nextDouble() * total;
  for (final l in list) {
    x -= wheelLetterWeights[l] ?? 1;
    if (x <= 0) return l;
  }
  return list.last;
}

/// [n] different letters from [pool], weighted.
List<String> weightedDistinct(Random r, Iterable<String> pool, int n) {
  final left = pool.toList();
  final out = <String>[];
  while (out.length < n && left.isNotEmpty) {
    final l = weightedLetter(r, left);
    out.add(l);
    left.remove(l);
  }
  return out;
}

/// Every dictionary word (3+ letters) that can be spelled from [letters],
/// using each letter at most once. Walks the dictionary trie, so it's fast
/// enough to run many times while picking a wheel.
Set<String> wheelWords(List<String> letters, Dictionary dictionary) {
  final counts = <String, int>{};
  for (final l in letters) {
    counts[l] = (counts[l] ?? 0) + 1;
  }
  final out = <String>{};
  void walk(int node, String prefix) {
    if (prefix.length >= 3 && dictionary.isWord(node)) out.add(prefix);
    for (final l in counts.keys.toList()) {
      if (counts[l] == 0) continue;
      final t = wheelLetterText(l);
      final next = dictionary.walk(node, t);
      if (next == -1) continue;
      counts[l] = counts[l]! - 1;
      walk(next, prefix + t);
      counts[l] = counts[l]! + 1;
    }
  }

  walk(Dictionary.root, '');
  return out;
}

/// Fewest words a starting wheel of each size must allow.
int minWheelWords(int size) => switch (size) { <= 4 => 4, 5 => 8, 6 => 14, 7 => 20, 8 => 28, _ => 36 };

/// A playable starting wheel of [size] letters: the hidden consonant/vowel
/// split, no repeated letters, no more than one of each 2- or 3-point letter,
/// a letter-score total of at most [maxStartingWheelScore], common letters
/// more likely, and at least [minWheelWords] words (including one that uses
/// at least 4 letters when the wheel has 5+). Tries random wheels and keeps
/// the first that passes, or the best legal one seen.
List<String> generateWheel({required int size, required Dictionary dictionary, Random? random}) {
  final r = random ?? Random();
  final split = wheelSplit(size);
  List<String>? best;
  var bestCount = -1;
  for (var attempt = 0; attempt < 400; attempt++) {
    final letters = [
      ...weightedDistinct(r, wheelConsonants, split.consonants),
      ...weightedDistinct(r, wheelVowels, split.vowels),
    ]..shuffle(r);
    if (!isLegalStartingWheel(letters)) continue;
    final words = wheelWords(letters, dictionary);
    final longEnough = size < 5 || words.any((w) => w.length >= 4);
    final count = longEnough ? words.length : words.length ~/ 2;
    if (count >= minWheelWords(size)) return letters;
    if (count > bestCount) {
      best = letters;
      bestCount = count;
    }
  }
  return best ?? _cheapStartingWheel(split, r);
}

/// A legal fallback built from the cheapest common letters, used only if
/// every random attempt went over the letter-score cap.
List<String> _cheapStartingWheel(({int consonants, int vowels}) split, Random r) {
  final cheapC = [...wheelConsonants]..sort((a, b) {
      final byScore = wheelTileScore(a).compareTo(wheelTileScore(b));
      if (byScore != 0) return byScore;
      return (wheelLetterWeights[b] ?? 0).compareTo(wheelLetterWeights[a] ?? 0);
    });
  final cheapV = [...wheelVowels]..sort((a, b) {
      final byScore = wheelTileScore(a).compareTo(wheelTileScore(b));
      if (byScore != 0) return byScore;
      return (wheelLetterWeights[b] ?? 0).compareTo(wheelLetterWeights[a] ?? 0);
    });
  return [...cheapC.take(split.consonants), ...cheapV.take(split.vowels)]..shuffle(r);
}

/// The core's new letter after a reroll: a vowel becomes a different vowel
/// and a consonant a different consonant. It may match other wheel letters,
/// but never the letter it just was.
String rerollLetter(String old, Random r) {
  final pool = (isWheelVowel(old) ? wheelVowels : wheelConsonants).where((l) => l != old);
  return weightedLetter(r, pool);
}

/// The 9 letters offered by "Add a letter": 3 vowels and 6 consonants, no
/// repeats among them (they may repeat wheel letters), mixed up.
List<String> letterChoices(Random r) =>
    [...weightedDistinct(r, wheelVowels, 3), ...weightedDistinct(r, wheelConsonants, 6)]..shuffle(r);

/// One letter on the wheel. Ids never change, so a tile can move (into the
/// centre, back out) and the screen can animate it.
class WheelTile {
  const WheelTile(this.id, this.letter);
  factory WheelTile.fromJson(Map<String, dynamic> j) => WheelTile((j['i'] as num).toInt(), j['l'] as String);
  final int id;
  final String letter;
  Map<String, dynamic> toJson() => {'i': id, 'l': letter};
  @override
  bool operator ==(Object other) => other is WheelTile && other.id == id && other.letter == letter;
  @override
  int get hashCode => Object.hash(id, letter);
  @override
  String toString() => '$id:$letter';
}

enum WheelWordResult { added, tooShort, notAWord, alreadyFound, missingCore, invalidPath }

/// Shown while the last-place player is picking the core.
String wheelPickCoreInstructions({required bool pickerMustUse}) => pickerMustUse
    ? 'Pick a letter to be the core. Everyone must use the core when forming words.'
    : 'Pick a letter to be the core. Everyone except you must use the core when forming words.';

/// Michi's line after the core is picked, for anyone who must use it.
String wheelCoreRuleMessage(String letter) => 'Words must contain the letter "$letter"!';

/// Michi's line for a picker who is exempt from using the core.
String wheelCoreExemptMessage(String letter) =>
    'You picked "$letter". Everyone else has to use it, but you don\'t!';

/// Checks a swiped word. [path] is tile ids in order. Each tile can be used
/// once. When there is a [core] and [mustUseCore], the word has to go
/// through it.
WheelWordResult checkWheelWord({
  required List<int> path,
  required List<WheelTile> ring,
  required WheelTile? core,
  required bool mustUseCore,
  required Dictionary dictionary,
  required Set<String> alreadyFound,
}) {
  final byId = {for (final t in [...ring, ?core]) t.id: t};
  if (path.toSet().length != path.length || path.any((id) => !byId.containsKey(id))) {
    return WheelWordResult.invalidPath;
  }
  final word = wheelWordFor(path, byId);
  if (word.length < 3) return WheelWordResult.tooShort;
  if (!dictionary.contains(word)) return WheelWordResult.notAWord;
  if (alreadyFound.contains(word)) return WheelWordResult.alreadyFound;
  if (core != null && mustUseCore && !path.contains(core.id)) return WheelWordResult.missingCore;
  return WheelWordResult.added;
}

String wheelWordFor(List<int> path, Map<int, WheelTile> byId) =>
    path.map((id) => wheelLetterText(byId[id]!.letter)).join();

/// A player's words for display: longest first; equal lengths stay in the
/// order they were found.
List<String> sortWheelWords(List<String> foundInOrder) {
  final indexed = [for (var i = 0; i < foundInOrder.length; i++) (i, foundInOrder[i])];
  indexed.sort((a, b) {
    final byLen = b.$2.length.compareTo(a.$2.length);
    return byLen != 0 ? byLen : a.$1.compareTo(b.$1);
  });
  return [for (final e in indexed) e.$2];
}

/// Nameplate order before round 1: alphabetical by name (then id).
List<String> alphabeticalOrder(List<PlayerInfo> players) {
  final list = [...players]..sort((a, b) {
      final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return byName != 0 ? byName : a.id.compareTo(b.id);
    });
  return [for (final p in list) p.id];
}

/// Ranks players by [totals], most first. Players on the same total keep
/// their place in [previousOrder], so the order is stable and every device
/// works out the same ranking.
List<String> rankPlayers(List<String> previousOrder, Map<String, int> totals) {
  final indexed = [for (var i = 0; i < previousOrder.length; i++) (i, previousOrder[i])];
  indexed.sort((a, b) {
    final byScore = (totals[b.$2] ?? 0).compareTo(totals[a.$2] ?? 0);
    return byScore != 0 ? byScore : a.$1.compareTo(b.$1);
  });
  return [for (final e in indexed) e.$2];
}

/// One player's words in one round, in the order they were found.
typedef WheelRoundWords = Map<String, List<String>>;

int roundPoints(List<String> words) => words.fold(0, (s, w) => s + wheelWordPoints(w));

/// Totals after the first [rounds] rounds of [history].
Map<String, int> totalsAfter(List<PlayerInfo> players, List<WheelRoundWords> history, int rounds) => {
      for (final p in players)
        p.id: [
          for (var i = 0; i < rounds && i < history.length; i++) roundPoints(history[i][p.id] ?? const []),
        ].fold(0, (a, b) => a + b),
    };

/// Who adds a letter ([first]) and who picks the core ([last]) after a round.
///
/// Among players tied for the highest score, one is chosen at random; among
/// those tied for the lowest, one is chosen at random. When everyone is on
/// the same score and there are at least two players, the two roles go to
/// different people: the core picker is chosen first, then the letter
/// picker from whoever is left.
({String first, String last}) pickFirstAndLast({
  required List<PlayerInfo> players,
  required List<WheelRoundWords> history,
  required Random random,
}) {
  final order = orderAfter(players, history, history.length);
  final totals = totalsAfter(players, history, history.length);
  final scores = [for (final id in order) totals[id] ?? 0];
  final top = scores.fold(0, max);
  final bottom = scores.fold(top, min);
  final firstTied = [for (final id in order) if ((totals[id] ?? 0) == top) id];
  final lastTied = [for (final id in order) if ((totals[id] ?? 0) == bottom) id];
  final last = lastTied[random.nextInt(lastTied.length)];
  if (top == bottom && firstTied.length >= 2) {
    final firstPool = firstTied.where((id) => id != last).toList();
    return (first: firstPool[random.nextInt(firstPool.length)], last: last);
  }
  return (first: firstTied[random.nextInt(firstTied.length)], last: last);
}

/// Nameplate order after the first [rounds] rounds: alphabetical to start,
/// then each round re-ranks the previous order.
List<String> orderAfter(List<PlayerInfo> players, List<WheelRoundWords> history, int rounds) {
  var order = alphabeticalOrder(players);
  for (var i = 1; i <= rounds && i <= history.length; i++) {
    order = rankPlayers(order, totalsAfter(players, history, i));
  }
  return order;
}

/// End-of-game trivia.
class WheelTrivia {
  const WheelTrivia({this.longest, this.longestBy = const [], this.mostWords = 0, this.mostWordsBy = const [],
      this.totalWords = 0, this.bestUnique = const []});

  /// The best long word anyone found (longest, then letter score) and who.
  final String? longest;
  final List<String> longestBy;

  /// Most words found over the whole game, and by whom.
  final int mostWords;
  final List<String> mostWordsBy;
  final int totalWords;

  /// Each player's best word that nobody else found, best first. Players
  /// without one are left out; empty when nobody had one.
  final List<(String playerId, String word)> bestUnique;
}

/// Works out the trivia from every round's words. [order] breaks ties
/// (the final ranking), so the first-placed player is named first.
WheelTrivia computeWheelTrivia(List<PlayerInfo> players, List<WheelRoundWords> history, List<String> order) {
  final wordsOf = <String, Set<String>>{for (final p in players) p.id: {}};
  var total = 0;
  for (final round in history) {
    for (final e in round.entries) {
      wordsOf.putIfAbsent(e.key, () => {}).addAll(e.value);
      total += e.value.length;
    }
  }
  int rank(String id) {
    final i = order.indexOf(id);
    return i < 0 ? order.length : i;
  }

  final ids = wordsOf.keys.toList()..sort((a, b) => rank(a).compareTo(rank(b)));
  String? longest;
  for (final id in ids) {
    for (final w in wordsOf[id]!) {
      if (longest == null || compareWordStrength(w, longest) > 0) longest = w;
    }
  }
  final longestBy = longest == null ? <String>[] : [for (final id in ids) if (wordsOf[id]!.contains(longest)) id];

  final counts = {
    for (final id in ids) id: history.fold<int>(0, (s, r) => s + (r[id]?.length ?? 0)),
  };
  final most = counts.values.fold(0, max);
  final mostBy = most == 0 ? <String>[] : [for (final id in ids) if (counts[id] == most) id];

  final finders = <String, int>{};
  for (final id in ids) {
    for (final w in wordsOf[id]!) {
      finders[w] = (finders[w] ?? 0) + 1;
    }
  }
  final unique = <(String, String)>[];
  if (players.length > 1) {
    for (final id in ids) {
      String? best;
      for (final w in wordsOf[id]!) {
        if (finders[w] != 1) continue;
        if (best == null || compareWordStrength(w, best) > 0) best = w;
      }
      if (best != null) unique.add((id, best));
    }
    // Best word first; equal words keep the ranking order.
    final ranked = [for (var i = 0; i < unique.length; i++) (i, unique[i])]
      ..sort((a, b) {
        final c = compareWordStrength(b.$2.$2, a.$2.$2);
        return c != 0 ? c : a.$1.compareTo(b.$1);
      });
    unique
      ..clear()
      ..addAll(ranked.map((e) => e.$2));
  }
  return WheelTrivia(
    longest: longest,
    longestBy: longestBy,
    mostWords: most,
    mostWordsBy: mostBy,
    totalWords: total,
    bestUnique: unique,
  );
}

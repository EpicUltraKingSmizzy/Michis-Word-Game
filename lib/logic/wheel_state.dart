/// The shared state of a Wheel game. The host owns it and sends a full copy
/// to every player each time something changes, so a player who joins late
/// or reconnects only needs the latest copy.
library;

import 'models.dart';
import 'wheel.dart';

/// Where a Wheel game is. Between rounds: scoring, then (when the round had a
/// core) reroll, then pickCore and addLetter, then the next countdown. The
/// last round's scoring is the finale.
enum WheelStage { countdown, playing, timeUp, scoring, reroll, pickCore, addLetter, finale }

/// How long the host holds each step. The screens time their animations to
/// fit inside these.
abstract final class WheelTiming {
  static const countdown = Duration(seconds: 3);
  static const round = Duration(seconds: wheelRoundSeconds);

  /// After the buzzer, for words still on their way to the host.
  static const timeUp = Duration(milliseconds: 1500);

  /// Words smash into the round total (0-1.8 s), nameplates show (1.8 s),
  /// points pop in (2.4 s), nameplates re-rank (3.6 s).
  static const scoring = Duration(milliseconds: 6500);
  static const smash = Duration(milliseconds: 1800);
  static const scorePop = Duration(milliseconds: 2400);
  static const reRank = Duration(milliseconds: 3600);

  /// The core spins to a new letter in place on the rim (0-1.4 s).
  static const reroll = Duration(milliseconds: 2600);
  static const rerollSpin = Duration(milliseconds: 1400);

  /// How long the picker gets before a letter is picked for them.
  static const pickTimeout = Duration(seconds: 20);

  /// After the core is picked: the blue mark appears and the message shows.
  static const afterPick = Duration(milliseconds: 3000);

  /// After a letter is added: it flies into the wheel.
  static const afterAdd = Duration(milliseconds: 1600);
}

class WheelState {
  const WheelState({
    required this.gameId,
    required this.settings,
    required this.players,
    required this.round,
    required this.stage,
    required this.ring,
    this.core,
    this.coreOwner,
    this.history = const [],
    this.picker,
    this.choices = const [],
    this.chosen,
    this.addedTileId,
    this.rerollTileId,
    this.rerollFrom,
    this.firstPlace,
    this.lastPlace,
    this.msLeft,
    this.nextId = 0,
  });

  final String gameId;
  final GameSettings settings;

  /// Everyone in the game (fixed when it starts).
  final List<PlayerInfo> players;

  /// 1-based.
  final int round;
  final WheelStage stage;

  /// Letters around the wheel, clockwise from the top. Includes the core.
  final List<WheelTile> ring;

  /// The core letter, if any. It stays in [ring]; this just marks it.
  final WheelTile? core;

  /// Who picked the core and doesn't have to use it (null in a solo game,
  /// where the solo player has to use it).
  final String? coreOwner;

  /// Each finished round's words per player, in the order found.
  final List<WheelRoundWords> history;

  /// Who is picking the core or the added letter.
  final String? picker;

  /// "Add a letter": the 9 letters on offer, and the one picked.
  final List<String> choices;
  final int? chosen;
  final int? addedTileId;

  /// "Reroll": the tile that was the core and the letter it had.
  final int? rerollTileId;
  final String? rerollFrom;

  /// Milliseconds left in a timed step when this copy was sent.
  final int? msLeft;

  /// Next free tile id (host bookkeeping).
  final int nextId;

  int get rounds => settings.wheelRounds;
  bool get isFinalRound => round >= rounds;
  bool get solo => players.length == 1;

  /// Every letter on the wheel. The core stays in [ring]; this only adds it
  /// if an older copy had already moved it out.
  List<WheelTile> get tiles {
    final core = this.core;
    if (core == null || ring.any((t) => t.id == core.id)) return ring;
    return [...ring, core];
  }

  /// Whether [playerId] has to use the core this round. When
  /// [GameSettings.corePickerMustUseCore] is true (the default), everyone
  /// does, including the player who picked it.
  bool mustUseCore(String playerId) {
    if (core == null) return false;
    if (settings.corePickerMustUseCore) return true;
    return coreOwner != playerId;
  }

  /// Every word [playerId] has found in earlier rounds of this game.
  Set<String> wordsFoundBefore(String playerId) => {
        for (final round in history) ...(round[playerId] ?? const []),
      };

  /// Words found this round (once scored) by [playerId].
  List<String> wordsThisRound(String playerId) =>
      history.length >= round ? history[round - 1][playerId] ?? const [] : const [];

  PlayerInfo? player(String id) => players.where((p) => p.id == id).firstOrNull;

  /// Totals before / after the current round's points.
  Map<String, int> get totalsBefore => totalsAfter(players, history, round - 1);
  Map<String, int> get totalsNow => totalsAfter(players, history, history.length);

  /// Nameplate order before this round's points / after them.
  List<String> get orderBefore => orderAfter(players, history, round - 1);
  List<String> get orderNow => orderAfter(players, history, history.length);

  /// Who adds a letter / picks the core. The host chooses these after each
  /// round (randomly among ties; see [pickFirstAndLast]) and sends them with
  /// the game so every phone agrees.
  final String? firstPlace;
  final String? lastPlace;

  WheelState copyWith({
    int? round,
    WheelStage? stage,
    List<WheelTile>? ring,
    WheelTile? Function()? core,
    String? Function()? coreOwner,
    List<WheelRoundWords>? history,
    String? Function()? picker,
    List<String>? choices,
    int? Function()? chosen,
    int? Function()? addedTileId,
    int? Function()? rerollTileId,
    String? Function()? rerollFrom,
    String? Function()? firstPlace,
    String? Function()? lastPlace,
    int? Function()? msLeft,
    int? nextId,
    List<PlayerInfo>? players,
  }) =>
      WheelState(
        gameId: gameId,
        settings: settings,
        players: players ?? this.players,
        round: round ?? this.round,
        stage: stage ?? this.stage,
        ring: ring ?? this.ring,
        core: core != null ? core() : this.core,
        coreOwner: coreOwner != null ? coreOwner() : this.coreOwner,
        history: history ?? this.history,
        picker: picker != null ? picker() : this.picker,
        choices: choices ?? this.choices,
        chosen: chosen != null ? chosen() : this.chosen,
        addedTileId: addedTileId != null ? addedTileId() : this.addedTileId,
        rerollTileId: rerollTileId != null ? rerollTileId() : this.rerollTileId,
        rerollFrom: rerollFrom != null ? rerollFrom() : this.rerollFrom,
        firstPlace: firstPlace != null ? firstPlace() : this.firstPlace,
        lastPlace: lastPlace != null ? lastPlace() : this.lastPlace,
        msLeft: msLeft != null ? msLeft() : this.msLeft,
        nextId: nextId ?? this.nextId,
      );

  Map<String, dynamic> toJson() => {
        'id': gameId,
        'settings': settings.toJson(),
        'players': players.map((p) => p.toJson()).toList(),
        'round': round,
        'stage': stage.name,
        'ring': ring.map((t) => t.toJson()).toList(),
        if (core != null) 'core': core!.toJson(),
        if (coreOwner != null) 'coreOwner': coreOwner,
        'history': history,
        if (picker != null) 'picker': picker,
        if (choices.isNotEmpty) 'choices': choices,
        if (chosen != null) 'chosen': chosen,
        if (addedTileId != null) 'added': addedTileId,
        if (rerollTileId != null) 'rerollTile': rerollTileId,
        if (rerollFrom != null) 'rerollFrom': rerollFrom,
        if (firstPlace != null) 'first': firstPlace,
        if (lastPlace != null) 'last': lastPlace,
        if (msLeft != null) 'ms': msLeft,
        'next': nextId,
      };

  factory WheelState.fromJson(Map<String, dynamic> j) => WheelState(
        gameId: j['id'] as String,
        settings: GameSettings.fromJson(Map<String, dynamic>.from(j['settings'] as Map)),
        players: [for (final p in j['players'] as List) PlayerInfo.fromJson(Map<String, dynamic>.from(p as Map))],
        round: (j['round'] as num).toInt(),
        stage: WheelStage.values.byName(j['stage'] as String),
        ring: _ringWithCore(
          [for (final t in j['ring'] as List) WheelTile.fromJson(Map<String, dynamic>.from(t as Map))],
          j['core'] == null ? null : WheelTile.fromJson(Map<String, dynamic>.from(j['core'] as Map)),
        ),
        core: j['core'] == null ? null : WheelTile.fromJson(Map<String, dynamic>.from(j['core'] as Map)),
        coreOwner: j['coreOwner'] as String?,
        history: [
          for (final r in (j['history'] as List? ?? const []))
            {for (final e in (r as Map).entries) '${e.key}': [for (final w in e.value as List) '$w']},
        ],
        picker: j['picker'] as String?,
        choices: [for (final c in (j['choices'] as List? ?? const [])) '$c'],
        chosen: (j['chosen'] as num?)?.toInt(),
        addedTileId: (j['added'] as num?)?.toInt(),
        rerollTileId: (j['rerollTile'] as num?)?.toInt(),
        rerollFrom: j['rerollFrom'] as String?,
        firstPlace: j['first'] as String?,
        lastPlace: j['last'] as String?,
        msLeft: (j['ms'] as num?)?.toInt(),
        nextId: (j['next'] as num?)?.toInt() ?? 0,
      );
}

/// Keeps the core in the ring. Older copies had already taken it out.
List<WheelTile> _ringWithCore(List<WheelTile> ring, WheelTile? core) {
  if (core == null || ring.any((t) => t.id == core.id)) return ring;
  return [...ring, core];
}

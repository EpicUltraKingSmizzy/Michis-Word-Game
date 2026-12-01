import 'dart:async';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:confetti/confetti.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../logic/models.dart';
import '../../logic/wheel.dart';
import '../../logic/wheel_state.dart';
import '../../state/app_state.dart';
import '../../state/profile_store.dart';
import '../../state/session.dart';
import '../avatars.dart';
import '../sfx.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/mascot.dart';
import '../widgets/timer_pill.dart';
import 'play_screen.dart' show TimesUpBanner;

/// Finale timings (from the moment the last round's points arrive).
abstract final class WheelFinaleTiming {
  static const trivia = Duration(milliseconds: 2400);
  static const popAfterStandings = Duration(milliseconds: 900);
  static const reRankAfterStandings = Duration(milliseconds: 2100);
  static const fanfareAfterStandings = Duration(milliseconds: 2900);

  /// The "Back to the room" button shows 2 s after the fanfare.
  static const buttonAfterFanfare = Duration(seconds: 2);
}

/// Everything in a Wheel game: the rounds, the scoring, the steps between
/// rounds and the finale. One screen for the whole game, so letters can
/// glide around the wheel from one step to the next.
/// How long a successful word's selection stays green before it clears.
const Duration wheelSuccessFlash = Duration(milliseconds: 300);

class WheelScreen extends StatefulWidget {
  const WheelScreen({super.key, required this.app, required this.session});
  final AppState app;
  final GameSession session;

  @override
  State<WheelScreen> createState() => _WheelScreenState();
}

class _AddDrag {
  const _AddDrag(this.choice);
  final int choice;
}

class _WheelScreenState extends State<WheelScreen> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _confetti = ConfettiController(duration: const Duration(seconds: 4));

  GameSession get s => widget.session;
  String get me => s.myId;

  /// The word being swiped (tile ids).
  final List<int> _path = [];
  WheelWordResult? _feedback;
  String _lastWord = '';
  Timer? _feedbackTimer;
  Timer? _flashTimer;
  bool _successFlash = false;
  DateTime? _coreShakeUntil;

  /// Tiles already placed on screen; a new one flies in from its letter tile.
  final Set<int> _placed = {};
  String? _roundKey;

  bool _fanfarePlayed = false;
  bool? _personalBest;
  bool _recorded = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((_) {
      if (mounted) setState(() {});
    })
      ..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _feedbackTimer?.cancel();
    _flashTimer?.cancel();
    _confetti.dispose();
    super.dispose();
  }

  Duration get _elapsed {
    final at = s.wheelStageAt;
    return at == null ? Duration.zero : clock.now().difference(at);
  }

  // ---- Input ----

  void _clearFlash({required bool clearPath}) {
    _flashTimer?.cancel();
    _flashTimer = null;
    _successFlash = false;
    if (clearPath) _path.clear();
  }

  void _submit() {
    if (_path.isEmpty) return;
    final w = s.wheel!;
    final path = List.of(_path);
    if (path.length < 2) {
      setState(() => _clearFlash(clearPath: true));
      return; // a tap, not a word
    }
    final byId = {for (final t in w.tiles) t.id: t};
    if (path.any((id) => !byId.containsKey(id))) {
      setState(() => _clearFlash(clearPath: true));
      return;
    }
    final res = s.wheelSubmit(path);
    if (res == WheelWordResult.invalidPath) {
      setState(() => _clearFlash(clearPath: true));
      return;
    }
    _feedbackTimer?.cancel();
    _flashTimer?.cancel();
    setState(() {
      _feedback = res;
      _lastWord = wheelWordFor(path, byId).toUpperCase();
      if (res == WheelWordResult.added) {
        _successFlash = true;
      } else {
        _clearFlash(clearPath: true);
      }
      if (res == WheelWordResult.missingCore) {
        _coreShakeUntil = clock.now().add(const Duration(milliseconds: 600));
      }
    });
    if (res == WheelWordResult.added) {
      HapticFeedback.lightImpact();
      _flashTimer = Timer(wheelSuccessFlash, () {
        if (!mounted) return;
        setState(() => _clearFlash(clearPath: true));
      });
    } else if (res == WheelWordResult.missingCore) {
      HapticFeedback.heavyImpact();
    }
    _feedbackTimer = Timer(const Duration(milliseconds: 1100), () {
      if (mounted) setState(() => _feedback = null);
    });
  }

  void _touch(Offset p, Map<int, Offset> centers, double hit) {
    if (_successFlash) {
      setState(() => _clearFlash(clearPath: true));
    }
    int? over;
    for (final e in centers.entries) {
      if ((e.value - p).distance <= hit) over = e.key;
    }
    if (over == null) return;
    if (_path.isNotEmpty && _path.last == over) return;
    if (_path.length >= 2 && _path[_path.length - 2] == over) {
      setState(() => _path.removeLast()); // slid back: undo the last letter
      return;
    }
    if (_path.contains(over)) return; // each letter once per word
    setState(() => _path.add(over!));
    HapticFeedback.selectionClick();
  }

  // ---- Layout ----

  @override
  Widget build(BuildContext context) {
    final w = s.wheel;
    if (w == null) return const GradientScaffold(child: SizedBox.expand());
    final key = '${w.gameId}-${w.round}';
    if (key != _roundKey) {
      _roundKey = key;
      _clearFlash(clearPath: true);
      _feedback = null;
    }
    if (w.stage != WheelStage.playing && _path.isNotEmpty) _clearFlash(clearPath: true);
    _maybeRecordBest(w);

    return GradientScaffold(
      child: Stack(
        children: [
          Column(
            children: [
              _header(w),
              Expanded(child: LayoutBuilder(builder: (context, c) => _body(w, c.biggest))),
            ],
          ),
          Align(
            alignment: Alignment.topCenter,
            child: ConfettiWidget(
              confettiController: _confetti,
              blastDirectionality: BlastDirectionality.explosive,
              numberOfParticles: 30,
              emissionFrequency: 0.06,
              gravity: 0.25,
              colors: const [MwgColors.mint, MwgColors.gold, MwgColors.pink, MwgColors.cyan, Colors.white],
            ),
          ),
        ],
      ),
    );
  }

  Widget _header(WheelState w) {
    final finale = w.stage == WheelStage.finale;
    final myPoints = w.stage == WheelStage.playing || w.stage == WheelStage.timeUp || w.stage == WheelStage.countdown
        ? s.foundWords.fold<int>(0, (t, x) => t + wheelWordPoints(x))
        : null;
    return SizedBox(
      height: 64,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
        child: Row(
          children: [
            // The round guard's "Quit" sits in this corner during the game.
            if (finale)
              PillButton(
                tooltip: 'Leave room',
                onTap: widget.app.leaveSession,
                child: const Icon(Icons.close_rounded),
              )
            else
              const SizedBox(width: 96),
            Expanded(
              child: Center(
                child: LabelPill(
                  finale ? 'Final scores' : 'Round ${w.round} of ${w.rounds}',
                  key: const ValueKey('wheel-round'),
                  color: MwgColors.cyan,
                  fontSize: 16,
                ),
              ),
            ),
            SizedBox(
              width: 96,
              child: Align(
                alignment: Alignment.centerRight,
                child: w.stage == WheelStage.playing && s.wheelDeadline != null
                    ? FittedBox(child: TimerPill(end: s.wheelDeadline!, total: WheelTiming.round))
                    : myPoints != null
                        ? LabelPill('$myPoints pts', color: MwgColors.mint, fontSize: 15)
                        : null,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(WheelState w, Size size) {
    final width = size.width, height = size.height;
    final finale = w.stage == WheelStage.finale;
    final topH = height * 0.47;
    final wheelH = height - topH;
    final r = min(width * 0.43, wheelH * 0.46);
    final center = Offset(width / 2, topH + wheelH / 2);
    final n = w.ring.length;
    final d = min(r * 0.46, 2 * pi * (r * 0.64) / max(n, 1) * 0.8);
    final ringR = r - d / 2 - r * 0.08;
    Offset ringPos(int i) {
      final a = -pi / 2 + 2 * pi * i / n;
      return center + Offset(cos(a), sin(a)) * ringR;
    }

    final t = _elapsed;
    final choiceRects = _choiceRects(width, topH);

    // Where each tile goes, and what it shows.
    final targets = <int, Offset>{};
    for (var i = 0; i < n; i++) {
      targets[w.ring[i].id] = ringPos(i);
    }
    final spinning = w.stage == WheelStage.reroll && w.rerollTileId != null && t < WheelTiming.rerollSpin;

    final fresh = <int>[];
    final positions = <int, Offset>{};
    for (final e in targets.entries) {
      if (!_placed.contains(e.key)) {
        fresh.add(e.key);
        if (e.key == w.addedTileId && w.chosen != null && w.chosen! < choiceRects.length) {
          positions[e.key] = choiceRects[w.chosen!].center;
          continue;
        }
      }
      positions[e.key] = e.value;
    }
    if (fresh.isNotEmpty) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _placed.addAll(fresh));
      });
    }

    final standingsT = _finaleStandingsAt(w);
    final wheelFaded = finale && t >= standingsT;
    final playing = w.stage == WheelStage.playing;
    final picking = w.stage == WheelStage.pickCore && w.core == null && w.picker == me;
    final adding = w.stage == WheelStage.addLetter && w.chosen == null && w.picker == me;
    final shake = _coreShakeUntil != null && clock.now().isBefore(_coreShakeUntil!);
    final hit = d * 0.6;

    final byId = {for (final tile in w.tiles) tile.id: tile};
    Widget tileAt(int id) {
      final tile = byId[id]!;
      final isCore = w.core?.id == id;
      var label = wheelLetterLabel(tile.letter);
      if (spinning && id == w.rerollTileId) {
        final from = w.rerollFrom ?? tile.letter;
        final pool = isWheelVowel(from) ? wheelVowels : wheelConsonants;
        label = t < WheelTiming.rerollSpin - const Duration(milliseconds: 300)
            ? wheelLetterLabel(pool[(t.inMilliseconds ~/ 80) % pool.length])
            : wheelLetterLabel(tile.letter);
      }
      final p = positions[id]!;
      // The picker sees an outlined blue circle; everyone who must use the
      // core (including a solo player) sees a filled one.
      // Outlined only when this player picked the core and is exempt from
      // using it (the hidden corePickerMustUseCore option is off).
      final _CoreMark? mark = !isCore
          ? null
          : (w.coreOwner == me && !w.mustUseCore(me) ? _CoreMark.outline : _CoreMark.filled);
      var node = _LetterNode(
        label: label,
        size: d,
        selected: _path.contains(id),
        success: _successFlash && _path.contains(id),
        core: mark,
        bad: isCore && shake,
      );
      Widget child = node;
      if (picking) {
        child = GestureDetector(
          key: ValueKey('wheel-pick-$id'),
          onTap: () => s.wheelPickCore(id),
          child: node,
        );
      }
      final dx = isCore && shake ? sin(clock.now().millisecondsSinceEpoch / 22) * d * 0.12 : 0.0;
      final flying = !_placed.contains(id);
      return AnimatedPositioned(
        key: ValueKey('wheel-pos-$id'),
        duration: flying ? Duration.zero : const Duration(milliseconds: 650),
        curve: Curves.easeInOutCubic,
        left: p.dx - d / 2 + dx,
        top: p.dy - d / 2,
        width: d,
        height: d,
        // Only the core picker touches the letters; otherwise drops and
        // swipes go to the wheel underneath.
        child: IgnorePointer(ignoring: !picking, child: KeyedSubtree(key: ValueKey('wheel-tile-$id'), child: child)),
      );
    }

    final lineCenters = [for (final id in _path) if (targets[id] != null) targets[id]!];

    return Stack(
      clipBehavior: Clip.none,
      children: [
        // Top half.
        Positioned(
          left: 0,
          top: 0,
          width: width,
          height: topH,
          // At the finale the trivia makes way for the final nameplates.
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 500),
            opacity: wheelFaded ? 0 : 1,
            child: _top(w, Size(width, topH), choiceRects),
          ),
        ),
        // The wheel.
        Positioned.fill(
          child: IgnorePointer(
            ignoring: wheelFaded,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 600),
              opacity: wheelFaded ? 0 : 1,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: center.dx - r,
                    top: center.dy - r,
                    width: r * 2,
                    height: r * 2,
                    child: DragTarget<_AddDrag>(
                      onWillAcceptWithDetails: (_) => adding,
                      onAcceptWithDetails: (e) => s.wheelAddLetter(e.data.choice),
                      builder: (context, cand, _) => Container(
                        key: const ValueKey('wheel-circle'),
                        decoration: BoxDecoration(
                          color: MwgColors.tile,
                          shape: BoxShape.circle,
                          border: Border.all(color: cand.isNotEmpty ? MwgColors.gold : MwgColors.tileEdge, width: 6),
                          boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 14, offset: Offset(0, 6))],
                        ),
                      ),
                    ),
                  ),
                  if (lineCenters.length > 1)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          key: _successFlash ? const ValueKey('wheel-flash-success') : const ValueKey('wheel-path'),
                          painter: _PathPainter(
                            lineCenters,
                            d * 0.18,
                            color: _successFlash ? MwgColors.green : MwgColors.pink.withValues(alpha: 0.85),
                          ),
                        ),
                      ),
                    ),
                  for (final id in targets.keys) tileAt(id),
                  if (playing)
                    Positioned(
                      left: center.dx - r,
                      top: center.dy - r,
                      width: r * 2,
                      height: r * 2,
                      child: GestureDetector(
                        key: const ValueKey('wheel-input'),
                        behavior: HitTestBehavior.opaque,
                        onPanStart: (e) => _touch(e.localPosition + center - Offset(r, r), targets, hit),
                        onPanUpdate: (e) => _touch(e.localPosition + center - Offset(r, r), targets, hit),
                        onPanEnd: (_) => _submit(),
                        onPanCancel: () => setState(() => _clearFlash(clearPath: true)),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (w.stage == WheelStage.countdown) Positioned.fill(child: IgnorePointer(child: _countdown(w))),
        if (finale && t >= standingsT) Positioned.fill(child: _finaleStandings(w, size, t - standingsT)),
      ],
    );
  }

  /// The 3x3 letters for "Add a letter", in the top half.
  List<Rect> _choiceRects(double width, double topH) {
    final ts = min(60.0, topH * 0.2);
    const gap = 10.0;
    final gridW = ts * 3 + gap * 2;
    final left = (width - gridW) / 2;
    final top = topH - (ts * 3 + gap * 2) - 6;
    return [
      for (var i = 0; i < 9; i++)
        Rect.fromLTWH(left + (i % 3) * (ts + gap), top + (i ~/ 3) * (ts + gap), ts, ts),
    ];
  }

  // ---- Top half ----

  Widget _top(WheelState w, Size size, List<Rect> choiceRects) {
    final t = _elapsed;
    switch (w.stage) {
      case WheelStage.countdown:
        // The core rule sits high up, clear of the 3-2-1.
        final notice = _coreNotice(w);
        return notice == null ? const SizedBox.shrink() : Align(alignment: const Alignment(0, -0.75), child: notice);
      case WheelStage.playing:
      case WheelStage.timeUp:
        final notice = _coreNotice(w);
        return Column(
          children: [
            if (w.stage == WheelStage.timeUp)
              const Padding(padding: EdgeInsets.only(top: 4), child: FittedBox(child: TimesUpBanner()))
            else
              _wordPreview(w),
            if (notice != null) Padding(padding: const EdgeInsets.only(top: 4, bottom: 2), child: notice),
            Expanded(
              child: _WordCloud(
                key: const ValueKey('wheel-words'),
                words: sortWheelWords(s.foundOrder),
                smash: 0,
              ),
            ),
          ],
        );
      case WheelStage.scoring:
      case WheelStage.finale:
        if (t < WheelTiming.smash) return _smash(w, t);
        if (w.stage == WheelStage.finale) return _trivia(w, t - WheelTiming.smash);
        return _standings(w,
            popped: t >= WheelTiming.scorePop, ranked: t >= WheelTiming.reRank, height: size.height);
      case WheelStage.reroll:
        return _standings(w, popped: true, ranked: true, height: size.height);
      case WheelStage.pickCore:
        return _pickCoreTop(w);
      case WheelStage.addLetter:
        return _addLetterTop(w, size, choiceRects);
    }
  }

  /// Before a round with a core: who has to use it.
  Widget? _coreNotice(WheelState w) {
    final core = w.core;
    if (core == null) return null;
    final letter = wheelLetterLabel(core.letter);
    return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: w.mustUseCore(me)
            ? MascotBubble(key: const ValueKey('wheel-core-rule'), text: wheelCoreRuleMessage(letter), fontSize: 22)
            : MascotBubble(key: const ValueKey('wheel-core-free'), text: wheelCoreExemptMessage(letter), fontSize: 22),
    );
  }

  Widget _wordPreview(WheelState w) {
    final byId = {for (final t in w.tiles) t.id: t};
    final current = _path.where(byId.containsKey).map((id) => wheelLetterText(byId[id]!.letter)).join().toUpperCase();
    final (text, color, textColor) = switch (_feedback) {
      WheelWordResult.added => ('$_lastWord +${wheelWordPoints(_lastWord)}', MwgColors.mint, MwgColors.tile),
      WheelWordResult.alreadyFound => ('Already found', MwgColors.gold, MwgColors.tile),
      WheelWordResult.notAWord => ('Not a word', MwgColors.red, Colors.white),
      WheelWordResult.tooShort => ('Too short', MwgColors.orange, Colors.white),
      WheelWordResult.missingCore => ('Use "${wheelLetterLabel(w.core?.letter ?? '')}"!', MwgColors.red, Colors.white),
      _ => ('', Colors.transparent, Colors.white),
    };
    final Widget shown;
    if (current.isNotEmpty && !_successFlash) {
      shown = BubbleText(current, size: 30);
    } else if (_feedback == WheelWordResult.added) {
      // Same large type as "Time's up!" (size 40), shrinking to fit a narrow phone.
      shown = FittedBox(
        key: const ValueKey('wheel-feedback-added'),
        fit: BoxFit.scaleDown,
        child: BubbleText('$_lastWord +${wheelWordPoints(_lastWord)}', size: 40, fill: MwgColors.mint),
      );
    } else if (_feedback != null) {
      shown = LabelPill(text, key: ValueKey('wheel-feedback-${_feedback!.name}'), color: color, textColor: textColor);
    } else if (w.core != null) {
      shown = const SizedBox.shrink();
    } else {
      shown = Text('Swipe across the letters!', style: uiText(16, color: Colors.white70));
    }
    return SizedBox(
      height: 72,
      width: double.infinity,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Center(child: shown),
      ),
    );
  }

  /// The round's words fly together and smash into the round total.
  Widget _smash(WheelState w, Duration t) {
    final words = sortWheelWords(w.wordsThisRound(me));
    final pts = roundPoints(words);
    final fly = Curves.easeIn.transform(((t.inMilliseconds - 250) / 650).clamp(0.0, 1.0));
    final impact = t.inMilliseconds >= 900;
    final pop = Curves.elasticOut.transform(((t.inMilliseconds - 900) / 600).clamp(0.0, 1.0));
    return Stack(
      children: [
        if (!impact) Positioned.fill(child: _WordCloud(key: const ValueKey('wheel-words'), words: words, smash: fly)),
        if (impact)
          Center(
            child: Transform.scale(
              scale: pop,
              child: Column(
                key: const ValueKey('wheel-round-total'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  BubbleText('+$pts', size: 64, fill: MwgColors.gold),
                  Text('${words.length} ${words.length == 1 ? 'word' : 'words'} this round',
                      style: uiText(18, weight: FontWeight.w700)),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _standings(WheelState w, {required bool popped, required bool ranked, required double height,
      bool crown = false, bool badge = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: _Standings(
        state: w,
        me: me,
        popped: popped,
        ranked: ranked,
        maxHeight: height - 12,
        crown: crown,
        personalBest: badge && _personalBest == true,
      ),
    );
  }

  Widget _pickCoreTop(WheelState w) {
    final picker = w.player(w.picker ?? '');
    final Widget content;
    if (w.core == null) {
      content = w.picker == me
          ? Column(
              key: const ValueKey('wheel-pick-title'),
              mainAxisSize: MainAxisSize.min,
              children: [
                BubbleText('Pick a core!', size: 34),
                const SizedBox(height: 8),
                Text(
                  wheelPickCoreInstructions(pickerMustUse: w.settings.corePickerMustUseCore),
                  textAlign: TextAlign.center,
                  style: uiText(18, weight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                _secondsLeft(),
              ],
            )
          : MascotBubble(key: const ValueKey('wheel-picking-core'), text: '${picker?.name ?? 'Someone'} is picking a new core.');
    } else {
      content = _coreNotice(w)!;
    }
    return Center(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: content));
  }

  Widget _secondsLeft() {
    final end = s.wheelDeadline;
    if (end == null) return const SizedBox.shrink();
    final secs = max(0, (end.difference(clock.now()).inMilliseconds / 1000).ceil());
    return Text('$secs s', style: uiText(15, color: Colors.white70));
  }

  Widget _addLetterTop(WheelState w, Size size, List<Rect> rects) {
    final picker = w.player(w.picker ?? '');
    final mine = w.picker == me;
    final title = mine
        ? Column(mainAxisSize: MainAxisSize.min, children: [
            BubbleText('Add a letter!', key: const ValueKey('wheel-add-title'), size: 34),
            if (w.chosen == null) _secondsLeft(),
          ])
        : MascotBubble(
            key: const ValueKey('wheel-picking-letter'),
            text: '${picker?.name ?? 'Someone'} is picking a letter to add to the wheel!',
            fontSize: 16,
          );
    final gridTop = rects.first.top;
    return Stack(
      children: [
        Positioned(
          left: 16,
          right: 16,
          top: 0,
          height: gridTop - 4,
          child: Center(child: FittedBox(fit: BoxFit.scaleDown, child: SizedBox(width: size.width - 32, child: title))),
        ),
        for (var i = 0; i < w.choices.length && i < rects.length; i++)
          if (w.chosen != i)
            Positioned.fromRect(
              rect: rects[i],
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 300),
                opacity: w.chosen == null ? 1 : 0.25,
                child: _choiceTile(w, i, rects[i].width, enabled: mine && w.chosen == null),
              ),
            ),
      ],
    );
  }

  Widget _choiceTile(WheelState w, int i, double size, {required bool enabled}) {
    final tile = _LetterNode(label: wheelLetterLabel(w.choices[i]), size: size, square: true);
    if (!enabled) return KeyedSubtree(key: ValueKey('wheel-choice-$i'), child: tile);
    return Draggable<_AddDrag>(
      key: ValueKey('wheel-choice-$i'),
      data: _AddDrag(i),
      feedback: Material(type: MaterialType.transparency, child: tile),
      childWhenDragging: Opacity(opacity: 0.3, child: tile),
      child: GestureDetector(onTap: () => s.wheelAddLetter(i), child: tile),
    );
  }

  Widget _countdown(WheelState w) {
    final end = s.wheelDeadline;
    final left = end == null ? 0 : end.difference(clock.now()).inMilliseconds;
    final n = max(1, (left / 1000).ceil());
    return Align(
      alignment: const Alignment(0, -0.2),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
        child: BubbleText('$n', key: ValueKey('wheel-countdown-$n'), size: 110, fill: MwgColors.gold),
      ),
    );
  }

  // ---- Finale ----

  List<Widget Function()> _triviaItems(WheelState w) {
    final trivia = computeWheelTrivia(w.players, w.history, w.orderNow);
    String names(List<String> ids) {
      final n = [for (final id in ids) id == me && w.solo ? 'You' : (w.player(id)?.name ?? 'Player')];
      return n.length <= 2 ? n.join(' & ') : '${n.sublist(0, n.length - 1).join(', ')} & ${n.last}';
    }

    return [
      if (trivia.longest != null)
        () => _TriviaCard(
              key: const ValueKey('wheel-trivia-longest'),
              title: 'Longest word',
              lines: ['${trivia.longest!.toUpperCase()}  ·  ${names(trivia.longestBy)}'],
            ),
      if (trivia.mostWords > 0)
        () => _TriviaCard(
              key: const ValueKey('wheel-trivia-most'),
              title: w.solo ? 'Words found' : 'Most words found',
              lines: [
                w.solo
                    ? '${trivia.mostWords} ${trivia.mostWords == 1 ? 'word' : 'words'}'
                    : '${names(trivia.mostWordsBy)}  ·  ${trivia.mostWords} ${trivia.mostWords == 1 ? 'word' : 'words'}',
              ],
            ),
      if (trivia.bestUnique.isNotEmpty)
        () => _TriviaCard(
              key: const ValueKey('wheel-trivia-unique'),
              title: 'Best unique word',
              lines: [
                for (final (id, word) in trivia.bestUnique.take(4)) '${w.player(id)?.name ?? 'Player'}: ${word.toUpperCase()}',
              ],
            ),
    ];
  }

  /// When (from the finale's start) the wheel fades and the nameplates move
  /// to the middle.
  Duration _finaleStandingsAt(WheelState w) {
    if (w.stage != WheelStage.finale) return const Duration(days: 1);
    return WheelTiming.smash + WheelFinaleTiming.trivia * _triviaItems(w).length;
  }

  Widget _trivia(WheelState w, Duration t) {
    final items = _triviaItems(w);
    final shown = min(items.length, t.inMilliseconds ~/ WheelFinaleTiming.trivia.inMilliseconds + 1);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        children: [
          for (var i = 0; i < shown; i++)
            TweenAnimationBuilder<double>(
              key: ValueKey('trivia-$i'),
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 450),
              curve: Curves.easeOutBack,
              builder: (context, v, child) =>
                  Opacity(opacity: v.clamp(0.0, 1.0), child: Transform.translate(offset: Offset(0, (1 - v) * 30), child: child)),
              child: Padding(padding: const EdgeInsets.only(bottom: 8), child: items[i]()),
            ),
        ],
      ),
    );
  }

  Widget _finaleStandings(WheelState w, Size size, Duration t) {
    final popped = t >= WheelFinaleTiming.popAfterStandings;
    final ranked = t >= WheelFinaleTiming.reRankAfterStandings;
    final celebrating = t >= WheelFinaleTiming.fanfareAfterStandings;
    if (celebrating && !_fanfarePlayed) {
      _fanfarePlayed = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Sfx.fanfare();
        _confetti.play();
      });
    }
    final button = t >= WheelFinaleTiming.fanfareAfterStandings + WheelFinaleTiming.buttonAfterFanfare;
    final session = s;
    Widget? back;
    if (button) {
      if (session is HostSession) {
        back = ChunkyButton(
            key: const ValueKey('wheel-back'), label: 'Back to the room', icon: Icons.replay_rounded, onPressed: session.backToRoom);
      } else if (session is ClientSession && session.hostBackInRoom) {
        back = ChunkyButton(
            key: const ValueKey('wheel-back'), label: 'Back to the room', icon: Icons.replay_rounded, onPressed: session.finishResults);
      } else {
        back = Text('Waiting for the host…', textAlign: TextAlign.center, style: uiText(16, color: Colors.white70));
      }
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 600),
      curve: Curves.easeOutCubic,
      builder: (context, v, child) => Opacity(
        opacity: v,
        child: Align(alignment: Alignment(0, -0.85 + 0.65 * v), child: child),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (celebrating) ...[
              BubbleText(_winnerLine(w), key: const ValueKey('wheel-winner'), size: 34, fill: MwgColors.gold),
              const SizedBox(height: 10),
            ],
            _Standings(
              key: const ValueKey('wheel-final-standings'),
              state: w,
              me: me,
              popped: popped,
              ranked: ranked,
              maxHeight: size.height * 0.62,
              crown: celebrating,
              personalBest: celebrating && _personalBest == true,
            ),
            const SizedBox(height: 16),
            AnimatedOpacity(
              duration: const Duration(milliseconds: 300),
              opacity: back == null ? 0 : 1,
              child: back ?? const SizedBox(height: 60),
            ),
          ],
        ),
      ),
    );
  }

  String _winnerLine(WheelState w) {
    if (w.solo) return 'Great game!';
    final totals = w.totalsNow;
    final top = totals.values.fold(0, max);
    final winners = [for (final id in w.orderNow) if (totals[id] == top) w.player(id)?.name ?? 'Player'];
    return winners.length == 1 ? '${winners.single} wins!' : "It's a tie!";
  }

  void _maybeRecordBest(WheelState w) {
    if (_recorded || w.stage != WheelStage.finale) return;
    _recorded = true;
    final store = widget.app.store;
    final total = w.totalsNow[me] ?? 0;
    if (store == null) return;
    store.recordWheelScore(w.settings, total).then((best) {
      if (mounted) setState(() => _personalBest = best);
    });
  }
}

/// A letter on the wheel (or one of the "Add a letter" tiles).
/// How the core letter is marked: a filled blue circle for anyone who must
/// use it, or just a blue outline for the player who picked it.
enum _CoreMark { filled, outline }

class _LetterNode extends StatelessWidget {
  const _LetterNode({
    required this.label,
    required this.size,
    this.selected = false,
    this.success = false,
    this.core,
    this.bad = false,
    this.square = false,
  });
  final String label;
  final double size;
  final bool selected;
  final bool success;
  final _CoreMark? core;
  final bool bad;
  final bool square;

  @override
  Widget build(BuildContext context) {
    final Color face = bad
        ? MwgColors.red
        : success
            ? MwgColors.green
            : selected
                ? MwgColors.tileSelected
                : square
                    ? MwgColors.tile
                    : core == _CoreMark.filled
                        ? MwgColors.coreBlue
                        : Colors.transparent;
    final Color? border = bad
        ? MwgColors.orange
        : success
            ? MwgColors.greenEdge
            : selected
                ? MwgColors.pink
                : core != null
                    ? MwgColors.coreBlue
                    : (square ? MwgColors.tileEdge : null);
    final key = core == _CoreMark.outline
        ? const ValueKey('wheel-core-outline')
        : core == _CoreMark.filled
            ? const ValueKey('wheel-core-filled')
            : null;
    return AnimatedContainer(
      key: key,
      duration: const Duration(milliseconds: 90),
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: face,
        shape: square ? BoxShape.rectangle : BoxShape.circle,
        borderRadius: square ? BorderRadius.circular(size * 0.22) : null,
        border: border == null ? null : Border.all(color: border, width: max(2.5, size * 0.07)),
      ),
      child: Padding(
        padding: EdgeInsets.only(bottom: size * 0.04),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: fontTile,
            fontWeight: FontWeight.w900,
            fontSize: label.length > 1 ? size * 0.42 : size * 0.55,
            height: 1,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}

class _PathPainter extends CustomPainter {
  _PathPainter(this.points, this.width, {this.color});
  final List<Offset> points;
  final double width;
  final Color? color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final p in points.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color ?? MwgColors.pink.withValues(alpha: 0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant _PathPainter old) => true;
}

/// Found words as chips in centred rows, longest first. [smash] (0-1) flies
/// them all into the middle.
class _WordCloud extends StatelessWidget {
  const _WordCloud({super.key, required this.words, required this.smash});
  final List<String> words;
  final double smash;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      const fontSize = 16.0, padH = 10.0, chipH = 30.0, gap = 6.0;
      final style = uiText(fontSize, weight: FontWeight.w700, color: MwgColors.tile);
      final maxW = c.maxWidth - 24;
      final rows = <List<(String, double)>>[];
      var rowW = 0.0;
      var shown = 0;
      for (final w in words) {
        final tp = TextPainter(text: TextSpan(text: w.toUpperCase(), style: style), textDirection: TextDirection.ltr)
          ..layout();
        final cw = tp.width + padH * 2 + 4;
        if (rows.isEmpty || rowW + gap + cw > maxW) {
          if ((rows.length + 1) * (chipH + gap) > c.maxHeight - (chipH + gap)) break;
          rows.add([]);
          rowW = 0;
        }
        rows.last.add((w, cw));
        rowW += (rows.last.length > 1 ? gap : 0) + cw;
        shown++;
      }
      final hidden = words.length - shown;
      final mid = Offset(c.maxWidth / 2, c.maxHeight / 2);
      final chips = <Widget>[];
      for (var r = 0; r < rows.length; r++) {
        final total = rows[r].fold<double>(0, (t, e) => t + e.$2) + gap * (rows[r].length - 1);
        var x = (c.maxWidth - total) / 2;
        final y = 6 + r * (chipH + gap);
        for (final (w, cw) in rows[r]) {
          final from = Offset(x + cw / 2, y + chipH / 2);
          final at = Offset.lerp(from, mid, smash)!;
          final scale = 1 - 0.7 * smash;
          chips.add(Positioned(
            left: at.dx - cw / 2,
            top: at.dy - chipH / 2,
            width: cw,
            height: chipH,
            child: Opacity(
              opacity: (1 - smash * smash).clamp(0.0, 1.0),
              child: Transform.scale(
                scale: scale,
                child: Container(
                  key: ValueKey('wheel-word-$w'),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: MwgColors.mint,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: MwgColors.tile, width: 2),
                  ),
                  child: Text(w.toUpperCase(), style: style, maxLines: 1),
                ),
              ),
            ),
          ));
          x += cw + gap;
        }
      }
      return Stack(
        clipBehavior: Clip.none,
        children: [
          ...chips,
          if (hidden > 0 && smash == 0)
            Positioned(
              left: 0,
              right: 0,
              bottom: 2,
              child: Text('+$hidden more', textAlign: TextAlign.center, style: uiText(14, color: Colors.white70)),
            ),
          if (words.isEmpty && smash == 0)
            Center(child: Text('Your words will show up here.', style: uiText(16, color: Colors.white70))),
        ],
      );
    });
  }
}

/// Everyone's nameplate: words this round and points. [popped] adds this
/// round's points; [ranked] slides the nameplates into ranking order.
class _Standings extends StatelessWidget {
  const _Standings({
    super.key,
    required this.state,
    required this.me,
    required this.popped,
    required this.ranked,
    required this.maxHeight,
    this.crown = false,
    this.personalBest = false,
  });
  final WheelState state;
  final String me;
  final bool popped;
  final bool ranked;
  final double maxHeight;
  final bool crown;
  final bool personalBest;

  @override
  Widget build(BuildContext context) {
    final w = state;
    final order = ranked ? w.orderNow : w.orderBefore;
    final before = w.totalsBefore, after = w.totalsNow;
    final n = order.length;
    final rowH = min(66.0, max(40.0, maxHeight / max(n, 1)));
    final compact = rowH < 58;
    return SizedBox(
      height: rowH * n,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (final id in w.players.map((p) => p.id))
            AnimatedPositioned(
              key: ValueKey('wheel-standing-$id'),
              duration: const Duration(milliseconds: 700),
              curve: Curves.easeInOutCubic,
              left: 0,
              right: 0,
              top: max(0, order.indexOf(id)) * rowH,
              height: rowH - 6,
              child: _Nameplate(
                player: w.player(id)!,
                isMe: id == me,
                place: order.indexOf(id) + 1,
                words: w.wordsThisRound(id).length,
                total: popped ? after[id] ?? 0 : before[id] ?? 0,
                added: roundPoints(w.wordsThisRound(id)),
                showAdded: popped,
                compact: compact,
                // Everyone tied on the top score shares the crown.
                crown: crown && (after[id] ?? 0) == after.values.fold(0, max),
                personalBest: personalBest && id == me,
              ),
            ),
        ],
      ),
    );
  }
}

class _Nameplate extends StatelessWidget {
  const _Nameplate({
    required this.player,
    required this.isMe,
    required this.place,
    required this.words,
    required this.total,
    required this.added,
    required this.showAdded,
    required this.compact,
    required this.crown,
    required this.personalBest,
  });
  final PlayerInfo player;
  final bool isMe;
  final int place;
  final int words;
  final int total;
  final int added;
  final bool showAdded;
  final bool compact;
  final bool crown;
  final bool personalBest;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: isMe ? const Color(0xFF3B2A8C) : const Color(0x66000000),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: crown ? MwgColors.gold : (isMe ? MwgColors.cyan : Colors.white24), width: 2.5),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 34,
            child: Text(placeLabel(place), style: uiText(compact ? 14 : 16, weight: FontWeight.w700, color: MwgColors.gold)),
          ),
          Stack(clipBehavior: Clip.none, children: [
            AvatarCircle(avatar: player.avatar, size: compact ? 30 : 40, ring: false),
            if (crown)
              const Positioned(
                  top: -14, left: 0, right: 0, child: Icon(Icons.emoji_events_rounded, color: MwgColors.gold, size: 20)),
          ]),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(player.name,
                    overflow: TextOverflow.ellipsis, style: uiText(compact ? 15 : 18, weight: FontWeight.w700)),
                if (personalBest)
                  Container(
                    key: const ValueKey('wheel-pb'),
                    margin: const EdgeInsets.only(top: 2),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
                    decoration: BoxDecoration(color: MwgColors.gold, borderRadius: BorderRadius.circular(999)),
                    child: Text('Personal Best!', style: uiText(12, weight: FontWeight.w700, color: MwgColors.tile)),
                  )
                else
                  Text('$words ${words == 1 ? 'word' : 'words'}',
                      style: uiText(compact ? 12 : 13, weight: FontWeight.w500, color: Colors.white70)),
              ],
            ),
          ),
          AnimatedScale(
            duration: const Duration(milliseconds: 500),
            curve: Curves.elasticOut,
            scale: showAdded ? 1 : 0,
            child: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: LabelPill('+$added', color: MwgColors.mint, fontSize: compact ? 12 : 14),
            ),
          ),
          TweenAnimationBuilder<double>(
            tween: Tween(end: total.toDouble()),
            duration: const Duration(milliseconds: 700),
            builder: (context, v, _) => Text('${v.round()}',
                key: ValueKey('wheel-total-${player.id}'),
                style: uiText(compact ? 22 : 26, weight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }
}

class _TriviaCard extends StatelessWidget {
  const _TriviaCard({super.key, required this.title, required this.lines});
  final String title;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: SizedBox(
        width: double.infinity,
        child: Column(
          children: [
            Text(title, style: uiText(15, weight: FontWeight.w600, color: MwgColors.cyan)),
            for (final l in lines)
              Text(l, textAlign: TextAlign.center, style: uiText(20, weight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }
}

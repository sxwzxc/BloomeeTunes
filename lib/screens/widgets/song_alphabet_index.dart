import 'dart:math' as math;

import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/l10n/song_library_labels.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'interaction_motion.dart';

class SongAlphabetIndex extends StatefulWidget {
  const SongAlphabetIndex(
      {super.key,
      required this.sections,
      required this.ascending,
      required this.onJump});

  final Set<String> sections;
  final bool ascending;
  final ValueChanged<String> onJump;

  @override
  State<SongAlphabetIndex> createState() => _SongAlphabetIndexState();
}

class _SongAlphabetIndexState extends State<SongAlphabetIndex> {
  static const _width = 48.0;
  String? _active;

  @override
  void didUpdateWidget(covariant SongAlphabetIndex oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.sections.contains(_active) ||
        oldWidget.ascending != widget.ascending) _active = null;
  }

  void _select(String letter) {
    if (!widget.sections.contains(letter) || letter == _active) return;
    setState(() => _active = letter);
    widget.onJump(letter);
  }

  void _release() {
    if (_active != null) setState(() => _active = null);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = AppTheme.colorsOf(context);
    final az = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.split('');
    final all = [...(widget.ascending ? az : az.reversed), '#'];
    final available = all.where(widget.sections.contains).toList();
    return SizedBox(
      width: _width,
      child: LayoutBuilder(builder: (context, constraints) {
        final room = math.max(0.0, constraints.maxHeight - _width);
        final labels = room >= all.length * 9 ? all : available;
        final height = math.min(room, labels.length * 16.0);
        final showIndex = labels.isNotEmpty &&
            height >= math.max(48.0, labels.length * 9.0) &&
            MediaQuery.textScalerOf(context).scale(12) < 21;
        final step = showIndex ? height / labels.length : 0.0;

        void selectAt(Offset offset) => _select(
            labels[(offset.dy / step).floor().clamp(0, labels.length - 1)]);

        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (showIndex)
              Stack(
                clipBehavior: Clip.none,
                children: [
                  ExcludeSemantics(
                    child: MotionBoundary(
                        horizontal: true,
                        child: GestureDetector(
                          key: const ValueKey('song-alphabet-rail'),
                          behavior: HitTestBehavior.opaque,
                          dragStartBehavior: DragStartBehavior.down,
                          onTapUp: (event) {
                            selectAt(event.localPosition);
                            _release();
                          },
                          onVerticalDragStart: (event) =>
                              selectAt(event.localPosition),
                          onVerticalDragUpdate: (event) =>
                              selectAt(event.localPosition),
                          onVerticalDragEnd: (_) => _release(),
                          onVerticalDragCancel: _release,
                          child: SizedBox(
                            width: _width,
                            height: height,
                            child: Column(children: [
                              for (final letter in labels)
                                Expanded(
                                  child: Center(
                                    child: Text(
                                      letter,
                                      textScaler: TextScaler.noScaling,
                                      style: TextStyle(
                                        fontSize: math.min(12, step - 1),
                                        height: 1,
                                        fontWeight: FontWeight.w700,
                                        color: letter == _active
                                            ? colors.primary
                                            : widget.sections.contains(letter)
                                                ? colors.onSurface
                                                : colors.onSurfaceVariant
                                                    .withValues(alpha: .5),
                                      ),
                                    ),
                                  ),
                                ),
                            ]),
                          ),
                        )),
                  ),
                  if (_active case final letter? when labels.contains(letter))
                    PositionedDirectional(
                      end: _width + 8,
                      top: (height - 48) / 2,
                      child: IgnorePointer(
                          child: ExcludeSemantics(
                        child: Material(
                          key: const ValueKey('song-alphabet-preview'),
                          color: colors.primaryContainer,
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox.square(
                            dimension: 48,
                            child: Center(
                                child: Text(letter,
                                    textScaler: TextScaler.noScaling,
                                    style: TextStyle(
                                        color: colors.onPrimaryContainer,
                                        fontSize: 24,
                                        fontWeight: FontWeight.w700))),
                          ),
                        ),
                      )),
                    ),
                ],
              ),
            if (constraints.maxHeight >= _width)
              PopupMenuButton<String>(
                tooltip: l10n.songJumpToLetter,
                icon: const Icon(Icons.pin_drop_outlined, size: 20),
                onSelected: widget.onJump,
                itemBuilder: (_) => [
                  for (final letter in available)
                    PopupMenuItem(value: letter, child: Text(letter)),
                ],
              ),
          ],
        );
      }),
    );
  }
}

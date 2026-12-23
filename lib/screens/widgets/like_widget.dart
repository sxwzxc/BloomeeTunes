import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:flutter/material.dart';
import 'package:icons_plus/icons_plus.dart';

class LikeBtnWidget extends StatefulWidget {
  final bool isLiked;
  final bool isPlaying;
  final double iconSize;
  final VoidCallback? onLiked;
  final VoidCallback? onDisliked;
  final bool pending;
  final int confirmation;
  final String? tooltip;
  const LikeBtnWidget({
    Key? key,
    this.isLiked = false,
    this.isPlaying = false,
    this.iconSize = 50,
    this.onLiked,
    this.onDisliked,
    this.pending = false,
    this.confirmation = 0,
    this.tooltip,
  }) : super(key: key);

  @override
  State<LikeBtnWidget> createState() => _LikeBtnWidgetState();
}

class _LikeBtnWidgetState extends State<LikeBtnWidget>
    with TickerProviderStateMixin {
  late AnimationController _colorController;
  late final _confirm = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 210));

  @override
  void initState() {
    super.initState();
    _colorController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
    if (widget.isPlaying) {
      _colorController.value = 1.0;
    }
  }

  @override
  void didUpdateWidget(covariant LikeBtnWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (widget.confirmation != oldWidget.confirmation &&
        widget.isLiked &&
        !reduced) {
      _confirm.forward(from: 0);
    }
    if (oldWidget.isPlaying != widget.isPlaying) {
      if (reduced) {
        _colorController.value = widget.isPlaying ? 1 : 0;
      } else if (widget.isPlaying) {
        _colorController.forward();
      } else {
        _colorController.reverse();
      }
    }
  }

  @override
  void dispose() {
    _colorController.dispose();
    _confirm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
        toggled: widget.isLiked,
        child: AnimatedBuilder(
          animation: Listenable.merge([_colorController, _confirm]),
          builder: (context, child) {
            return IconButton(
              tooltip: widget.tooltip,
              onPressed: widget.pending
                  ? null
                  : () {
                      if (widget.isLiked) {
                        widget.onDisliked?.call();
                      } else {
                        widget.onLiked?.call();
                      }
                    },
              icon: Transform.scale(
                  scale: widget.isLiked
                      ? 1 +
                          TweenSequence<double>([
                            TweenSequenceItem(
                                tween: Tween(begin: 0.0, end: .14), weight: 38),
                            TweenSequenceItem(
                                tween: Tween(begin: .14, end: 0.0), weight: 62),
                          ]).transform(_confirm.value)
                      : 1,
                  child: Icon(
                    widget.isLiked
                        ? AntDesign.heart_fill
                        : AntDesign.heart_outline,
                    color: Color.lerp(
                        PlayerColors.of(context).rose,
                        PlayerColors.of(context).accent,
                        Curves.easeOutCubic.transform(_colorController.value)),
                    size: widget.iconSize,
                  )),
            );
          },
        ));
  }
}

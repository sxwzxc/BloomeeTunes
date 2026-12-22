import 'dart:async';
import 'package:Bloomee/blocs/timer/timer_bloc.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:flutter/material.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:icons_plus/icons_plus.dart';
import 'package:numberpicker/numberpicker.dart';

class TimerView extends StatefulWidget {
  const TimerView({super.key});

  @override
  State<TimerView> createState() => _TimerViewState();
}

class _TimerViewState extends State<TimerView> {
  int _currentHour = 0;
  int _currentMinute = 0;
  int _currentSecond = 0;
  StreamSubscription<TimerState>? _timerBlocSubscription;

  @override
  void initState() {
    super.initState();
    final timer = context.read<TimerBloc>();
    _readTimer(timer.state);
    _timerBlocSubscription =
        timer.stream.listen((state) => setState(() => _readTimer(state)));
  }

  void _readTimer(TimerState state) {
    if (state is TimerRunInProgress ||
        state is TimerInitial ||
        state is TimerRunComplete) {
      final remaining = Duration(seconds: state.duration);
      _currentHour = remaining.inHours;
      _currentMinute = remaining.inMinutes.remainder(60);
      _currentSecond = remaining.inSeconds.remainder(60);
    }
  }

  @override
  void dispose() {
    _timerBlocSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      backgroundColor: AppTheme.colorsOf(context).surface,
      appBar: AppBar(
        backgroundColor: AppTheme.colorsOf(context).surface,
        surfaceTintColor: AppTheme.colorsOf(context).surface,
        foregroundColor: AppTheme.colorsOf(context).onSurface,
        centerTitle: true,
        title: Text(
          l10n.timerTitle,
          style: TextStyle(
                  color: AppTheme.colorsOf(context).onSurface,
                  fontSize: 20,
                  fontWeight: FontWeight.bold)
              .merge(Default_Theme.secondoryTextStyle),
        ),
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: _timerContent(l10n),
            ),
          ),
        ),
      ),
    );
  }

  Widget _timerContent(AppLocalizations l10n) =>
      BlocBuilder<TimerBloc, TimerState>(
        builder: (context, state) {
          return AnimatedSwitcher(
            duration: const Duration(milliseconds: 500),
            child: switch (state) {
              TimerInitial() => timerInitial(),
              TimerRunInProgress() => Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(
                            bottom: 60, left: 15, right: 15),
                        child: Text(
                          l10n.timerInterludeMessage,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                                  color: AppTheme.colorsOf(context)
                                      .onSurfaceVariant,
                                  fontSize: 25,
                                  fontWeight: FontWeight.bold)
                              .merge(Default_Theme.secondoryTextStyle),
                        ),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Expanded(
                              child: timerLabel(
                                  label: l10n.timerHours, time: _currentHour)),
                          Expanded(
                              child: timerLabel(
                                  label: l10n.timerMinutes,
                                  time: _currentMinute)),
                          Expanded(
                              child: timerLabel(
                                  label: l10n.timerSeconds,
                                  time: _currentSecond)),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 20, bottom: 20),
                        child: ElevatedButton(
                          onPressed: () {
                            context.read<TimerBloc>().add(const TimerStopped());
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.colorsOf(context).primary,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 20, vertical: 8),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(25),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Padding(
                                padding: EdgeInsets.only(right: 10),
                                child: Icon(
                                  MingCute.stop_circle_fill,
                                  color: AppTheme.colorsOf(context)
                                      .onSurfaceVariant,
                                  size: 40,
                                ),
                              ),
                              Flexible(
                                child: Text(
                                  l10n.timerStop,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                          color: AppTheme.colorsOf(context)
                                              .onSurfaceVariant,
                                          fontSize: 20,
                                          fontWeight: FontWeight.bold)
                                      .merge(Default_Theme.secondoryTextStyle),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              TimerRunPause() => Container(),
              TimerRunStopped() => timerInitial(),
              TimerRunComplete() => Center(
                    child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(
                          bottom: 60, left: 10, right: 10),
                      child: Text(
                        l10n.timerFinishedMessage,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            color: AppTheme.colorsOf(context).primary,
                            fontSize: 40,
                            fontFamily: "Unageo",
                            fontWeight: FontWeight.bold),
                      ),
                    ),
                    ElevatedButton(
                      onPressed: () {
                        context.read<TimerBloc>().add(const TimerReset());
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.colorsOf(context).primary,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 20, vertical: 8),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                      ),
                      child: Text(
                        l10n.timerGotIt,
                        style: TextStyle(
                                color:
                                    AppTheme.colorsOf(context).onSurfaceVariant,
                                fontSize: 15,
                                fontWeight: FontWeight.bold)
                            .merge(Default_Theme.secondoryTextStyle),
                      ),
                    ),
                  ],
                )),
            },
          );
        },
      );

  Widget timerInitial() {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Row(
          children: [
            Expanded(
                child: _timerPicker(l10n.timerHours, _currentHour, 23,
                    (value) => setState(() => _currentHour = value))),
            Expanded(
                child: _timerPicker(l10n.timerMinutes, _currentMinute, 59,
                    (value) => setState(() => _currentMinute = value))),
            Expanded(
                child: _timerPicker(l10n.timerSeconds, _currentSecond, 59,
                    (value) => setState(() => _currentSecond = value))),
          ],
        ),
        Padding(
          padding: const EdgeInsets.all(8.0),
          child: ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.colorsOf(context).primary,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
            ),
            onPressed: () {
              if (_currentHour != 0 ||
                  _currentMinute != 0 ||
                  _currentSecond != 0) {
                context.read<TimerBloc>().add(TimerStarted(
                    duration: (_currentHour * 3600) +
                        (_currentMinute * 60) +
                        _currentSecond));
              } else {
                SnackbarService.showMessage(l10n.timerSetTimeError,
                    duration: const Duration(seconds: 1));
              }
            },
            child: Text(
              l10n.timerStart,
              textAlign: TextAlign.center,
              style: TextStyle(
                      color: AppTheme.colorsOf(context).onSurface,
                      fontSize: 20,
                      fontWeight: FontWeight.bold)
                  .merge(Default_Theme.secondoryTextStyle),
            ),
          ),
        ),
      ],
    );
  }

  Widget _timerPicker(
      String label, int value, int maxValue, ValueChanged<int> onChanged) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        children: [
          _unitLabel(label),
          const SizedBox(height: 8),
          MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3,
            child: NumberPicker(
              minValue: 0,
              maxValue: maxValue,
              itemHeight: 80,
              zeroPad: true,
              infiniteLoop: true,
              value: value,
              textStyle: TextStyle(
                      color: AppTheme.colorsOf(context).onSurfaceVariant,
                      fontSize: 20)
                  .merge(Default_Theme.secondoryTextStyle),
              selectedTextStyle: TextStyle(
                      color: AppTheme.colorsOf(context).onSurfaceVariant,
                      fontSize: 32)
                  .merge(Default_Theme.secondoryTextStyleMedium),
              decoration: BoxDecoration(
                color: AppTheme.colorsOf(context)
                    .onSurfaceVariant
                    .withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(16),
              ),
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }

  Widget _unitLabel(String label) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(label,
            style: TextStyle(
                    color: AppTheme.colorsOf(context).onSurfaceVariant,
                    fontSize: 25)
                .merge(Default_Theme.secondoryTextStyleMedium)),
      );

  Widget timerLabel({required String label, required int time}) {
    return Padding(
      padding: const EdgeInsets.all(8.0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _unitLabel(label),
          Container(
            width: 90,
            height: 80,
            decoration: BoxDecoration(
              shape: BoxShape.rectangle,
              color: AppTheme.colorsOf(context)
                  .onSurfaceVariant
                  .withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(16),
              // border: Border.all(color: Default_Theme.primaryColor2),
            ),
            padding: const EdgeInsets.all(8),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(time.toString().padLeft(2, '0'),
                  style: TextStyle(
                          color: AppTheme.colorsOf(context).onSurfaceVariant,
                          fontSize: 35)
                      .merge(Default_Theme.secondoryTextStyleMedium)),
            ),
          ),
        ],
      ),
    );
  }
}

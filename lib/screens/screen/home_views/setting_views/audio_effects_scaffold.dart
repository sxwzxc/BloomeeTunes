import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/widgets/scroll_edge.dart';
import 'package:flutter/material.dart';

import 'settings_pane.dart';

class AudioEffectsScaffold extends StatelessWidget {
  final String title;
  final Widget body;
  final List<Widget> actions;
  const AudioEffectsScaffold(
      {super.key,
      required this.title,
      required this.body,
      this.actions = const []});

  @override
  Widget build(BuildContext context) => Scaffold(
        extendBodyBehindAppBar: SettingsPane.maybeOf(context) == null,
        backgroundColor: AppTheme.colorsOf(context).surface,
        appBar: SettingsPane.appBar(context, title, actions: actions) ??
            ScrollEdgeAppBar(
              context,
              leadingWidth: 64,
              leading: const Padding(
                  padding: EdgeInsets.only(left: 12), child: BackButton()),
              title: Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.secondoryTextStyleMedium.copyWith(
                    color: AppTheme.colorsOf(context).onSurface,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0,
                  )),
              actions: actions,
            ),
        body: ScrollEdgeBody(
          builder: (_) => SafeArea(top: false, child: body),
        ),
      );
}

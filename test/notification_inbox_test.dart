import 'dart:convert';

import 'package:Bloomee/blocs/notification/notification_cubit.dart';
import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home_views/notification_view.dart';
import 'package:Bloomee/screens/widgets/feed_card.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/feed/feed_item.dart';
import 'package:Bloomee/services/feed/feed_rules.dart';
import 'package:Bloomee/services/feed/feed_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

/// Settings in memory instead of Isar.
class _Settings implements SettingsDAO {
  final strings = <String, String>{};
  final bools = <String, bool>{};

  @override
  Future<String?> getSettingStr(String key, {String? defaultValue}) async =>
      strings[key] ?? defaultValue;
  @override
  Future<void> putSettingStr(String key, String value) async =>
      strings[key] = value;
  @override
  Future<bool?> getSettingBool(String key, {bool? defaultValue}) async =>
      bools[key] ?? defaultValue;
  @override
  Future<void> putSettingBool(String key, bool value) async =>
      bools[key] = value;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _feed = {
  'items': [
    {
      'id': 'store',
      'kind': 'app',
      'home': true,
      'title': {'en': 'Bloomee is on the Store', 'de': 'Bloomee im Store'},
      'body': 'Automatic updates.',
      'action': {'label': 'Get it', 'url': 'https://example.com/store'},
    },
    {'id': 'form', 'kind': 'form', 'home': true, 'title': 'Join the beta'},
    {'id': 'draft', 'draft': true, 'title': 'Not live yet'},
    {
      'id': 'android',
      'platforms': ['android'],
      'title': 'Android only'
    },
  ]
};

class _InMemoryFeed implements FeedService {
  @override
  bool get isPreviewSource => false;

  @override
  Future<List<FeedItem>> cached() async => FeedItem.parseFeed(_feed);

  @override
  Future<List<FeedItem>?> refresh({bool force = false}) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Settings settings;
  final now = DateTime.utc(2026, 12, 10);

  setUp(() {
    settings = _Settings()
      // Installed a while ago, so Home may show a card.
      ..strings[SettingKeys.feedMemory] = jsonEncode(
          FeedMemory(firstRun: now.subtract(const Duration(days: 5))).toJson());
  });

  NotificationCubit cubit({String? update}) => NotificationCubit(
        settingsDao: settings,
        feed: _InMemoryFeed(),
        now: () => now,
        audience: () async => const FeedAudience(
            platform: 'windows', storeBuild: false, appVersion: '3.1.1'),
        checkUpdate: () async => update,
        startDelay: Duration.zero,
      );

  Future<NotificationCubit> ready(WidgetTester tester, {String? update}) async {
    final c = cubit(update: update);
    addTearDown(c.close);
    await tester.pump(); // Finish loading the in-memory feed and settings.
    await tester.pump(Duration.zero); // Fire the deferred update/refresh timer.
    expect(c.state.items.map((item) => item.id), ['store', 'form']);
    expect(c.state.update, update);
    return c;
  }

  Widget app(NotificationCubit c, Widget child) => BlocProvider.value(
        value: c,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: child),
        ),
      );

  testWidgets('inbox lists the update and live entries, then marks seen',
      (tester) async {
    final c = await ready(tester, update: '3.2.0+90');
    expect(c.state.unread, 3, reason: 'update + two live entries');

    await tester.pumpWidget(app(c, const NotificationView()));
    await tester.pumpAndSettle();

    expect(find.text('Bloomee 3.2.0+90 is available'), findsOneWidget);
    expect(find.text('Bloomee is on the Store'), findsOneWidget);
    expect(find.text('Join the beta'), findsOneWidget);
    expect(find.text('Not live yet'), findsNothing, reason: 'draft');
    expect(find.text('Android only'), findsNothing, reason: 'other platform');
    expect(find.text('Get it'), findsOneWidget);
    expect(find.text('New'), findsNWidgets(3));
    expect(c.state.unread, 0, reason: 'opening the inbox marks it seen');

    // Dismiss "Join the beta".
    final card = find.ancestor(
        of: find.text('Join the beta'), matching: find.byType(FeedCard));
    await tester
        .tap(find.descendant(of: card, matching: find.byTooltip('Dismiss')));
    await tester.pumpAndSettle();
    expect(find.text('Join the beta'), findsNothing);
    expect(
        FeedMemory.fromJson(
                jsonDecode(settings.strings[SettingKeys.feedMemory]!))
            .dismissed,
        {'form'});

    // Preview shows the draft (debug builds only).
    expect(c.canPreview, isTrue);
    await tester.tap(find.byTooltip('Preview drafts'));
    await tester.pumpAndSettle();
    expect(find.text('Not live yet'), findsOneWidget);
    expect(find.text('Draft'), findsOneWidget);
  });

  testWidgets('Home cards come one at a time, the next right after closing',
      (tester) async {
    final c = await ready(tester);
    await tester.pumpWidget(app(c, const HomeFeedCard()));
    await tester.pumpAndSettle();
    expect(find.text('Bloomee is on the Store'), findsOneWidget);

    expect(find.text('Join the beta'), findsNothing, reason: 'one at a time');

    await tester.tap(find.byTooltip('Dismiss'));
    await tester.pump();
    expect(c.state.homeCard?.id, 'form', reason: 'the queue has advanced');
    expect(find.text('Bloomee is on the Store'), findsNothing);
    expect(find.text('Join the beta'), findsOneWidget, reason: 'next in line');
    expect(find.byTooltip('Dismiss'), findsOneWidget);
    expect(c.state.items.map((i) => i.id), contains('store'),
        reason: 'still in the inbox');

    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Dismiss'));
    await tester.pump();
    expect(find.text('Join the beta'), findsNothing);
    expect(find.byTooltip('Dismiss'), findsNothing);
    expect(c.state.homeCard, isNull, reason: 'queue empty');
    await tester.pumpAndSettle();

    await c.setShowOnHome(false);
    expect(settings.bools[SettingKeys.feedOnHome], isFalse);
  });

  testWidgets('entries follow the app language', (tester) async {
    final c = await ready(tester);
    await tester.pumpWidget(BlocProvider.value(
      value: c,
      child: const MaterialApp(
        locale: Locale('de'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: NotificationView(),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Bloomee im Store'), findsOneWidget);
    expect(find.text('Join the beta'), findsOneWidget, reason: 'English');
  });
}

// The AI menu on the now playing screen.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:pinepods_mobile/bloc/podcast/audio_bloc.dart';
import 'package:pinepods_mobile/bloc/settings/settings_bloc.dart';
import 'package:pinepods_mobile/entities/app_settings.dart';
import 'package:pinepods_mobile/entities/episode.dart';
import 'package:pinepods_mobile/l10n/app_localizations.dart';
import 'package:pinepods_mobile/services/ask/ask_service.dart';
import 'package:pinepods_mobile/services/global_services.dart';
import 'package:pinepods_mobile/services/pinepods/pinepods_audio_service.dart';
import 'package:pinepods_mobile/services/pinepods/pinepods_service.dart';
import 'package:pinepods_mobile/ui/pinepods/player_ai.dart';
import 'package:provider/provider.dart';
import 'package:rxdart/rxdart.dart';

import '../../support/factories.dart';

class _Audio extends Mock implements PinepodsAudioService {}

class _Bloc extends Mock implements AudioBloc {}

class _Settings extends Mock implements SettingsBloc {}

void main() {
  late Map<String, Object?> status;
  Map<String, Object?>? transcript;
  late List<http.Request> sent;

  Future<http.Response> answer(http.Request r) async {
    sent.add(r);
    final has = transcript?['status'] == 'complete';
    final Object body = switch (r.url.path.split('/').last) {
      'ai_status' => status,
      'get_episode_metadata' => {
          'episode': {'episodeid': 7, 'episodetitle': 'Bread at home', 'podcastname': 'Kitchen Talk', 'is_youtube': false}
        },
      'episode_transcript' => {'transcript': transcript, 'uploaded': null},
      'episode_skip_segments' => {'segments': []},
      'summary' || 'chapters' => {'status': has ? 'none' : 'no_transcript'},
      _ => const {},
    };
    return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json; charset=utf-8'});
  }

  setUp(() {
    sent = [];
    transcript = null;
    status = {
      'enabled': true,
      'available': true,
      'connected': true,
      'transcription_ready': true,
      'ad_removal_ready': true,
      'ask_ready': true,
      'ask_remote': false,
    };
    AskService.instance.feature.value = const AskFeature();
  });
  tearDown(GlobalServices.clear);

  void testMenu(String name, Future<void> Function(WidgetTester) body) => testWidgets(
      name, (tester) => http.runWithClient(() => body(tester), () => MockClient(answer)));

  Future<void> show(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 3200);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final audio = _Audio();
    when(() => audio.currentEpisodeId).thenReturn(7);
    when(() => audio.isYoutube).thenReturn(false);
    GlobalServices.initialize(
      pinepodsAudioService: audio,
      pinepodsService: PinepodsService(client: MockClient(answer))..setCredentials('https://pods.example.com', 'key-1'),
    );
    await AskService.instance.signIn('https://pods.example.com', 'key-1');
    final bloc = _Bloc();
    final playing = BehaviorSubject<Episode?>.seeded(buildEpisode());
    when(() => bloc.nowPlaying).thenAnswer((_) => playing);
    final settings = _Settings();
    when(() => settings.currentSettings).thenReturn(AppSettings.sensibleDefaults().copyWith(pinepodsUserId: 3));
    await tester.pumpWidget(MultiProvider(
      providers: [Provider<AudioBloc>.value(value: bloc), Provider<SettingsBloc>.value(value: settings)],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(children: [
              PlayerAiButton(
                color: Colors.black,
                onOpen: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => SizedBox(height: 900, child: PlayerAiMenu(controller: ScrollController())),
                ),
              ),
            ]),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester) => tester.pumpWidget(const SizedBox());

  testMenu('makes a transcript, then offers what comes from it', (tester) async {
    await show(tester);
    await tester.tap(find.byTooltip('AI Features'));
    await tester.pumpAndSettle();
    expect(find.text('Bread at home'), findsOneWidget);
    expect(find.textContaining('Make a transcript first'), findsOneWidget);
    expect(find.text('Detect ads'), findsOneWidget);
    expect(find.text('Upload transcript'), findsNothing);
    expect(find.text('Make chapters'), findsNothing);

    await tester.tap(find.text('Transcribe'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(sent.any((r) => r.url.path.endsWith('/transcribe_episode')), isTrue);
    expect(find.text('Transcribing…'), findsOneWidget);

    transcript = {'source': 'ai', 'status': 'running'};
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Transcribing…'), findsOneWidget);

    transcript = {'source': 'ai', 'status': 'complete', 'full_text': 'Hello'};
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Transcribing…'), findsNothing);
    expect(find.textContaining('Make a transcript first'), findsNothing);
    for (final label in ['Make chapters', 'Summarise', 'Ask about this episode']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    await close(tester);
  });

  testMenu('says so when the transcript fails', (tester) async {
    transcript = {'source': 'ai', 'status': 'running'};
    await show(tester);
    await tester.tap(find.byTooltip('AI Features'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    transcript = {'source': 'ai', 'status': 'failed'};
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.textContaining("couldn't be made"), findsOneWidget);
    expect(find.text('Transcribe'), findsOneWidget);
    await close(tester);
  });

  testMenu('there is no button without AI', (tester) async {
    status = {'enabled': false, 'available': false};
    await show(tester);
    expect(find.byTooltip('AI Features'), findsNothing);
    await close(tester);
  });
}

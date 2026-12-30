// The AI menu of the full-screen player: what the episode page has for the playing episode, or how
// to get it.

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
import 'package:pinepods_mobile/entities/pinepods_episode.dart';
import 'package:pinepods_mobile/entities/sleep.dart';
import 'package:pinepods_mobile/l10n/app_localizations.dart';
import 'package:pinepods_mobile/services/ask/ask_service.dart';
import 'package:pinepods_mobile/services/audio/audio_player_service.dart';
import 'package:pinepods_mobile/services/global_services.dart';
import 'package:pinepods_mobile/services/nowplaying/nowplaying_service.dart';
import 'package:pinepods_mobile/services/pinepods/pinepods_audio_service.dart';
import 'package:pinepods_mobile/services/pinepods/pinepods_service.dart';
import 'package:pinepods_mobile/ui/podcast/now_playing.dart';
import 'package:pinepods_mobile/ui/widgets/transcript_hit_card.dart';
import 'package:provider/provider.dart';
import 'package:rxdart/rxdart.dart';

import '../../support/factories.dart';
import '../../support/fakes.dart';

class _MockSettingsBloc extends Mock implements SettingsBloc {}

class _FakeNowPlaying extends Fake implements NowPlayingService {
  @override
  final devices = ValueNotifier<List<NowPlayingDevice>>(const []);
  @override
  final lastCommandError = ValueNotifier<String?>(null);
  @override
  bool get hasLocalPlayback => true;
}

class _FakeAudio extends Fake implements PinepodsAudioService {
  @override
  int? currentEpisodeId = 7;
  @override
  int? get currentPodcastId => 3;
  @override
  bool get isYoutube => false;
  @override
  final ValueNotifier<List<TranscriptCue>> transcriptCues = ValueNotifier(const []);

  @override
  final ValueNotifier<List<({double start, double end})>> skippedAds = ValueNotifier(const []);

  int chapters = 0, transcripts = 0;
  final playedFrom = <double>[];

  @override
  Future<void> refreshChapters(PinepodsEpisode episode, int userId) async => chapters++;
  @override
  Future<void> refreshTranscript(PinepodsEpisode episode, int userId) async => transcripts++;
  @override
  Future<void> playFrom(PinepodsEpisode episode, double seconds) async => playedFrom.add(seconds);
}

class _Api extends PinepodsService {
  _Api(http.Client client) : super(client: client);

  @override
  Future<PinepodsEpisode?> getEpisodeMetadata(int episodeId, int userId,
          {bool isYoutube = false, bool personEpisode = false}) async =>
      buildPinepodsEpisode(episodeId: episodeId);
}

void main() {
  late Map<String, Object?> status;
  Object? transcript;
  late Map<String, Object?> chapters;
  late List<String> posted;
  late _FakeAudio audio;
  late Episode playing;

  setUp(() {
    status = {'available': true, 'transcription_ready': true, 'ad_removal_ready': true, 'ask_ready': true};
    transcript = null;
    chapters = {'status': 'no_transcript'};
    posted = [];
    audio = _FakeAudio();
    playing = buildEpisode();
    AskService.instance.feature.value = const AskFeature();
  });

  Future<http.Response> handle(http.Request r) async {
    final path = r.url.path;
    if (r.method == 'POST') posted.add(path.split('/').last);
    final body = switch (path.split('/').last) {
      'ai_status' => status,
      'episode_transcript' => {'transcript': transcript, 'uploaded': null},
      'episode_skip_segments' => {'segments': [], 'ad_audio': null},
      'chapters' => chapters,
      'summary' => {'status': transcript == null ? 'no_transcript' : 'none'},
      _ => const <String, Object?>{},
    };
    return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json; charset=utf-8'});
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(360 * 3, 780 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final player = MockAudioPlayerService();
    when(() => player.videoState).thenAnswer((_) => BehaviorSubject.seeded(const VideoState(hasVideo: false)));
    when(() => player.playingState).thenAnswer((_) => BehaviorSubject.seeded(AudioState.playing));
    when(() => player.episodeEvent).thenAnswer((_) => BehaviorSubject<Episode?>.seeded(playing));
    when(() => player.playbackSpeed).thenAnswer((_) => BehaviorSubject.seeded(1.0));
    when(() => player.playbackError).thenAnswer((_) => const Stream<int>.empty());
    when(() => player.sleepStream).thenAnswer((_) => const Stream<Sleep>.empty());
    when(() => player.playPosition).thenAnswer((_) => BehaviorSubject.seeded(PositionState(
        position: const Duration(minutes: 1), length: const Duration(minutes: 10), percentage: 10)));
    GlobalServices.initialize(
      pinepodsAudioService: audio,
      pinepodsService: _Api(MockClient(handle))..setCredentials('https://pods.test', 'key'),
      nowPlayingService: _FakeNowPlaying(),
    );
    await AskService.instance.signIn('https://pods.test', 'key');
    final settings = _MockSettingsBloc();
    when(() => settings.currentSettings).thenReturn(AppSettings.sensibleDefaults().copyWith(pinepodsUserId: 3));
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<AudioBloc>.value(value: AudioBloc(audioPlayerService: player)),
        Provider<SettingsBloc>.value(value: settings),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Roboto'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Builder(
          builder: (context) => TextButton(onPressed: () => showNowPlaying(context), child: const Text('open')),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await settle(tester);
  }

  void testMenu(String name, Future<void> Function(WidgetTester tester) body) => testWidgets(
        name,
        (tester) => http.runWithClient(() async {
          await body(tester);
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 1));
        }, () => MockClient(handle)),
      );

  testMenu('without AI on the server the menu says how to get it', (tester) async {
    status = {'available': false};
    await open(tester);
    await tester.tap(find.text('AI'));
    await settle(tester);
    expect(find.textContaining("AI isn't set up"), findsOneWidget);
    expect(find.text('Transcribe'), findsNothing);
  });

  testMenu('transcription alone can be used', (tester) async {
    status = {'available': true, 'transcription_ready': true, 'ask_ready': false};
    await open(tester);
    await tester.tap(find.text('AI'));
    await settle(tester);
    expect(find.textContaining("AI isn't set up"), findsNothing);
    expect(find.text('Transcribe'), findsOneWidget);
  });

  testMenu('an untracked episode has no button', (tester) async {
    audio.currentEpisodeId = null;
    await open(tester);
    expect(find.text('AI'), findsNothing);
  });

  testMenu('a transcript that fails says so and can be tried again', (tester) async {
    await open(tester);
    await tester.tap(find.text('AI'));
    await settle(tester);
    await tester.tap(find.text('Transcribe'));
    await settle(tester);
    transcript = {'source': 'whisper', 'status': 'failed'};
    await tester.pump(const Duration(seconds: 10));
    await settle(tester);
    expect(find.text('Transcribing…'), findsNothing);
    expect(find.textContaining("couldn't be made"), findsOneWidget);
    await tester.tap(find.text('Transcribe'));
    await settle(tester);
    expect(posted.where((p) => p == 'transcribe_episode'), hasLength(2));
  });

  testMenu('transcribing there brings the chapters, also to the player', (tester) async {
    await open(tester);
    await tester.tap(find.text('AI'));
    await settle(tester);
    expect(find.text('Detect ads'), findsOneWidget);
    expect(find.text('Make chapters'), findsNothing);
    expect((audio.transcripts, audio.chapters), (1, 1));

    await tester.tap(find.text('Transcribe'));
    await settle(tester);
    expect(posted, contains('transcribe_episode'));
    expect(find.textContaining('Transcription queued').hitTestable(), findsOneWidget,
        reason: 'above the player, not behind it');
    expect(find.text('Transcribing…'), findsOneWidget);

    transcript = {'source': 'whisper', 'status': 'running'};
    await tester.pump(const Duration(seconds: 10));
    await settle(tester);
    expect(find.text('Transcribing…'), findsOneWidget);

    transcript = {
      'source': 'whisper',
      'status': 'complete',
      'segments': jsonEncode([
        {'start': 1.0, 'end': 4.0, 'text': 'Good morning.'}
      ]),
    };
    chapters = {
      'status': 'ready',
      'chapters': [
        {'title': 'Wrong number calls', 'startTime': 83.0}
      ],
    };
    await tester.pump(const Duration(seconds: 10));
    await settle(tester);
    expect(find.text('Transcribing…'), findsNothing);
    expect(find.text('Re-transcribe'), findsOneWidget);
    expect((audio.transcripts, audio.chapters), (2, 2));

    await tester.drag(find.text('Upload transcript'), const Offset(0, -300));
    await settle(tester);
    await tester.tap(find.byType(MomentButton));
    await tester.pump();
    expect(audio.playedFrom, [83.0]);
  });
}

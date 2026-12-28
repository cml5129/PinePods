// A clip plays by itself: the episode pauses for it and carries on afterwards.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:pinepods_mobile/entities/listening_note.dart';
import 'package:pinepods_mobile/services/audio/audio_player_service.dart';
import 'package:pinepods_mobile/services/notes/clip_preview.dart';
import 'package:rxdart/rxdart.dart';

import '../../support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.pinepods/clip_preview');
  const clip = ListeningNote(clientId: 'a', item: NoteItem.episode, episodeId: 3, start: 10, end: 20, title: 'T');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  late MockAudioPlayerService player;
  late BehaviorSubject<AudioState> state;

  Future<void> native(String method, [Object? arguments]) => messenger.handlePlatformMessage(
      channel.name, channel.codec.encodeMethodCall(MethodCall(method, arguments)), (_) {});

  ClipPreview preview({ClipSource? source = (url: 'https://a.test/e.mp3', isLocal: false, mimeType: 'audio/mp4')}) =>
      ClipPreview(source: (_, __) async => source);

  setUp(() {
    calls = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    state = BehaviorSubject.seeded(AudioState.playing);
    player = MockAudioPlayerService();
    when(() => player.playingState).thenAnswer((_) => state);
    when(() => player.pause()).thenAnswer((_) async => state.add(AudioState.pausing));
    when(() => player.play()).thenAnswer((_) async => state.add(AudioState.playing));
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('plays only the clip, then the episode goes on', () async {
    final p = preview();
    await p.play(clip, 10, 20, player);
    expect(calls.map((c) => c.method), ['play']);
    expect(calls.single.arguments, {'url': 'https://a.test/e.mp3', 'isLocal': false, 'mimeType': 'audio/mp4', 'start': 10.0, 'end': 20.0});
    verify(() => player.pause()).called(1);
    verifyNever(() => player.play());

    await native('position', 12.5);
    expect(p.positionOf(clip), 12.5);

    await native('ended');
    expect(p.playing, isNull);
    expect(p.positionOf(clip), isNull);
    verify(() => player.play()).called(1);
  });

  test('a paused episode stays paused', () async {
    state.add(AudioState.pausing);
    final p = preview();
    await p.play(clip, 10, 20, player);
    await p.stop();
    expect(calls.map((c) => c.method), ['play', 'stop']);
    verifyNever(() => player.pause());
    verifyNever(() => player.play());
  });

  test('starting the episode again stops the clip', () async {
    final p = preview();
    await p.play(clip, 10, 20, player);
    await pumpEventQueue();
    state.add(AudioState.playing);
    await pumpEventQueue();
    expect(p.playing, isNull);
    expect(calls.last.method, 'stop');
    verifyNever(() => player.play());
  });

  test('the episode stays quiet after headphones are pulled out', () async {
    final p = preview();
    await p.play(clip, 10, 20, player);
    await native('interrupted');
    expect(p.playing, isNull);
    verifyNever(() => player.play());
  });

  test('the episode stays paused from one clip to the next', () async {
    const other = ListeningNote(clientId: 'b', item: NoteItem.episode, episodeId: 3, start: 30, end: 40, title: 'T');
    final p = preview();
    await p.play(clip, 10, 20, player);
    await p.play(other, 30, 40, player);
    await pumpEventQueue();
    expect(p.playing, 'b');
    expect(calls.map((c) => c.method), ['play', 'stop', 'play']);
    verifyNever(() => player.play());

    await native('ended');
    verify(() => player.play()).called(1);
  });

  group('clips one after another', () {
    ListeningNote clipOf(String id, double start, {bool available = true}) => ListeningNote(
        clientId: id, item: NoteItem.episode, episodeId: 3, start: start, end: start + 5, title: id, available: available);

    List<Object?> starts() => [for (final c in calls) if (c.method == 'play') (c.arguments as Map)['start']];

    test('play straight through, and then the episode goes on', () async {
      final p = preview();
      await p.playAll([clipOf('a', 10), clipOf('gone', 20, available: false), clipOf('b', 30)], player);
      expect((p.playing, p.playingAll), ('a', true));
      await native('ended');
      await pumpEventQueue();
      expect(p.playing, 'b');
      expect(starts(), [10.0, 30.0]);
      verifyNever(() => player.play());

      await native('ended');
      await pumpEventQueue();
      expect((p.playing, p.playingAll), (null, false));
      verify(() => player.pause()).called(1);
      verify(() => player.play()).called(1);
    });

    test('can be skipped and stopped', () async {
      final p = preview();
      await p.playAll([clipOf('a', 10), clipOf('b', 30), clipOf('c', 50)], player);
      await p.next();
      expect(p.playing, 'b');
      await p.stop();
      await pumpEventQueue();
      expect((p.playing, p.playingAll), (null, false));
      expect(starts(), [10.0, 30.0]);
      verify(() => player.play()).called(1);
    });

    test('pass over what cannot be played, and say so once', () async {
      var skipped = 0;
      final p = ClipPreview(
          source: (clip, _) async => clip.clientId == 'b' ? (url: 'https://a.test/e.mp3', isLocal: false, mimeType: null) : null);
      await p.playAll([clipOf('a', 10), clipOf('b', 30), clipOf('c', 50)], player, onSkipped: () => skipped++);
      expect(p.playing, 'b');
      expect(skipped, 0);
      await native('ended');
      await pumpEventQueue();
      expect((p.playing, skipped), (null, 1));
      expect(starts(), [30.0]);
      verify(() => player.play()).called(1);
    });

    test('end when headphones are pulled out or another clip is picked', () async {
      final p = preview();
      await p.playAll([clipOf('a', 10), clipOf('b', 30)], player);
      await native('interrupted');
      await pumpEventQueue();
      expect((p.playing, p.playingAll), (null, false));

      await p.playAll([clipOf('a', 10), clipOf('b', 30)], player);
      await p.play(clip, 10, 20, player);
      await native('ended');
      await pumpEventQueue();
      expect(p.playing, isNull);
    });
  });

  test('says when a clip cannot be played', () async {
    var failed = 0;
    await preview(source: null).play(clip, 10, 20, player, onFailed: () => failed++);
    expect(failed, 1);
    expect(calls, isEmpty);
    verifyNever(() => player.pause());

    final p = preview();
    await p.play(clip, 10, 20, player, onFailed: () => failed++);
    await native('failed');
    expect(failed, 2);
    verify(() => player.play()).called(1);
  });
}

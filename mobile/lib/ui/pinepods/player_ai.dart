// The AI menu on the now playing screen: what the episode page offers (transcript, ads, summary,
// questions, chapters) for the episode that's playing.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pinepods_mobile/bloc/podcast/audio_bloc.dart';
import 'package:pinepods_mobile/bloc/settings/settings_bloc.dart';
import 'package:pinepods_mobile/entities/episode.dart';
import 'package:pinepods_mobile/entities/listening_note.dart';
import 'package:pinepods_mobile/entities/pinepods_episode.dart';
import 'package:pinepods_mobile/l10n/L.dart';
import 'package:pinepods_mobile/services/ask/ask_service.dart';
import 'package:pinepods_mobile/services/global_services.dart';
import 'package:pinepods_mobile/services/pinepods/pinepods_service.dart';
import 'package:pinepods_mobile/ui/icons/phosphor_icons.dart';
import 'package:pinepods_mobile/ui/pinepods/ask.dart';
import 'package:pinepods_mobile/ui/pinepods/episode_ai_section.dart';
import 'package:pinepods_mobile/ui/pinepods/listening_notes.dart';
import 'package:provider/provider.dart';

/// Opens the menu. Not there unless the server has AI to offer for what's playing.
class PlayerAiButton extends StatefulWidget {
  final Color color;
  final VoidCallback onOpen;

  const PlayerAiButton({super.key, required this.color, required this.onOpen});

  @override
  State<PlayerAiButton> createState() => _PlayerAiButtonState();
}

class _PlayerAiButtonState extends State<PlayerAiButton> {
  AiStatus _status = const AiStatus();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    unawaited(AskService.instance.refresh());
    try {
      final status = await GlobalServices.pinepodsService?.getAiStatus();
      if (mounted && status != null) setState(() => _status = status);
    } catch (_) {
      // Signed out.
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<AskFeature>(
        valueListenable: AskService.instance.feature,
        builder: (context, ask, _) {
          final offers = _status.available && (_status.transcriptionReady || _status.adRemovalReady || ask.ready);
          if (!offers || playingNoteTarget() == null) return const SizedBox.shrink();
          return IconButton(
            tooltip: L.of(context)!.ai_features_title,
            visualDensity: VisualDensity.compact,
            icon: Icon(PhosphorIconsRegular.sparkle, color: widget.color, size: 24),
            onPressed: widget.onOpen,
          );
        },
      );
}

class PlayerAiMenu extends StatefulWidget {
  final ScrollController controller;

  const PlayerAiMenu({super.key, required this.controller});

  @override
  State<PlayerAiMenu> createState() => _PlayerAiMenuState();
}

class _PlayerAiMenuState extends State<PlayerAiMenu> {
  StreamSubscription<Episode?>? _playing;
  NoteTarget? _target;
  PinepodsEpisode? _episode;
  bool _failed = false;
  bool? _hasTranscript;

  bool get _feedHasTranscript =>
      Provider.of<AudioBloc>(context, listen: false).nowPlaying?.valueOrNull?.hasTranscripts ?? false;

  int? get _userId => Provider.of<SettingsBloc>(context, listen: false).currentSettings.pinepodsUserId;

  @override
  void initState() {
    super.initState();
    // Goes along when the next episode starts.
    _playing = Provider.of<AudioBloc>(context, listen: false).nowPlaying?.listen((_) {
      if (playingNoteTarget() != _target) unawaited(_load());
    });
    unawaited(_load());
  }

  @override
  void dispose() {
    _playing?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final target = _target = playingNoteTarget();
    final userId = _userId;
    if (mounted) {
      setState(() {
        _episode = null;
        _failed = false;
        _hasTranscript = null;
      });
    }
    PinepodsEpisode? episode;
    try {
      if (target != null && userId != null) {
        episode = await GlobalServices.pinepodsService
            ?.getEpisodeMetadata(target.id, userId, isYoutube: target.isYoutube);
      }
    } catch (_) {}
    if (!mounted || target != _target) return;
    setState(() {
      _episode = episode;
      _failed = episode == null;
    });
  }

  void _playFrom(double seconds) {
    final episode = _episode;
    if (episode == null) return;
    unawaited(() async {
      try {
        await GlobalServices.pinepodsAudioService?.playFrom(episode, seconds);
      } catch (e) {
        if (mounted) _say(L.current.failed_to_jump_to_timestamp(e.toString()));
      }
    }());
  }

  void _say(String message) => _messenger.currentState?.showSnackBar(SnackBar(content: Text(message)));

  final _messenger = GlobalKey<ScaffoldMessengerState>();

  @override
  Widget build(BuildContext context) {
    // Its own messenger: messages on the screen below would be behind the sheet.
    return ScaffoldMessenger(
      key: _messenger,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: ListView(
          controller: widget.controller,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          children: _content(context),
        ),
      ),
    );
  }

  List<Widget> _content(BuildContext context) {
    final l = L.of(context)!;
    final theme = Theme.of(context);
    final episode = _episode;
    final userId = _userId;
    final service = GlobalServices.pinepodsService;
    if (_failed) {
      return [
        const SizedBox(height: 24),
        Text(l.ask_request_failed, textAlign: TextAlign.center),
        Center(child: TextButton(onPressed: _load, child: Text(l.retry))),
      ];
    }
    if (episode == null || userId == null || service == null) {
      return const [Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))];
    }
    final audio = GlobalServices.pinepodsAudioService;
    final id = episode.episodeId;
    // What is made from a transcript asks again whether it can be, once there is one.
    final has = _hasTranscript ?? false;
    return [
      Text(episode.episodeTitle, style: theme.textTheme.bodyMedium!.copyWith(color: theme.hintColor)),
      EpisodeAiSection(
        key: ValueKey('ai-$id'),
        episode: episode,
        userId: userId,
        pinepodsService: service,
        showUpload: false,
        onTranscript: (has) => setState(() => _hasTranscript = has),
        onSeek: (position) async => _playFrom(position.inSeconds.toDouble()),
        onSegmentsChanged: () async {
          final podcastId = episode.podcastId ?? audio?.currentPodcastId;
          if (podcastId == null || playingNoteTarget() != _target) return;
          await audio?.refreshSkipSegments(id, userId, podcastId, isYoutube: episode.isYoutube);
        },
      ),
      if (!episode.isYoutube) ...[
        if (_hasTranscript == false && !_feedHasTranscript)
          AskOnly(
            builder: (context, _) => Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(l.ask_needs_transcript, style: theme.textTheme.bodySmall),
            ),
          ),
        EpisodeSummarySection(
          key: ValueKey('summary-$id-$has'),
          episodeId: id,
          title: episode.episodeTitle,
          onPlayFrom: _playFrom,
        ),
        EpisodeChaptersSection(
          key: ValueKey('chapters-$id-$has'),
          episodeId: id,
          onPlayFrom: _playFrom,
          onMade: () => unawaited(audio?.refreshChapters(episode, userId) ?? Future<void>.value()),
        ),
      ],
    ];
  }
}

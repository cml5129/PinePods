// The AI menu of the full-screen player: the episode page's AI buttons, for what is playing.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pinepods_mobile/bloc/settings/settings_bloc.dart';
import 'package:pinepods_mobile/entities/pinepods_episode.dart';
import 'package:pinepods_mobile/l10n/L.dart';
import 'package:pinepods_mobile/services/ask/ask_service.dart';
import 'package:pinepods_mobile/services/global_services.dart';
import 'package:pinepods_mobile/ui/pinepods/ask.dart';
import 'package:pinepods_mobile/ui/pinepods/episode_ai_section.dart';
import 'package:provider/provider.dart';

class PlayingAiMenu extends StatefulWidget {
  final ScrollController controller;

  const PlayingAiMenu({super.key, required this.controller});

  @override
  State<PlayingAiMenu> createState() => _PlayingAiMenuState();
}

class _PlayingAiMenuState extends State<PlayingAiMenu> {
  final _audio = GlobalServices.pinepodsAudioService;
  final _api = GlobalServices.pinepodsService;
  PinepodsEpisode? _episode;
  int? _userId;
  bool _failed = false;

  /// Counts the transcripts made here: each brings the parts that need one.
  int _transcripts = 0;

  @override
  void initState() {
    super.initState();
    _userId = Provider.of<SettingsBloc>(context, listen: false).currentSettings.pinepodsUserId;
    // An admin may just have set it up.
    unawaited(AskService.instance.refresh());
    unawaited(_load());
  }

  Future<void> _load() async {
    final id = _audio?.currentEpisodeId;
    PinepodsEpisode? episode;
    if (id != null && _userId != null) {
      try {
        episode = await _api?.getEpisodeMetadata(id, _userId!, isYoutube: _audio!.isYoutube);
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _episode = episode;
      _failed = episode == null;
    });
    // They may have been made since it started playing.
    if (episode != null) _refreshPlayer(episode);
  }

  void _refreshPlayer(PinepodsEpisode episode) {
    unawaited(_audio?.refreshTranscript(episode, _userId!));
    if (!episode.isYoutube) unawaited(_audio?.refreshChapters(episode, _userId!));
  }

  Future<void> _playFrom(double seconds) async {
    try {
      await _audio?.playFrom(_episode!, seconds);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(L.current.failed_to_jump_to_timestamp(e.toString()))));
      }
    }
  }

  Future<void> _refreshSkips() async {
    final podcastId = _episode!.podcastId ?? _audio?.currentPodcastId;
    if (podcastId == null || _audio?.currentEpisodeId != _episode!.episodeId) return;
    await _audio!.refreshSkipSegments(_episode!.episodeId, _userId!, podcastId, isYoutube: _episode!.isYoutube);
  }

  @override
  Widget build(BuildContext context) {
    final episode = _episode;
    if (episode == null) {
      return Center(child: _failed ? Text(L.of(context)!.ai_unavailable) : const CircularProgressIndicator());
    }
    // Messages of its own: the app's show behind the player.
    return ScaffoldMessenger(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: ListView(
          controller: widget.controller,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          children: [
            Text(episode.episodeTitle, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 16),
            ValueListenableBuilder<AskFeature>(
              valueListenable: AskService.instance.feature,
              builder: (context, feature, _) => feature.ai
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Text(L.of(context)!.ai_not_set_up),
                    ),
            ),
            EpisodeAiSection(
              episode: episode,
              userId: _userId!,
              pinepodsService: _api!,
              showTitle: false,
              onSeek: (position) => _playFrom(position.inMilliseconds / 1000),
              onSegmentsChanged: _refreshSkips,
              onTranscribed: () {
                setState(() => _transcripts++);
                _refreshPlayer(episode);
              },
            ),
            if (!episode.isYoutube) ...[
              EpisodeChaptersSection(
                key: ValueKey(('chapters', _transcripts)),
                episodeId: episode.episodeId,
                onPlayFrom: _playFrom,
                onMade: () => _audio?.refreshChapters(episode, _userId!),
              ),
              EpisodeSummarySection(
                key: ValueKey(('summary', _transcripts)),
                episodeId: episode.episodeId,
                title: episode.episodeTitle,
                onPlayFrom: _playFrom,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

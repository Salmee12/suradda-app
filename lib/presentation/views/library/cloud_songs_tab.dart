import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../../core/theme/app_colors.dart';
import '../../../data/models/playable_track.dart';
import '../../../data/repositories/song_repository.dart';
import '../../../di/locator.dart';
import '../../../services/audio/playback_service.dart';
import '../../../services/karaoke/karaoke_file_store.dart';
import '../../viewmodels/hotspot_room_viewmodel.dart';
import '../../viewmodels/library_viewmodel.dart';
import '../../viewmodels/karaoke_viewmodel.dart';
import '../../widgets/karaoke_sheet.dart';
import '../../viewmodels/online_room_viewmodel.dart';

class CloudSongsTab extends StatefulWidget {
  const CloudSongsTab({super.key});

  @override
  State<CloudSongsTab> createState() => _CloudSongsTabState();
}

class _CloudSongsTabState extends State<CloudSongsTab> {
  final TextEditingController _searchController = TextEditingController();

  /// Mirrors the controller so the clear button and the searching spinner
  /// appear and disappear on the same frame as the text changes. The view model
  /// notifies too, but a keystroke that only fills the field is not a state
  /// change there, so its notify never fires for it.
  bool _hasText = false;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Returns immediately if the catalogue is already cached.
      context.read<LibraryViewModel>().loadCloudSongs();
    });
  }

  /// Hands the raw text to the view model, which owns the debounce and the
  /// request. Nothing is filtered here any more — the results on screen are
  /// whatever the server returned for this term.
  void _onSearchChanged() {
    final hasText = _searchController.text.isNotEmpty;
    if (hasText != _hasText) setState(() => _hasText = hasText);
    context.read<LibraryViewModel>().setSearchQuery(_searchController.text);
  }

  @override
  void dispose() {
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final libraryVM = context.watch<LibraryViewModel>();

    // Only a first load blanks the tab. Searches keep the previous results
    // visible underneath, so typing never flashes an empty screen.
    if (libraryVM.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (libraryVM.errorMessage != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(libraryVM.errorMessage!),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: libraryVM.loadCloudSongs,
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    final songs = libraryVM.cloudSongs;

    return Column(
      children: [
        // Search & Filter Section
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            children: [
              TextField(
                controller: _searchController,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: libraryVM.searchField == SongSearchField.artist
                      ? 'Search by artist...'
                      : 'Search by title...',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: libraryVM.isSearching
                      ? const Padding(
                    padding: EdgeInsets.all(14),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                      : _hasText
                      ? IconButton(
                    icon: const Icon(Icons.clear),
                    onPressed: _searchController.clear,
                  )
                      : null,
                  filled: true,
                  contentPadding:
                  const EdgeInsets.symmetric(vertical: 0, horizontal: 16),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('Search by: ',
                      style: TextStyle(color: Colors.grey, fontSize: 13)),
                  ChoiceChip(
                    label: const Text('Title'),
                    selected: libraryVM.searchField == SongSearchField.title,
                    onSelected: (selected) {
                      if (selected) {
                        libraryVM.setSearchField(SongSearchField.title);
                      }
                    },
                  ),
                  ChoiceChip(
                    label: const Text('Artist'),
                    selected: libraryVM.searchField == SongSearchField.artist,
                    onSelected: (selected) {
                      if (selected) {
                        libraryVM.setSearchField(SongSearchField.artist);
                      }
                    },
                  ),
                ],
              ),
            ],
          ),
        ),

        // A failed search (or refresh) is reported in place, above whatever is
        // still listed, rather than replacing the list with an error page.
        if (libraryVM.searchError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              children: [
                const Icon(Icons.error_outline,
                    size: 16, color: AppColors.error),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    libraryVM.searchError!,
                    style: const TextStyle(
                        color: AppColors.error, fontSize: 12.5),
                  ),
                ),
                TextButton(
                  onPressed: libraryVM.retrySearch,
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),

        // Songs List View — pages of 20, pull down to refresh.
        Expanded(
          child: RefreshIndicator(
            onRefresh: libraryVM.refresh,
            child: songs.isEmpty
                ? ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 80, 24, 24),
                  child: Text(
                    libraryVM.isSearchActive
                        ? 'No songs match "${libraryVM.searchQuery}".'
                        : 'No songs available yet.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: AppColors.textSecondary),
                  ),
                ),
              ],
            )
                : ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              // One extra row at the end while more pages may exist. Building
              // it is what triggers the next page, so it also works when the
              // first 20 don't fill the screen.
              itemCount: songs.length + (libraryVM.hasMore ? 1 : 0),
              itemBuilder: (context, index) {
                if (index == songs.length) {
                  if (libraryVM.loadMoreFailed) {
                    return Center(
                      child: TextButton(
                        onPressed: () => libraryVM.loadMore(retry: true),
                        child: const Text('Couldn\'t load more. Retry'),
                      ),
                    );
                  }
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) libraryVM.loadMore();
                  });
                  return const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  );
                }

                final song = songs[index];
                return ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 4),
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: CachedNetworkImage(
                      imageUrl: song.thumbnailUrl,
                      width: 52,
                      height: 52,
                      fit: BoxFit.cover,
                      placeholder: (context, url) => const SizedBox(
                        width: 52,
                        height: 52,
                        child: Center(
                            child:
                            CircularProgressIndicator(strokeWidth: 2)),
                      ),
                      errorWidget: (context, url, error) => Container(
                        width: 52,
                        height: 52,
                        color: AppColors.card,
                        child: const Icon(Icons.music_note,
                            color: AppColors.textSecondary),
                      ),
                    ),
                  ),
                  title: Text(song.songName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(song.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                      const TextStyle(color: AppColors.textSecondary)),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 40,
                        child: libraryVM.isDownloading(song.id)
                            ? const Center(
                          child: SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                            : IconButton(
                          icon: Icon(
                            libraryVM.isDownloaded(song.id)
                                ? Icons.download_done
                                : Icons.download_outlined,
                            color: libraryVM.isDownloaded(song.id)
                                ? AppColors.primary
                                : null,
                          ),
                          tooltip: libraryVM.isDownloaded(song.id)
                              ? 'Downloaded'
                              : 'Download to device',
                          onPressed: libraryVM.isDownloaded(song.id)
                              ? null
                              : () async {
                            final messenger = ScaffoldMessenger.of(context);
                            final result = await libraryVM.downloadSong(song);
                            messenger.showSnackBar(
                              SnackBar(
                                content: Text(
                                  result.success
                                      ? 'Downloaded to your Local library'
                                      : 'Download failed: ${result.error ?? 'unknown error'}',
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      /* IconButton(
                        icon: const Icon(Icons.more_vert),
                        onPressed: () async {
                          final karaokeVM = context.read<KaraokeViewModel>();
                          final files = locator<KaraokeFileStore>();
                          final messenger = ScaffoldMessenger.of(context);
                          final preparing = karaokeVM.isPreparing(song.id);
                          final hasInst = await files.hasInstrumental(song.id);
                          final hasVoc = await files.hasVocals(song.id);
                          if (!context.mounted) return;

                          final box = context.findRenderObject() as RenderBox?;
                          final offset = box?.localToGlobal(Offset.zero) ?? Offset.zero;
                          final size = box?.size ?? Size.zero;

                          final value = await showMenu<String>(
                            context: context,
                            position: RelativeRect.fromLTRB(
                              offset.dx + size.width - 8,
                              offset.dy + size.height,
                              offset.dx + size.width,
                              offset.dy,
                            ),
                            items: [
                              PopupMenuItem(
                                value: 'karaoke',
                                enabled: !preparing,
                                child: Text(
                                  preparing ? 'Preparing…' : 'Make karaoke',
                                ),
                              ),
                              if (hasInst)
                                const PopupMenuItem(
                                  value: 'play_instrumental',
                                  child: Text('Play karaoke (instrumental)'),
                                ),
                              if (hasVoc)
                                const PopupMenuItem(
                                  value: 'play_vocals',
                                  child: Text('Play vocals only'),
                                ),
                            ],
                          );
                          if (value == null || !context.mounted) return;

                          if (value == 'karaoke') {
                            if (karaokeVM.activeJob?.isActive == true &&
                                karaokeVM.activeSongId != song.id) {
                              messenger.showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'One job at a time — wait for the current karaoke',
                                  ),
                                ),
                              );
                              return;
                            }
                            await showKaraokeSheet(context, song);
                            return;
                          }

                          final isInst = value == 'play_instrumental';
                          final path = isInst
                              ? await files.instrumentalPath(song.id)
                              : await files.vocalsPath(song.id);
                          final ok = await File(path).exists();
                          if (!ok || await File(path).length() == 0) {
                            messenger.showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'File not found — run Make karaoke again',
                                ),
                              ),
                            );
                            return;
                          }
                          final label = isInst
                              ? '${song.songName} [karaoke-instrumental]'
                              : '${song.songName} [vocals only]';
                          await context.read<PlaybackService>().playSong(
                            _LocalKaraokeTrack(
                              id: '${song.id}_${isInst ? 'inst' : 'voc'}',
                              trackTitle: label,
                              artist: song.artist,
                              path: path,
                              art: song.thumbnailUrl,
                              hex: song.hexCode,
                            ),
                          );
                        },
                      ),*/
                    ],
                  ),

                  onTap: () async {
                    // Captured before any await: the tile can be disposed
                    // while player.pause() is in flight, and
                    // ScaffoldMessenger.of() would then throw on a
                    // deactivated context.
                    final messenger = ScaffoldMessenger.of(context);
                    final roomVM = context.read<OnlineRoomViewModel>();
                    final hotspotVM = context.read<HotspotRoomViewModel>();
                    final playback = context.read<PlaybackService>();

                    if (hotspotVM.isHost || hotspotVM.isClient) {
                      messenger.showSnackBar(
                        const SnackBar(
                            content: Text(
                                'Cloud songs aren\'t available in a Hotspot party')),
                      );
                      return;
                    }

                    if (roomVM.room != null) {
                      if (roomVM.isHost) {
                        await playback.player.pause();
                        if (playback.player.playing) {
                          messenger.showSnackBar(
                            const SnackBar(
                                content:
                                Text('Tap again to change the song')),
                          );
                        } else {
                          roomVM.hostPlaySong(song, queue: songs);
                        }
                      } else {
                        messenger.showSnackBar(
                          const SnackBar(
                              content: Text(
                                  'Only the host can choose songs during a party')),
                        );
                      }
                    } else {
                      libraryVM.playSong(song);
                    }
                  },
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}


class _LocalKaraokeTrack implements PlayableTrack {
  _LocalKaraokeTrack({
    required this.id,
    required this.trackTitle,
    required this.artist,
    required this.path,
    required this.art,
    required this.hex,
  });

  final String id;
  final String trackTitle;
  final String artist;
  final String path;
  final String art;
  final String hex;

  @override
  String get trackId => id;
  @override
  String get title => trackTitle;
  @override
  String get subtitle => artist;
  @override
  String get playUrl => path.startsWith('/') ? 'file://$path' : path;
  @override
  String? get artworkUrl => art;
  @override
  String get hexCode => hex;
}
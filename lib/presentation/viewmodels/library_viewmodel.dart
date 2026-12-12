import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../data/models/local_song_model.dart';
import '../../data/models/song_model.dart';
// SongSearchField arrives through this export — importing song_api.dart here as
// well would name the same declaration twice for no benefit.
import '../../data/repositories/song_repository.dart';
import '../../services/audio/local_audio_service.dart';
import '../../services/audio/playback_service.dart';
import '../../services/download/song_download_service.dart';

class LibraryViewModel extends ChangeNotifier {
  final SongRepository songRepository;
  final LocalAudioService localAudioService;
  final PlaybackService playbackService;
  final SongDownloadService downloadService;

  LibraryViewModel(this.songRepository, this.localAudioService, this.playbackService, this.downloadService);

  bool _disposed = false; // NEW

  /// What the Cloud tab renders. Either the pages of the catalogue loaded so
  /// far or the current server-side search result — never a client-side filter
  /// of some older list.
  List<SongModel> cloudSongs = [];
  List<LocalSongModel> localSongs = [];
  bool isLoading = false;
  bool isLoadingLocal = false;
  String? errorMessage;
  String? localErrorMessage;

  // --- Cloud pagination & cache ---------------------------------------------
  //
  // The catalogue and every search are fetched [_pageSize] rows at a time and
  // kept in memory. Nothing goes back to GET /songs/list for page one again
  // unless the user pulls to refresh (see [refresh]).

  static const _pageSize = 20;

  /// True once the first catalogue page has arrived at least once.
  bool _catalogueLoaded = false;

  /// A full page came back, so there may be more behind it.
  bool _catalogueHasMore = false;

  bool _isLoadingMore = false;

  /// Key of the result set whose last "load more" failed. Stops the list from
  /// retrying a failing request in a loop; the user taps Retry instead.
  String? _loadMoreFailedKey;

  /// Search results already fetched, keyed by field + lowercased term.
  /// Repeating a search (or clearing back to one) costs no request.
  final Map<String, _SearchEntry> _searchCache = {};

  String _keyFor(String q, SongSearchField f) =>
      q.isEmpty ? '' : '${f.name}|${q.toLowerCase()}';
  String get _currentKey => _keyFor(_searchQuery, _searchField);

  // --- Cloud search ---------------------------------------------------------
  //
  // The catalogue is paged and lives in Postgres, so a search has to be a query
  // parameter: filtering whatever happened to be loaded would hide every match
  // the app had not paged in yet, which is exactly the bug this replaces.

  /// The loaded part of the unfiltered catalogue. Kept so clearing the search
  /// box is instant instead of another round trip, and so a failed search can
  /// fall back to something real rather than an empty screen.
  List<SongModel> _catalogue = [];

  String _searchQuery = '';
  SongSearchField _searchField = SongSearchField.all;

  /// True while a search request is in flight. Distinct from [isLoading] so the
  /// tab can keep showing the previous results under a thin progress bar
  /// instead of blanking to a spinner on every keystroke.
  bool _isSearching = false;

  /// Surfaced separately from [errorMessage]: a failed search should not wipe
  /// the catalogue view or claim the whole tab is broken.
  String? _searchError;

  Timer? _debounce;

  /// How long the user has to stop typing before a request goes out. Long
  /// enough to collapse a typed word into one call, short enough to feel live.
  static const _debounceDelay = Duration(milliseconds: 400);

  /// Monotonic id for search requests. Only the newest may write results —
  /// without this a slow response for "ra" can land after "rafi" and leave the
  /// list showing results for a query the box no longer contains.
  int _searchRequestId = 0;

  String get searchQuery => _searchQuery;
  SongSearchField get searchField => _searchField;
  bool get isSearching => _isSearching;
  String? get searchError => _searchError;

  /// True when the list on screen is a filtered result set, not the catalogue.
  bool get isSearchActive => _searchQuery.isNotEmpty;

  bool get isLoadingMore => _isLoadingMore;

  /// True when the last attempt to fetch the next page of the current result
  /// set failed and the user has not retried yet.
  bool get loadMoreFailed => _loadMoreFailedKey == _currentKey;

  /// More pages may exist for the result set on screen.
  bool get hasMore => isSearchActive
      ? (_searchCache[_currentKey]?.hasMore ?? false)
      : _catalogueHasMore;

  Future<void> loadLocalSongs() async {
    isLoadingLocal = true;
    localErrorMessage = null;
    notifyListeners();
    try {
      final songs = await localAudioService.fetchLocalSongs();
      if (_disposed) return; // NEW — bail before touching state/notifyListeners
      localSongs = songs;
    } catch (e) {
      if (_disposed) return; // NEW
      localErrorMessage = 'Permission denied or no local songs found.';
    }
    isLoadingLocal = false;
    if (!_disposed) notifyListeners();
  }

  /// First page of the catalogue. Used on first open and by the Retry button.
  /// Does nothing if the catalogue is already loaded, unless [refresh] is true.
  Future<void> loadCloudSongs({bool refresh = false}) async {
    if (isLoading && !refresh) return;
    if (_catalogueLoaded && !refresh) {
      if (_searchQuery.isEmpty) {
        cloudSongs = _catalogue;
        notifyListeners();
      }
      return;
    }

    // Only a first load blanks the tab; a refresh keeps the list on screen.
    final firstLoad = _catalogue.isEmpty;
    if (firstLoad) isLoading = true;
    errorMessage = null;
    _loadMoreFailedKey = null;
    notifyListeners();
    try {
      final page = await songRepository.getCloudSongs(limit: _pageSize);
      if (_disposed) return; // NEW — bail before touching state/notifyListeners
      _catalogue = page;
      _catalogueHasMore = page.length == _pageSize;
      _catalogueLoaded = true;
      // A search may have been started while this was in flight; if so it owns
      // the list and must not be overwritten by the catalogue.
      if (_searchQuery.isEmpty) cloudSongs = page;
    } catch (e) {
      if (_disposed) return; // NEW
      if (firstLoad) {
        errorMessage = 'Failed to load songs. Please try again.';
      } else {
        _searchError = 'Could not refresh. Check your connection.';
      }
    }
    isLoading = false;
    if (!_disposed) notifyListeners(); // NEW guard
  }

  /// Fetches the next page of whatever the tab is showing — the catalogue or
  /// the current search. Called by the list's loader row.
  Future<void> loadMore({bool retry = false}) async {
    if (_isLoadingMore || _isSearching || isLoading || !hasMore) return;
    if (loadMoreFailed && !retry) return; // don't loop on a failing request

    final query = _searchQuery;
    final key = _currentKey;
    final field = _searchField;
    final entry = query.isEmpty ? null : _searchCache[key];
    final current = entry?.songs ?? _catalogue;

    _isLoadingMore = true;
    _loadMoreFailedKey = null;
    notifyListeners();
    try {
      final page = await songRepository.getCloudSongs(
        query: query,
        field: field,
        limit: _pageSize,
        offset: current.length,
      );
      if (_disposed) return;
      final more = page.length == _pageSize;
      if (entry == null) {
        _catalogue = [..._catalogue, ...page];
        _catalogueHasMore = more;
      } else {
        entry.songs = [...entry.songs, ...page];
        entry.hasMore = more;
      }
      // Only touch the visible list if the user is still on this result set.
      if (key == _currentKey) {
        cloudSongs = entry?.songs ?? _catalogue;
      }
    } catch (e) {
      if (_disposed) return;
      _loadMoreFailedKey = key;
    }
    _isLoadingMore = false;
    if (!_disposed) notifyListeners();
  }

  /// Pull-to-refresh: the only thing (besides first load) that hits the server
  /// for page one again.
  Future<void> refresh() async {
    _searchCache.clear();
    _loadMoreFailedKey = null;
    if (_searchQuery.isEmpty) {
      await loadCloudSongs(refresh: true);
    } else {
      _catalogueLoaded = false; // refetched when the box is cleared
      await _runSearch(_searchQuery, force: true);
    }
  }

  // same pattern for loadLocalSongs() — add the `if (_disposed) return;` checks
  // after the await, before touching state or calling notifyListeners()

  /// Called on every keystroke. Debounced, so typing a word is one request.
  void setSearchQuery(String value) {
    final next = value.trim();
    if (next == _searchQuery) return;
    _searchQuery = next;
    _searchError = null;

    _debounce?.cancel();

    if (next.isEmpty) {
      // Restore what we already have rather than waiting out the debounce —
      // clearing the box should feel immediate.
      _searchRequestId++; // invalidate any in-flight search
      _isSearching = false;
      cloudSongs = _catalogue;
      notifyListeners();
      // Nothing cached to restore — the first load must have failed or not
      // finished. Refetch rather than leave the tab empty with no search term.
      if (!_catalogueLoaded) unawaited(loadCloudSongs());
      return;
    }

    notifyListeners(); // chips/hint update immediately, request follows
    _debounce = Timer(_debounceDelay, () => _runSearch(next));
  }

  /// Switching Title/Artist re-runs the active search straight away — it is a
  /// deliberate tap, not typing, so it should not wait for a debounce.
  Future<void> setSearchField(SongSearchField field) async {
    if (field == _searchField) return;
    _searchField = field;
    _debounce?.cancel();
    if (_searchQuery.isEmpty) {
      notifyListeners();
      return;
    }
    await _runSearch(_searchQuery);
  }

  /// Runs a search for [query]. Served from [_searchCache] when this exact
  /// field + term was fetched before, unless [force] is true.
  Future<void> _runSearch(String query, {bool force = false}) async {
    final field = _searchField;
    final key = _keyFor(query, field);

    final cached = force ? null : _searchCache[key];
    if (cached != null) {
      _searchRequestId++; // invalidate anything in flight
      _isSearching = false;
      _searchError = null;
      cloudSongs = cached.songs;
      notifyListeners();
      return;
    }

    final requestId = ++_searchRequestId;
    _isSearching = true;
    notifyListeners();

    try {
      final results = await songRepository.getCloudSongs(
        query: query,
        field: field,
        limit: _pageSize,
      );
      // A newer search has already started; this answer is about a query the
      // user has moved on from.
      if (_disposed || requestId != _searchRequestId) return;
      _searchCache[key] = _SearchEntry(results, results.length == _pageSize);
      cloudSongs = results;
      _searchError = null;
      _loadMoreFailedKey = null;
    } catch (e) {
      if (_disposed || requestId != _searchRequestId) return;
      // Hold on to the previous results: showing "couldn't search" over the
      // last good list beats replacing it with nothing.
      _searchError = 'Could not search right now. Check your connection.';
    }

    _isSearching = false;
    if (!_disposed) notifyListeners();
  }

  /// Retry button for a failed search (or a failed pull-to-refresh).
  Future<void> retrySearch() async {
    _debounce?.cancel();
    if (_searchQuery.isEmpty) {
      await refresh();
      return;
    }
    await _runSearch(_searchQuery, force: true);
  }

  Future<void> playSong(SongModel song) => playbackService.playSong(song, queue: cloudSongs);
  Future<void> playLocalSong(LocalSongModel song) => playbackService.playSong(song, queue: localSongs);

  // --- Cloud song downloads ---
  final Set<String> _downloadingIds = {};
  final Set<String> _downloadedIds = {};

  bool isDownloading(String id) => _downloadingIds.contains(id);
  bool isDownloaded(String id) => _downloadedIds.contains(id);

  Future<DownloadResult> downloadSong(SongModel song) async {
    if (_downloadingIds.contains(song.id)) {
      return const DownloadResult.failed('Already downloading');
    }
    if (_downloadedIds.contains(song.id)) {
      return const DownloadResult.ok();
    }
    _downloadingIds.add(song.id);
    if (!_disposed) notifyListeners();

    DownloadResult result;
    try {
      result = await downloadService.downloadSong(song);
    } catch (e) {
      result = DownloadResult.failed(e.toString());
    } finally {
      _downloadingIds.remove(song.id);
    }
    if (_disposed) return result;

    if (result.success) {
      _downloadedIds.add(song.id);
      // Surface the new file in the Local tab. Anything that goes wrong here is
      // a refresh problem, not a download problem — it must not turn a
      // successful download into a reported failure.
      try {
        await loadLocalSongs();
      } catch (e) {
        debugPrint('LibraryViewModel: local refresh after download failed -> $e');
      }
    }
    if (!_disposed) notifyListeners();
    return result;
  }

  @override
  void dispose() {
    _disposed = true; // NEW
    // A pending debounce firing after disposal would call the repository and
    // then try to notify a dead listener.
    _debounce?.cancel();
    _debounce = null;
    super.dispose();
  }
}

/// One cached search: the rows fetched so far and whether a further page may
/// exist.
class _SearchEntry {
  _SearchEntry(this.songs, this.hasMore);
  List<SongModel> songs;
  bool hasMore;
}
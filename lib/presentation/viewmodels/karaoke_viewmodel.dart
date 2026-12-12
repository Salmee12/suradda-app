import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../data/models/karaoke_models.dart';
import '../../data/models/song_model.dart';
import '../../data/repositories/karaoke_repository.dart';
import '../../services/karaoke/karaoke_file_store.dart';

/// Singleton job coordinator: start, poll with backoff, persist active job, download.
class KaraokeViewModel extends ChangeNotifier {
  KaraokeViewModel(this._repo, this._files);

  final KaraokeRepository _repo;
  final KaraokeFileStore _files;
  final FlutterSecureStorage _storage = const FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: true),
  );

  static const _jobIdKey = 'karaoke_active_job_id';
  static const _songIdKey = 'karaoke_active_song_id';
  static const _songNameKey = 'karaoke_active_song_name';
  static const _wantKaraokeKey = 'karaoke_want_instrumental';
  static const _wantVocalsKey = 'karaoke_want_vocals';

  /// Demucs on CPU is ~1.07–1.14× realtime; pad slightly for encode/queue jitter.
  static const double _realtimeFactor = 1.15;
  static const double _overheadSeconds = 15;
  static const double _progressCap = 0.95;
  static const int _fallbackAudioSeconds = 180;

  KaraokeStatus? status;
  KaraokeJob? activeJob;
  String? activeSongId;
  String? activeSongName;
  /// Known catalogue duration for the active song (fallback before EC2 audio_seconds).
  int? activeSongDurationSeconds;
  String? lastMessage;
  String? errorMessage;
  bool busy = false;
  double downloadProgress = 0;

  bool wantKaraoke = true;
  bool wantVocals = true;

  Timer? _pollTimer;
  Timer? _estimateTimer;
  int _pollAttempt = 0;

  /// Local clock when we first saw status == processing (fallback if no processing_seconds).
  DateTime? _processingStartedAt;

  bool isPreparing(String songId) =>
      activeJob?.isActive == true && activeSongId == songId;

  Future<bool> isReady(String songId) => _files.hasAny(songId);

  Future<void> refreshStatus() async {
    try {
      status = await _repo.getStatus();
      errorMessage = null;
      notifyListeners();
    } catch (e) {
      errorMessage = _mapError(e);
      notifyListeners();
    }
  }

  Future<void> resumeOnLaunch() async {
    final jobId = await _storage.read(key: _jobIdKey);
    final songId = await _storage.read(key: _songIdKey);
    if (jobId == null || jobId.isEmpty) return;
    activeJob = null;
    activeSongId = songId;
    activeSongName = await _storage.read(key: _songNameKey);
    wantKaraoke = (await _storage.read(key: _wantKaraokeKey)) != '0';
    wantVocals = (await _storage.read(key: _wantVocalsKey)) != '0';
    try {
      final job = await _repo.getJob(jobId);
      activeJob = job;
      _onJobStatus(job);
      notifyListeners();
      if (job.isDone) {
        await _downloadFinished(job);
      } else if (job.isFailed) {
        lastMessage = job.error ?? 'Separation failed';
        await _clearPersistedJob();
        _stopEstimateTimer();
        notifyListeners();
      } else {
        lastMessage = 'Resuming karaoke job…';
        notifyListeners();
        _schedulePoll();
      }
    } catch (_) {
      lastMessage = 'Previous karaoke job expired or was lost';
      await _clearPersistedJob();
      _stopEstimateTimer();
      notifyListeners();
    }
  }

  Future<String?> startSeparation({
    required SongModel song,
    required bool karaoke,
    required bool vocals,
  }) async {
    if (!karaoke && !vocals) {
      return 'Pick at least one: Karaoke or Vocals only';
    }
    if (song.durationSeconds != null &&
        status?.maxSeconds != null &&
        song.durationSeconds! > status!.maxSeconds!) {
      return 'Song is too long for separation';
    }
    if (status != null && status!.remainingToday <= 0) {
      return 'Daily limit reached';
    }
    if (status != null && status!.hasActiveJob) {
      return 'One job at a time — wait for the current karaoke to finish';
    }
    if (status != null && !status!.accepting) {
      return 'Karaoke is unavailable right now';
    }

    busy = true;
    errorMessage = null;
    lastMessage = null;
    wantKaraoke = karaoke;
    wantVocals = vocals;
    activeSongDurationSeconds = song.durationSeconds;
    _processingStartedAt = null;
    notifyListeners();

    try {
      final job = await _repo.startJob(song.id);
      activeJob = job;
      activeSongId = song.id;
      activeSongName = song.songName;
      await _persistJob(job.id, song.id, song.songName, karaoke, vocals);
      busy = false;
      _onJobStatus(job);
      notifyListeners();
      _schedulePoll();
      return null;
    } catch (e) {
      busy = false;
      final msg = _mapError(e);
      errorMessage = msg;
      notifyListeners();
      return msg;
    }
  }

  void _schedulePoll() {
    _pollTimer?.cancel();
    final delaySec = (2 + _pollAttempt * 2).clamp(2, 15);
    _pollTimer = Timer(Duration(seconds: delaySec), _pollOnce);
  }

  Future<void> _pollOnce() async {
    final id = activeJob?.id ?? await _storage.read(key: _jobIdKey);
    if (id == null) return;
    try {
      final job = await _repo.getJob(id);
      activeJob = job;
      _pollAttempt++;
      _onJobStatus(job);
      notifyListeners();
      if (job.isDone) {
        _pollAttempt = 0;
        _stopEstimateTimer();
        await _downloadFinished(job);
      } else if (job.isFailed) {
        _pollAttempt = 0;
        lastMessage = job.error ?? 'Separation failed';
        await _clearPersistedJob();
        _stopEstimateTimer();
        notifyListeners();
      } else {
        _schedulePoll();
      }
    } catch (e) {
      lastMessage = _mapError(e);
      _schedulePoll();
      notifyListeners();
    }
  }

  void _onJobStatus(KaraokeJob job) {
    if (job.status == 'processing') {
      _processingStartedAt ??= DateTime.now();
      _startEstimateTimer();
    } else {
      if (job.status != 'processing') {
        _stopEstimateTimer();
      }
      if (job.status == 'queued') {
        _processingStartedAt = null;
      }
    }
  }

  void _startEstimateTimer() {
    _estimateTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (activeJob?.status == 'processing') {
        notifyListeners(); // recompute slabProgress
      } else {
        _stopEstimateTimer();
      }
    });
  }

  void _stopEstimateTimer() {
    _estimateTimer?.cancel();
    _estimateTimer = null;
  }

  /// Elapsed processing time: prefer server processing_seconds, else local clock.
  double? _elapsedProcessingSeconds(KaraokeJob job) {
    if (job.processingSeconds != null) {
      return job.processingSeconds;
    }
    final started = _processingStartedAt;
    if (started == null) return null;
    return DateTime.now().difference(started).inMilliseconds / 1000.0;
  }

  int _lengthSeconds(KaraokeJob job) {
    return job.audioSeconds ??
        activeSongDurationSeconds ??
        _fallbackAudioSeconds;
  }

  /// Estimated separation progress 0–0.95, or null if not applicable.
  double? _estimatedSeparationProgress(KaraokeJob job) {
    if (job.status != 'processing') return null;
    final elapsed = _elapsedProcessingSeconds(job);
    if (elapsed == null || elapsed < 0) return null;
    final expected = _lengthSeconds(job) * _realtimeFactor + _overheadSeconds;
    if (expected <= 0) return null;
    final raw = elapsed / expected;
    if (raw.isNaN || raw.isInfinite) return null;
    return raw.clamp(0.0, _progressCap);
  }

  Future<void> _downloadFinished(KaraokeJob job) async {
    final songId = activeSongId ?? job.songId;
    busy = true;
    downloadProgress = 0;
    lastMessage = 'Downloading stems…';
    notifyListeners();
    try {
      final title = activeSongName ?? 'Karaoke';
      if (wantKaraoke) {
        final path = await _files.instrumentalPath(songId);
        await _repo.downloadStem(
          jobId: job.id,
          stem: 'instrumental',
          savePath: path,
          onProgress: (r, t) {
            if (t > 0) {
              downloadProgress = r / t * (wantVocals ? 0.5 : 1.0);
              notifyListeners();
            }
          },
        );
        final exported = await _files.exportStemToMusicLibrary(
          sourcePath: path,
          displayFileName: _files.musicLibraryFileName(title, 'instrumental'),
        );
        debugPrint('Karaoke instrumental MediaStore export: $exported');
      }
      if (wantVocals) {
        final path = await _files.vocalsPath(songId);
        await _repo.downloadStem(
          jobId: job.id,
          stem: 'vocals',
          savePath: path,
          onProgress: (r, t) {
            if (t > 0) {
              downloadProgress =
                  (wantKaraoke ? 0.5 : 0) + r / t * (wantKaraoke ? 0.5 : 1.0);
              notifyListeners();
            }
          },
        );
        final exported = await _files.exportStemToMusicLibrary(
          sourcePath: path,
          displayFileName: _files.musicLibraryFileName(title, 'vocals'),
        );
        debugPrint('Karaoke vocals MediaStore export: $exported');
      }
      lastMessage = 'Saved to Local library';
      await _clearPersistedJob();
      activeJob = job;
      notifyListeners();
      Future.delayed(const Duration(seconds: 4), () {
        if (lastMessage == 'Saved to Local library') {
          lastMessage = null;
          notifyListeners();
        }
      });
    } catch (e) {
      lastMessage = 'Download failed: ${_mapError(e)}';
    } finally {
      busy = false;
      downloadProgress = 0;
      notifyListeners();
    }
  }

  // --- Slab / progress UI ---

  bool get showStatusSlab {
    if (busy || downloadProgress > 0) return true;
    if (activeJob?.isActive == true) return true;
    if (lastMessage != null && lastMessage!.isNotEmpty) return true;
    if (errorMessage != null && errorMessage!.isNotEmpty) return true;
    return false;
  }

  /// Null = indeterminate (queued / unknown). Non-null = determinate fill.
  double? get slabProgress {
    if (busy && downloadProgress > 0) {
      return downloadProgress.clamp(0.0, 1.0);
    }
    final job = activeJob;
    if (job != null && job.status == 'processing') {
      return _estimatedSeparationProgress(job);
    }
    return null;
  }

  String get slabTitle {
    final name = activeSongName ?? 'Karaoke';
    final job = activeJob;
    if (job == null) {
      return lastMessage ?? errorMessage ?? name;
    }
    if (job.isFailed) return 'Failed · $name';
    if (busy && downloadProgress > 0) {
      return 'Downloading · $name';
    }
    if (job.status == 'queued') {
      final ahead = job.jobsAhead;
      if (ahead != null && ahead > 0) return 'Queued ($ahead ahead) · $name';
      return 'Queued · $name';
    }
    if (job.status == 'processing') return 'Separating · $name';
    if (job.isDone && !busy) return lastMessage ?? 'Ready · $name';
    return lastMessage ?? name;
  }

  String get slabSubtitle {
    if (errorMessage != null) return errorMessage!;
    if (lastMessage == 'Daily limit reached' ||
        (lastMessage?.contains('limit') ?? false)) {
      return 'Daily limit reached';
    }
    final p = slabProgress;
    final job = activeJob;
    if (job?.status == 'processing' && p != null) {
      return 'About ${(p * 100).round()}%';
    }
    if (p != null && busy) return '${(p * 100).round()}%';
    if (job?.status == 'processing') {
      return 'This can take a few minutes';
    }
    if (job?.status == 'queued') return 'Waiting for the server';
    return '';
  }

  Future<void> _persistJob(
      String jobId,
      String songId,
      String songName,
      bool karaoke,
      bool vocals,
      ) async {
    await _storage.write(key: _jobIdKey, value: jobId);
    await _storage.write(key: _songIdKey, value: songId);
    await _storage.write(key: _songNameKey, value: songName);
    await _storage.write(key: _wantKaraokeKey, value: karaoke ? '1' : '0');
    await _storage.write(key: _wantVocalsKey, value: vocals ? '1' : '0');
  }

  Future<void> _clearPersistedJob() async {
    await _storage.delete(key: _jobIdKey);
    await _storage.delete(key: _songIdKey);
    await _storage.delete(key: _songNameKey);
    await _storage.delete(key: _wantKaraokeKey);
    await _storage.delete(key: _wantVocalsKey);
  }

  String _mapError(Object e) {
    final s = e.toString();
    if (s.contains('too_long')) return 'Song is too long for separation';
    if (s.contains('daily_cap')) return 'Daily limit reached';
    if (s.contains('active_job_exists')) {
      return 'One job at a time — wait for the current karaoke';
    }
    if (s.contains('queue_full') || s.contains('karaoke_unavailable')) {
      return 'Karaoke is unavailable right now';
    }
    if (s.contains('403')) return 'Subscription required';
    return 'Something went wrong';
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _stopEstimateTimer();
    super.dispose();
  }
}

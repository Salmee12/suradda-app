/// Server karaoke job + quota snapshots (Phase 3 API).
class KaraokeStatus {
  final bool configured;
  final bool accepting;
  final int dailyCap;
  final int completedToday;
  final int remainingToday;
  final bool hasActiveJob;
  final String? activeJobId;
  final int? maxSeconds;

  const KaraokeStatus({
    required this.configured,
    required this.accepting,
    required this.dailyCap,
    required this.completedToday,
    required this.remainingToday,
    required this.hasActiveJob,
    this.activeJobId,
    this.maxSeconds,
  });

  factory KaraokeStatus.fromJson(Map<String, dynamic> json) {
    return KaraokeStatus(
      configured: json['configured'] as bool? ?? false,
      accepting: json['accepting'] as bool? ?? false,
      dailyCap: json['daily_cap'] as int? ?? 3,
      completedToday: json['completed_today'] as int? ?? 0,
      remainingToday: json['remaining_today'] as int? ?? 0,
      hasActiveJob: json['has_active_job'] as bool? ?? false,
      activeJobId: json['active_job_id']?.toString(),
      maxSeconds: json['max_seconds'] as int?,
    );
  }
}

class KaraokeJob {
  final String id;
  final String songId;
  final String status;
  final String? error;
  final int? audioSeconds;
  /// Seconds EC2 has spent in processing (from job poll). Null if queued / unknown.
  final double? processingSeconds;
  final int? jobsAhead;
  final bool ready;

  const KaraokeJob({
    required this.id,
    required this.songId,
    required this.status,
    this.error,
    this.audioSeconds,
    this.processingSeconds,
    this.jobsAhead,
    this.ready = false,
  });

  bool get isDone => status == 'done' || ready;
  bool get isFailed => status == 'failed';
  bool get isActive => status == 'queued' || status == 'processing';

  factory KaraokeJob.fromJson(Map<String, dynamic> json) {
    final rawPs = json['processing_seconds'];
    double? processingSeconds;
    if (rawPs is num) processingSeconds = rawPs.toDouble();

    final rawAudio = json['audio_seconds'];
    int? audioSeconds;
    if (rawAudio is int) {
      audioSeconds = rawAudio;
    } else if (rawAudio is num) {
      audioSeconds = rawAudio.round();
    }

    return KaraokeJob(
      id: json['id'].toString(),
      songId: json['song_id'].toString(),
      status: json['status'] as String? ?? 'queued',
      error: json['error'] as String?,
      audioSeconds: audioSeconds,
      processingSeconds: processingSeconds,
      jobsAhead: json['jobs_ahead'] as int?,
      ready: json['ready'] as bool? ?? false,
    );
  }
}

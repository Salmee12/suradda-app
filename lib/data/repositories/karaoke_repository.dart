import '../datasources/remote/karaoke_api.dart';
import '../models/karaoke_models.dart';

class KaraokeRepository {
  final KaraokeApi api;
  KaraokeRepository(this.api);

  Future<KaraokeStatus> getStatus() => api.getStatus();
  Future<KaraokeJob> startJob(String songId) => api.startJob(songId);
  Future<KaraokeJob> getJob(String jobId) => api.getJob(jobId);

  Future<void> downloadStem({
    required String jobId,
    required String stem,
    required String savePath,
    void Function(int received, int total)? onProgress,
  }) =>
      api.downloadStem(
        jobId: jobId,
        stem: stem,
        savePath: savePath,
        onProgress: onProgress,
      );
}

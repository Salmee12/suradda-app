import 'package:dio/dio.dart';

import '../../models/karaoke_models.dart';

class KaraokeApi {
  final Dio dio;
  KaraokeApi(this.dio);

  Future<KaraokeStatus> getStatus() async {
    final response = await dio.get('/karaoke/status');
    final data = response.data;
    if (data is! Map) {
      throw FormatException('Expected object from /karaoke/status');
    }
    return KaraokeStatus.fromJson(Map<String, dynamic>.from(data));
  }

  Future<KaraokeJob> startJob(String songId) async {
    final response = await dio.post('/songs/$songId/karaoke');
    final data = response.data;
    if (data is! Map) {
      throw FormatException('Expected object from POST /songs/{id}/karaoke');
    }
    return KaraokeJob.fromJson(Map<String, dynamic>.from(data));
  }

  Future<KaraokeJob> getJob(String jobId) async {
    final response = await dio.get('/karaoke/jobs/$jobId');
    final data = response.data;
    if (data is! Map) {
      throw FormatException('Expected object from /karaoke/jobs/{id}');
    }
    return KaraokeJob.fromJson(Map<String, dynamic>.from(data));
  }

  /// Downloads a stem to [savePath] using the authenticated API (streamed by Dio).
  Future<void> downloadStem({
    required String jobId,
    required String stem,
    required String savePath,
    void Function(int received, int total)? onProgress,
  }) async {
    await dio.download(
      '/karaoke/jobs/$jobId/download',
      savePath,
      queryParameters: {'stem': stem},
      onReceiveProgress: onProgress,
      options: Options(receiveTimeout: const Duration(minutes: 5)),
    );
  }
}

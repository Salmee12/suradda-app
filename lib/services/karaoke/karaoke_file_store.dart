import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:media_store_plus/media_store_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

/// Private cache + shared Music library export for karaoke stems.
///
/// App-documents files are the download target. [exportStemToMusicLibrary]
/// copies them into MediaStore (same place as normal cloud downloads) so the
/// Local tab and offline playback work without the network.
class KaraokeFileStore {
  final MediaStore _mediaStore = MediaStore();

  Future<Directory> _root() async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/karaoke');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<String> instrumentalPath(String songId) async {
    final dir = await _root();
    return '${dir.path}/${songId}_instrumental.mp3';
  }

  Future<String> vocalsPath(String songId) async {
    final dir = await _root();
    return '${dir.path}/${songId}_vocals.mp3';
  }

  Future<bool> hasInstrumental(String songId) async {
    final f = File(await instrumentalPath(songId));
    return await f.exists() && await f.length() > 0;
  }

  Future<bool> hasVocals(String songId) async {
    final f = File(await vocalsPath(songId));
    return await f.exists() && await f.length() > 0;
  }

  Future<bool> hasAny(String songId) async =>
      await hasInstrumental(songId) || await hasVocals(songId);

  /// Safe display filename, e.g. `My Song [karaoke-instrumental].mp3`.
  String musicLibraryFileName(String songTitle, String kind) {
    final safe = songTitle.replaceAll(RegExp(r'[^\w\s-]'), '').trim();
    final base = safe.isEmpty ? 'song' : safe;
    final label = kind == 'instrumental'
        ? 'karaoke-instrumental'
        : 'vocals only';
    return '$base [$label].mp3';
  }

  /// Copy a private stem into the shared Music / ShurAdda folder (Local tab).
  Future<bool> exportStemToMusicLibrary({
    required String sourcePath,
    required String displayFileName,
  }) async {
    if (kIsWeb || !Platform.isAndroid) {
      debugPrint('KaraokeFileStore: MediaStore export skipped (not Android)');
      return false;
    }

    final source = File(sourcePath);
    if (!await source.exists() || await source.length() == 0) {
      debugPrint('KaraokeFileStore: source missing or empty: $sourcePath');
      return false;
    }

    try {
      final sdkInt = await _mediaStore.getPlatformSDKInt();
      if (sdkInt <= 29) {
        var status = await Permission.storage.status;
        if (!status.isGranted) status = await Permission.storage.request();
        if (!status.isGranted) return false;
      }

      // saveFile needs a path whose basename becomes the MediaStore display name.
      final tempDir = await getTemporaryDirectory();
      final staged = '${tempDir.path}/$displayFileName';
      await source.copy(staged);

      try {
        await _mediaStore.saveFile(
          tempFilePath: staged,
          dirType: DirType.audio,
          dirName: DirName.music,
          relativePath: MediaStore.appFolder,
        );
      } catch (e) {
        debugPrint('KaraokeFileStore: saveFile error: $e');
      }

      final expected = '${_musicFolderPath()}/$displayFileName';
      if (await File(expected).exists()) return true;
      try {
        return await _mediaStore.isFileExist(
          fileName: displayFileName,
          dirType: DirType.audio,
          dirName: DirName.music,
          relativePath: MediaStore.appFolder,
        );
      } catch (_) {
        return false;
      }
    } catch (e) {
      debugPrint('KaraokeFileStore: export failed: $e');
      return false;
    }
  }

  String _musicFolderPath() => DirType.audio.fullPath(
    relativePath: MediaStore.appFolder,
    dirName: DirName.music,
  );
}

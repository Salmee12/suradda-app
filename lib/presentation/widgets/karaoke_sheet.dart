import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/models/song_model.dart';
import '../viewmodels/karaoke_viewmodel.dart';

Future<void> showKaraokeSheet(BuildContext context, SongModel song) async {
  final vm = context.read<KaraokeViewModel>();
  await vm.refreshStatus();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => _KaraokeSheetBody(song: song),
  );
}

class _KaraokeSheetBody extends StatefulWidget {
  final SongModel song;
  const _KaraokeSheetBody({required this.song});

  @override
  State<_KaraokeSheetBody> createState() => _KaraokeSheetBodyState();
}

class _KaraokeSheetBodyState extends State<_KaraokeSheetBody> {
  bool _karaoke = true;
  bool _vocals = true;
  bool _starting = false;

  String _estimate() {
    final sec = widget.song.durationSeconds;
    if (sec == null) return 'Usually about as long as the song (a few minutes).';
    final mins = (sec / 60).ceil().clamp(1, 15);
    return 'Takes about $mins–${mins + 2} minutes on the server.';
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<KaraokeViewModel>();
    final status = vm.status;
    final remaining = status?.remainingToday;
    final tooLong = widget.song.durationSeconds != null &&
        status?.maxSeconds != null &&
        widget.song.durationSeconds! > status!.maxSeconds!;

    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 8,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Separate vocals and music?',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Text(
            widget.song.songName,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(_estimate(), style: Theme.of(context).textTheme.bodyMedium),
          if (remaining != null) ...[
            const SizedBox(height: 8),
            Text(
              '$remaining of ${status!.dailyCap} left today',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 12),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Karaoke (music only)'),
            value: _karaoke,
            onChanged: (v) => setState(() => _karaoke = v ?? true),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Vocals only'),
            value: _vocals,
            onChanged: (v) => setState(() => _vocals = v ?? true),
          ),
          if (tooLong)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                'This song is too long for separation.',
                style: TextStyle(color: Colors.orangeAccent),
              ),
            ),
          if (vm.errorMessage != null)
            Text(vm.errorMessage!, style: const TextStyle(color: Colors.redAccent)),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: (_starting || tooLong || (remaining != null && remaining <= 0))
                ? null
                : () async {
              setState(() => _starting = true);
              final err = await vm.startSeparation(
                song: widget.song,
                karaoke: _karaoke,
                vocals: _vocals,
              );
              if (!context.mounted) return;
              setState(() => _starting = false);
              if (err != null) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
              } else {
                Navigator.pop(context);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Preparing karaoke…')),
                );
              }
            },
            child: _starting
                ? const SizedBox(
              height: 20,
              width: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
                : const Text('Start'),
          ),
        ],
      ),
    );
  }
}

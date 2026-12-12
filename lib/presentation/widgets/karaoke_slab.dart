import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../viewmodels/karaoke_viewmodel.dart';

class KaraokeSlab extends StatelessWidget {
  const KaraokeSlab({super.key});

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<KaraokeViewModel>();
    if (!vm.showStatusSlab) return const SizedBox.shrink();

    final progress = vm.slabProgress;

    return Material(
      color: const Color(0xFF1E1E1E),
      child: InkWell(
        onTap: () {
          // Optional: open player or a detail sheet later
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  const Icon(Icons.auto_awesome, color: Colors.white70, size: 20),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          vm.slabTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (vm.slabSubtitle.isNotEmpty)
                          Text(
                            vm.slabSubtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // Progress: indeterminate if null, else 0–1 download
            if (progress == null)
              const LinearProgressIndicator(
                minHeight: 2,
                backgroundColor: Colors.white12,
              )
            else
              LinearProgressIndicator(
                value: progress,
                minHeight: 2,
                backgroundColor: Colors.white12,
              ),
          ],
        ),
      ),
    );
  }
}
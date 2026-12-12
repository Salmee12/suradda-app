import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../viewmodels/online_room_viewmodel.dart';
import '../../viewmodels/room_connection.dart';
import '../../widgets/connection_banner.dart';
import '../../../services/audio/playback_service.dart';

class PartyView extends StatelessWidget {
  const PartyView({super.key});

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<OnlineRoomViewModel>();
    final playback = context.watch<PlaybackService>();
    final room = vm.room;
    final song = playback.currentSong;
    final offline = vm.connection.isBroken;


    Future<void> _confirmLeave(BuildContext context, OnlineRoomViewModel vm) async {
      if (!vm.isHost) {
        vm.leaveParty();
        return;
      }
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('End the party?'),
          content: const Text('Leaving will end the party for everyone.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Stay')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('End party')),
          ],
        ),
      );
      if (ok == true) vm.leaveParty();
    }

    return Scaffold(
      appBar: AppBar(
        title: Text('Party ${room?.code ?? ''}'),

        actions: [
          IconButton(
            icon: const Icon(Icons.exit_to_app),
            tooltip: 'Leave Party',
            onPressed: () => _confirmLeave(context, vm),

          ),
        ],
      ),
      body: Stack(
        children: [
          Column(
            children: [
              ConnectionBanner(
                  connection: vm.connection,
                  onRetry: vm.retryConnection,
                  onLeave: () => _confirmLeave(context, vm)
              ),
              // Now playing
              Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: song == null
                    ? const Text('Nothing playing yet')
                    : Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: song.artworkUrl != null
                          ? Image.network(song.artworkUrl!, width: 56, height: 56, fit: BoxFit.cover)
                          : Container(
                        width: 56,
                        height: 56,
                        color: Colors.white24,
                        child: const Icon(Icons.music_note),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(song.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                          Text(song.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
                          if (vm.isHost && vm.changeRequestCount > 0)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                vm.changeRequestCount == 1
                                    ? '1 wants a change'
                                    : '${vm.changeRequestCount} want a change',
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.primary,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Text(room?.isPlaying == true ? 'Playing' : 'Paused',
                        style: TextStyle(color: Theme.of(context).colorScheme.primary)),
                  ],
                ),
              ),
              if (vm.isHost && song == null)
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    'Wait for everyone to join, then pick a song from the Library — songs chosen before a member joins won\'t reach them.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.grey, fontSize: 12),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    const Icon(Icons.groups, size: 18),
                    const SizedBox(width: 6),
                    Text('${vm.participants.length} in this party',
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    if (offline) ...[
                      const SizedBox(width: 6),
                      const Expanded(
                        child: Text('(may be out of date)',
                            style: TextStyle(color: Colors.grey, fontSize: 11)),
                      ),
                    ],
                  ],
                ),
              ),
              Expanded(
                child: vm.participants.isEmpty
                    ? const Center(child: Text('Waiting for participants...'))
                    : ListView.builder(
                  itemCount: vm.participants.length,
                  itemBuilder: (context, index) {
                    final p = vm.participants[index];
                    final isThisHost = room != null && p.userId == room.hostId;
                    return ListTile(
                      leading: CircleAvatar(
                        backgroundColor: isThisHost
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.surfaceContainerHighest,
                        foregroundColor: isThisHost ? Colors.black : Colors.white,
                        child: Text(p.username[0].toUpperCase(),
                            style: const TextStyle(fontWeight: FontWeight.w700)),
                      ),
                      title: Text(p.username),
                      trailing: isThisHost
                          ? Chip(
                        label: const Text('Host'),
                        visualDensity: VisualDensity.compact,
                        backgroundColor:
                        Theme.of(context).colorScheme.primary,
                        labelStyle: const TextStyle(
                            color: Colors.black, fontWeight: FontWeight.w700),
                        side: BorderSide.none,
                      )
                          : null,
                    );
                  },
                ),
              ),
              _ReactionBar(vm: vm),
            ],
          ),
          Positioned.fill(
            child: _ReactionOverlay(stream: vm.reactions),
          ),
        ],
      ),
    );
  }
}

const _reactionVisuals = <String, String>{
  'like': '👍',
  'dislike': '👎',
  'love': '❤️',
  'ok': '👌',
  'change': 'Change কর',
};

class _ReactionBar extends StatelessWidget {
  final OnlineRoomViewModel vm;

  const _ReactionBar({required this.vm});

  @override
  Widget build(BuildContext context) {
    final canChange = !vm.isHost &&
        !vm.changeRequestPending &&
        (vm.room?.currentSongId?.isNotEmpty ?? false);
    final emojiEnabled = vm.isConnected && !vm.emojiCoolingDown;

    Widget emojiButton(String kind) {
      final label = _reactionVisuals[kind]!;
      return IconButton(
        onPressed: emojiEnabled
            ? () {
          HapticFeedback.lightImpact();
          vm.sendReaction(kind);
        }
            : null,
        icon: Text(label, style: const TextStyle(fontSize: 26)),
        tooltip: kind,
      );
    }

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            emojiButton('like'),
            emojiButton('ok'),
            emojiButton('dislike'),
            emojiButton('love'),
            if (!vm.isHost)
              TextButton(
                onPressed: canChange && vm.isConnected
                    ? () {
                  HapticFeedback.selectionClick();
                  vm.sendReaction('change');
                }
                    : null,
                child: Text(
                  vm.changeRequestPending ? 'Asked' : 'Change কর',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _FloatItem {
  final int id;
  final String kind;
  final double x;

  _FloatItem(this.id, this.kind, this.x);
}

class _ReactionOverlay extends StatefulWidget {
  final Stream<ReactionEvent> stream;

  const _ReactionOverlay({required this.stream});

  @override
  State<_ReactionOverlay> createState() => _ReactionOverlayState();
}

class _ReactionOverlayState extends State<_ReactionOverlay> {
  static const _maxConcurrent = 18;

  final List<_FloatItem> _items = [];
  StreamSubscription<ReactionEvent>? _sub;
  var _nextId = 0;
  final _random = math.Random();

  @override
  void initState() {
    super.initState();
    _sub = widget.stream.listen(_onReaction);
  }

  @override
  void didUpdateWidget(covariant _ReactionOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stream != widget.stream) {
      _sub?.cancel();
      _sub = widget.stream.listen(_onReaction);
    }
  }

  void _onReaction(ReactionEvent event) {
    if (!mounted) return;
    setState(() {
      _items.add(_FloatItem(_nextId++, event.kind, 0.15 + _random.nextDouble() * 0.7));
      while (_items.length > _maxConcurrent) {
        _items.removeAt(0);
      }
    });
  }

  void _remove(int id) {
    if (!mounted) return;
    setState(() => _items.removeWhere((item) => item.id == id));
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Stack(
        children: [
          for (final item in _items)
            Positioned.fill(
              key: ValueKey(item.id),
              child: _FloatingReaction(
                item: item,
                onDone: () => _remove(item.id),
              ),
            ),
        ],
      ),
    );
  }
}

class _FloatingReaction extends StatelessWidget {
  final _FloatItem item;
  final VoidCallback onDone;

  const _FloatingReaction({
    required this.item,
    required this.onDone,
  });

  @override
  Widget build(BuildContext context) {
    final visual = _reactionVisuals[item.kind] ?? item.kind;
    final isChange = item.kind == 'change';
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 2600),
      onEnd: onDone,
      builder: (context, t, child) {
        final fade = t < 0.75 ? 1.0 : ((1 - t) / 0.25).clamp(0.0, 1.0).toDouble();
        return Align(
          alignment: Alignment(item.x * 2 - 1, 0.55 - 1.4 * t),
          child: Opacity(opacity: fade, child: child),
        );
      },
      child: isChange
          ? Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0xB8000000),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          visual,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
        ),
      )
          : Text(visual, style: const TextStyle(fontSize: 40)),
    );
  }
}
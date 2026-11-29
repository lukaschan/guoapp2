import 'package:flutter/material.dart';

import 'hongguo_series.dart';
import 'models.dart';
import 'remote_widgets.dart';

bool seasonUpcoming(Drama drama, DateTime now) {
  final date = DateTime.tryParse(drama.onlineDate);
  if (date == null) return drama.episodes == 0;
  return date.isAfter(DateTime(now.year, now.month, now.day));
}

String? seasonOnlineLabel(Drama drama, DateTime now) {
  final date = DateTime.tryParse(drama.onlineDate);
  if (date == null) return null;
  String two(int value) => value.toString().padLeft(2, '0');
  final day = '${two(date.month)}-${two(date.day)}';
  return seasonUpcoming(drama, now) ? '$day 待上线' : '$day 上线';
}

String seasonStatusText(
  HongguoSeriesEntry entry, {
  required bool selected,
  required WatchEntry? watched,
  required DateTime now,
}) {
  if (selected) return '正在浏览';
  if (watched != null && !watched.finished) {
    return '看至第${watched.episode}集';
  }
  if (seasonUpcoming(entry.drama, now)) return '待上线';
  return entry.drama.episodes > 0 ? '共 ${entry.drama.episodes} 集' : '';
}

class SeasonStrip extends StatefulWidget {
  const SeasonStrip({
    super.key,
    required this.entries,
    required this.currentId,
    required this.watched,
    required this.unreadIds,
    required this.onSelected,
  });
  final List<HongguoSeriesEntry> entries;
  final String currentId;
  final WatchEntry? Function(String id) watched;
  final Set<String> unreadIds;
  final ValueChanged<HongguoSeriesEntry> onSelected;

  @override
  State<SeasonStrip> createState() => _SeasonStripState();
}

class _SeasonStripState extends State<SeasonStrip> {
  static const _cardWidth = 116.0;
  static const _gap = 8.0;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _reveal(animate: false);
  }

  @override
  void didUpdateWidget(SeasonStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentId != widget.currentId) _reveal(animate: true);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _reveal({required bool animate}) {
    final index = widget.entries.indexWhere(
      (entry) => entry.drama.id == widget.currentId,
    );
    if (index <= 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final offset = (index * (_cardWidth + _gap) - _cardWidth / 2).clamp(
        0.0,
        _scroll.position.maxScrollExtent,
      );
      if (animate) {
        _scroll.animateTo(
          offset,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      } else {
        _scroll.jumpTo(offset);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final unit = widget.entries.isEmpty ? '季' : widget.entries.first.unit;
    return Container(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: .55),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Icon(Icons.layers_rounded, size: 16, color: colors.primary),
                const SizedBox(width: 6),
                Text(
                  '系列多季',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: .16),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '共 ${widget.entries.length} $unit',
                    style: TextStyle(fontSize: 12, color: colors.primary),
                  ),
                ),
                const Spacer(),
                Text(
                  '左右滑动切换',
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 90,
            child: ListView.separated(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              itemCount: widget.entries.length,
              separatorBuilder: (_, _) => const SizedBox(width: _gap),
              itemBuilder: (context, index) =>
                  _card(context, widget.entries[index]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(BuildContext context, HongguoSeriesEntry entry) {
    final colors = Theme.of(context).colorScheme;
    final selected = entry.drama.id == widget.currentId;
    final foreground = selected
        ? colors.onPrimaryContainer
        : colors.onSurface;
    final muted = selected
        ? colors.onPrimaryContainer.withValues(alpha: .8)
        : colors.onSurfaceVariant;
    final now = DateTime.now();
    final status = seasonStatusText(
      entry,
      selected: selected,
      watched: widget.watched(entry.drama.id),
      now: now,
    );
    final online = seasonOnlineLabel(entry.drama, now);
    final unread = widget.unreadIds.contains(entry.drama.id);
    return RemoteTarget(
      key: ValueKey('series-${entry.drama.id}'),
      selected: selected,
      radius: 12,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      label: '第${entry.season}${entry.unit}',
      onPressed: selected ? null : () => widget.onSelected(entry),
      child: SizedBox(
        width: _cardWidth,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              children: [
                Flexible(
                  child: Text(
                    '第${entry.season}${entry.unit}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: foreground,
                    ),
                  ),
                ),
                if (selected) ...[
                  const SizedBox(width: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: colors.onPrimaryContainer.withValues(alpha: .14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '当前',
                      style: TextStyle(
                        fontSize: 10,
                        color: colors.onPrimaryContainer,
                      ),
                    ),
                  ),
                ],
                if (unread) ...[
                  const SizedBox(width: 4),
                  Icon(
                    Icons.fiber_new_rounded,
                    size: 16,
                    color: colors.primary,
                  ),
                ],
              ],
            ),
            if (status.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(
                status,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: muted),
              ),
            ],
            if (online != null) ...[
              const SizedBox(height: 3),
              Text(
                online,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: muted.withValues(alpha: .7),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import '../../models/movie.dart';

void showServerSelectionSheet({
  required BuildContext context,
  required List<StreamServer> servers,
  required int selectedIndex,
  required ValueChanged<int> onSelectServer,

  /// Finding 92: the player already capped this list (best 5 +
  /// selected + GOT Hindi pin). Capping again here dropped the
  /// play4u.org pin, so an already-capped list is shown as-is.
  bool alreadyCapped = false,
}) {
  // Visible cap: best 5 only, plus the selected server and any
  // Hindi Watch pin beyond the cap. Returned index is the
  // original pool index, not the capped-list position.
  final visibleIndices = alreadyCapped
      ? <int>[for (var i = 0; i < servers.length; i++) i]
      : <int>[
          for (var i = 0; i < servers.length && i < 5; i++) i,
        ];
  if (!alreadyCapped) {
    for (var i = 5; i < servers.length; i++) {
      final s = servers[i];
      if (i == selectedIndex ||
          s.configId == 'hdhub4u' ||
          s.url.toLowerCase().contains('hdplay4u.tv') ||
          // Finding 92: same pin set as the download sheet;
          // play4u.org (GOT HD Hindi) was missing here.
          s.url.toLowerCase().contains('play4u.org')) {
        visibleIndices.add(i);
      }
    }
  }
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF131720),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) {
      return Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(ctx).size.height * 0.85,
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF2B3244),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Row(
                  children: [
                    const Icon(Icons.dns_rounded, color: Color(0xFFE50914), size: 22),
                    const SizedBox(width: 10),
                    const Text(
                      'Choose Server',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.close, color: Color(0xFF9EA3AE), size: 20),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const Divider(color: Color(0xFF202634), height: 16),
                const SizedBox(height: 4),
                Flexible(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ...visibleIndices.map((idx) {
                          final s = servers[idx];
                          final isSelected = idx == selectedIndex;
                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? const Color(0xFFE50914).withValues(alpha: 0.15)
                                  : const Color(0xFF1A1F2C),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: isSelected
                                    ? const Color(0xFFE50914)
                                    : const Color(0xFF202634),
                              ),
                            ),
                            child: ListTile(
                              dense: true,
                              leading: CircleAvatar(
                                radius: 12,
                                backgroundColor: isSelected
                                    ? const Color(0xFFE50914)
                                    : const Color(0xFF2B3244),
                                child: Text(
                                  '${visibleIndices.indexOf(idx) + 1}',
                                  style: TextStyle(
                                    color: isSelected
                                        ? Colors.white
                                        : const Color(0xFF9EA3AE),
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              title: Text(
                                s.name,
                                style: TextStyle(
                                  color: isSelected
                                      ? Colors.white
                                      : const Color(0xFFD0D4DC),
                                  fontWeight: isSelected
                                      ? FontWeight.bold
                                      : FontWeight.w500,
                                  fontSize: 13,
                                ),
                              ),
                              subtitle: Text(
                                'Quality: ${s.quality}',
                                style: const TextStyle(
                                  color: Color(0xFF9EA3AE),
                                  fontSize: 10.5,
                                ),
                              ),
                              trailing: isSelected
                                  ? const Icon(Icons.check_circle_rounded,
                                      color: Color(0xFFE50914), size: 18)
                                  : null,
                              onTap: () {
                                Navigator.pop(ctx);
                                onSelectServer(idx);
                              },
                            ),
                          );
                        }),
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1A1F2C),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFF2B3244)),
                          ),
                          child: const Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(Icons.info_outline_rounded, color: Colors.amber, size: 18),
                              SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Switch server anytime if one is unavailable or slow for this title.',
                                  style: TextStyle(
                                    color: Color(0xFF9EA3AE),
                                    fontSize: 11.5,
                                    height: 1.4,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

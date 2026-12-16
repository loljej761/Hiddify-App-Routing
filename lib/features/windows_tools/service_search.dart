// Offline suggestions only. Never infer additional domains from a brand.
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';

typedef ServiceMatch = ({String host, String title, bool saved});
typedef DirectoryEntry = ({String host, List<String> names, String reviewed, String reference});
const directoryEntries = <DirectoryEntry>[
  (host: 'youtube.com', names: ['YouTube', 'ютуб', 'ютюб'], reviewed: '2026-12-15', reference: 'https://youtube.com/'),
  (host: 'discord.com', names: ['Discord', 'дискорд'], reviewed: '2026-12-15', reference: 'https://discord.com/'),
  (
    host: 'chatgpt.com',
    names: ['ChatGPT', 'чатгпт', 'чатджипити'],
    reviewed: '2026-12-15',
    reference: 'https://chatgpt.com/',
  ),
  (host: 'github.com', names: ['GitHub', 'гитхаб'], reviewed: '2026-12-15', reference: 'https://github.com/'),
  (host: 'spotify.com', names: ['Spotify', 'спотифай'], reviewed: '2026-12-15', reference: 'https://spotify.com/'),
  (host: 'twitch.tv', names: ['Twitch', 'твич'], reviewed: '2026-12-15', reference: 'https://twitch.tv/'),
  (
    host: 'instagram.com',
    names: ['Instagram', 'инстаграм'],
    reviewed: '2026-12-15',
    reference: 'https://apps.apple.com/us/app/instagram/id389801252',
  ),
  (host: 'reddit.com', names: ['Reddit', 'реддит'], reviewed: '2026-12-15', reference: 'https://reddit.com/'),
  (host: 'netflix.com', names: ['Netflix', 'нетфликс'], reviewed: '2026-12-15', reference: 'https://netflix.com/'),
  (host: 'google.com', names: ['Google', 'гугл'], reviewed: '2026-12-15', reference: 'https://google.com/'),
];
final serviceDirectory = Map<String, List<String>>.unmodifiable({for (final e in directoryEntries) e.host: e.names});
String _key(String s) => s.toLowerCase().replaceAll(RegExp(r'\s+'), '');
List<ServiceMatch> searchServices(String text, Set<String> sites) {
  final q = _key(text);
  if (q.isEmpty || text.contains(RegExp('[/?:#@;,]'))) return [];
  final hits = <({int rank, ServiceMatch match})>[];
  final raw = text.trim().toLowerCase();
  String? literal;
  try {
    literal = WindowsAppRouting.domains(raw).singleOrNull;
  } on FormatException {
    /* a service name */
  }
  for (final host in {...sites, ...serviceDirectory.keys, if (literal != null) literal}) {
    final names = serviceDirectory[host];
    final keys = [host, if (names != null) ...names.map(_key)];
    final saved = sites.contains(host);
    if (host != literal && !keys.any((k) => k.contains(q))) continue;
    final rank = host == literal
        ? 0
        : saved
        ? 1
        : keys.contains(q)
        ? 2
        : keys.any((k) => k.startsWith(q))
        ? 3
        : 4;
    hits.add((rank: rank, match: (host: host, title: names?.first ?? host, saved: saved)));
  }
  hits.sort((a, b) => a.rank != b.rank ? a.rank.compareTo(b.rank) : a.match.host.compareTo(b.match.host));
  return hits.take(5).map((e) => e.match).toList();
}

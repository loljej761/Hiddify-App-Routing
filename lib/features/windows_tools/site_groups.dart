// Opt-in groups. A manual domain never opts a user into new routes.
// Only service-specific suffixes belong here. No shared identity or cloud providers.
typedef SiteGroup = ({String name, List<String> related});
const siteGroups = <String, SiteGroup>{
  'youtube.com': (
    name: 'YouTube',
    related: ['youtu.be', 'ytimg.com', 'googlevideo.com', 'youtube-nocookie.com', 'youtubei.googleapis.com'],
  ),
  'discord.com': (name: 'Discord', related: ['discord.gg', 'discordapp.com', 'discordapp.net']),
  'chatgpt.com': (name: 'ChatGPT', related: ['oaistatic.com', 'oaiusercontent.com', 'auth.openai.com']),
  'twitch.tv': (name: 'Twitch', related: ['ttvnw.net', 'jtvnw.net', 'twitchcdn.net']),
};

bool withinSite(String host, String root) => host == root || host.endsWith('.$root');
String serviceRoot(String host) {
  for (final entry in siteGroups.entries) {
    if (withinSite(host, entry.key) || entry.value.related.any((suffix) => withinSite(host, suffix))) return entry.key;
  }
  return host;
}

List<String> groupRoutes(
  Iterable<String> roots,
  Iterable<String> grouped,
  Iterable<String> exceptions, {
  Map<String, List<String>> linked = const {},
}) {
  final result = roots.toSet();
  final managed = grouped.toSet();
  for (final root in roots) {
    for (final suffix in <String>[if (managed.contains(root)) ...?siteGroups[root]?.related, ...?linked[root]]) {
      if (!exceptions.any((other) => withinSite(other, suffix) || withinSite(suffix, other))) result.add(suffix);
    }
  }
  return result.toList();
}

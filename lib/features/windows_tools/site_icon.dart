import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:simple_icons/simple_icons.dart';

// Resolve against complete DNS labels. No server receives the user's list.
const siteMarks = <String, (IconData, Color)>{
  'youtube.com': (SimpleIcons.youtube, SimpleIconColors.youtube),
  'discord.com': (SimpleIcons.discord, SimpleIconColors.discord),
  'openai.com': (SimpleIcons.openai, SimpleIconColors.openai),
  'google.com': (SimpleIcons.google, SimpleIconColors.google),
  'github.com': (SimpleIcons.github, SimpleIconColors.github),
  'instagram.com': (SimpleIcons.instagram, SimpleIconColors.instagram),
  'x.com': (SimpleIcons.x, SimpleIconColors.x),
  'twitter.com': (SimpleIcons.twitter, SimpleIconColors.twitter),
  'reddit.com': (SimpleIcons.reddit, SimpleIconColors.reddit),
  'facebook.com': (SimpleIcons.facebook, SimpleIconColors.facebook),
  'tiktok.com': (SimpleIcons.tiktok, SimpleIconColors.tiktok),
  'spotify.com': (SimpleIcons.spotify, SimpleIconColors.spotify),
  'netflix.com': (SimpleIcons.netflix, SimpleIconColors.netflix),
  'whatsapp.com': (SimpleIcons.whatsapp, SimpleIconColors.whatsapp),
  'pinterest.com': (SimpleIcons.pinterest, SimpleIconColors.pinterest),
  'twitch.com': (SimpleIcons.twitch, SimpleIconColors.twitch),
  'microsoft.com': (SimpleIcons.microsoft, SimpleIconColors.microsoft),
  'apple.com': (SimpleIcons.apple, SimpleIconColors.apple),
  'roblox.com': (SimpleIcons.roblox, SimpleIconColors.roblox),
  'amazon.com': (SimpleIcons.amazon, SimpleIconColors.amazon),
  'linkedin.com': (SimpleIcons.linkedin, SimpleIconColors.linkedin),
  'zoom.com': (SimpleIcons.zoom, SimpleIconColors.zoom),
  'paypal.com': (SimpleIcons.paypal, SimpleIconColors.paypal),
  'patreon.com': (SimpleIcons.patreon, SimpleIconColors.patreon),
  'dropbox.com': (SimpleIcons.dropbox, SimpleIconColors.dropbox),
  'slack.com': (SimpleIcons.slack, SimpleIconColors.slack),
  'tumblr.com': (SimpleIcons.tumblr, SimpleIconColors.tumblr),
  'cloudflare.com': (SimpleIcons.cloudflare, SimpleIconColors.cloudflare),
  'soundcloud.com': (SimpleIcons.soundcloud, SimpleIconColors.soundcloud),
  'vimeo.com': (SimpleIcons.vimeo, SimpleIconColors.vimeo),
  'canva.com': (SimpleIcons.canva, SimpleIconColors.canva),
  'figma.com': (SimpleIcons.figma, SimpleIconColors.figma),
  'medium.com': (SimpleIcons.medium, SimpleIconColors.medium),
  'quora.com': (SimpleIcons.quora, SimpleIconColors.quora),
  'imdb.com': (SimpleIcons.imdb, SimpleIconColors.imdb),
  'messenger.com': (SimpleIcons.messenger, SimpleIconColors.messenger),
  'threads.com': (SimpleIcons.threads, SimpleIconColors.threads),
  'gmail.com': (SimpleIcons.gmail, SimpleIconColors.gmail),
  'gitlab.com': (SimpleIcons.gitlab, SimpleIconColors.gitlab),
  'docker.com': (SimpleIcons.docker, SimpleIconColors.docker),
  'stackoverflow.com': (SimpleIcons.stackoverflow, SimpleIconColors.stackoverflow),
  'wordpress.com': (SimpleIcons.wordpress, SimpleIconColors.wordpress),
  'coursera.com': (SimpleIcons.coursera, SimpleIconColors.coursera),
  'snapchat.com': (SimpleIcons.snapchat, SimpleIconColors.snapchat),
  'duolingo.com': (SimpleIcons.duolingo, SimpleIconColors.duolingo),
  'kick.com': (SimpleIcons.kick, SimpleIconColors.kick),
  'notion.com': (SimpleIcons.notion, SimpleIconColors.notion),
  'adobe.com': (SimpleIcons.adobe, SimpleIconColors.adobe),
  'behance.com': (SimpleIcons.behance, SimpleIconColors.behance),
  'fastly.com': (SimpleIcons.fastly, SimpleIconColors.fastly),
  'ea.com': (SimpleIcons.ea, SimpleIconColors.ea),
  'epicgames.com': (SimpleIcons.epicgames, SimpleIconColors.epicgames),
  'nvidia.com': (SimpleIcons.nvidia, SimpleIconColors.nvidia),
  'mega.com': (SimpleIcons.mega, SimpleIconColors.mega),
  'bitbucket.com': (SimpleIcons.bitbucket, SimpleIconColors.bitbucket),
  'tidal.com': (SimpleIcons.tidal, SimpleIconColors.tidal),
  'dailymotion.com': (SimpleIcons.dailymotion, SimpleIconColors.dailymotion),
  'chatgpt.com': (SimpleIcons.openai, SimpleIconColors.openai),
  'youtu.be': (SimpleIcons.youtube, SimpleIconColors.youtube),
  'music.youtube.com': (SimpleIcons.youtubemusic, SimpleIconColors.youtubemusic),
  'googlevideo.com': (SimpleIcons.youtube, SimpleIconColors.youtube),
  'discord.gg': (SimpleIcons.discord, SimpleIconColors.discord),
  'discordapp.net': (SimpleIcons.discord, SimpleIconColors.discord),
  'discordapp.com': (SimpleIcons.discord, SimpleIconColors.discord),
  'twitch.tv': (SimpleIcons.twitch, SimpleIconColors.twitch),
  't.me': (SimpleIcons.telegram, SimpleIconColors.telegram),
  'telegram.org': (SimpleIcons.telegram, SimpleIconColors.telegram),
  'web.telegram.org': (SimpleIcons.telegram, SimpleIconColors.telegram),
  'vk.com': (SimpleIcons.vk, SimpleIconColors.vk),
  'vk.ru': (SimpleIcons.vk, SimpleIconColors.vk),
  'redd.it': (SimpleIcons.reddit, SimpleIconColors.reddit),
  'wikipedia.org': (SimpleIcons.wikipedia, SimpleIconColors.wikipedia),
  'signal.org': (SimpleIcons.signal, SimpleIconColors.signal),
  'notion.so': (SimpleIcons.notion, SimpleIconColors.notion),
  'store.steampowered.com': (SimpleIcons.steam, SimpleIconColors.steam),
  'steampowered.com': (SimpleIcons.steam, SimpleIconColors.steam),
  'steamcommunity.com': (SimpleIcons.steam, SimpleIconColors.steam),
  'google.ru': (SimpleIcons.google, SimpleIconColors.google),
  'mail.google.com': (SimpleIcons.gmail, SimpleIconColors.gmail),
  'drive.google.com': (SimpleIcons.googledrive, SimpleIconColors.googledrive),
  'maps.google.com': (SimpleIcons.googlemaps, SimpleIconColors.googlemaps),
  'play.google.com': (SimpleIcons.googleplay, SimpleIconColors.googleplay),
  'translate.google.com': (SimpleIcons.googletranslate, SimpleIconColors.googletranslate),
  'speedtest.net': (SimpleIcons.speedtest, SimpleIconColors.speedtest),
  'proton.me': (SimpleIcons.proton, SimpleIconColors.proton),
  'protonmail.com': (SimpleIcons.protonmail, SimpleIconColors.protonmail),
  'threads.net': (SimpleIcons.threads, SimpleIconColors.threads),
  'bing.com': (SimpleIcons.microsoftbing, SimpleIconColors.microsoftbing),
  'outlook.com': (SimpleIcons.microsoftoutlook, SimpleIconColors.microsoftoutlook),
  'archive.org': (SimpleIcons.internetarchive, SimpleIconColors.internetarchive),
  'mega.nz': (SimpleIcons.mega, SimpleIconColors.mega),
  'zoom.us': (SimpleIcons.zoom, SimpleIconColors.zoom),
  'github.io': (SimpleIcons.github, SimpleIconColors.github),
  'googleapis.com': (SimpleIcons.google, SimpleIconColors.google),
  'ytimg.com': (SimpleIcons.youtube, SimpleIconColors.youtube),
  't.co': (SimpleIcons.x, SimpleIconColors.x),
  'g.co': (SimpleIcons.google, SimpleIconColors.google),
  'gemini.google.com': (SimpleIcons.google, SimpleIconColors.google),
  's.team': (SimpleIcons.steam, SimpleIconColors.steam),
  'youtube-nocookie.com': (SimpleIcons.youtube, SimpleIconColors.youtube),
  'viber.com': (SimpleIcons.viber, SimpleIconColors.viber),
  'duckduckgo.com': (SimpleIcons.duckduckgo, SimpleIconColors.duckduckgo),
  'pinterest.ru': (SimpleIcons.pinterest, SimpleIconColors.pinterest),
  'hulu.com': (SimpleIcons.hulu, SimpleIconColors.hulu),
};
(IconData, Color)? siteMark(String host) {
  var key = host.toLowerCase();
  while (true) {
    final match = siteMarks[key];
    if (match != null) return match;
    final dot = key.indexOf('.');
    if (dot < 0) return null;
    key = key.substring(dot + 1);
  }
}

// Pick the higher WCAG contrast against an opaque brand or fallback tile.
Color siteForeground(Color background) => background.computeLuminance() > .179 ? Colors.black : Colors.white;

class SiteIcon extends StatelessWidget {
  const SiteIcon(this.host, {super.key, this.bytes});
  final Uint8List? bytes;
  final String host;
  @override
  Widget build(BuildContext context) {
    if (bytes != null) return Image.memory(bytes!, width: 26, height: 26, errorBuilder: (_, _, _) => SiteIcon(host));
    final mark = siteMark(host);
    final initial = host.replaceFirst(RegExp(r'^www\.'), '');
    final bg =
        mark?.$2 ?? Colors.primaries[host.codeUnits.fold<int>(0, (a, b) => a + b) % Colors.primaries.length].shade700;
    final fg = siteForeground(bg);
    return Container(
      width: 26,
      height: 26,
      alignment: Alignment.center,
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(7), color: bg),
      child: mark == null
          ? FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                initial.isEmpty ? '?' : initial[0].toUpperCase(),
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: fg),
              ),
            )
          : Icon(mark.$1, size: 17, color: fg),
    );
  }
}

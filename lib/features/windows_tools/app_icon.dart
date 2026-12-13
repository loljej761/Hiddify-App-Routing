import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;

// One bounded, local snapshot per screen. Do not retain executable paths in preferences.
final appIcons = FutureProvider.autoDispose<Map<String, Uint8List>>((ref) async {
  if (!Platform.isWindows || Platform.environment.containsKey('FLUTTER_TEST')) return {};
  const script = r'''
$ErrorActionPreference='SilentlyContinue'
[Console]::OutputEncoding=[Text.Encoding]::UTF8
Add-Type -AssemblyName System.Drawing
$session=[Diagnostics.Process]::GetCurrentProcess().SessionId
$seen=@{}
$paths=@(foreach($proc in Get-Process){if($proc.SessionId -eq $session){$proc.Path}})
foreach($key in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\App Paths','HKLM:\Software\Microsoft\Windows\CurrentVersion\App Paths'){
 $paths+=@(foreach($app in Get-ChildItem -LiteralPath $key){$app.GetValue('')})
}
foreach($entry in $paths){
 if($entry -isnot [string]){continue}
 $path=$entry.Trim('"')
 if($path -notmatch '\.exe$'){continue}
 if(!$path -or $path -notmatch '^[a-zA-Z]:\\' -or $seen.Count -ge 160){continue}
 $name=[IO.Path]::GetFileName($path)
 if($seen.ContainsKey($name)){continue}
 $seen[$name]=$true
 $icon=$null;$bitmap=$null;$buffer=$null
 try{
  if(([IO.DriveInfo]::new($path.Substring(0,3))).DriveType -ne 'Fixed'){continue}
  $icon=[Drawing.Icon]::ExtractAssociatedIcon($path)
  if(!$icon){continue}
  $bitmap=$icon.ToBitmap()
  $buffer=[IO.MemoryStream]::new()
  $bitmap.Save($buffer,[Drawing.Imaging.ImageFormat]::Png)
  [Console]::WriteLine($name+"|"+[Convert]::ToBase64String($buffer.ToArray()))
 }finally{
  if($buffer){$buffer.Dispose()}
  if($bitmap){$bitmap.Dispose()}
  if($icon){$icon.Dispose()}
 }
}
''';
  final shell = p.windows.join(
    Platform.environment['SystemRoot'] ?? r'C:\Windows',
    r'System32\WindowsPowerShell\v1.0\powershell.exe',
  );
  final process = await Process.start(shell, ['-NoProfile', '-NonInteractive', '-Command', script]);
  ref.onDispose(() => process.kill());
  final output = process.stdout.transform(utf8.decoder).transform(const LineSplitter()).toList();
  final errors = process.stderr.drain<void>();
  await process.exitCode.timeout(
    const Duration(seconds: 10),
    onTimeout: () {
      process.kill();
      return -1;
    },
  );
  await errors;
  final result = <String, Uint8List>{};
  for (final line in await output) {
    final parts = line.split('|');
    if (parts.length == 2 && parts.last.isNotEmpty && parts.last.length < 64000) {
      result[parts.first.toLowerCase()] = base64Decode(parts.last);
    }
  }
  return result;
});

class AppIcon extends ConsumerWidget {
  const AppIcon(this.name, {super.key});
  final String name;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final image = ref.watch(appIcons).valueOrNull?[name.toLowerCase()];
    const fallback = Icon(Icons.apps_rounded, size: 22);
    return image == null
        ? fallback
        : Image.memory(image, width: 22, height: 22, cacheWidth: 44, errorBuilder: (_, _, _) => fallback);
  }
}

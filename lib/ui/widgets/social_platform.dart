import 'package:flutter/cupertino.dart';

import 'package:veredas/l10n/app_localizations.dart';

/// Ícone Cupertino para a plataforma de uma rede social.
///
/// O conjunto da Apple não tem logos de marca (nem Facebook, nem Instagram),
/// então usamos o símbolo genérico mais próximo da função de cada rede —
/// câmera para Instagram, balão para WhatsApp. O `flutter_svg` com os logos
/// reais seria mais fiel, mas adiciona uma dependência só para isto —
/// deixamos para quando o solicitante pedir.
///
/// Compartilhado entre a tela Início e o editor de Administração → Dados da
/// base, para o admin ver na lista o mesmo ícone que a base vai ver.
IconData socialPlatformIcon(String platform) {
  final p = platform.toLowerCase();
  if (p.contains('instagram')) return CupertinoIcons.camera;
  if (p.contains('facebook')) return CupertinoIcons.person_2_fill;
  if (p.contains('whatsapp')) return CupertinoIcons.chat_bubble_2;
  if (p.contains('youtube')) return CupertinoIcons.play_circle;
  if (p == 'x' || p.contains('twitter')) return CupertinoIcons.at;
  if (p.contains('tiktok')) return CupertinoIcons.music_note;
  if (p.contains('spotify')) return CupertinoIcons.waveform;
  if (p.contains('email') || p.contains('gmail')) return CupertinoIcons.mail;
  if (p.contains('phone')) return CupertinoIcons.phone;
  return CupertinoIcons.link;
}

/// Nome da plataforma para exibir. Um valor desconhecido (vindo de uma
/// versão futura do CHECK) aparece como está, em vez de sumir.
String socialPlatformName(AppLocalizations l, String platform) =>
    switch (platform) {
      'instagram' => l.social_platform_instagram,
      'facebook' => l.social_platform_facebook,
      'youtube' => l.social_platform_youtube,
      'whatsapp' => l.social_platform_whatsapp,
      'tiktok' => l.social_platform_tiktok,
      'x' => l.social_platform_x,
      'site' => l.social_platform_site,
      _ => platform,
    };

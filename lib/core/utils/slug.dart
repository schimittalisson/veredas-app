/// Chaves legíveis derivadas de um nome: `scale_types.slug` e
/// `base_info.key`.
///
/// As duas colunas são únicas no servidor (índice), então uma colisão viraria
/// erro só depois da viagem — e a linha otimista já estaria na tela. Resolver
/// aqui custa uma consulta ao cache.
library;

/// "Café da Manhã" -> "cafe-da-manha"; com sufixo numérico se já existir em
/// [taken]. Um nome só de emoji ou pontuação vira [fallback], que o chamador
/// torna único (o servidor exige um valor).
String uniqueSlug(String name, Set<String> taken, {required String fallback}) {
  final slug = slugify(name);
  final base = slug.isEmpty ? fallback : slug;
  if (!taken.contains(base)) return base;
  for (var i = 2;; i++) {
    final candidate = '$base-$i';
    if (!taken.contains(candidate)) return candidate;
  }
}

/// Minúsculas, sem acento, só `[a-z0-9]` separados por hífen. Pode devolver
/// vazio.
String slugify(String name) {
  final buffer = StringBuffer();
  for (final char in name.toLowerCase().split('')) {
    final plain = _accents[char] ?? char;
    if (RegExp(r'[a-z0-9]').hasMatch(plain)) {
      buffer.write(plain);
    } else if (!buffer.toString().endsWith('-')) {
      buffer.write('-');
    }
  }
  return buffer.toString().replaceAll(RegExp(r'^-+|-+$'), '');
}

/// Só as letras acentuadas do português — `unaccent` mora no servidor e não
/// vale embarcar uma tabela Unicode inteira para gerar um slug.
const _accents = {
  'á': 'a', 'à': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a',
  'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e',
  'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i',
  'ó': 'o', 'ò': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o',
  'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u',
  'ç': 'c', 'ñ': 'n',
};

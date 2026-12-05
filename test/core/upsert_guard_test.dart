import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// O `insertOnConflictUpdate` do drift omite as colunas nulas de uma data
// class, e um campo apagado nunca saía do cache. A armadilha não dá erro nem
// aviso: só deixa dado velho na tela, e por isso já voltou três vezes antes de
// ser fechada de uma vez. O app usa `upsert` (`lib/data/local/upsert.dart`).
//
// Este teste é o que impede a quarta.

void main() {
  test('lib/ não chama insertOnConflictUpdate (use upsert)', () {
    final call = RegExp(r'\.insertOnConflictUpdate\(');
    final offenders = <String>[];

    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll(r'\', '/');
      if (path.endsWith('.g.dart')) continue;
      // O próprio upsert é feito sobre ele.
      if (path.endsWith('lib/data/local/upsert.dart')) continue;

      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (call.hasMatch(lines[i])) offenders.add('$path:${i + 1}');
      }
    }

    expect(
      offenders,
      isEmpty,
      reason: 'Troque por `.upsert(` — ver lib/data/local/upsert.dart.',
    );
  });
}

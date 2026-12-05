import 'package:drift/drift.dart';

/// Upsert que grava **todas** as colunas da linha, inclusive as nulas.
///
/// É o único upsert do app. O `insertOnConflictUpdate` do drift monta os
/// valores com `toColumns(nullToAbsent: true)`, que **omite as colunas nulas**
/// de uma data class — no INSERT e no `DO UPDATE SET`. Numa linha que já
/// existe no cache, isso quer dizer que um campo apagado não apaga nada: o
/// valor antigo fica. E fica para sempre, porque o pull seguinte manda o mesmo
/// null e ele é omitido de novo. Foi assim que um evento sem local continuava
/// mostrando o local antigo em todo aparelho que já o tinha, inclusive no do
/// admin que apagou.
///
/// Os Companions já ignoram a flag (gravam o que está em `Value`, inclusive
/// `Value(null)`, e deixam de fora só o `Value.absent()`), então passar um
/// Companion aqui funciona igual ao `insertOnConflictUpdate` — o que muda é a
/// data class, que passa a ser gravada inteira.
///
/// Há um teste que reprova `insertOnConflictUpdate` em `lib/`
/// (`test/core/upsert_guard_test.dart`): a armadilha não dá erro, só deixa
/// dado velho na tela.
extension UpsertAllColumns<T extends Table, D> on InsertStatement<T, D> {
  Future<int> upsert(Insertable<D> row) =>
      insertOnConflictUpdate(_AllColumns(row));
}

class _AllColumns<D> implements Insertable<D> {
  const _AllColumns(this._row);

  final Insertable<D> _row;

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) => _row.toColumns(false);
}

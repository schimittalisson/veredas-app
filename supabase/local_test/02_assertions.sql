-- =========================================================================
-- Asserções de RLS. Cada linha imprime PASS ou FAIL.
-- O run.sh conta os FAIL e usa isso como exit code.
--
-- Não use `psql -q` para rodar: as mensagens saem por RAISE NOTICE.
-- =========================================================================

-- -------------------------------------------------------------------------
-- Helpers. São security definer porque precisam trocar de role e ler
-- catálogos; nunca vão para o banco de produção (só o harness os aplica).
-- -------------------------------------------------------------------------
create schema if not exists test;

-- Simula um usuário autenticado dentro da transação corrente.
create or replace function test.act_as(p_uid uuid)
returns void
language plpgsql
as $$
begin
  perform set_config(
    'request.jwt.claims',
    json_build_object('sub', p_uid::text, 'role', 'authenticated')::text,
    true                                  -- is_local: morre no fim da tx
  );
  execute 'set local role authenticated';
end;
$$;

-- Compara um count com o esperado.
create or replace function test.expect_count(
  p_label text, p_sql text, p_expected bigint
)
returns void
language plpgsql
as $$
declare v bigint;
begin
  execute p_sql into v;
  if v = p_expected then
    raise notice 'PASS  % (=%)', p_label, v;
  else
    raise notice 'FAIL  % -> obtido %, esperado %', p_label, v, p_expected;
  end if;
end;
$$;

-- Espera que a escrita seja NEGADA (por RLS ou por trigger).
create or replace function test.expect_denied(p_label text, p_sql text)
returns void
language plpgsql
as $$
begin
  execute p_sql;
  raise notice 'FAIL  % -> a escrita foi PERMITIDA', p_label;
exception
  when insufficient_privilege then
    raise notice 'PASS  % (RLS negou)', p_label;
  when raise_exception then
    raise notice 'PASS  % (trigger negou: %)', p_label, sqlerrm;
end;
$$;

-- Espera que a escrita seja recusada por um CHECK CONSTRAINT (23514).
--
-- Separado de expect_denied de propósito: aquele captura 42501 (RLS) e P0001
-- (trigger). Se ele também aceitasse 23514, uma asserção de permissão passaria
-- por engano quando o insert falhasse por um motivo sem relação com RLS —
-- perderíamos justamente a precisão que faz o teste valer.
create or replace function test.expect_check_violation(p_label text, p_sql text)
returns void
language plpgsql
as $$
begin
  execute p_sql;
  raise notice 'FAIL  % -> a escrita foi PERMITIDA', p_label;
exception
  when check_violation then
    raise notice 'PASS  % (check recusou)', p_label;
end;
$$;

-- Espera que a escrita seja PERMITIDA.
create or replace function test.expect_allowed(p_label text, p_sql text)
returns void
language plpgsql
as $$
begin
  execute p_sql;
  raise notice 'PASS  %', p_label;
exception
  when others then
    raise notice 'FAIL  % -> negado: % (%)', p_label, sqlerrm, sqlstate;
end;
$$;

-- Espera um erro cuja mensagem case com o padrão (LIKE). Usado para os
-- códigos que as RPCs levantam com `raise exception`: expect_denied prova que
-- houve recusa, este prova QUAL recusa foi — a diferença entre "o convite
-- esgotou" e "você não é admin" é o que a tela mostra para o usuário.
create or replace function test.expect_error_like(
  p_label text, p_sql text, p_pattern text
)
returns void
language plpgsql
as $$
begin
  execute p_sql;
  raise notice 'FAIL  % -> nao houve erro', p_label;
exception
  when others then
    if sqlerrm like p_pattern then
      raise notice 'PASS  % (%)', p_label, sqlerrm;
    else
      raise notice 'FAIL  % -> erro inesperado: % (%)', p_label, sqlerrm, sqlstate;
    end if;
end;
$$;

-- Espera que um UPDATE afete exatamente N linhas (RLS filtra sem erro).
create or replace function test.expect_rowcount(
  p_label text, p_sql text, p_expected integer
)
returns void
language plpgsql
as $$
declare n integer;
begin
  execute p_sql;
  get diagnostics n = row_count;
  if n = p_expected then
    raise notice 'PASS  % (% linha(s))', p_label, n;
  else
    raise notice 'FAIL  % -> % linha(s), esperado %', p_label, n, p_expected;
  end if;
end;
$$;

-- Os helpers rodam como SECURITY INVOKER de propósito: precisam executar com o
-- role `authenticated` para que o RLS realmente se aplique dentro deles. Como
-- act_as() troca o role, o schema `test` tem de ser alcançável por ele.
grant usage on schema test to authenticated, anon;
grant execute on all functions in schema test to authenticated, anon;

\set nao_aprovado '11111111-1111-1111-1111-111111111111'
\set gerente      '22222222-2222-2222-2222-222222222222'
\set comum        '33333333-3333-3333-3333-333333333333'
\set aluno        '55555555-5555-5555-5555-555555555555'

\echo ''
\echo '=========== 1. Usuario NAO APROVADO nao ve nada ==========='
begin;
  select test.act_as(:'nao_aprovado');
  select test.expect_count('nao aprovado: events',            'select count(*) from public.events', 0);
  select test.expect_count('nao aprovado: scale_assignments',  'select count(*) from public.scale_assignments', 0);
  select test.expect_count('nao aprovado: prayer_posts',       'select count(*) from public.prayer_posts', 0);
  select test.expect_count('nao aprovado: scale_types',        'select count(*) from public.scale_types', 0);
  select test.expect_count('nao aprovado: weekly_slots',       'select count(*) from public.weekly_slots', 0);
  select test.expect_count('nao aprovado: base_info',          'select count(*) from public.base_info', 0);
  select test.expect_count('nao aprovado: social_links',       'select count(*) from public.social_links', 0);
  select test.expect_count('nao aprovado: documents',          'select count(*) from public.documents', 0);
  -- Precisa ver o proprio perfil, senao a tela /aguardando fica em limbo.
  select test.expect_count('nao aprovado: ve o proprio perfil','select count(*) from public.profiles', 1);
rollback;

\echo ''
\echo '=========== 2. Obreiro APROVADO le o conteudo ==========='
begin;
  select test.act_as(:'comum');
  -- 6 desde a migration 20260917000100, que acrescentou a escala de Almoço.
  select test.expect_count('obreiro: scale_types',   'select count(*) from public.scale_types', 6);
  select test.expect_count('obreiro: weekly_slots',  'select count(*) from public.weekly_slots', 40);
  select test.expect_count('obreiro: base_info',     'select count(*) from public.base_info', 4);
  select test.expect_count('obreiro: social_links',  'select count(*) from public.social_links', 3);
  select test.expect_count('obreiro: prayer_feed',   'select count(*) from public.prayer_feed', 1);
  -- Convites sao so do admin: um obreiro nao pode enumerar codigos validos.
  select test.expect_count('obreiro: NAO ve convites','select count(*) from public.invites', 0);
rollback;

\echo ''
\echo '=========== 3. Escalas: o requisito central do app ==========='
begin;
  select test.act_as(:'comum');
  select test.expect_denied(
    'obreiro comum NAO escala em servir-ao-todo',
    $q$insert into public.scale_assignments (scale_type_id, starts_on, assignee_name)
       values ((select id from public.scale_types where slug='servir-ao-todo'),
               current_date, 'Teste')$q$);
rollback;

begin;
  select test.act_as(:'gerente');
  select test.expect_allowed(
    'responsavel ESCALA em servir-ao-todo (a sua)',
    $q$insert into public.scale_assignments (scale_type_id, starts_on, assignee_name)
       values ((select id from public.scale_types where slug='servir-ao-todo'),
               current_date, 'Teste')$q$);
rollback;

begin;
  select test.act_as(:'gerente');
  select test.expect_denied(
    'responsavel NAO escala em lixo (nao e a sua)',
    $q$insert into public.scale_assignments (scale_type_id, starts_on, assignee_name)
       values ((select id from public.scale_types where slug='lixo'),
               current_date, 'Teste')$q$);
rollback;

-- Equipe na mesma atribuicao (migration 20260917000100). O CHECK
-- assignment_has_someone precisa aceitar a linha que so tem equipe: uma escala
-- de quatro pessoas sem responsavel geral e o caso normal do almoco.
begin;
  select test.act_as(:'gerente');
  select test.expect_allowed(
    'responsavel escala EQUIPE sem responsavel geral',
    $q$insert into public.scale_assignments
         (scale_type_id, starts_on, member_names)
       values ((select id from public.scale_types where slug='servir-ao-todo'),
               current_date, array['Ana','Bia','Caio','Dan'])$q$);
rollback;

begin;
  select test.act_as(:'gerente');
  select test.expect_check_violation(
    'atribuicao sem ninguem e recusada pelo check',
    $q$insert into public.scale_assignments (scale_type_id, starts_on)
       values ((select id from public.scale_types where slug='servir-ao-todo'),
               current_date)$q$);
rollback;

-- Administração das escalas pelo app (tela /admin/escalas). A tela é guardada
-- por um redirect, mas quem decide e o RLS: um APK modificado chega aqui.
begin;
  select test.act_as(:'gerente');
  select test.expect_denied(
    'obreiro NAO cria tipo de escala',
    $q$insert into public.scale_types (slug, name, cadence)
       values ('jardim', 'Jardim', 'weekly')$q$);
rollback;

begin;
  select test.act_as(:'gerente');
  select test.expect_rowcount(
    'obreiro NAO renomeia escala (RLS filtra, 0 linhas)',
    $q$update public.scale_types set name='Renomeada' where slug='lixo'$q$, 0);
  select test.expect_rowcount(
    'obreiro NAO reordena escala (0 linhas)',
    $q$update public.scale_types set ordering=99 where slug='lixo'$q$, 0);
rollback;

begin;
  select test.act_as(:'gerente');
  select test.expect_denied(
    'obreiro NAO se nomeia responsavel de lixo',
    $q$insert into public.scale_managers (scale_type_id, user_id)
       values ((select id from public.scale_types where slug='lixo'),
               '22222222-2222-2222-2222-222222222222')$q$);
rollback;

\echo ''
\echo '=========== 4. Escalada de privilegio ==========='
begin;
  select test.act_as(:'gerente');
  select test.expect_denied(
    'obreiro NAO se promove a admin',
    $q$update public.profiles set role='admin'
        where id='22222222-2222-2222-2222-222222222222'$q$);
rollback;

begin;
  select test.act_as(:'nao_aprovado');
  select test.expect_denied(
    'nao aprovado NAO se auto-aprova',
    $q$update public.profiles set is_approved=true
        where id='11111111-1111-1111-1111-111111111111'$q$);
rollback;

\echo ''
\echo '=========== 5. Resgate de convite ==========='
-- Complementar ao bloco 4: o obreiro nao pode se promover, MAS o convite tem
-- de funcionar. Se apenas um dos dois passar, a flag app.redeeming_invite
-- da migration 0800 esta errada.
begin;
  select test.act_as(:'nao_aprovado');
  select test.expect_count(
    'convite valido aprova o usuario',
    $q$select count(*) from (select public.redeem_invite('VEREDAS2026')) s$q$, 1);
  select test.expect_count(
    'apos resgate, is_approved = true',
    $q$select count(*) from public.profiles
        where id='11111111-1111-1111-1111-111111111111' and is_approved$q$, 1);
rollback;

begin;
  select test.act_as(:'nao_aprovado');
  select test.expect_denied(
    'codigo inexistente e rejeitado',
    $q$select public.redeem_invite('CODIGO-QUE-NAO-EXISTE')$q$);
rollback;

begin;
  select test.act_as(:'nao_aprovado');
  select test.expect_allowed(
    'codigo em minusculas funciona (case-insensitive)',
    $q$select public.redeem_invite('veredas2026')$q$);
rollback;

begin;
  select test.act_as(:'nao_aprovado');
  select public.redeem_invite('VEREDAS2026');
  select public.redeem_invite('VEREDAS2026');
  reset role;
  -- Idempotente: dois resgates do mesmo usuario nao gastam duas vagas.
  select test.expect_count('resgate repetido nao gasta 2 usos',
    $q$select uses from public.invites where code='VEREDAS2026'$q$, 1);
rollback;

-- O convite inicial passou a ser ilimitado (migration 20260921000100): a base
-- cresceu alem dos 20 usos com que ele nasceu. As duas asseroes abaixo sao um
-- par — a primeira prova que max_uses null nao esgota, a segunda prova que o
-- limite continua valendo quando existe. Se so a primeira passasse, teriamos
-- removido a checagem em vez de torna-la condicional.
begin;
  select test.expect_count('convite inicial e ilimitado',
    $q$select count(*) from public.invites
        where code='VEREDAS2026' and max_uses is null$q$, 1);
  select test.act_as(:'nao_aprovado');
  select test.expect_allowed('resgate em convite ilimitado (uses > 20)',
    $q$select public.redeem_invite('VEREDAS2026')$q$);
rollback;

begin;
  update public.invites set max_uses = 1, uses = 1 where code='VEREDAS2026';
  select test.act_as(:'nao_aprovado');
  select test.expect_error_like('convite COM limite ainda esgota',
    $q$select public.redeem_invite('VEREDAS2026')$q$, '%INVITE_EXHAUSTED%');
rollback;

begin;
  select test.act_as(:'comum');
  select test.expect_error_like('obreiro NAO edita convite',
    $q$select public.update_invite(gen_random_uuid(), 'ROUBADO')$q$,
    '%FORBIDDEN_NOT_ADMIN%');
rollback;

\echo ''
\echo '=========== 6. Mural de oracao ==========='
begin;
  select test.act_as(:'gerente');
  select test.expect_rowcount(
    'obreiro NAO edita post de outro (RLS filtra)',
    $q$update public.prayer_posts set body='invadido'
        where id='44444444-4444-4444-4444-444444444444'$q$, 0);
rollback;

begin;
  select test.act_as(:'comum');
  select test.expect_rowcount(
    'autor edita o proprio post',
    $q$update public.prayer_posts set body='editado pelo autor'
        where id='44444444-4444-4444-4444-444444444444'$q$, 1);
rollback;

begin;
  select test.act_as(:'nao_aprovado');
  select test.expect_denied(
    'nao aprovado NAO publica',
    $q$insert into public.prayer_posts (author_id,title,body)
       values ('11111111-1111-1111-1111-111111111111','Teste','Corpo')$q$);
rollback;

begin;
  select test.act_as(:'gerente');
  select test.expect_denied(
    'obreiro NAO publica em nome de outro',
    $q$insert into public.prayer_posts (author_id,title,body)
       values ('33333333-3333-3333-3333-333333333333','Falso','Corpo')$q$);
rollback;

\echo ''
\echo '=========== 7. Tela Inicio: so admin escreve ==========='
begin;
  select test.act_as(:'gerente');
  select test.expect_denied(
    'obreiro NAO cria aviso',
    $q$insert into public.announcements (author_id, body)
       values ('22222222-2222-2222-2222-222222222222','Aviso indevido')$q$);
  -- ATENCAO a semantica do RLS aqui, ela importa para o OutboxWorker (Fase 4):
  -- num UPDATE/DELETE, as linhas que reprovam no USING sao FILTRADAS em
  -- silencio (0 linhas), NAO geram erro. Só o WITH CHECK (INSERT, ou UPDATE que
  -- produza linha proibida) lança 42501. Ou seja: uma escrita negada pelo RLS
  -- volta 200 com 0 linhas, nao 403.
  select test.expect_rowcount(
    'obreiro NAO edita dados da base (RLS filtra, 0 linhas)',
    $q$update public.base_info set value='hackeado' where key='cep'$q$, 0);
  select test.expect_rowcount(
    'obreiro NAO exclui dados da base',
    $q$delete from public.base_info where key='cep'$q$, 0);
  select test.expect_denied(
    'obreiro NAO cria item em dados da base (WITH CHECK -> erro)',
    $q$insert into public.base_info (key,label,value)
       values ('pix','PIX','x')$q$);
  -- Garante que o valor realmente nao mudou, e nao apenas que a contagem bateu.
  select test.expect_count(
    'valor de base_info intacto apos as tentativas',
    $q$select count(*) from public.base_info
        where key='cep' and value='89204-620'$q$, 1);
rollback;

\echo ''
\echo '=========== 7b. Arquivos (documents) ==========='
-- O catálogo é publicado pela liderança e lido por todo aprovado. As duas
-- pontas importam: se a leitura vazasse para não aprovado, um cadastro pendente
-- veria material interno; se a escrita vazasse, qualquer obreiro mudaria o link
-- de um treinamento para onde quisesse.
begin;
  -- Promove o gerente a admin, mesmo caminho da seção 9.
  update public.profiles set role='admin', is_approved=true
   where id = :'gerente';

  select test.act_as(:'gerente');
  select test.expect_allowed('admin cadastra arquivo',
    $q$insert into public.documents (id, title, source_type, url)
       values ('dddddddd-dddd-dddd-dddd-dddddddddddd','Manual de discipulado',
               'link','https://drive.google.com/file/abc')$q$);
  reset role;

  select test.act_as(:'comum');
  select test.expect_count('obreiro aprovado LE os arquivos',
    $q$select count(*) from public.documents$q$, 1);
  select test.expect_denied(
    'obreiro NAO cadastra arquivo',
    $q$insert into public.documents (title, source_type, url)
       values ('Indevido','link','https://x.org/a')$q$);
  select test.expect_rowcount(
    'obreiro NAO edita arquivo (RLS filtra, 0 linhas)',
    $q$update public.documents set url='https://malicioso.org'
        where title='Manual de discipulado'$q$, 0);
  select test.expect_rowcount(
    'obreiro NAO exclui arquivo',
    $q$delete from public.documents$q$, 0);
  reset role;

  select test.act_as(:'nao_aprovado');
  select test.expect_count('nao aprovado NAO ve arquivo algum',
    $q$select count(*) from public.documents$q$, 0);
  reset role;

  -- O soft delete é o que faz o item desaparecer para todos: o app manda um
  -- UPDATE de deleted_at, e a policy de leitura filtra. Se este teste falhar, um
  -- arquivo "excluído" continuaria aparecendo.
  select test.act_as(:'gerente');
  select test.expect_rowcount('admin exclui via deleted_at',
    $q$update public.documents set deleted_at = now()
        where title='Manual de discipulado'$q$, 1);
  reset role;

  select test.act_as(:'comum');
  select test.expect_count('arquivo excluido desaparece para o obreiro',
    $q$select count(*) from public.documents$q$, 0);
  reset role;

  -- ...MAS NAO PARA O ADMIN, e isto nao e um descuido do teste: e o que o
  -- servidor faz. `documents_admin_write` e `for all`, e no Postgres o `using`
  -- de uma policy FOR ALL vale tambem para SELECT; policies permissivas se
  -- somam com OR, entao `is_admin()` sozinho passa por cima do
  -- `deleted_at is null` da `documents_select`.
  --
  -- Custou um bug real: o pull `fullReplace` gravava a lapide como linha viva
  -- (o cache do drift nao tem a coluna `deleted_at`), e o arquivo excluido
  -- voltava em toda sincronizacao — so na tela do admin. Quem filtra hoje e o
  -- cliente (`SyncService._doPull`). Esta assercao existe para documentar o
  -- porque: se um dia ela virar 0, o filtro do cliente passa a ser redundante,
  -- e nao o contrario.
  select test.act_as(:'gerente');
  select test.expect_count('admin AINDA VE o arquivo excluido (policy FOR ALL)',
    $q$select count(*) from public.documents$q$, 1);
rollback;

-- O check constraint impede uma linha sem destino, que apareceria na lista como
-- um item que simplesmente não abre.
begin;
  update public.profiles set role='admin', is_approved=true
   where id = :'gerente';
  select test.act_as(:'gerente');
  select test.expect_check_violation(
    'atalho sem url e rejeitado pelo check',
    $q$insert into public.documents (title, source_type)
       values ('Sem destino','link')$q$);
  select test.expect_check_violation(
    'arquivo sem storage_path e rejeitado pelo check',
    $q$insert into public.documents (title, source_type, url)
       values ('Sem caminho','file','https://x.org/a')$q$);
rollback;

\echo ''
\echo '=========== 8. Busca ignora acento e caixa ==========='
begin;
  select test.act_as(:'comum');
  select test.expect_count('busca "cura" acha "Cura"',
    $q$select count(*) from public.search_prayers('cura')$q$, 1);
  select test.expect_count('busca "CURA" (caixa alta)',
    $q$select count(*) from public.search_prayers('CURA')$q$, 1);
  select test.expect_count('busca "curá" (com acento)',
    $q$select count(*) from public.search_prayers('curá')$q$, 1);
  select test.expect_count('busca "mae" acha "mãe"',
    $q$select count(*) from public.search_prayers('mae')$q$, 1);
  select test.expect_count('busca no corpo ("internada")',
    $q$select count(*) from public.search_prayers('internada')$q$, 1);
  select test.expect_count('termo inexistente nao acha nada',
    $q$select count(*) from public.search_prayers('xyzzy')$q$, 0);
rollback;

\echo ''
\echo '=========== 9. Bootstrap do admin (README passo 7) ==========='
-- auth.uid() e NULL aqui: acesso direto ao banco. Sem a excecao no trigger da
-- migration 0800 este UPDATE falha e NAO existe forma de criar o 1o admin.
begin;
  select test.expect_rowcount(
    'promover 1o admin pelo SQL Editor',
    $q$update public.profiles set role='admin', is_approved=true
        where email='gerente@teste.com'$q$, 1);

  select test.act_as(:'gerente');
  select test.expect_allowed(
    'admin escala em QUALQUER escala',
    $q$insert into public.scale_assignments (scale_type_id, starts_on, assignee_name)
       values ((select id from public.scale_types where slug='lixo'),
               current_date, 'Admin pode')$q$);
  select test.expect_count('admin VE convites',
    $q$select count(*) from public.invites$q$, 1);
  select test.expect_allowed('admin cria convite sem limite',
    $q$select public.create_invite('obreiro', null, null, 'Sem limite', 'SEMLIMITE')$q$);
  select test.expect_count('convite criado nasce ilimitado',
    $q$select count(*) from public.invites
        where code='SEMLIMITE' and max_uses is null$q$, 1);
  -- Rotacionar o codigo: e o que substitui "criar outro convite", que o indice
  -- unico em upper(code) impede quando o codigo se repete.
  select test.expect_allowed('admin troca o codigo do convite',
    $q$select public.update_invite(
         (select id from public.invites where code='VEREDAS2026'),
         'veredas2027', 'obreiro', 5, null, 'Rotacionado')$q$);
  select test.expect_count('codigo novo gravado em maiusculas, com limite',
    $q$select count(*) from public.invites
        where code='VEREDAS2027' and max_uses=5$q$, 1);
  select test.expect_error_like('codigo duplicado e recusado',
    $q$select public.update_invite(
         (select id from public.invites where code='SEMLIMITE'),
         'veredas2027')$q$, '%INVITE_CODE_TAKEN%');
  select test.expect_allowed('admin cria aviso',
    $q$insert into public.announcements (author_id, body)
       values ('22222222-2222-2222-2222-222222222222','Aviso do admin')$q$);
  select test.expect_allowed('admin cria tipo de escala',
    $q$insert into public.scale_types (slug, name, cadence, ordering)
       values ('jardim', 'Jardim', 'weekly', 9)$q$);
  select test.expect_allowed('admin renomeia e reordena escala',
    $q$update public.scale_types set name='Almoco da base', ordering=4
        where slug='almoco'$q$);
  select test.expect_allowed('admin exclui escala por deleted_at',
    $q$update public.scale_types set deleted_at=now() where slug='almoco'$q$);
  select test.expect_allowed('admin define responsavel de escala',
    $q$insert into public.scale_managers (scale_type_id, user_id)
       values ((select id from public.scale_types where slug='lixo'),
               '33333333-3333-3333-3333-333333333333')$q$);
  select test.expect_allowed('admin aprova outro obreiro',
    $q$update public.profiles set is_approved=true, role='obreiro'
        where id='33333333-3333-3333-3333-333333333333'$q$);
rollback;

\echo ''
\echo '=========== 11. Excluir a conta nao apaga a escala do grupo ==========='
-- O caso que a migration 20260917000100 teve de resolver: antes das equipes,
-- uma atribuicao era de uma pessoa so, e derrubar a linha inteira era correto.
-- Com grupo, derrubar a linha tiraria as outras tres pessoas da escala junto.
begin;
  insert into public.scale_assignments (id, scale_type_id, starts_on, member_ids)
  values
    -- futura, em grupo: tem de sobreviver sem o uid de quem saiu
    ('55555555-5555-5555-5555-555555555555',
     (select id from public.scale_types where slug='almoco'),
     current_date + 7,
     array[:'comum'::uuid, :'gerente'::uuid]),
    -- futura, so dele: vira tombstone, como antes
    ('66666666-6666-6666-6666-666666666666',
     (select id from public.scale_types where slug='almoco'),
     current_date + 7,
     array[:'comum'::uuid]),
    -- passada: fica como registro historico, sem identificar a pessoa
    ('77777777-7777-7777-7777-777777777777',
     (select id from public.scale_types where slug='almoco'),
     current_date - 7,
     array[:'comum'::uuid, :'gerente'::uuid]);

  select test.act_as(:'comum');
  select public.delete_own_account();
  reset role;

  -- O RPC acima falhava com FORBIDDEN_PRIVILEGE_CHANGE para quem não é admin
  -- (o trigger recusava o `is_approved = false` do próprio perfil). Corrigido
  -- na migration 20260917000200.
  select test.expect_count('obreiro comum exclui a propria conta',
    $q$select count(*) from public.profiles
        where id='33333333-3333-3333-3333-333333333333'
          and deleted_at is not null
          and not is_approved
          and full_name = 'Removido'$q$, 1);
  select test.expect_count('escala futura do grupo sobrevive',
    $q$select count(*) from public.scale_assignments
        where id='55555555-5555-5555-5555-555555555555'
          and deleted_at is null
          and member_ids = array['22222222-2222-2222-2222-222222222222'::uuid]$q$, 1);
  select test.expect_count('escala futura so dele vira tombstone',
    $q$select count(*) from public.scale_assignments
        where id='66666666-6666-6666-6666-666666666666'
          and deleted_at is not null$q$, 1);
  select test.expect_count('escala passada troca o uid por "Removido"',
    $q$select count(*) from public.scale_assignments
        where id='77777777-7777-7777-7777-777777777777'
          and deleted_at is null
          and not (member_ids @> array['33333333-3333-3333-3333-333333333333'::uuid])
          and member_names @> array['Removido']$q$, 1);
rollback;

\echo ''
\echo '=========== 12. Moderacao: denuncia e bloqueio (App Store 1.2) ==========='
-- Post 4444 e do obreiro comum (fixture). O gerente faz o papel de quem
-- denuncia e bloqueia.
begin;
  select test.act_as(:'gerente');
  -- O app manda um titulo falso de proposito: a copia tem de vir do post real.
  select test.expect_allowed('obreiro denuncia um post',
    $q$insert into public.content_reports (reporter_id, post_id, reason, post_title)
       values ('22222222-2222-2222-2222-222222222222',
               '44444444-4444-4444-4444-444444444444', 'offensive', 'forjado')$q$);
  select test.expect_count('copia do post vem do servidor, nao do app',
    $q$select count(*) from public.content_reports
        where post_title = 'Cura da minha mãe'
          and post_author_id = '33333333-3333-3333-3333-333333333333'$q$, 1);
  select test.expect_error_like('segunda denuncia do mesmo post e recusada',
    $q$insert into public.content_reports (reporter_id, post_id, reason)
       values ('22222222-2222-2222-2222-222222222222',
               '44444444-4444-4444-4444-444444444444', 'spam')$q$,
    '%content_reports_post_unique_idx%');
  select test.expect_denied('denunciar em nome de outra pessoa',
    $q$insert into public.content_reports (reporter_id, post_id, reason)
       values ('33333333-3333-3333-3333-333333333333',
               '44444444-4444-4444-4444-444444444444', 'spam')$q$);
  select test.expect_check_violation('motivo fora da lista',
    $q$insert into public.content_reports (reporter_id, post_id, reason)
       values ('22222222-2222-2222-2222-222222222222',
               '44444444-4444-4444-4444-444444444444', 'qualquer')$q$);
  select test.expect_rowcount('obreiro NAO resolve denuncia',
    $q$update public.content_reports set resolved_at = now()$q$, 0);

  select test.act_as(:'comum');
  select test.expect_count('autor do post NAO ve quem o denunciou',
    'select count(*) from public.content_reports', 0);

  select test.act_as(:'nao_aprovado');
  select test.expect_denied('nao aprovado NAO denuncia',
    $q$insert into public.content_reports (reporter_id, post_id, reason)
       values ('11111111-1111-1111-1111-111111111111',
               '44444444-4444-4444-4444-444444444444', 'spam')$q$);

  -- O autor apaga o proprio post: a denuncia sai da fila sozinha.
  select test.act_as(:'comum');
  update public.prayer_posts set deleted_at = now()
   where id = '44444444-4444-4444-4444-444444444444';
  reset role;
  select test.expect_count('post apagado resolve as denuncias dele',
    $q$select count(*) from public.content_reports
        where post_id = '44444444-4444-4444-4444-444444444444'
          and resolved_at is not null$q$, 1);

  select test.act_as(:'gerente');
  select test.expect_error_like('post apagado nao pode ser denunciado',
    $q$insert into public.content_reports (reporter_id, post_id, reason)
       values ('22222222-2222-2222-2222-222222222222',
               '44444444-4444-4444-4444-444444444444', 'spam')$q$,
    '%POST_NOT_FOUND%');
rollback;

begin;
  -- Promove o gerente a admin so nesta transacao (auth.uid() nulo aqui).
  update public.profiles set role = 'admin'
   where id = '22222222-2222-2222-2222-222222222222';
  insert into public.content_reports (reporter_id, post_id, reason)
  values ('33333333-3333-3333-3333-333333333333',
          '44444444-4444-4444-4444-444444444444', 'spam');

  select test.act_as(:'gerente');
  select test.expect_count('admin ve as denuncias dos outros',
    'select count(*) from public.content_reports', 1);
  select test.expect_rowcount('admin resolve a denuncia',
    $q$update public.content_reports
          set resolved_at = now(),
              resolved_by = '22222222-2222-2222-2222-222222222222'$q$, 1);
rollback;

begin;
  select test.act_as(:'gerente');
  select test.expect_allowed('obreiro bloqueia outro',
    $q$insert into public.user_blocks (blocker_id, blocked_id)
       values ('22222222-2222-2222-2222-222222222222',
               '33333333-3333-3333-3333-333333333333')$q$);
  select test.expect_count('feed de quem bloqueou esconde o bloqueado',
    'select count(*) from public.prayer_feed', 0);
  select test.expect_denied('bloquear em nome de outra pessoa',
    $q$insert into public.user_blocks (blocker_id, blocked_id)
       values ('33333333-3333-3333-3333-333333333333',
               '22222222-2222-2222-2222-222222222222')$q$);
  select test.expect_check_violation('bloquear a si mesmo',
    $q$insert into public.user_blocks (blocker_id, blocked_id)
       values ('22222222-2222-2222-2222-222222222222',
               '22222222-2222-2222-2222-222222222222')$q$);

  select test.act_as(:'comum');
  select test.expect_count('bloqueado continua vendo o proprio post',
    'select count(*) from public.prayer_feed', 1);
  select test.expect_count('bloqueado NAO descobre quem o bloqueou',
    'select count(*) from public.user_blocks', 0);
  select test.expect_rowcount('bloqueado NAO desfaz o bloqueio alheio',
    $q$delete from public.user_blocks$q$, 0);

  select test.act_as(:'gerente');
  select test.expect_rowcount('quem bloqueou desbloqueia',
    $q$delete from public.user_blocks
        where blocked_id = '33333333-3333-3333-3333-333333333333'$q$, 1);
  select test.expect_count('desbloqueado volta ao feed',
    'select count(*) from public.prayer_feed', 1);
rollback;

begin;
  -- Quem sai da base leva junto os bloqueios e as denuncias que fez.
  insert into public.user_blocks (blocker_id, blocked_id)
  values ('33333333-3333-3333-3333-333333333333',
          '22222222-2222-2222-2222-222222222222'),
         ('22222222-2222-2222-2222-222222222222',
          '33333333-3333-3333-3333-333333333333');
  insert into public.prayer_posts (id, author_id, title, body) values
    ('88888888-8888-8888-8888-888888888888',
     '22222222-2222-2222-2222-222222222222', 'Post do gerente', 'Corpo.');
  insert into public.content_reports (reporter_id, post_id, reason)
  values ('33333333-3333-3333-3333-333333333333',
          '88888888-8888-8888-8888-888888888888', 'spam');

  select test.act_as(:'comum');
  select public.delete_own_account();
  reset role;

  select test.expect_count('conta excluida apaga os bloqueios dos dois lados',
    'select count(*) from public.user_blocks', 0);
  select test.expect_count('conta excluida apaga as denuncias que fez',
    'select count(*) from public.content_reports', 0);
rollback;

\echo ''
\echo '=========== 13. Anonimato do mural e exclusao com RETURNING ==========='
begin;
  update public.prayer_posts set is_anonymous = true
   where id = '44444444-4444-4444-4444-444444444444';

  select test.act_as(:'gerente');
  select test.expect_count('outro obreiro ve o pedido anonimo no feed',
    'select count(*) from public.prayer_feed', 1);
  select test.expect_count('feed NAO revela o autor do pedido anonimo',
    $q$select count(*) from public.prayer_feed
        where author_id = '33333333-3333-3333-3333-333333333333'
           or author_name is not null$q$, 0);
  select test.expect_count('tabela prayer_posts NAO e legivel por outro obreiro',
    'select count(*) from public.prayer_posts', 0);

  select test.act_as(:'comum');
  select test.expect_count('autor ve o proprio id no pedido anonimo',
    $q$select count(*) from public.prayer_feed
        where author_id = '33333333-3333-3333-3333-333333333333'$q$, 1);
rollback;

begin;
  select test.act_as(:'nao_aprovado');
  select test.expect_count('nao aprovado NAO le o feed (view roda como dona)',
    'select count(*) from public.prayer_feed', 0);
  reset role;
  set local role anon;
  -- Sem grant (a migration 20260930000200 revoga o do anon), a leitura nem
  -- chega ao filtro da view: é recusada antes.
  select test.expect_denied('anon NAO le o feed',
    'select count(*) from public.prayer_feed');
rollback;

-- O app apaga com `update ... returning` (o .select() do outbox). O RETURNING
-- exige que a linha nova passe na policy de SELECT — a antiga filtrava
-- `deleted_at is null` e reprovava toda exclusao de pedido.
begin;
  select test.act_as(:'comum');
  select test.expect_allowed('autor apaga o proprio pedido com RETURNING',
    $q$update public.prayer_posts set deleted_at = now()
        where id = '44444444-4444-4444-4444-444444444444' returning id$q$);
rollback;

begin;
  update public.profiles set role = 'admin'
   where id = '22222222-2222-2222-2222-222222222222';
  select test.act_as(:'gerente');
  select test.expect_allowed('admin apaga pedido alheio com RETURNING',
    $q$update public.prayer_posts set deleted_at = now()
        where id = '44444444-4444-4444-4444-444444444444' returning id$q$);
rollback;

begin;
  -- Decisao do solicitante: o mural registra oracoes feitas, e a remocao de
  -- quem a registrou nao a apaga.
  update public.profiles set deleted_at = now(), is_approved = false
   where id = '33333333-3333-3333-3333-333333333333';
  select test.act_as(:'gerente');
  select test.expect_count('pedido de membro removido continua no mural',
    'select count(*) from public.prayer_feed', 1);
rollback;

\echo ''
\echo '=========== 14. Admin apaga, mas nao edita, o pedido alheio ==========='
begin;
  update public.profiles set role = 'admin'
   where id = '22222222-2222-2222-2222-222222222222';
  select test.act_as(:'gerente');
  select test.expect_denied('admin NAO edita o texto do pedido alheio',
    $q$update public.prayer_posts set body = 'reescrito pelo admin'
        where id = '44444444-4444-4444-4444-444444444444' returning id$q$);
  select test.expect_denied('admin NAO marca como respondido o pedido alheio',
    $q$update public.prayer_posts set answered_at = now()
        where id = '44444444-4444-4444-4444-444444444444' returning id$q$);
  select test.expect_allowed('admin apaga o pedido alheio',
    $q$update public.prayer_posts set deleted_at = now()
        where id = '44444444-4444-4444-4444-444444444444' returning id$q$);
rollback;

begin;
  select test.act_as(:'comum');
  select test.expect_allowed('autor marca o proprio pedido como respondido',
    $q$update public.prayer_posts set answered_at = now()
        where id = '44444444-4444-4444-4444-444444444444' returning id$q$);
rollback;

\echo ''
\echo '=========== 15. Restaurar membro removido ==========='
begin;
  update public.profiles set role = 'admin'
   where id = '22222222-2222-2222-2222-222222222222';
  -- O comum era admin tambem: a restauracao tem de devolve-lo como obreiro.
  update public.profiles set role = 'admin'
   where id = '33333333-3333-3333-3333-333333333333';

  select test.act_as(:'gerente');
  select public.soft_delete_user('33333333-3333-3333-3333-333333333333');
  select test.expect_count('admin ve o removido na lista',
    'select count(*) from public.list_removed_members()', 1);
  select test.expect_allowed('admin restaura o removido',
    $q$select public.restore_member('33333333-3333-3333-3333-333333333333')$q$);
  reset role;
  select test.expect_count('restaurado volta aprovado, vivo e como obreiro',
    $q$select count(*) from public.profiles
        where id = '33333333-3333-3333-3333-333333333333'
          and deleted_at is null and is_approved and role = 'obreiro'$q$, 1);
  select test.act_as(:'gerente');
  select test.expect_error_like('restaurar quem nao esta removido',
    $q$select public.restore_member('33333333-3333-3333-3333-333333333333')$q$,
    '%USER_NOT_FOUND%');
rollback;

begin;
  -- Removido por admin, e um obreiro tenta ver/restaurar.
  update public.profiles set deleted_at = now(), is_approved = false
   where id = '11111111-1111-1111-1111-111111111111';
  select test.act_as(:'comum');
  select test.expect_error_like('obreiro NAO lista removidos',
    'select count(*) from public.list_removed_members()', '%FORBIDDEN_NOT_ADMIN%');
  select test.expect_error_like('obreiro NAO restaura',
    $q$select public.restore_member('11111111-1111-1111-1111-111111111111')$q$,
    '%FORBIDDEN_NOT_ADMIN%');
rollback;

begin;
  -- Quem excluiu a propria conta ja teve os dados apagados: nao volta.
  update public.profiles set role = 'admin'
   where id = '22222222-2222-2222-2222-222222222222';
  select test.act_as(:'comum');
  select public.delete_own_account();
  select test.act_as(:'gerente');
  select test.expect_count('conta autoexcluida NAO aparece na lista',
    'select count(*) from public.list_removed_members()', 0);
  select test.expect_error_like('conta autoexcluida NAO e restaurada',
    $q$select public.restore_member('33333333-3333-3333-3333-333333333333')$q$,
    '%USER_SELF_DELETED%');
rollback;

\echo ''
\echo '=========== 16. Login de quem se autoexcluiu some apos 30 dias ==========='
begin;
  -- comum: excluiu a propria conta ha 31 dias -> o login vai embora.
  select test.act_as(:'comum');
  select public.delete_own_account();
  reset role;
  update public.profiles set deleted_at = now() - interval '31 days'
   where id = '33333333-3333-3333-3333-333333333333';
  -- nao_aprovado: excluiu a propria conta ha 10 dias -> ainda no prazo.
  update public.profiles
     set deleted_at = now() - interval '10 days', email = null
   where id = '11111111-1111-1111-1111-111111111111';
  -- gerente: REMOVIDO POR ADMIN ha 40 dias (e-mail mantido) -> fica, para
  -- poder ser restaurado.
  update public.profiles set deleted_at = now() - interval '40 days'
   where id = '22222222-2222-2222-2222-222222222222';

  -- O job do pg_cron roda sem usuario; o act_as acima deixou um na transacao.
  select set_config('request.jwt.claims', '', true);
  select test.expect_count('purge apaga exatamente um login',
    'select public.purge_self_deleted_accounts()', 1);
  select test.expect_count('autoexcluido ha mais de 30 dias: login some',
    $q$select count(*) from auth.users
        where id = '33333333-3333-3333-3333-333333333333'$q$, 0);
  select test.expect_count('autoexcluido dentro do prazo continua',
    $q$select count(*) from auth.users
        where id = '11111111-1111-1111-1111-111111111111'$q$, 1);
  select test.expect_count('removido por admin NAO e apagado (restauravel)',
    $q$select count(*) from auth.users
        where id = '22222222-2222-2222-2222-222222222222'$q$, 1);
rollback;

begin;
  select test.act_as(:'comum');
  select test.expect_error_like('obreiro NAO chama o purge pela API',
    'select public.purge_self_deleted_accounts()', '%FORBIDDEN_NOT_INTERNAL%');
rollback;

\echo ''
\echo '=========== 17. ETED: aluno fora do mural, cronograma por lider ==========='
begin;
  select test.act_as(:'aluno');
  -- O que o aluno precisa: o resto do app, igual ao obreiro.
  select test.expect_count('aluno: scale_types',  'select count(*) from public.scale_types', 6);
  select test.expect_count('aluno: weekly_slots', 'select count(*) from public.weekly_slots', 40);
  select test.expect_count('aluno: base_info',    'select count(*) from public.base_info', 4);
  select test.expect_count('aluno: ve os lideres da ETED',
    'select count(*) from public.schedule_managers', 1);
  -- O mural, nao: nem pela view, nem pela tabela, nem pela busca.
  select test.expect_count('aluno NAO ve prayer_feed', 'select count(*) from public.prayer_feed', 0);
  select test.expect_count('aluno NAO ve prayer_posts', 'select count(*) from public.prayer_posts', 0);
  select test.expect_count('aluno NAO acha pela busca',
    $q$select count(*) from public.search_prayers('cura')$q$, 0);
rollback;

begin;
  select test.act_as(:'aluno');
  select test.expect_denied('aluno NAO publica no mural',
    $q$insert into public.prayer_posts (author_id,title,body)
       values ('55555555-5555-5555-5555-555555555555','Teste','Corpo')$q$);
rollback;

begin;
  select test.act_as(:'aluno');
  select test.expect_denied('aluno NAO marca "estou orando"',
    $q$insert into public.prayer_interactions (post_id, user_id)
       values ('44444444-4444-4444-4444-444444444444',
               '55555555-5555-5555-5555-555555555555')$q$);
rollback;

begin;
  select test.act_as(:'aluno');
  select test.expect_denied('aluno NAO denuncia',
    $q$insert into public.content_reports (reporter_id, post_id, reason)
       values ('55555555-5555-5555-5555-555555555555',
               '44444444-4444-4444-4444-444444444444', 'spam')$q$);
rollback;

begin;
  select test.act_as(:'aluno');
  select test.expect_denied('aluno NAO bloqueia',
    $q$insert into public.user_blocks (blocker_id, blocked_id)
       values ('55555555-5555-5555-5555-555555555555',
               '33333333-3333-3333-3333-333333333333')$q$);
rollback;

-- Lavanderia: e a escala que o aluno mais usa.
begin;
  insert into public.laundry_machines (id, name)
  values ('66666666-6666-6666-6666-666666666666', 'Grande');
  insert into public.laundry_time_slots (id, starts_at)
  values ('77777777-7777-7777-7777-777777777777', '07:30');
  select test.act_as(:'aluno');
  select test.expect_allowed('aluno RESERVA a lavanderia',
    $q$select public.reserve_laundry_slot(
         '66666666-6666-6666-6666-666666666666',
         '77777777-7777-7777-7777-777777777777',
         current_date + 1)$q$);
rollback;

-- Cronograma da ETED: o lider edita o da ETED e so ele.
begin;
  select test.act_as(:'comum');
  select test.expect_allowed('lider da ETED cria horario da ETED',
    $q$insert into public.weekly_slots (weekday, starts_at, title, schedule)
       values (1, '08:00', 'Aula', 'eted')$q$);
rollback;

begin;
  select test.act_as(:'comum');
  select test.expect_denied('lider da ETED NAO cria horario da base',
    $q$insert into public.weekly_slots (weekday, starts_at, title)
       values (1, '08:00', 'Aula')$q$);
rollback;

begin;
  select test.act_as(:'comum');
  select test.expect_rowcount('lider da ETED NAO edita horario da base',
    $q$update public.weekly_slots set title = 'invadido'
        where schedule = 'base'$q$, 0);
rollback;

begin;
  insert into public.weekly_slots (id, weekday, starts_at, title, schedule)
  values ('88888888-8888-8888-8888-888888888888', 2, '09:00', 'Aula', 'eted');
  select test.act_as(:'comum');
  -- Com RETURNING, que e o que o outbox manda.
  select test.expect_rowcount('lider da ETED edita horario da ETED',
    $q$update public.weekly_slots set title = 'Aula 2'
        where id = '88888888-8888-8888-8888-888888888888' returning id$q$, 1);
  select test.expect_rowcount('lider da ETED apaga horario da ETED (soft delete)',
    $q$update public.weekly_slots set deleted_at = now()
        where id = '88888888-8888-8888-8888-888888888888' returning id$q$, 1);
rollback;

begin;
  insert into public.weekly_slots (id, weekday, starts_at, title, schedule)
  values ('88888888-8888-8888-8888-888888888888', 2, '09:00', 'Aula', 'eted');
  select test.act_as(:'comum');
  select test.expect_denied('lider da ETED NAO move horario para a base',
    $q$update public.weekly_slots set schedule = 'base'
        where id = '88888888-8888-8888-8888-888888888888'$q$);
rollback;

begin;
  select test.act_as(:'gerente');
  select test.expect_denied('obreiro que nao e lider NAO cria horario da ETED',
    $q$insert into public.weekly_slots (weekday, starts_at, title, schedule)
       values (1, '08:00', 'Aula', 'eted')$q$);
rollback;

begin;
  select test.act_as(:'aluno');
  select test.expect_denied('aluno NAO cria horario da ETED',
    $q$insert into public.weekly_slots (weekday, starts_at, title, schedule)
       values (1, '08:00', 'Aula', 'eted')$q$);
rollback;

begin;
  -- Revogar o acesso tira a edicao junto, mesmo sem tirar da lista.
  update public.profiles set is_approved = false
   where id = '33333333-3333-3333-3333-333333333333';
  select test.act_as(:'comum');
  select test.expect_denied('lider REVOGADO NAO cria horario da ETED',
    $q$insert into public.weekly_slots (weekday, starts_at, title, schedule)
       values (1, '08:00', 'Aula', 'eted')$q$);
rollback;

-- Sem act_as: com RLS, a policy recusaria antes do CHECK (42501), e o que
-- se quer medir aqui e o CHECK.
begin;
  select test.expect_check_violation('cronograma desconhecido e recusado',
    $q$insert into public.weekly_slots (weekday, starts_at, title, schedule)
       values (1, '08:00', 'Aula', 'outro')$q$);
rollback;

-- Nomear lideres e coisa de admin.
begin;
  select test.act_as(:'comum');
  select test.expect_denied('obreiro NAO se nomeia lider pela tabela',
    $q$insert into public.schedule_managers (schedule, user_id)
       values ('eted', '22222222-2222-2222-2222-222222222222')$q$);
  select test.expect_error_like('obreiro NAO chama add_schedule_manager',
    $q$select public.add_schedule_manager('eted', '22222222-2222-2222-2222-222222222222')$q$,
    '%FORBIDDEN_NOT_ADMIN%');
rollback;

begin;
  update public.profiles set role = 'admin'
   where id = '22222222-2222-2222-2222-222222222222';
  select test.act_as(:'gerente');
  select test.expect_allowed('admin nomeia lider da ETED',
    $q$select public.add_schedule_manager('eted', '55555555-5555-5555-5555-555555555555')$q$);
  select test.expect_allowed('admin remove lider da ETED',
    $q$select public.remove_schedule_manager('eted', '33333333-3333-3333-3333-333333333333')$q$);
  select test.expect_count('lider removido sai da lista',
    $q$select count(*) from public.schedule_managers
        where user_id = '33333333-3333-3333-3333-333333333333'$q$, 0);
  select test.expect_error_like('remover quem nao e lider da erro',
    $q$select public.remove_schedule_manager('eted', '33333333-3333-3333-3333-333333333333')$q$,
    '%SCALE_MANAGER_NOT_FOUND%');
  -- No fim da escola: o aluno que fica vira obreiro, e ganha o mural.
  select test.expect_allowed('admin promove aluno a obreiro',
    $q$select public.set_role('55555555-5555-5555-5555-555555555555', 'obreiro')$q$);
rollback;

begin;
  update public.profiles set role = 'obreiro'
   where id = '55555555-5555-5555-5555-555555555555';
  select test.act_as(:'aluno');
  select test.expect_count('ex-aluno, agora obreiro, ve o mural',
    'select count(*) from public.prayer_feed', 1);
rollback;

-- O convite de aluno: o papel vem do convite, como o de obreiro.
begin;
  insert into public.invites (code, role, max_uses)
  values ('ETED2026', 'aluno', null);
  select test.act_as(:'nao_aprovado');
  select test.expect_allowed('resgata convite de aluno',
    $q$select public.redeem_invite('eted2026')$q$);
  select test.expect_count('quem resgatou virou aluno aprovado',
    $q$select count(*) from public.profiles
        where id = '11111111-1111-1111-1111-111111111111'
          and role = 'aluno' and is_approved$q$, 1);
  select test.expect_count('e nao ve o mural',
    'select count(*) from public.prayer_feed', 0);
rollback;

\echo ''
\echo '=========== 19. Comentarios no mural ==========='
-- Comentario do obreiro comum no proprio pedido, criado como superusuario
-- antes de cada act_as.
begin;
  select test.act_as(:'gerente');
  select test.expect_allowed('obreiro comenta no pedido de outro',
    $q$insert into public.prayer_comments (post_id, author_id, body)
       values ('44444444-4444-4444-4444-444444444444',
               '22222222-2222-2222-2222-222222222222', 'Orando junto!')$q$);
  select test.expect_denied('obreiro NAO comenta em nome de outro',
    $q$insert into public.prayer_comments (post_id, author_id, body)
       values ('44444444-4444-4444-4444-444444444444',
               '33333333-3333-3333-3333-333333333333', 'falso')$q$);
rollback;

begin;
  select test.act_as(:'aluno');
  select test.expect_denied('aluno NAO comenta (fora do mural)',
    $q$insert into public.prayer_comments (post_id, author_id, body)
       values ('44444444-4444-4444-4444-444444444444',
               '55555555-5555-5555-5555-555555555555', 'oi')$q$);
rollback;

begin;
  insert into public.prayer_comments (id, post_id, author_id, body) values
    ('66666666-6666-6666-6666-666666666666',
     '44444444-4444-4444-4444-444444444444',
     '33333333-3333-3333-3333-333333333333', 'Obrigado pelas oracoes');
  select test.act_as(:'comum');
  -- O outbox apaga com RETURNING; antes desta migration isto era 42501.
  select test.expect_allowed('autor apaga o proprio comentario com RETURNING',
    $q$update public.prayer_comments set deleted_at = now()
        where id = '66666666-6666-6666-6666-666666666666' returning id$q$);
rollback;

begin;
  insert into public.prayer_comments (id, post_id, author_id, body) values
    ('66666666-6666-6666-6666-666666666666',
     '44444444-4444-4444-4444-444444444444',
     '33333333-3333-3333-3333-333333333333', 'Obrigado pelas oracoes');
  select test.act_as(:'gerente');
  select test.expect_rowcount('obreiro NAO apaga comentario alheio',
    $q$update public.prayer_comments set deleted_at = now()
        where id = '66666666-6666-6666-6666-666666666666'$q$, 0);
  reset role;
  select test.act_as(:'comum');
  select test.expect_count('comentario continua vivo depois da tentativa',
    $q$select count(*) from public.prayer_comments
        where id = '66666666-6666-6666-6666-666666666666' and deleted_at is null$q$, 1);
rollback;

begin;
  insert into public.prayer_comments (id, post_id, author_id, body) values
    ('66666666-6666-6666-6666-666666666666',
     '44444444-4444-4444-4444-444444444444',
     '33333333-3333-3333-3333-333333333333', 'Obrigado pelas oracoes');
  update public.profiles set role = 'admin'
   where id = '22222222-2222-2222-2222-222222222222';
  select test.act_as(:'gerente');
  select test.expect_denied('admin NAO reescreve o comentario alheio',
    $q$update public.prayer_comments set body = 'reescrito'
        where id = '66666666-6666-6666-6666-666666666666' returning id$q$);
  select test.expect_allowed('admin apaga comentario alheio com RETURNING',
    $q$update public.prayer_comments set deleted_at = now()
        where id = '66666666-6666-6666-6666-666666666666' returning id$q$);
rollback;

begin;
  insert into public.prayer_comments (id, post_id, author_id, body) values
    ('66666666-6666-6666-6666-666666666666',
     '44444444-4444-4444-4444-444444444444',
     '33333333-3333-3333-3333-333333333333', 'Texto original');
  select test.act_as(:'gerente');
  -- O post_id mandado e de proposito um id qualquer: o trigger o substitui
  -- pelo post do comentario.
  select test.expect_allowed('obreiro denuncia um comentario',
    $q$insert into public.content_reports (reporter_id, post_id, comment_id, reason)
       values ('22222222-2222-2222-2222-222222222222',
               '00000000-0000-0000-0000-000000000000',
               '66666666-6666-6666-6666-666666666666', 'offensive')$q$);
  select test.expect_count('denuncia de comentario guarda a copia e o post certo',
    $q$select count(*) from public.content_reports
        where comment_id = '66666666-6666-6666-6666-666666666666'
          and post_id = '44444444-4444-4444-4444-444444444444'
          and comment_body = 'Texto original'
          and comment_author_id = '33333333-3333-3333-3333-333333333333'$q$, 1);
  select test.expect_allowed('o mesmo obreiro ainda denuncia o post',
    $q$insert into public.content_reports (reporter_id, post_id, reason)
       values ('22222222-2222-2222-2222-222222222222',
               '44444444-4444-4444-4444-444444444444', 'spam')$q$);
  select test.expect_error_like('segunda denuncia do mesmo comentario e recusada',
    $q$insert into public.content_reports (reporter_id, post_id, comment_id, reason)
       values ('22222222-2222-2222-2222-222222222222',
               '44444444-4444-4444-4444-444444444444',
               '66666666-6666-6666-6666-666666666666', 'spam')$q$,
    '%content_reports_comment_unique_idx%');
rollback;

begin;
  insert into public.prayer_comments (id, post_id, author_id, body, deleted_at) values
    ('66666666-6666-6666-6666-666666666666',
     '44444444-4444-4444-4444-444444444444',
     '33333333-3333-3333-3333-333333333333', 'apagado', now());
  select test.act_as(:'gerente');
  select test.expect_error_like('nao se denuncia comentario apagado',
    $q$insert into public.content_reports (reporter_id, post_id, comment_id, reason)
       values ('22222222-2222-2222-2222-222222222222',
               '44444444-4444-4444-4444-444444444444',
               '66666666-6666-6666-6666-666666666666', 'other')$q$,
    '%COMMENT_NOT_FOUND%');
rollback;

begin;
  insert into public.prayer_comments (id, post_id, author_id, body) values
    ('66666666-6666-6666-6666-666666666666',
     '44444444-4444-4444-4444-444444444444',
     '33333333-3333-3333-3333-333333333333', 'Texto original');
  insert into public.content_reports (reporter_id, post_id, comment_id, reason)
  values ('22222222-2222-2222-2222-222222222222',
          '44444444-4444-4444-4444-444444444444',
          '66666666-6666-6666-6666-666666666666', 'offensive');
  select test.act_as(:'comum');
  update public.prayer_comments set deleted_at = now()
   where id = '66666666-6666-6666-6666-666666666666';
  reset role;
  select test.expect_count('apagar o comentario resolve a denuncia dele',
    $q$select count(*) from public.content_reports
        where comment_id = '66666666-6666-6666-6666-666666666666'
          and resolved_at is null$q$, 0);
rollback;

\echo ''
\echo '=========== 20. Aparelhos para push ==========='
begin;
  select test.act_as(:'comum');
  select test.expect_allowed('obreiro registra o token do aparelho',
    $q$select public.register_push_device('token-aparelho-0001', 'android')$q$);
  select test.expect_count('e ve o proprio token',
    'select count(*) from public.push_devices', 1);
  select test.expect_denied('obreiro NAO grava token direto na tabela',
    $q$insert into public.push_devices (fid, user_id, platform)
       values ('token-forjado-0001', '33333333-3333-3333-3333-333333333333', 'ios')$q$);
  reset role;

  -- O mesmo aparelho, agora com outra pessoa logada: o token muda de dono.
  select test.act_as(:'gerente');
  select test.expect_allowed('outra pessoa no mesmo aparelho assume o token',
    $q$select public.register_push_device('token-aparelho-0001', 'android')$q$);
  select test.expect_count('o token passou a ser do gerente',
    $q$select count(*) from public.push_devices
        where user_id = '22222222-2222-2222-2222-222222222222'$q$, 1);
  reset role;

  select test.act_as(:'comum');
  select test.expect_count('o dono anterior nao ve mais o token',
    'select count(*) from public.push_devices', 0);
  -- Remover o token de outra pessoa nao faz nada.
  select public.unregister_push_device('token-aparelho-0001');
  reset role;
  select test.expect_count('unregister de token alheio nao apaga',
    'select count(*) from public.push_devices', 1);

  select test.act_as(:'gerente');
  select public.unregister_push_device('token-aparelho-0001');
  reset role;
  select test.expect_count('unregister do proprio token apaga',
    'select count(*) from public.push_devices', 0);
rollback;

begin;
  set local role anon;
  select test.expect_error_like('anon NAO registra token',
    $q$select public.register_push_device('token-anon-000001', 'ios')$q$,
    '%FORBIDDEN_NOT_AUTHENTICATED%');
rollback;

begin;
  insert into public.push_devices (fid, user_id, platform)
  values ('token-removido-0001', '33333333-3333-3333-3333-333333333333', 'ios');
  update public.profiles set deleted_at = now(), is_approved = false
   where id = '33333333-3333-3333-3333-333333333333';
  select test.expect_count('membro removido perde os tokens',
    'select count(*) from public.push_devices', 0);
rollback;

begin;
  -- Sem pg_net e sem Vault (o caso do harness), o aviso entra do mesmo jeito.
  update public.profiles set role = 'admin'
   where id = '22222222-2222-2222-2222-222222222222';
  select test.act_as(:'gerente');
  select test.expect_allowed('aviso novo grava mesmo sem o push configurado',
    $q$insert into public.announcements (author_id, title, body)
       values ('22222222-2222-2222-2222-222222222222', 'Teste', 'Corpo')$q$);
rollback;

\echo ''
\echo '=========== 21. Dados da base pelo app (Administracao) ==========='
-- A tela /admin/base escreve base_info e social_links pela outbox, como o
-- app manda: insert/update/delete com RETURNING. A exclusao e DELETE FISICO
-- (softDelete: false no SyncEntity): os indices unicos de `key` e `platform`
-- valem tambem para linha com deleted_at, e excluir o Instagram para
-- cadastrar de novo bateria neles.
begin;
  update public.profiles set role='admin', is_approved=true
   where id = :'gerente';
  select test.act_as(:'gerente');

  select test.expect_allowed('admin cria item em dados da base',
    $q$insert into public.base_info (id, key, label, value, ordering)
       values ('a1a1a1a1-0000-0000-0000-000000000001','horario',
               'Horario de culto','Quinta, 19h', 9)
       returning id$q$);
  select test.expect_rowcount('admin renomeia item (com returning)',
    $q$update public.base_info set label='Culto', value='Quinta, 20h'
        where key='horario' returning id$q$, 1);
  select test.expect_rowcount('admin reordena item',
    $q$update public.base_info set ordering=1
        where key='horario' returning id$q$, 1);
  select test.expect_rowcount('admin exclui item (DELETE fisico, com returning)',
    $q$delete from public.base_info where key='horario' returning id$q$, 1);

  select test.expect_rowcount('admin exclui rede social (DELETE fisico)',
    $q$delete from public.social_links where platform='instagram'
       returning id$q$, 1);
  select test.expect_allowed('admin cadastra de novo a rede que excluiu',
    $q$insert into public.social_links (platform, url, ordering, is_active)
       values ('instagram','https://instagram.com/jocumveredas/', 1, true)
       returning id$q$);
  select test.expect_rowcount('admin oculta rede e apaga a descricao',
    $q$update public.social_links set is_active=false, label=null
        where platform='instagram' returning id$q$, 1);
  reset role;
  select test.expect_count('linha excluida nao fica para tras no banco',
    $q$select count(*) from public.base_info where key='horario'$q$, 0);
rollback;

begin;
  -- O motivo do DELETE fisico, provado: com soft delete a linha continua no
  -- indice unico e o recadastro falha.
  update public.social_links set deleted_at = now() where platform='youtube';
  select test.expect_error_like('soft delete prenderia a plataforma no indice',
    $q$insert into public.social_links (platform, url, ordering)
       values ('youtube','https://youtube.com/@outro', 9)$q$,
    '%duplicate key%');
rollback;

begin;
  select test.act_as(:'comum');
  select test.expect_rowcount('obreiro NAO exclui rede social (0 linhas)',
    $q$delete from public.social_links where platform='instagram'
       returning id$q$, 0);
  select test.expect_denied('obreiro NAO cria rede social',
    $q$insert into public.social_links (platform, url, ordering)
       values ('tiktok','https://tiktok.com/@x', 9)$q$);
  select test.expect_rowcount('obreiro NAO oculta rede social',
    $q$update public.social_links set is_active=false
        where platform='instagram' returning id$q$, 0);
rollback;

begin;
  select test.act_as(:'aluno');
  select test.expect_rowcount('aluno NAO exclui item de dados da base',
    $q$delete from public.base_info where key='cep' returning id$q$, 0);
rollback;

\echo ''
\echo '=========== 18. Toda tabela e view publica tem grant explicito ==========='
-- Desde 30/10/2026 o Supabase nao concede acesso automatico a tabela nova.
-- O harness tambem nao concede (01_fixtures.sql): uma migration que crie
-- tabela sem `grant` reprova aqui, em vez de quebrar o sync em producao.
select test.expect_count(
  'tabelas/views public sem grant de select para authenticated',
  $q$select count(*) from pg_class c
      join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public' and c.relkind in ('r', 'v')
       and not has_table_privilege('authenticated', c.oid, 'select')$q$, 0);
select test.expect_count(
  'tabelas public sem grant de escrita para authenticated',
  $q$select count(*) from pg_class c
      join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public' and c.relkind = 'r'
       and not has_table_privilege('authenticated', c.oid, 'insert, update, delete')$q$, 0);

\echo ''
\echo '=========== 10. Nenhuma tabela publica sem RLS ==========='
select test.expect_count(
  'tabelas public sem RLS',
  $q$select count(*) from pg_class c
      join pg_namespace n on n.oid = c.relnamespace
     where n.nspname='public' and c.relkind='r' and not c.relrowsecurity$q$, 0);

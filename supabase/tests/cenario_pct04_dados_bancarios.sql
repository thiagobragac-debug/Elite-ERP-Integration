-- PCT-04 / COM-11 item 3: dados bancários de fornecedor. Rodar depois do _pct04_preambulo.sql.
DO $prep$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM zz04_adm(format($q$INSERT INTO parceiros (id, tenant_id, nome, is_supplier, status) VALUES ('00000000-0000-4000-8000-0000000000b1', %L, 'ZZ04 Forn banco', true, 'ATIVO')$q$, v_t));
  PERFORM zz04_adm(format($q$INSERT INTO parceiros_dados_bancarios (parceiro_id, tenant_id, banco, agencia, conta, chave_pix) VALUES ('00000000-0000-4000-8000-0000000000b1', %L, '341 - Itaú', '0001', '12345-6', 'zz04@pix.com')$q$, v_t));
END $prep$;

DO $caso$
BEGIN
  ----------------------------------------------------------------- Compras (leitura): não vê banco
  PERFORM zz04_perfil('{"compras":["read"]}');
  PERFORM zz04_ve('COM-11 Compras leitura: não lê dados bancários', 'parceiros_dados_bancarios', 'nada');
  PERFORM zz04_ve('COM-11 Compras leitura: lê o cadastro do fornecedor', 'parceiros', 'tudo', 'id = ''00000000-0000-4000-8000-0000000000b1''');
  PERFORM zz04_espera_adm('COM-11: as colunas antigas de banco saíram de parceiros',
    $q$SELECT count(*) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'parceiros' AND column_name IN ('banco', 'agencia', 'conta', 'chave_pix')$q$, 0);
  PERFORM zz04_espera_adm('COM-11: o gatilho de compatibilidade saiu',
    $q$SELECT count(*) FROM pg_trigger WHERE tgrelid = 'public.parceiros'::regclass AND tgname = 'trg_parceiros_redireciona_dados_bancarios'$q$, 0);

  ----------------------------------------------------------------- Operador sem Financeiro e sem Fornecedores
  PERFORM zz04_perfil('{"bovinocultura":["read","write"],"logistica":["read","write"]}');
  PERFORM zz04_ve('COM-11 Operador: não lê dados bancários', 'parceiros_dados_bancarios', 'nada');
  PERFORM zz04_espera('COM-11 Operador (escreve parceiros): o caminho antigo (coluna em parceiros) não existe mais',
    $q$UPDATE parceiros SET chave_pix = 'x@y.com' WHERE id = '00000000-0000-4000-8000-0000000000b1'$q$, false, 'chave_pix');
  PERFORM zz04_espera('COM-11 Operador: gravar direto na tabela de dados bancários é recusado',
    $q$UPDATE parceiros_dados_bancarios SET conta = '999' WHERE parceiro_id = '00000000-0000-4000-8000-0000000000b1'$q$, true);
  PERFORM zz04_espera_adm('COM-11 Operador: a conta do fornecedor não mudou', $q$SELECT count(*) FROM parceiros_dados_bancarios WHERE conta = '999' OR chave_pix = 'x@y.com'$q$, 0);
  PERFORM zz04_espera('COM-11 Operador: editar o cadastro do fornecedor sem tocar no banco segue permitido',
    $q$UPDATE parceiros SET contato = 'ZZ04 contato' WHERE id = '00000000-0000-4000-8000-0000000000b1'$q$, true);

  ----------------------------------------------------------------- Financeiro só leitura: vê, não grava
  PERFORM zz04_perfil('{"financeiro":["read"]}');
  PERFORM zz04_ve('COM-11 Financeiro leitura: lê dados bancários', 'parceiros_dados_bancarios', 'tudo');
  PERFORM zz04_espera_n('COM-11 Financeiro leitura: tentar trocar a conta não altera nenhuma linha',
    $q$WITH u AS (UPDATE parceiros_dados_bancarios SET conta = '777' WHERE parceiro_id = '00000000-0000-4000-8000-0000000000b1' RETURNING 1) SELECT count(*) FROM u$q$, 0);

  ----------------------------------------------------------------- Compras (escreve fornecedores): lê e grava
  PERFORM zz04_perfil('{"compras":["read","write"]}');
  PERFORM zz04_ve('COM-11 Compras escrita: lê dados bancários', 'parceiros_dados_bancarios', 'tudo');
  PERFORM zz04_espera('COM-11 Compras escrita: gravar PIX pelo caminho antigo é recusado (coluna não existe)',
    $q$UPDATE parceiros SET chave_pix = 'novo@pix.com' WHERE id = '00000000-0000-4000-8000-0000000000b1'$q$, false, 'chave_pix');
  PERFORM zz04_espera('COM-11 Compras escrita: grava pela tabela nova',
    $q$UPDATE parceiros_dados_bancarios SET conta = '55555-5' WHERE parceiro_id = '00000000-0000-4000-8000-0000000000b1'$q$, true);
  PERFORM zz04_espera_adm('COM-11 Compras escrita: auditoria registra quem alterou',
    $q$SELECT count(*) FROM parceiros_dados_bancarios WHERE conta = '55555-5' AND updated_by = '4e46f198-1c90-4356-81cd-9a13492ff61c'$q$, 1);
  PERFORM zz04_espera('COM-11 Compras escrita: criar fornecedor novo (sem banco) segue permitido',
    $q$INSERT INTO parceiros (id, tenant_id, nome, is_supplier, status) VALUES ('00000000-0000-4000-8000-0000000000b2', '95f3aceb-a6ea-4654-b2c4-95e219f048d3', 'ZZ04 Forn novo', true, 'ATIVO')$q$, true);
  PERFORM zz04_espera('COM-11 Compras escrita: gravar o banco do fornecedor novo pela tabela nova',
    $q$INSERT INTO parceiros_dados_bancarios (parceiro_id, tenant_id, banco, conta) VALUES ('00000000-0000-4000-8000-0000000000b2', '95f3aceb-a6ea-4654-b2c4-95e219f048d3', '001', '1-1')$q$, true);

  ----------------------------------------------------------------- Administrador do tenant
  PERFORM zz04_adm($q$UPDATE profiles SET role = 'ADMIN' WHERE id = '4e46f198-1c90-4356-81cd-9a13492ff61c'$q$);
  PERFORM zz04_ve('COM-11 Administrador do tenant: lê dados bancários', 'parceiros_dados_bancarios', 'tudo');

  ----------------------------------------------------------------- LGPD: anonimizar segue funcionando sem as colunas antigas
  PERFORM zz04_espera_adm('COM-11 LGPD: anonimizar o fornecedor roda e anonimiza',
    $q$SELECT CASE WHEN public.fn_lgpd_anonimizar_core('95f3aceb-a6ea-4654-b2c4-95e219f048d3', '00000000-0000-4000-8000-0000000000b1', 'teste ZZ04 anonimizacao') IS NULL THEN 1 ELSE 1 END$q$, 1);
  PERFORM zz04_espera_adm('COM-11 LGPD: o cadastro ficou anonimizado',
    $q$SELECT count(*) FROM parceiros WHERE id = '00000000-0000-4000-8000-0000000000b1' AND anonimizado_em IS NOT NULL$q$, 1);
  PERFORM zz04_espera_adm('COM-11 LGPD: a linha de dados bancários foi apagada',
    $q$SELECT count(*) FROM parceiros_dados_bancarios WHERE parceiro_id = '00000000-0000-4000-8000-0000000000b1'$q$, 0);

  PERFORM zz04_fim();
END $caso$;

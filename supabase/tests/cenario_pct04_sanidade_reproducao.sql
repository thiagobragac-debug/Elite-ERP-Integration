-- PCT-04 / SAN-03: Sanidade e Reprodução com permissão própria. Rodar depois do _pct04_preambulo.sql.
-- Perfis simulados: A = sanidade escreve + reprodução só lê; B = sanidade com exclusão; C = reprodução escreve +
-- sanidade só lê; D = só leitura geral.
DO $prep$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_dep uuid; v_pa uuid; v_lote uuid; v_vaca uuid;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  SELECT id INTO v_dep FROM depositos WHERE tenant_id = v_t AND deleted_at IS NULL AND fazenda_id = v_f ORDER BY created_at LIMIT 1;
  PERFORM zz04_adm(format($q$INSERT INTO produtos (id, tenant_id, nome, unidade, is_storable, custo_medio, carencia_abate_dias, carencia_dias, carencia_leite_dias)
      VALUES (%L, %L, 'ZZ04 Produto', 'ml', true, 2, 10, 10, 0)$q$, '00000000-0000-4000-8000-0000000000a1', v_t));
  PERFORM zz04_adm(format($q$INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
      VALUES (%L, %L, %L, %L, 'ENTRADA', 100, 2, %L, 'ZZ04 entrada')$q$, v_t, v_f, '00000000-0000-4000-8000-0000000000a1', v_dep, v_hoje - 5));
  PERFORM zz04_adm(format($q$INSERT INTO lotes (id, tenant_id, fazenda_id, nome) VALUES (%L, %L, %L, 'ZZ04 Lote')$q$, '00000000-0000-4000-8000-0000000000b1', v_t, v_f));
  PERFORM zz04_adm(format($q$INSERT INTO animais (id, tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, sexo)
      VALUES (%L, %L, %L, 'ZZ04-V1', %L, 'ATIVO', 400, 'F')$q$, '00000000-0000-4000-8000-0000000000c1', v_t, v_f, '00000000-0000-4000-8000-0000000000b1'));
END $prep$;

DO $caso$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_dep uuid; v_pa uuid := '00000000-0000-4000-8000-0000000000a1';
  v_lote uuid := '00000000-0000-4000-8000-0000000000b1';
  v_vaca uuid := '00000000-0000-4000-8000-0000000000c1';
  v_manejo text; v_rep text; v_sid uuid;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  SELECT id INTO v_dep FROM depositos WHERE tenant_id = v_t AND deleted_at IS NULL AND fazenda_id = v_f ORDER BY created_at LIMIT 1;
  v_manejo := format($q$SELECT register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ04 manejo','data_manejo','%s','produto','ZZ04 Produto','produto_id','%s','dose','2 ml','lote_id','%s','status','REALIZADO','deposito_id','%s')), '%s', '%s')$q$,
                     v_hoje - 1, v_pa, v_lote, v_dep, v_t, v_f);
  v_rep := format($q$SELECT register_reproduction_event(jsonb_build_object('tipo_evento','Protocolo','data_evento','%s','status','completed','tecnico','ZZ04'), '%s', NULL,
                     jsonb_build_array(jsonb_build_object('produto_id','%s','quantidade',1,'deposito_id','%s')), jsonb_build_object('tenant_id','%s','fazenda_id','%s'), NULL)$q$,
                     v_hoje - 1, v_vaca, v_pa, v_dep, v_t, v_f);

  ---------------------------------------------------------- A: sanidade escreve, reprodução só lê
  PERFORM zz04_perfil('{"bovinocultura_sanidade":["read","write"],"bovinocultura_reproducao":["read"]}');
  PERFORM zz04_adm($$SELECT set_config('tauze.origem_reproducao', '', true)$$); -- no uso real cada RPC é uma transação; aqui o sinal precisa ser limpo entre os casos
  PERFORM zz04_espera('SAN-03 A (sanidade write, reprodução read): registrar manejo sanitário funciona', v_manejo, true);
  SELECT id INTO v_sid FROM sanidade WHERE tenant_id = v_t AND titulo = 'ZZ04 manejo' ORDER BY created_at DESC LIMIT 1;
  PERFORM zz04_espera_n('SAN-03 A: o manejo foi gravado', format($q$SELECT count(*) FROM sanidade WHERE id = '%s'$q$, v_sid), 1);
  PERFORM zz04_espera('SAN-03 A: excluir manejo sem "delete" de sanidade é recusado com texto de sanidade',
    format($q$UPDATE sanidade SET deleted_at = now() WHERE id = '%s'$q$, v_sid), false, 'registros de sanidade');
  PERFORM zz04_espera('SAN-03 A: registrar evento reprodutivo (reprodução só lê) é recusado', v_rep, false, 'reprodutivos');

  ---------------------------------------------------------- B: sanidade com exclusão, reprodução nenhuma
  PERFORM zz04_perfil('{"bovinocultura_sanidade":["read","write","delete"]}');
  PERFORM zz04_adm($$SELECT set_config('tauze.origem_reproducao', '', true)$$); -- no uso real cada RPC é uma transação; aqui o sinal precisa ser limpo entre os casos
  PERFORM zz04_espera('SAN-03 B (só sanidade com delete): excluir manejo funciona (não pede delete de reprodução)',
    format($q$UPDATE sanidade SET deleted_at = now() WHERE id = '%s'$q$, v_sid), true);
  PERFORM zz04_espera('SAN-03 B: registrar evento reprodutivo é recusado', v_rep, false, 'reprodutivos');

  ---------------------------------------------------------- C: reprodução escreve, sanidade só lê
  PERFORM zz04_perfil('{"bovinocultura_reproducao":["read","write"],"bovinocultura_sanidade":["read"]}');
  PERFORM zz04_adm($$SELECT set_config('tauze.origem_reproducao', '', true)$$); -- no uso real cada RPC é uma transação; aqui o sinal precisa ser limpo entre os casos
  PERFORM zz04_espera('SAN-03 C (reprodução write, sanidade read): INSERT direto em sanidade é recusado',
    format($q$INSERT INTO sanidade (tenant_id, fazenda_id, tipo, titulo, produto, data_manejo, status) VALUES ('%s','%s','vacina','ZZ04 direto','x','%s','PENDENTE')$q$, v_t, v_f, v_hoje),
    false, 'registros de sanidade');
  PERFORM zz04_espera('SAN-03 C: register_health_event direto é recusado', v_manejo, false, 'manejos sanitários');
  PERFORM zz04_espera('SAN-03 C: evento reprodutivo com fármaco funciona e grava a carência na sanidade', v_rep, true);
  PERFORM zz04_espera_n('SAN-03 C: o fármaco da reprodução gerou manejo com carência 10',
    format($q$SELECT count(*) FROM sanidade WHERE tenant_id = '%s' AND animal_id = '%s' AND carencia_abate_dias = 10 AND observacao LIKE 'Fármaco aplicado em manejo reprodutivo%%'$q$, v_t, v_vaca), 1);

  ---------------------------------------------------------- D: só leitura
  PERFORM zz04_perfil('{"bovinocultura":["read"]}');
  PERFORM zz04_adm($$SELECT set_config('tauze.origem_reproducao', '', true)$$); -- no uso real cada RPC é uma transação; aqui o sinal precisa ser limpo entre os casos
  PERFORM zz04_espera('SAN-03 D (só leitura): register_health_event recusado', v_manejo, false, 'manejos sanitários');
  PERFORM zz04_espera('SAN-03 D: INSERT direto em sanidade recusado',
    format($q$INSERT INTO sanidade (tenant_id, fazenda_id, tipo, titulo, produto, data_manejo, status) VALUES ('%s','%s','vacina','ZZ04 direto2','x','%s','PENDENTE')$q$, v_t, v_f, v_hoje),
    false, 'registros de sanidade');
  PERFORM zz04_espera('SAN-03 D: evento reprodutivo recusado', v_rep, false, 'reprodutivos');

  PERFORM zz04_fim();
END $caso$;

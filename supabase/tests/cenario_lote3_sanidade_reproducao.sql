-- Lote 3 (análise de 23/12/2026): SAN-01, SAN-02, SAN-04, SAN-05 e REP-01. NÃO roda sozinho.
-- Uso: _pct06_preambulo.sql (abre a transação) + "RESET ROLE;" + migration 20270427100000 (se não aplicada) +
--      "SET LOCAL ROLE authenticated;" + este arquivo. zz06_fim levanta exceção com o relatório = rollback.
DO $caso$
DECLARE
  t uuid := 'ad7620c4-5f53-470f-8fc7-a9becd1f5fe9';
  f uuid := '06bb1497-b31f-4921-a57d-1eab3f47d9e3';
  dep uuid := '2f6b310d-369e-4276-a7d6-28be414c740c';
  l uuid := gen_random_uuid();
  a uuid := gen_random_uuid(); b uuid := gen_random_uuid(); c uuid := gen_random_uuid(); d uuid := gen_random_uuid();
  p uuid := gen_random_uuid(); p2 uuid := gen_random_uuid(); cal uuid := gen_random_uuid();
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  q text; s uuid; ev text;
BEGIN
  PERFORM set_config('request.jwt.claims', '', true);
  PERFORM zz06_adm($q$UPDATE perfis_usuario SET permissoes = '{"bovinocultura":["read","write"],"logistica":["read","write"]}' WHERE id = 'b10793bb-40eb-466a-abb3-dd2cb45845e4'$q$);
  PERFORM zz06_adm(format($q$INSERT INTO lotes (id, tenant_id, fazenda_id, nome, status) VALUES ('%s','%s','%s','ZZL3 LOTE MISTO','ATIVO')$q$, l, t, f));
  PERFORM zz06_adm(format($q$INSERT INTO animais (id, tenant_id, fazenda_id, lote_id, brinco, sexo, status, data_nascimento, peso_inicial, peso_atual, raca, data_entrada) VALUES
      ('%1$s','%5$s','%6$s','%7$s','ZZL3-A','F','ATIVO','%8$s',150,150,'Nelore','%8$s'), ('%2$s','%5$s','%6$s','%7$s','ZZL3-B','F','ATIVO','%8$s',150,150,'Nelore','%8$s'),
      ('%3$s','%5$s','%6$s','%7$s','ZZL3-C','M','ATIVO','%8$s',200,200,'Nelore','%8$s'), ('%4$s','%5$s','%6$s','%7$s','ZZL3-D','F','ATIVO','%9$s',450,450,'Nelore','%9$s')$q$,
      a, b, c, d, t, f, l, hoje - 160, hoje - 2000));
  PERFORM zz06_adm(format($q$INSERT INTO produtos (id, tenant_id, nome, unidade, is_storable, carencia_abate_dias, custo_medio) VALUES ('%s','%s','ZZL3 VACINA B19','ml',true,35,1), ('%s','%s','ZZL3 ANTIPARASITARIO','ml',true,0,1)$q$, p, t, p2, t));
  PERFORM zz06_adm(format($q$UPDATE produtos SET concentracao = 10, unidade_concentracao = 'mg/ml' WHERE id = '%s'$q$, p2));
  PERFORM zz06_adm(format($q$INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
      VALUES ('%1$s','%2$s','%3$s','%5$s','ENTRADA',1000,1,'%6$s','ZZL3'), ('%1$s','%2$s','%4$s','%5$s','ENTRADA',1000,1,'%6$s','ZZL3')$q$, t, f, p, p2, dep, hoje - 30));
  PERFORM zz06_adm(format($q$INSERT INTO calendario_sanitario (id, tenant_id, nome, titulo_busca, sexo, idade_min_meses, idade_max_meses, obrigatoria, produto_id, tipo, ativo)
      VALUES ('%s','%s','ZZL3 Brucelose B19','zzl3 brucelose','F',3,8,true,'%s','vacina',true)$q$, cal, t, p));
  PERFORM zz06_adm($q$CREATE FUNCTION public.zzl3(p_titulo text) RETURNS uuid LANGUAGE sql SECURITY DEFINER SET search_path TO 'public' AS $z$ SELECT id FROM sanidade WHERE titulo = p_titulo ORDER BY created_at DESC LIMIT 1 $z$$q$);
  PERFORM zz06_adm($q$CREATE FUNCTION public.zzl3_alvos(p_titulo text) RETURNS text LANGUAGE sql SECURITY DEFINER SET search_path TO 'public' AS $z$
      SELECT coalesce(string_agg(right(a.brinco,1), '' ORDER BY a.brinco), 'ninguém') FROM sanidade_animais sa JOIN animais a ON a.id = sa.animal_id WHERE sa.sanidade_id = zzl3(p_titulo) $z$$q$);
  PERFORM zz06_como('oper');

  ------------------------------------------------------------------------------------------------ SAN-02 / SAN-01
  q := format($q$SELECT string_agg(right(x.brinco,1), '' ORDER BY x.brinco) FROM fn_sanidade_pendencias_core('%s', 30) x WHERE x.item_id = '%s' AND x.situacao <> 'FORA_DO_PRAZO'$q$, t, cal);
  PERFORM zz06_espera_txt('SAN-02 pendentes de B19: só as bezerras A e B', q, 'AB');
  PERFORM zz06_espera('SAN-02 agendar para A e B', format($q$SELECT register_health_event('[{"tipo":"vacina","titulo":"ZZL3 Brucelose B19","produto":"ZZL3 VACINA B19","produto_id":"%s","deposito_id":"%s","dose":"1 ml por 50 kg","data_manejo":"%s","status":"PENDENTE","origem":"CALENDARIO","calendario_item_id":"%s","animal_ids":["%s","%s"]}]'::json,'%s','%s')$q$, p, dep, hoje, cal, a, b, t, f), true);
  PERFORM zz06_espera_adm('SAN-01 o agendamento guarda os 2 animais', $q$SELECT cardinality(alvo_animais) FROM sanidade WHERE id = zzl3('ZZL3 Brucelose B19')$q$, 2);
  PERFORM zz06_espera_adm('SAN-02 a pendência mostra que as duas estão agendadas', format($q$SELECT count(*) FROM fn_sanidade_pendencias_core('%s', 30) x WHERE x.item_id = '%s' AND x.agendado_para = '%s'$q$, t, cal, hoje), 2);
  PERFORM zz06_espera('SAN-01 confirmar', format($q$SELECT rpc_confirm_health_event(zzl3('ZZL3 Brucelose B19'),'%s','%s')$q$, t, f), true);
  PERFORM zz06_espera_txt('SAN-02 só A e B recebem: macho e vaca ficam de fora', $q$SELECT zzl3_alvos('ZZL3 Brucelose B19')$q$, 'AB');
  PERFORM zz06_espera_adm('SAN-04 saem 6 ml (1 ml por 50 kg em 2 bezerras de 150 kg)', format($q$SELECT 1000 - sum(quantidade) FROM saldos_estoque WHERE produto_id = '%s'$q$, p), 6);
  PERFORM zz06_espera_adm('SAN-01 carência de 35 dias gravada', $q$SELECT carencia_abate_dias FROM sanidade WHERE id = zzl3('ZZL3 Brucelose B19')$q$, 35);
  PERFORM zz06_espera_txt('SAN-05 a saída leva o centro de custo', format($q$SELECT centro_custo FROM movimentacoes_estoque WHERE produto_id = '%s' AND tipo = 'SAIDA'$q$, p), 'bovinocultura');
  PERFORM zz06_espera_txt('SAN-02 nenhuma pendência de B19 restante', format($q$SELECT coalesce(string_agg(x.brinco,','),'nenhuma') FROM fn_sanidade_pendencias_core('%s', 30) x WHERE x.item_id = '%s' AND x.situacao <> 'FORA_DO_PRAZO'$q$, t, cal), 'nenhuma');

  -- animal sai do rebanho entre o agendamento e a aplicação
  PERFORM zz06_espera('SAN-01 agendar para A, B e C', format($q$SELECT register_health_event('[{"tipo":"vermifugo","titulo":"ZZL3 VERM","produto_id":"%s","deposito_id":"%s","dose":"0,2 mg/kg","data_manejo":"%s","status":"PENDENTE","animal_ids":["%s","%s","%s"]}]'::json,'%s','%s')$q$, p2, dep, hoje, a, b, c, t, f), true);
  PERFORM zz06_adm(format($q$UPDATE animais SET status = 'MORTO' WHERE id = '%s'$q$, c));
  PERFORM zz06_espera('SAN-01 confirmar com C morto', format($q$SELECT rpc_confirm_health_event(zzl3('ZZL3 VERM'),'%s','%s')$q$, t, f), true);
  PERFORM zz06_espera_txt('SAN-01 aplica só em quem está vivo', $q$SELECT zzl3_alvos('ZZL3 VERM') || (SELECT alvo_qtd FROM sanidade WHERE id = zzl3('ZZL3 VERM'))$q$, 'AB2');
  PERFORM zz06_espera_adm('SAN-04 0,2 mg/kg com 10 mg/ml: 3 ml por bezerra de 150 kg, 6 no total', format($q$SELECT 1000 - sum(quantidade) FROM saldos_estoque WHERE produto_id = '%s'$q$, p2), 6);

  -- trocar a seleção por lote na edição
  PERFORM zz06_espera('SAN-01 agendar para A', format($q$SELECT register_health_event('[{"tipo":"vermifugo","titulo":"ZZL3 TROCA","produto_id":"%s","deposito_id":"%s","dose":"5 ml","data_manejo":"%s","status":"PENDENTE","animal_ids":["%s","%s"]}]'::json,'%s','%s')$q$, p2, dep, hoje, a, b, t, f), true);
  PERFORM zz06_espera('SAN-01 editar para o lote inteiro', format($q$UPDATE sanidade SET lote_id = '%s', alvo_tipo = NULL, alvo_qtd = NULL, alvo_animais = NULL WHERE id = zzl3('ZZL3 TROCA')$q$, l), true);
  PERFORM zz06_espera('SAN-01 confirmar', format($q$SELECT rpc_confirm_health_event(zzl3('ZZL3 TROCA'),'%s','%s')$q$, t, f), true);
  PERFORM zz06_espera_txt('SAN-05 vale o lote na data: A, B e D', $q$SELECT zzl3_alvos('ZZL3 TROCA')$q$, 'ABD');
  PERFORM zz06_espera_txt('SAN-05 a saída leva o lote', format($q$SELECT (lote_pecuario_id = '%s')::text FROM movimentacoes_estoque WHERE origem_destino LIKE '%%' || zzl3('ZZL3 TROCA')::text || '%%'$q$, l), 'true');

  -- agendado antes desta correção: sem lista guardada
  PERFORM zz06_espera('SAN-01 agendar (registro antigo)', format($q$SELECT register_health_event('[{"tipo":"vermifugo","titulo":"ZZL3 ANTIGO","produto_id":"%s","deposito_id":"%s","dose":"5 ml","data_manejo":"%s","status":"PENDENTE","animal_ids":["%s","%s"]}]'::json,'%s','%s')$q$, p2, dep, hoje, a, b, t, f), true);
  PERFORM zz06_adm($q$UPDATE sanidade SET alvo_animais = NULL WHERE id = zzl3('ZZL3 ANTIGO')$q$);
  PERFORM zz06_espera('SAN-01 confirmar sem nenhum animal é recusado', format($q$SELECT rpc_confirm_health_event(zzl3('ZZL3 ANTIGO'),'%s','%s')$q$, t, f), false, 'não tem nenhum animal');

  -- caminhos de sempre
  PERFORM zz06_espera('manejo de um animal agendado e confirmado', format($q$SELECT register_health_event('[{"tipo":"vermifugo","titulo":"ZZL3 UM","produto_id":"%s","deposito_id":"%s","dose":"5 ml","data_manejo":"%s","status":"PENDENTE","animal_id":"%s"}]'::json,'%s','%s'), rpc_confirm_health_event(zzl3('ZZL3 UM'),'%s','%s')$q$, p2, dep, hoje, d, t, f, t, f), true);
  PERFORM zz06_espera_txt('...aplica só nele', $q$SELECT zzl3_alvos('ZZL3 UM')$q$, 'D');
  PERFORM zz06_espera('SAN-04 dose que não dá para ler é recusada já no agendamento', format($q$SELECT register_health_event('[{"tipo":"vermifugo","titulo":"ZZL3 RUIM","produto_id":"%s","deposito_id":"%s","dose":"1 ml 50 kg","data_manejo":"%s","status":"PENDENTE","animal_id":"%s"}]'::json,'%s','%s')$q$, p2, dep, hoje, d, t, f), false, 'Não entendi a dose');

  ------------------------------------------------------------------------------------------------ REP-01
  PERFORM zz06_espera('REP-01 matriz coberta há 290 dias', format($q$SELECT register_reproduction_event('{"tipo_evento":"Monta","data_evento":"%s","status":"completed","touro":"ZZ TOURO"}'::jsonb,'%s','','[]'::jsonb,'{"tenant_id":"%s","fazenda_id":"%s"}'::jsonb)$q$, hoje - 290, d, t, f), true);
  PERFORM zz06_espera('REP-01 toque prenha', format($q$SELECT register_reproduction_event('{"tipo_evento":"Palpação","data_evento":"%s","status":"completed","resultado":"Prenha","dias_gestacao":90,"metodo_diagnostico":"Palpação Retal"}'::jsonb,'%s','Prenha','[]'::jsonb,'{"tenant_id":"%s","fazenda_id":"%s"}'::jsonb)$q$, hoje - 200, d, t, f), true);
  PERFORM zz06_espera_txt('REP-01 matriz consta prenha', format($q$SELECT upper(situacao_reprodutiva) FROM animais WHERE id = '%s'$q$, d), 'PRENHA');
  ev := format($q$SELECT register_reproduction_event_idem('repro:campo:zzl3','{"animal_id":"%1$s","tipo_evento":"Parto","data_evento":"%2$s","resultado":"Normal","status":"completed","dificuldade_parto":1,"observacoes":"Lançado no Modo Campo","cadastrar_crias":true,"crias":[{"animal_id":null,"vivo":true,"sexo":"Fêmea","brinco":null,"peso_nascimento":"32"}]}'::jsonb,'%1$s','Normal','[]'::jsonb,'{"tenant_id":"%3$s","fazenda_id":"%4$s"}'::jsonb)$q$, d, hoje, t, f);
  PERFORM zz06_espera('REP-01 Nasceu: parto registrado pelo campo', ev, true);
  PERFORM zz06_espera_txt('REP-01 a matriz deixa de constar prenha', format($q$SELECT (upper(coalesce(situacao_reprodutiva,'')) <> 'PRENHA')::text FROM animais WHERE id = '%s'$q$, d), 'true');
  PERFORM zz06_espera_txt('REP-01 bezerra cadastrada, com mãe, parto e peso', format($q$SELECT categoria || ' ' || peso_inicial::int || ' ' || (parto_evento_id IS NOT NULL)::text FROM animais WHERE mae_id = '%s' AND deleted_at IS NULL$q$, d), 'Bezerra 32 true');
  PERFORM zz06_espera('REP-01 reenvio da fila (mesma chave)', ev, true);
  PERFORM zz06_espera_adm('REP-01 ...não duplica a cria', format($q$SELECT count(*) FROM animais WHERE mae_id = '%s' AND deleted_at IS NULL$q$, d), 1);

  PERFORM zz06_fim();
END $caso$;
ROLLBACK;

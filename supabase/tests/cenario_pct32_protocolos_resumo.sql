-- PCT-32 — resumo dos protocolos (REP-19). Rodar DENTRO de BEGIN ... ROLLBACK, depois da migration 20270306220000.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  p uuid; a1 uuid; a2 uuid; a3 uuid; e_ia uuid; e_pos uuid; r0 jsonb; r1 jsonb;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  r0 := protocolos_resumo(F);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-PR1','F','ATIVO',h - interval '40 months',400) RETURNING id INTO a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-PR2','F','ATIVO',h - interval '40 months',400) RETURNING id INTO a2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-PR3','F','ATIVO',h - interval '40 months',400) RETURNING id INTO a3;
  INSERT INTO protocolos_reprodutivos (tenant_id, fazenda_id, nome, tipo, data_inicio, status) VALUES (T,F,'ZZ32 protocolo','IATF',h - 20,'ativo') RETURNING id INTO p;
  INSERT INTO protocolo_etapas (protocolo_id, nome_etapa, dia_relativo, data_prevista, data_realizada, status, ordem, tipo_acao) VALUES (p,'IA',10,h - 10,h - 10,'realizada',2,'ia') RETURNING id INTO e_ia;
  INSERT INTO protocolo_etapas (protocolo_id, nome_etapa, dia_relativo, data_prevista, status, ordem, tipo_acao) VALUES (p,'Diagnóstico',40,h + 20,'pendente',3,'diagnostico') RETURNING id INTO e_pos;
  -- a1 segue no protocolo e ficou Prenha; a2 segue e está sem resultado; a3 saiu ANTES da IA (não conta como inseminada)
  INSERT INTO protocolo_animais (protocolo_id, animal_id, status, resultado_final, fazenda_id) VALUES (p,a1,'ativo','Prenha',F);
  INSERT INTO protocolo_animais (protocolo_id, animal_id, status, fazenda_id) VALUES (p,a2,'ativo',F);
  INSERT INTO protocolo_animais (protocolo_id, animal_id, status, etapa_saida_id, fazenda_id) VALUES (p,a3,'excluido',(SELECT id FROM protocolo_etapas WHERE protocolo_id=p AND ordem=2) , F);
  UPDATE protocolo_animais SET etapa_saida_id = NULL WHERE protocolo_id = p AND animal_id = a3;
  r1 := protocolos_resumo(F);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((r1->'por_protocolo'->(p::text)->>'ativos')::int = 2 AND (r1->'por_protocolo'->(p::text)->>'total')::int = 3,'P1 contagem do protocolo: 2 ativos de 3', r1->'por_protocolo'->(p::text)::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((r1->>'inseminadas')::int = (r0->>'inseminadas')::int + 2 AND (r1->>'prenhas')::int = (r0->>'prenhas')::int + 1,'P2 inseminadas +2 (a3 saiu antes da IA), prenhas +1', (r0->>'inseminadas')||'/'||(r0->>'prenhas')||' -> '||(r1->>'inseminadas')||'/'||(r1->>'prenhas'));
  -- cancelado sai da taxa
  UPDATE protocolos_reprodutivos SET status='cancelado' WHERE id = p;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((protocolos_resumo(F)->>'inseminadas')::int = (r0->>'inseminadas')::int,'P3 protocolo cancelado não entra na taxa', protocolos_resumo(F)->>'inseminadas');
END $t$;
DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO PCT-32 PROTOCOLOS RESUMO (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;

-- PCT-32 (REP-08): situação reprodutiva. Rodar DEPOIS da migration 20270420120000, na mesma execução (a migration + este arquivo),
-- que termina em RAISE EXCEPTION e reverte tudo:  cat <migration> <este> > tmp.sql ; npx supabase db query --linked -f tmp.sql
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date; a uuid; m uuid; e uuid; p uuid; s text; r record;
BEGIN
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, categoria, data_nascimento, peso_atual) VALUES (T,F,'ZZ08-F','F','ATIVO','Novilha',h - interval '36 months',420) RETURNING id INTO a;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, categoria, data_nascimento, peso_atual) VALUES (T,F,'ZZ08-M','M','ATIVO','Garrote',h - interval '20 months',300) RETURNING id INTO m;

  PERFORM recalcular_fase_reprodutiva(a, T);
  SELECT situacao_reprodutiva INTO s FROM animais WHERE id = a;
  INSERT INTO _r(ok,teste,detalhe) VALUES (s = 'NAO_EXPOSTA','C1 fêmea sem evento = NAO_EXPOSTA', s);
  PERFORM recalcular_fase_reprodutiva(m, T);
  SELECT situacao_reprodutiva INTO s FROM animais WHERE id = m;
  INSERT INTO _r(ok,teste,detalhe) VALUES (s IS NULL,'C2 macho fica sem situação', COALESCE(s,'null'));

  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, resultado, data_evento, status, metodo_cobertura) VALUES (T,F,a,'Monta',NULL,h - 90,'completed','MONTA_NATURAL');
  PERFORM recalcular_fase_reprodutiva(a, T);
  SELECT situacao_reprodutiva INTO s FROM animais WHERE id = a;
  INSERT INTO _r(ok,teste,detalhe) VALUES (s = 'COBERTA','C3 cobertura sem toque = COBERTA', s);

  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, resultado, data_evento, status) VALUES (T,F,a,'Palpação','Prenha',h - 45,'completed');
  PERFORM recalcular_fase_reprodutiva(a, T);
  SELECT situacao_reprodutiva INTO s FROM animais WHERE id = a;
  INSERT INTO _r(ok,teste,detalhe) VALUES (s = 'PRENHA','C4 toque Prenha = PRENHA', s);

  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, resultado, data_evento, status) VALUES (T,F,a,'Parto','Normal',h - 5,'completed') RETURNING id INTO e;
  PERFORM recalcular_fase_reprodutiva(a, T);
  SELECT situacao_reprodutiva, categoria, numero_partos INTO r FROM animais WHERE id = a;
  INSERT INTO _r(ok,teste,detalhe) VALUES (r.situacao_reprodutiva = 'PARIDA' AND r.categoria = 'Vaca' AND r.numero_partos = 1,'C5 parto = PARIDA, Vaca, 1 parto (primípara)', r.situacao_reprodutiva||'/'||r.categoria||'/'||r.numero_partos);

  UPDATE eventos_reprodutivos SET deleted_at = now() WHERE id = e;
  PERFORM recalcular_fase_reprodutiva(a, T);
  SELECT situacao_reprodutiva, categoria, numero_partos INTO r FROM animais WHERE id = a;
  INSERT INTO _r(ok,teste,detalhe) VALUES (r.situacao_reprodutiva = 'PRENHA' AND r.categoria = 'Novilha' AND r.numero_partos = 0,'C6 excluir o parto volta a PRENHA/Novilha/0', r.situacao_reprodutiva||'/'||r.categoria||'/'||r.numero_partos);

  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, resultado, data_evento, status) VALUES (T,F,a,'Parto','Aborto',h - 3,'completed');
  PERFORM recalcular_fase_reprodutiva(a, T);
  SELECT situacao_reprodutiva INTO s FROM animais WHERE id = a;
  INSERT INTO _r(ok,teste,detalhe) VALUES (s = 'VAZIA','C7 aborto = VAZIA', s);

  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, resultado, data_evento, status) VALUES (T,F,a,'Parto','Normal',h - 2,'completed');
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, resultado, data_evento, status) VALUES (T,F,a,'Parto','Normal',h - 1,'completed');
  PERFORM recalcular_fase_reprodutiva(a, T);
  SELECT numero_partos INTO r FROM animais WHERE id = a;
  INSERT INTO _r(ok,teste,detalhe) VALUES (r.numero_partos = 2,'C8 dois partos = multípara (numero_partos 2)', r.numero_partos::text);

  -- protocolo em andamento iniciado depois do último evento
  INSERT INTO protocolos_reprodutivos (tenant_id, fazenda_id, nome, tipo, status, data_inicio) VALUES (T,F,'ZZ08-PROT','IATF','ativo',h) RETURNING id INTO p;
  INSERT INTO protocolo_animais (protocolo_id, animal_id, status) VALUES (p, a, 'ativo');
  SELECT situacao_reprodutiva INTO s FROM animais WHERE id = a;
  INSERT INTO _r(ok,teste,detalhe) VALUES (s = 'EM_PROTOCOLO','C9 protocolo ativo (gatilho) = EM_PROTOCOLO', s);
  UPDATE protocolo_animais SET status = 'cancelado' WHERE protocolo_id = p AND animal_id = a;
  SELECT situacao_reprodutiva INTO s FROM animais WHERE id = a;
  INSERT INTO _r(ok,teste,detalhe) VALUES (s = 'PARIDA','C10 sair do protocolo volta à situação dos eventos', s);
  UPDATE protocolo_animais SET status = 'ativo' WHERE protocolo_id = p AND animal_id = a;
  UPDATE protocolos_reprodutivos SET status = 'concluido' WHERE id = p;
  SELECT situacao_reprodutiva INTO s FROM animais WHERE id = a;
  INSERT INTO _r(ok,teste,detalhe) VALUES (s = 'PARIDA','C11 protocolo concluído deixa de valer', s);

  UPDATE animais SET status = 'DESCARTADO' WHERE id = a;
  PERFORM recalcular_fase_reprodutiva(a, T);
  SELECT situacao_reprodutiva INTO s FROM animais WHERE id = a;
  INSERT INTO _r(ok,teste,detalhe) VALUES (s = 'DESCARTE','C12 animal descartado = DESCARTE', s);

  BEGIN
    UPDATE animais SET situacao_reprodutiva = 'XYZ' WHERE id = a;
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'C13 CHECK recusa valor inválido','aceitou');
  EXCEPTION WHEN check_violation THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (true,'C13 CHECK recusa valor inválido','recusou');
  END;
  INSERT INTO _r(ok,teste,detalhe) SELECT count(*) = 0, 'C14 backfill: nenhuma fêmea ativa sem situação (entre as que existiam)', count(*)::text
    FROM animais WHERE upper(COALESCE(sexo,'')) = 'F' AND situacao_reprodutiva IS NULL AND brinco NOT LIKE 'ZZ%' AND deleted_at IS NULL;
END $t$;
DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO REP-08 SITUACAO (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;

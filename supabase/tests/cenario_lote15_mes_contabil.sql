-- Lote 15 (G5 e G14): fechar só mês terminado; reabrir mês travado pela data pede motivo. NÃO roda sozinho e NÃO tem
-- BEGIN/ROLLBACK: monte BEGIN; + 20270505150000 (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Com as funções antigas falham: fechar mês corrente e futuro, apagar a data vencida, reabrir o travado pela data
-- e os que tentam contornar pela tabela. Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u1 uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  ma date := date_trunc('month', (now() AT TIME ZONE 'America/Sao_Paulo'))::date - 1;   -- último dia do mês passado
  a int; m int; ha int; hm int; id1 uuid; id2 uuid; msg text; rel text; falhas int;
BEGIN
  a := extract(year FROM ma); m := extract(month FROM ma); ha := extract(year FROM hoje); hm := extract(month FROM hoje);
  UPDATE tenants SET plano = NULL WHERE id = t;
  DELETE FROM periodos_contabeis WHERE tenant_id = t;
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  GRANT ALL ON zz TO authenticated; GRANT ALL ON SEQUENCE zz_k_seq TO authenticated;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);

  -- ── G14: fechar ──
  EXECUTE 'SET LOCAL ROLE authenticated';
  BEGIN PERFORM periodo_contabil_fechar(NULL, ha, hm); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 26); END;
  INSERT INTO zz(n, obt, esp) VALUES ('mês corrente não fecha', msg, 'O mês ainda não terminou; ');
  BEGIN PERFORM periodo_contabil_fechar(NULL, ha + 1, hm); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 26); END;
  INSERT INTO zz(n, obt, esp) VALUES ('mês futuro não fecha', msg, 'O mês ainda não terminou; ');
  BEGIN PERFORM periodo_contabil_fechar(NULL, 2026, 13); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('mês inválido segue com a mensagem dele', msg, 'Mês ou ano inválido.');
  BEGIN id1 := periodo_contabil_fechar(NULL, a, m); msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) SELECT 'mês passado fecha', msg || '/' || status, 'ok/FECHADO' FROM periodos_contabeis WHERE id = id1;

  -- ── reabrir o fechado à mão (já funcionava) ──
  BEGIN PERFORM periodo_contabil_reabrir(id1, 'curto'); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 17); END;
  INSERT INTO zz(n, obt, esp) VALUES ('motivo curto não reabre', msg, 'Informe o motivo ');
  PERFORM periodo_contabil_reabrir(id1, 'corrigir nota do mês');
  INSERT INTO zz(n, obt, esp) SELECT 'fechado à mão reabre com motivo', status || '/' || motivo_reabertura || '/' || (reaberto_por = u1), 'ABERTO/corrigir nota do mês/true' FROM periodos_contabeis WHERE id = id1;
  BEGIN PERFORM periodo_contabil_reabrir(id1, 'já está aberto mesmo'); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 22); END;
  INSERT INTO zz(n, obt, esp) VALUES ('mês aberto não se reabre', msg, 'Período não encontrado');

  -- ── G5: travado pela data ──
  BEGIN UPDATE periodos_contabeis SET data_bloqueio_automatico = hoje + 5 WHERE id = id1; msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('marcar a data de bloqueio continua direto na tela', msg, 'ok');
  BEGIN UPDATE periodos_contabeis SET data_bloqueio_automatico = hoje WHERE id = id1; msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('trocar a data que ainda não chegou também', msg, 'ok');
  EXECUTE 'RESET ROLE';
  INSERT INTO zz(n, obt, esp) VALUES ('a data chegou: mês travado', fn_periodo_contabil_aberto(t, f, ma)::text, 'false');
  EXECUTE 'SET LOCAL ROLE authenticated';
  BEGIN UPDATE periodos_contabeis SET data_bloqueio_automatico = NULL WHERE id = id1; msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 15); END;
  INSERT INTO zz(n, obt, esp) VALUES ('apagar a data vencida sem motivo é recusado', msg, 'PERIODO_TRAVADO');
  BEGIN DELETE FROM periodos_contabeis WHERE id = id1; msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 15); END;
  INSERT INTO zz(n, obt, esp) VALUES ('excluir o mês travado é recusado', msg, 'PERIODO_TRAVADO');
  BEGIN PERFORM periodo_contabil_reabrir(id1, 'curto'); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 17); END;
  INSERT INTO zz(n, obt, esp) VALUES ('travado pela data também exige motivo', msg, 'Informe o motivo ');
  BEGIN PERFORM periodo_contabil_reabrir(id1, 'lançar despesa atrasada'); msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) SELECT 'travado pela data reabre com motivo', msg || '/' || status || '/' || coalesce(motivo_reabertura, '-') || '/' || coalesce(data_bloqueio_automatico::text, 'sem data'), 'ok/ABERTO/lançar despesa atrasada/sem data' FROM periodos_contabeis WHERE id = id1;

  -- fechado à mão e com a data vencida: reabrir destrava de verdade
  EXECUTE 'RESET ROLE';
  UPDATE periodos_contabeis SET status = 'FECHADO', data_bloqueio_automatico = hoje WHERE id = id1;
  EXECUTE 'SET LOCAL ROLE authenticated';
  BEGIN PERFORM periodo_contabil_reabrir(id1, 'fechado e com data vencida'); msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  EXECUTE 'RESET ROLE';
  INSERT INTO zz(n, obt, esp) VALUES ('fechado e com data vencida: reabrir destrava', msg || '/' || fn_periodo_contabil_aberto(t, f, ma), 'ok/true');
  UPDATE periodos_contabeis SET status = 'FECHADO', data_bloqueio_automatico = hoje + 9 WHERE id = id1;
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM periodo_contabil_reabrir(id1, 'data ainda não chegou');
  INSERT INTO zz(n, obt, esp) SELECT 'a data que não chegou continua marcada', (data_bloqueio_automatico = hoje + 9)::text, 'true' FROM periodos_contabeis WHERE id = id1;

  -- ── contornar pela tabela ──
  BEGIN UPDATE periodos_contabeis SET status = 'FECHADO' WHERE id = id1; msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 15); END;
  INSERT INTO zz(n, obt, esp) VALUES ('fechar direto na tabela é recusado', msg, 'PERIODO_TRAVADO');
  BEGIN INSERT INTO periodos_contabeis (tenant_id, ano, mes, status) VALUES (t, ha, hm, 'FECHADO'); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 15); END;
  INSERT INTO zz(n, obt, esp) VALUES ('criar já fechado é recusado', msg, 'PERIODO_TRAVADO');
  BEGIN INSERT INTO periodos_contabeis (tenant_id, ano, mes, status, data_bloqueio_automatico) VALUES (t, ha, hm, 'ABERTO', hoje); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 27); END;
  INSERT INTO zz(n, obt, esp) VALUES ('bloqueio automático antes do fim do mês é recusado', msg, 'A data de bloqueio automáti');
  BEGIN INSERT INTO periodos_contabeis (tenant_id, ano, mes, status, data_bloqueio_automatico) VALUES (t, ha, hm, 'ABERTO', (date_trunc('month', hoje::timestamp) + interval '1 month')::date) RETURNING id INTO id2; msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('bloqueio automático no dia seguinte ao fim do mês entra', msg, 'ok');
  EXECUTE 'RESET ROLE';

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp), string_agg(CASE WHEN obt IS DISTINCT FROM esp THEN 'FALHA ' ELSE 'ok    ' END || n || ' => ' || coalesce(obt, 'NULL') || CASE WHEN obt IS DISTINCT FROM esp THEN ' (esperado ' || coalesce(esp, 'NULL') || ')' ELSE '' END, E'\n' ORDER BY k.k)
    INTO falhas, rel FROM zz k;
  RAISE EXCEPTION E'LOTE 15 MÊS: % conferências, % falha(s)\n%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;

-- Iniciar protocolo reprodutivo volta a funcionar, e a trava de empresa e de fazenda continua (migration 20270509125000).
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + migration (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a'; f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  hoje date := public.fn_hoje(); l uuid; m uuid; alheio uuid; lote_alheio uuid; pr uuid; j jsonb; msg text; rel text := ''; falhas int := 0; r record;
BEGIN
  PERFORM set_config('request.jwt.claims', '{"sub":"bce32e35-aa2b-4700-b265-95ec06afab4c","role":"authenticated"}', true);
  CREATE TEMP TABLE zz(o serial, n text, obt text, esp text) ON COMMIT DROP;
  INSERT INTO lotes (tenant_id, fazenda_id, nome) VALUES (t, f, 'ZZ3 lote') RETURNING id INTO l;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual, data_nascimento, data_entrada, lote_id)
    VALUES (t, f, 'ZZ3PROT', 'F', 'ATIVO', 420, hoje - 2500, hoje - 1500, l) RETURNING id INTO m;
  SELECT id INTO alheio FROM animais WHERE tenant_id <> t LIMIT 1;
  SELECT id INTO lote_alheio FROM lotes WHERE tenant_id <> t LIMIT 1;
  BEGIN
    j := public.iniciar_protocolo_reprodutivo(t, f, NULL, 'ZZ3 protocolo', 'IATF', hoje, NULL, NULL, NULL, NULL,
      jsonb_build_array(jsonb_build_object('nome_etapa','IA','dia_relativo',0,'data_prevista',hoje,'tipo_acao','ia','obrigatorio',true,'ordem',1,'publico','TODAS')), ARRAY[m]);
    pr := (j->>'protocolo_id')::uuid; msg := 'iniciou';
  EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('iniciar protocolo', msg, 'iniciou');
  INSERT INTO zz(n, obt, esp) SELECT 'matriz e lote no protocolo', count(*)::text, '1' FROM protocolo_animais WHERE protocolo_id = pr AND animal_id = m AND lote_id = l;
  IF pr IS NOT NULL THEN
    BEGIN INSERT INTO protocolo_animais (protocolo_id, animal_id, status) VALUES (pr, alheio, 'ativo'); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
    INSERT INTO zz(n, obt, esp) VALUES ('animal de outra empresa', msg, 'Animal não pertence ao mesmo tenant do registro.');
    BEGIN UPDATE protocolo_animais SET lote_id = lote_alheio WHERE protocolo_id = pr; msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
    INSERT INTO zz(n, obt, esp) VALUES ('lote de outra empresa', msg, 'Lote não pertence ao mesmo tenant do registro.');
  END IF;
  BEGIN INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, status) VALUES (t, f, alheio, 'Monta', hoje, 'completed'); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('evento com animal de outra empresa segue recusado', (msg <> 'ACEITOU')::text, 'true');
  FOR r IN SELECT * FROM zz ORDER BY o LOOP
    IF r.obt IS DISTINCT FROM r.esp THEN falhas := falhas + 1; END IF;
    rel := rel || CASE WHEN r.obt IS NOT DISTINCT FROM r.esp THEN 'OK    ' ELSE 'FALHA ' END || r.n || ': ' || coalesce(r.obt, 'nulo') || E'\n';
  END LOOP;
  RAISE EXCEPTION E'CENARIO (rollback) falhas=%\n%', falhas, rel;
END
$caso$;

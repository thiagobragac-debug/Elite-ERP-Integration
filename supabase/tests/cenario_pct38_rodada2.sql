-- Cenário PCT-38 rodada 2 · GMD real (INT-28), aviso de divergência da nota (INT-22), idempotência de nota de saída e frete (INT-20).
-- Rodar DEPOIS do _pct04_preambulo.sql; termina em exceção (rollback). Dados ZZ38 nascem e morrem aqui.
-- Ensaio: bash scripts/ensaio-pct38.sh "supabase/migrations/20270401150000_*.sql" supabase/tests/cenario_pct38_rodada2.sql
RESET ROLE;

DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_cli uuid := '11111111-0000-4000-8000-0000000004f1';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_l uuid; v_a uuid; v_rom uuid; v_j jsonb; v_j2 jsonb; v_id uuid; v_id2 uuid; v_n int; v_x numeric; r record;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);

  -- ── INT-28: GMD real do lote ───────────────────────────────────────────────────────────
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status, finalidade, gmd_alvo) VALUES (v_t, v_f, 'ZZ38 Lote GMD', 'ATIVO', 'Engorda', 0.5) RETURNING id INTO v_l;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, data_entrada) VALUES (v_t, v_f, 'ZZ38-G1', v_l, 'ATIVO', 400, v_hoje - 60) RETURNING id INTO v_a;
  SELECT gmd_fonte, gmd_usado INTO r FROM financeiro_projecao_vendas(v_f) WHERE lote_id = v_l;
  PERFORM zz04_log('INT-28 sem pesagem cai no GMD-alvo', r.gmd_fonte = 'alvo' AND r.gmd_usado = 0.5, coalesce(r.gmd_fonte, 'null') || ' ' || coalesce(r.gmd_usado::text, 'null'));
  -- 40 dias, +60 kg => 1,5 kg/dia
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (v_t, v_f, v_a, 340, v_hoje - 40), (v_t, v_f, v_a, 400, v_hoje);
  SELECT gmd_fonte, gmd_usado, gmd_do_lote INTO r FROM financeiro_projecao_vendas(v_f) WHERE lote_id = v_l;
  PERFORM zz04_log('INT-28 com pesagens usa o GMD real (1,5)', r.gmd_fonte = 'real' AND r.gmd_usado = 1.5 AND r.gmd_do_lote, coalesce(r.gmd_fonte, 'null') || ' ' || coalesce(r.gmd_usado::text, 'null'));
  UPDATE lotes SET gmd_alvo = NULL WHERE id = v_l;
  DELETE FROM pesagens WHERE animal_id = v_a;
  UPDATE animais SET peso_atual = 400 WHERE id = v_a;
  SELECT gmd_fonte, gmd_usado INTO r FROM financeiro_projecao_vendas(v_f) WHERE lote_id = v_l;
  PERFORM zz04_log('INT-28 sem pesagem e sem alvo cai no padrão 0,8', r.gmd_fonte = 'padrao' AND r.gmd_usado = 0.8, coalesce(r.gmd_fonte, 'null'));

  -- ── INT-22: nota de saída só avisa ─────────────────────────────────────────────────────
  INSERT INTO romaneios (tenant_id, fazenda_id, codigo, comprador, destino, animais_qtd, valor_estimado, valor_bruto, valor_bonificacoes, valor_liquido, status, tipo_destino, gta_numero)
    VALUES (v_t, v_f, 'ZZ38-R2', 'ZZ38', 'ZZ38', 2, 1000, 1000, 50, 900, 'Concluído', 'ABATE', 'ZZ38GTA') RETURNING id INTO v_rom;
  v_j := registrar_nota_saida_idem('zz38-nota-1',
    jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'cliente_id', v_cli, 'romaneio_id', v_rom, 'valor_total', 1000, 'natureza_operacao', 'Venda', 'data_emissao', v_hoje, 'numero_nota', 'ZZ38-N1'),
    '[]'::jsonb, '[]'::jsonb);
  PERFORM zz04_log('INT-22 nota 1000 contra bruto+bonif 1050: avisa, não bloqueia',
    v_j ? 'id' AND (v_j->'aviso_divergencia'->>'diferenca')::numeric = -50 AND v_j->'aviso_divergencia'->>'base_origem' = 'acerto',
    v_j::text);
  SELECT divergencia_acerto INTO v_x FROM notas_saida WHERE id = (v_j->>'id')::uuid;
  PERFORM zz04_log('INT-22 divergência registrada na nota', v_x = -50, coalesce(v_x::text, 'null'));

  -- nota igual à base: sem aviso
  UPDATE romaneios SET valor_bruto = 950 WHERE id = v_rom;
  v_j2 := registrar_nota_saida_idem('zz38-nota-2',
    jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'cliente_id', v_cli, 'romaneio_id', v_rom, 'valor_total', 1000, 'natureza_operacao', 'Venda', 'data_emissao', v_hoje, 'numero_nota', 'ZZ38-N2'),
    '[]'::jsonb, '[]'::jsonb);
  PERFORM zz04_log('INT-22 nota = bruto+bonif (950+50): sem aviso', NOT (v_j2 ? 'aviso_divergencia'), v_j2::text);

  -- ── INT-20: nota reenviada com a mesma chave não duplica ────────────────────────────────
  v_j2 := registrar_nota_saida_idem('zz38-nota-1',
    jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'cliente_id', v_cli, 'romaneio_id', v_rom, 'valor_total', 1000, 'natureza_operacao', 'Venda', 'data_emissao', v_hoje, 'numero_nota', 'ZZ38-N1'),
    '[]'::jsonb, '[]'::jsonb);
  SELECT count(*) INTO v_n FROM notas_saida WHERE tenant_id = v_t AND numero_nota IN ('ZZ38-N1');
  PERFORM zz04_log('INT-20 nota reenviada devolve a mesma e não cria outra', v_n = 1 AND (v_j2->>'duplicado')::boolean AND v_j2->>'id' = v_j->>'id', v_n || ' ' || v_j2::text);

  -- ── INT-20: frete ──────────────────────────────────────────────────────────────────────
  v_id := frota_frete_salvar_idem('zz38-frete-1', jsonb_build_object('tipo', 'INTERNO', 'data', v_hoje, 'origem', 'ZZ38 A', 'destino', 'ZZ38 B', 'observacao', 'ZZ38 frete', 'valor_terceiro', 100, 'transportadora_id', v_cli, 'vencimento_pagar', v_hoje + 10));
  v_id2 := frota_frete_salvar_idem('zz38-frete-1', jsonb_build_object('tipo', 'INTERNO', 'data', v_hoje, 'origem', 'ZZ38 A', 'destino', 'ZZ38 B', 'observacao', 'ZZ38 frete', 'valor_terceiro', 100, 'transportadora_id', v_cli, 'vencimento_pagar', v_hoje + 10));
  SELECT count(*) INTO v_n FROM frota_fretes WHERE tenant_id = v_t AND observacao = 'ZZ38 frete';
  PERFORM zz04_log('INT-20 frete reenviado não duplica', v_id IS NOT NULL AND v_id = v_id2 AND v_n = 1, v_n || ' ' || coalesce(v_id::text, 'null'));
END $c$;

SELECT public.zz04_fim();

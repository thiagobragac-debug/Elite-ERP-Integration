-- LOTE 7 / NUT-01: mudar a data do trato refazia a saída do estoque sem centro de custo, lote e animal.
-- O gasto sumia do resultado por centro de custo e do lote. A nova saída copia tudo da original.
-- As saídas que já perderam os dados são recompostas a partir do trato (preenche só o que está vazio).
SET LOCAL lock_timeout = '8s';

do $guarda$
begin
  if md5(pg_get_functiondef('public.alterar_data_trato(uuid,uuid,date)'::regprocedure)) <> '34846b20910f3f025320dd6eb0d6841f' then
    raise exception 'alterar_data_trato mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
end
$guarda$;

CREATE OR REPLACE FUNCTION public.alterar_data_trato(p_tenant_id uuid, p_trato_id uuid, p_nova_data date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    t       public.tratos%ROWTYPE;
    v_dieta RECORD;
    m       RECORD;
    v_parte RECORD;
    v_soma  NUMERIC;
    v_custo NUMERIC;
    v_kg_un NUMERIC;
    v_fase  TEXT;
    v_total NUMERIC := 0;
    v_n     INT := 0;
BEGIN
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_nutricao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para alterar tratos.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO t FROM tratos WHERE id = p_trato_id AND tenant_id = p_tenant_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Trato não encontrado ou já estornado.';
    END IF;
    PERFORM auth_helpers.exige_fazenda(t.fazenda_id);
    IF p_nova_data IS NULL THEN
        RAISE EXCEPTION 'Informe a nova data do trato.';
    END IF;
    IF p_nova_data > (timezone('America/Sao_Paulo', now()))::date THEN
        RAISE EXCEPTION 'A data do trato (%) está no futuro.', to_char(p_nova_data, 'DD/MM/YYYY');
    END IF;
    IF p_nova_data = t.data THEN
        RETURN jsonb_build_object('alterado', FALSE, 'valor_total', t.valor_total);
    END IF;
    SELECT d.nome, d.data_vigencia, d.vigencia_bloqueante INTO v_dieta FROM dietas d WHERE d.id = t.dieta_id;
    IF COALESCE(v_dieta.vigencia_bloqueante, FALSE) AND p_nova_data < v_dieta.data_vigencia THEN
        RAISE EXCEPTION 'A dieta "%" só pode ser usada a partir de % (vigência bloqueante).',
            v_dieta.nome, to_char(v_dieta.data_vigencia, 'DD/MM/YYYY');
    END IF;

    PERFORM set_config('tauze.estorno_pelo_documento', '1', true);
    PERFORM set_config('tauze.manter_custo', '1', true);
    FOR m IN
        SELECT x.* FROM movimentacoes_estoque x
         WHERE x.tenant_id = p_tenant_id AND x.tipo = 'SAIDA' AND x.observacao = 'trato_id:' || t.id::text
           AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque e
                            WHERE e.tenant_id = p_tenant_id AND e.observacao = 'estorno_de:' || x.id::text)
         ORDER BY x.created_at
    LOOP
        -- custo na nova data ANTES de lançar, para o estorno não entrar na média
        v_custo := public.fn_trato_custo_em(p_tenant_id, m.produto_id, m.deposito_id, p_nova_data);

        v_soma := 0;
        FOR v_parte IN SELECT * FROM public.fn_consumo_por_lote(p_tenant_id, m.id) LOOP
            INSERT INTO movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario,
                data_movimentacao, origem_destino, responsavel, lote, data_validade, observacao
            ) VALUES (
                m.tenant_id, m.fazenda_id, m.produto_id, m.deposito_id, 'ENTRADA', v_parte.quantidade, m.custo_unitario,
                m.data_movimentacao, 'Estorno de movimentação ' || left(m.id::text, 8), 'Sistema Automático',
                v_parte.lote, v_parte.validade, 'estorno_de:' || m.id::text
            );
            v_soma := v_soma + v_parte.quantidade;
        END LOOP;
        IF v_soma < m.quantidade THEN
            INSERT INTO movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario,
                data_movimentacao, origem_destino, responsavel, observacao
            ) VALUES (
                m.tenant_id, m.fazenda_id, m.produto_id, m.deposito_id, 'ENTRADA', m.quantidade - v_soma, m.custo_unitario,
                m.data_movimentacao, 'Estorno de movimentação ' || left(m.id::text, 8), 'Sistema Automático',
                'estorno_de:' || m.id::text
            );
        END IF;

        INSERT INTO movimentacoes_estoque (
            tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario,
            data_movimentacao, origem_destino, responsavel, observacao,
            centro_custo, detalhe_centro_custo, lote_pecuario_id, animal_id, lote, data_validade
        ) VALUES (
            m.tenant_id, m.fazenda_id, m.produto_id, m.deposito_id, 'SAIDA', m.quantidade, v_custo,
            p_nova_data, m.origem_destino, m.responsavel, m.observacao,
            -- saída antiga que já tinha perdido o dado: recompõe pelo trato
            COALESCE(m.centro_custo, 'bovinocultura'), m.detalhe_centro_custo,
            COALESCE(m.lote_pecuario_id, t.lote_id), COALESCE(m.animal_id, t.animal_id), m.lote, m.data_validade
        );

        -- kg por unidade do estoque como foi no lançamento (não depende do cadastro de hoje)
        SELECT sum(c.quantidade_consumida) / NULLIF(m.quantidade, 0) INTO v_kg_un
          FROM custos_animal c WHERE c.tenant_id = p_tenant_id AND c.trato_id = t.id AND c.produto_id = m.produto_id;
        UPDATE custos_animal c
           SET valor_unitario_aplicado = v_custo / v_kg_un,
               valor_total_aplicado    = c.quantidade_consumida * v_custo / v_kg_un
         WHERE c.tenant_id = p_tenant_id AND c.trato_id = t.id AND c.produto_id = m.produto_id AND v_kg_un > 0;
        v_n := v_n + 1;
    END LOOP;
    PERFORM set_config('tauze.estorno_pelo_documento', '', true);
    PERFORM set_config('tauze.manter_custo', '', true);

    -- mesma regra do lançamento: lote do trato ou, no trato individual, o lote do animal
    v_fase := public.fn_fase_custo_em(p_tenant_id,
                  COALESCE(t.lote_id, (SELECT a.lote_id FROM animais a WHERE a.id = t.animal_id AND a.tenant_id = p_tenant_id)),
                  p_nova_data);
    UPDATE custos_animal SET data_consumo = p_nova_data, fase = v_fase
     WHERE tenant_id = p_tenant_id AND trato_id = t.id;
    SELECT COALESCE(sum(valor_total_aplicado), 0) INTO v_total
      FROM custos_animal WHERE tenant_id = p_tenant_id AND trato_id = t.id;
    UPDATE nutricao_animais n
       SET data_consumo = p_nova_data, fase = v_fase,
           valor_total_consumido = COALESCE(s.valor, 0),
           valor_unitario_kg = COALESCE(s.valor / NULLIF(n.quantidade_kg, 0), 0)
      FROM (SELECT c.animal_id, sum(c.valor_total_aplicado) AS valor FROM custos_animal c
             WHERE c.tenant_id = p_tenant_id AND c.trato_id = t.id GROUP BY c.animal_id) s
     WHERE n.tenant_id = p_tenant_id AND n.trato_id = t.id AND n.animal_id = s.animal_id;
    PERFORM public.fn_trato_reratear(p_tenant_id, t.id, p_nova_data, v_fase); /*pct33-rerateio*/
    UPDATE tratos SET data = p_nova_data, valor_total = v_total WHERE id = t.id;

    RETURN jsonb_build_object('alterado', TRUE, 'valor_anterior', t.valor_total, 'valor_total', v_total, 'saidas_movidas', v_n);
END;
$function$;

-- Recomposição. A tabela é imutável por gatilho; ele é desligado só dentro desta transação (nenhuma quantidade,
-- valor ou data muda, então o razão do estoque não é refeito e o período contábil não é tocado).
ALTER TABLE public.movimentacoes_estoque DISABLE TRIGGER trg_block_movimentacoes_update;
ALTER TABLE public.movimentacoes_estoque DISABLE TRIGGER check_periodo_aberto_trigger;
ALTER TABLE public.movimentacoes_estoque DISABLE TRIGGER trigger_kardex_rebuild_after;

UPDATE public.movimentacoes_estoque m
   SET centro_custo     = 'bovinocultura',
       lote_pecuario_id = COALESCE(m.lote_pecuario_id, t.lote_id),
       animal_id        = COALESCE(m.animal_id, t.animal_id)
  FROM public.tratos t
 WHERE m.tipo = 'SAIDA' AND m.centro_custo IS NULL
   AND m.observacao = 'trato_id:' || t.id::text AND m.tenant_id = t.tenant_id;

ALTER TABLE public.movimentacoes_estoque ENABLE TRIGGER trg_block_movimentacoes_update;
ALTER TABLE public.movimentacoes_estoque ENABLE TRIGGER check_periodo_aberto_trigger;
ALTER TABLE public.movimentacoes_estoque ENABLE TRIGGER trigger_kardex_rebuild_after;

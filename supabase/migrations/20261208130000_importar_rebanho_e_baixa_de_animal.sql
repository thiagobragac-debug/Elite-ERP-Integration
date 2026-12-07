-- =============================================================================
-- Importador de rebanho e baixa de animal (morte/descarte/abate interno/roubo)
-- (2026-12-08)
--
-- 1) rpc_importar_animais(p_tenant_id, p_fazenda_id, p_linhas jsonb)
--    Importação em bloco (a tela envia ~200 linhas por chamada), transacional por
--    bloco: ou entram todas as linhas do bloco, ou nenhuma.
--      - confere tenant e permissão 'bovinocultura'/write (SECURITY INVOKER: a RLS de
--        animais/pesagens continua valendo);
--      - passo 1 valida TODAS as linhas sem gravar nada (brinco obrigatório e único no
--        bloco e no tenant, sexo M/F, raça, datas, peso 5-1500, lote/pasto do tenant e
--        da fazenda) e devolve {ok:false, erros:[{linha,brinco,erro}]};
--      - pré-checa o limite de animais do plano (fn_animais_vagas) e devolve
--        {ok:false, codigo:'LIMITE_PLANO', ...} para a tela mostrar o upgrade;
--      - passo 2 grava linha a linha (o trigger do plano conta por linha), status
--        ATIVO, origem 'IMPORTACAO' (ou a informada), pesagem inicial quando há peso.
--        Qualquer falha inesperada (ex.: pasto em reforma) desfaz o bloco inteiro e
--        a mensagem traz o número da linha.
--      - quando há peso e data da pesagem, animais.created_at = data da pesagem
--        (a entrada nunca fica depois da primeira pesagem; o GMD tem base coerente).
--    Coluna nova: animais.observacao (o modelo de importação tem "observacao").
--
-- 2) rpc_baixar_animal(p_tenant_id, p_animal_ids, p_tipo, p_data, p_motivo, p_causa)
--    Baixa por MORTE / DESCARTE / ABATE_INTERNO / ROUBO_EXTRAVIO. Só ATIVO e
--    QUARENTENA podem ser baixados (vendido, abatido, em embarque, já baixado: erro).
--    Grava status (MORTO, DESCARTADO, ABATIDO, EXTRAVIADO), tira o animal de lote e
--    pasto, registra baixa_data/baixa_tipo/baixa_motivo/baixa_causa, uma linha em
--    historico_movimentacao_animal e um registro resumo em audit_logs (o trigger de
--    auditoria da tabela animais também registra o UPDATE de cada animal).
--    O CHECK animais_status_check ganha DESCARTADO e EXTRAVIADO.
--
-- Atenção: get_animal_stats (KPI "Saídas do Rebanho") só conta MORTO/VENDIDO/ABATIDO;
-- DESCARTADO/EXTRAVIADO não entram em "rebanho vivo" (total_live) e ainda não aparecem
-- nesse KPI — ajuste fora desta migração.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- (depende de fn_animais_vagas, criada em 20261208120000)
-- =============================================================================

-- ─── Colunas novas ─────────────────────────────────────────────────────────────
ALTER TABLE public.animais
    ADD COLUMN IF NOT EXISTS observacao   text,
    ADD COLUMN IF NOT EXISTS baixa_data   date,
    ADD COLUMN IF NOT EXISTS baixa_tipo   text,
    ADD COLUMN IF NOT EXISTS baixa_motivo text,
    ADD COLUMN IF NOT EXISTS baixa_causa  text;

COMMENT ON COLUMN public.animais.baixa_tipo IS 'MORTE | DESCARTE | ABATE_INTERNO | ROUBO_EXTRAVIO (rpc_baixar_animal).';

-- ─── CHECK de status com os novos valores de baixa ─────────────────────────────
ALTER TABLE public.animais DROP CONSTRAINT IF EXISTS animais_status_check;
ALTER TABLE public.animais
    ADD CONSTRAINT animais_status_check
    CHECK (status = ANY (ARRAY[
        'ATIVO', 'QUARENTENA', 'ABATIDO', 'VENDIDO', 'MORTO', 'EM_EMBARQUE', 'EM_TRANSITO',
        'TRANSFERIDO', 'EXCLUIDO', 'DESCARTADO', 'EXTRAVIADO'
    ]::text[]));

-- ─── Importação de rebanho ─────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.rpc_importar_animais(
    p_tenant_id  uuid,
    p_fazenda_id uuid,
    p_linhas     jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_hoje    date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_n       int;
    v_erros   jsonb;
    v_vagas   jsonb;
    v_imp     int := 0;
    v_id      uuid;
    v_faz     uuid;
    v_created timestamptz;
    r         record;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para importar animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;
    IF p_fazenda_id IS NULL THEN
        RAISE EXCEPTION 'Selecione uma fazenda para importar os animais.' USING ERRCODE = 'P0001';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.fazendas f WHERE f.id = p_fazenda_id AND f.tenant_id = p_tenant_id) THEN
        RAISE EXCEPTION 'Fazenda inválida para este usuário.' USING ERRCODE = 'P0001';
    END IF;
    IF p_linhas IS NULL OR jsonb_typeof(p_linhas) <> 'array' OR jsonb_array_length(p_linhas) = 0 THEN
        RAISE EXCEPTION 'Nenhuma linha para importar.' USING ERRCODE = 'P0001';
    END IF;
    v_n := jsonb_array_length(p_linhas);
    IF v_n > 500 THEN
        RAISE EXCEPTION 'Envie no máximo 500 linhas por chamada (recebidas: %).', v_n USING ERRCODE = 'P0001';
    END IF;

    -- ── Passo 1: valida tudo sem gravar ────────────────────────────────────────
    WITH l AS (
        SELECT x.*, count(*) OVER (PARTITION BY btrim(x.brinco)) AS repetido
          FROM jsonb_to_recordset(p_linhas) AS x(
                linha int, brinco text, brinco_eletronico text, sexo text, raca text,
                data_nascimento date, peso_atual numeric, data_pesagem date, categoria text,
                lote_id uuid, pasto_id uuid, mae_brinco text, pai_brinco text, origem text,
                valor_compra numeric, observacao text)
    ), e AS (
        SELECT l.linha, l.brinco, 'Brinco obrigatório.' AS erro
          FROM l WHERE nullif(btrim(l.brinco), '') IS NULL
        UNION ALL
        SELECT l.linha, l.brinco, 'Brinco muito longo (máximo 40 caracteres).'
          FROM l WHERE length(btrim(l.brinco)) > 40
        UNION ALL
        SELECT l.linha, l.brinco, 'Brinco repetido neste lote de linhas.'
          FROM l WHERE nullif(btrim(l.brinco), '') IS NOT NULL AND l.repetido > 1
        UNION ALL
        SELECT l.linha, l.brinco, 'Já existe um animal com este brinco no rebanho.'
          FROM l WHERE nullif(btrim(l.brinco), '') IS NOT NULL
           AND EXISTS (SELECT 1 FROM public.animais a
                        WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
                          AND a.brinco = btrim(l.brinco))
        UNION ALL
        SELECT l.linha, l.brinco, 'Sexo inválido (use M ou F).'
          FROM l WHERE l.sexo IS NULL OR upper(btrim(l.sexo)) NOT IN ('M', 'F')
        UNION ALL
        SELECT l.linha, l.brinco, 'Raça obrigatória.'
          FROM l WHERE nullif(btrim(l.raca), '') IS NULL
        UNION ALL
        SELECT l.linha, l.brinco, 'Data de nascimento no futuro.'
          FROM l WHERE l.data_nascimento > v_hoje
        UNION ALL
        SELECT l.linha, l.brinco, 'Peso fora da faixa aceita (5 a 1500 kg).'
          FROM l WHERE l.peso_atual IS NOT NULL AND (l.peso_atual < 5 OR l.peso_atual > 1500)
        UNION ALL
        SELECT l.linha, l.brinco, 'Data da pesagem no futuro.'
          FROM l WHERE l.data_pesagem > v_hoje
        UNION ALL
        SELECT l.linha, l.brinco, 'Data da pesagem anterior ao nascimento.'
          FROM l WHERE l.data_pesagem IS NOT NULL AND l.data_nascimento IS NOT NULL
           AND l.data_pesagem < l.data_nascimento
        UNION ALL
        SELECT l.linha, l.brinco, 'Valor de compra negativo.'
          FROM l WHERE l.valor_compra < 0
        UNION ALL
        SELECT l.linha, l.brinco, 'Lote não encontrado, encerrado ou de outra fazenda.'
          FROM l WHERE l.lote_id IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM public.lotes lt
                            WHERE lt.id = l.lote_id AND lt.tenant_id = p_tenant_id AND lt.deleted_at IS NULL
                              AND upper(coalesce(lt.status, 'ATIVO')) IN ('ATIVO', 'PENDENTE')
                              AND (lt.fazenda_id IS NULL OR lt.fazenda_id = p_fazenda_id))
        UNION ALL
        SELECT l.linha, l.brinco, 'Pasto não encontrado ou de outra fazenda.'
          FROM l WHERE l.pasto_id IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM public.pastos ps
                            WHERE ps.id = l.pasto_id AND ps.tenant_id = p_tenant_id AND ps.deleted_at IS NULL
                              AND (ps.fazenda_id IS NULL OR ps.fazenda_id = p_fazenda_id))
    )
    SELECT coalesce(jsonb_agg(jsonb_build_object('linha', e.linha, 'brinco', e.brinco, 'erro', e.erro)
                              ORDER BY e.linha), '[]'::jsonb)
      INTO v_erros
      FROM e;

    IF jsonb_array_length(v_erros) > 0 THEN
        RETURN jsonb_build_object('ok', false, 'importados', 0, 'erros', v_erros);
    END IF;

    -- ── Limite do plano ────────────────────────────────────────────────────────
    v_vagas := public.fn_animais_vagas(p_tenant_id);
    IF v_vagas ? 'vagas' AND (v_vagas->>'vagas')::int < v_n THEN
        RETURN jsonb_build_object(
            'ok', false,
            'importados', 0,
            'codigo', 'LIMITE_PLANO',
            'limite', (v_vagas->>'limite')::int,
            'usados', (v_vagas->>'usados')::int,
            'vagas', (v_vagas->>'vagas')::int,
            'erros', '[]'::jsonb
        );
    END IF;

    -- ── Passo 2: grava ─────────────────────────────────────────────────────────
    FOR r IN
        SELECT x.*
          FROM jsonb_to_recordset(p_linhas) AS x(
                linha int, brinco text, brinco_eletronico text, sexo text, raca text,
                data_nascimento date, peso_atual numeric, data_pesagem date, categoria text,
                lote_id uuid, pasto_id uuid, mae_brinco text, pai_brinco text, origem text,
                valor_compra numeric, observacao text)
         ORDER BY x.linha
    LOOP
        BEGIN
            v_created := CASE
                           WHEN r.peso_atual IS NOT NULL AND r.data_pesagem IS NOT NULL
                             THEN (r.data_pesagem::timestamp AT TIME ZONE 'America/Sao_Paulo')
                           ELSE now()
                         END;

            INSERT INTO public.animais
                (tenant_id, fazenda_id, lote_id, pasto_id, brinco, brinco_eletronico, sexo, raca,
                 data_nascimento, peso_inicial, peso_atual, categoria, categoria_manual,
                 mae_brinco, pai_brinco, origem, valor_compra, observacao, status,
                 especie_id, aptidao_id, created_at)
            VALUES
                (p_tenant_id, p_fazenda_id, r.lote_id, r.pasto_id, btrim(r.brinco),
                 nullif(btrim(r.brinco_eletronico), ''), upper(btrim(r.sexo)), btrim(r.raca),
                 r.data_nascimento, r.peso_atual, r.peso_atual,
                 nullif(btrim(r.categoria), ''), nullif(btrim(r.categoria), '') IS NOT NULL,
                 nullif(btrim(r.mae_brinco), ''), nullif(btrim(r.pai_brinco), ''),
                 coalesce(nullif(btrim(r.origem), ''), 'IMPORTACAO'), r.valor_compra,
                 nullif(btrim(r.observacao), ''), 'ATIVO', 'bovino', 'corte', v_created)
            RETURNING id, fazenda_id INTO v_id, v_faz;

            IF r.peso_atual IS NOT NULL THEN
                INSERT INTO public.pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao)
                VALUES (p_tenant_id, v_faz, v_id, r.peso_atual, coalesce(r.data_pesagem, v_hoje),
                        'Pesagem inicial — importação de rebanho');
            END IF;

            v_imp := v_imp + 1;
        EXCEPTION WHEN OTHERS THEN
            RAISE EXCEPTION 'Linha % (brinco %): %', r.linha, r.brinco, SQLERRM USING ERRCODE = 'P0001';
        END;
    END LOOP;

    RETURN jsonb_build_object('ok', true, 'importados', v_imp, 'erros', '[]'::jsonb);
END;
$function$;

REVOKE ALL ON FUNCTION public.rpc_importar_animais(uuid, uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_importar_animais(uuid, uuid, jsonb) TO authenticated, service_role;

-- ─── Baixa de animal ───────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.rpc_baixar_animal(
    p_tenant_id  uuid,
    p_animal_ids uuid[],
    p_tipo       text,
    p_data       date,
    p_motivo     text DEFAULT NULL,
    p_causa      text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_hoje    date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_tipo    text := upper(btrim(coalesce(p_tipo, '')));
    v_status  text;
    v_n       int;
    v_achados int;
    v_fora    int;
    v_antes   int;
    v_motivo  text := nullif(btrim(coalesce(p_motivo, '')), '');
    v_causa   text := nullif(btrim(coalesce(p_causa, '')), '');
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar baixa de animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;

    v_status := CASE v_tipo
                  WHEN 'MORTE'          THEN 'MORTO'
                  WHEN 'DESCARTE'       THEN 'DESCARTADO'
                  WHEN 'ABATE_INTERNO'  THEN 'ABATIDO'
                  WHEN 'ROUBO_EXTRAVIO' THEN 'EXTRAVIADO'
                  ELSE NULL
                END;
    IF v_status IS NULL THEN
        RAISE EXCEPTION 'Tipo de baixa inválido (use MORTE, DESCARTE, ABATE_INTERNO ou ROUBO_EXTRAVIO).'
            USING ERRCODE = 'P0001';
    END IF;
    IF p_animal_ids IS NULL OR coalesce(array_length(p_animal_ids, 1), 0) = 0 THEN
        RAISE EXCEPTION 'Selecione ao menos um animal.' USING ERRCODE = 'P0001';
    END IF;
    IF array_length(p_animal_ids, 1) > 2000 THEN
        RAISE EXCEPTION 'Baixa limitada a 2000 animais por operação.' USING ERRCODE = 'P0001';
    END IF;
    IF p_data IS NULL THEN
        RAISE EXCEPTION 'Informe a data da baixa.' USING ERRCODE = 'P0001';
    END IF;
    IF p_data > v_hoje THEN
        RAISE EXCEPTION 'A data da baixa não pode ser futura.' USING ERRCODE = 'P0001';
    END IF;

    -- Trava os animais e confere tenant/estado
    SELECT count(*) INTO v_achados
      FROM (SELECT a.id FROM public.animais a
             WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
             FOR UPDATE) t;
    v_n := (SELECT count(DISTINCT x) FROM unnest(p_animal_ids) x);
    IF v_achados <> v_n THEN
        RAISE EXCEPTION '% animal(is) não encontrado(s) neste tenant (ou já excluídos).', v_n - v_achados
            USING ERRCODE = 'P0001';
    END IF;

    SELECT count(*) INTO v_fora
      FROM public.animais a
     WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id
       AND upper(coalesce(a.status, '')) NOT IN ('ATIVO', 'QUARENTENA');
    IF v_fora > 0 THEN
        RAISE EXCEPTION '% animal(is) selecionado(s) não podem receber baixa: já baixados, vendidos, abatidos ou em embarque/trânsito.', v_fora
            USING ERRCODE = 'P0001';
    END IF;

    IF EXISTS (SELECT 1 FROM public.animais a
                WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id
                  AND a.data_nascimento IS NOT NULL AND p_data < a.data_nascimento) THEN
        RAISE EXCEPTION 'A data da baixa é anterior ao nascimento de algum animal selecionado.'
            USING ERRCODE = 'P0001';
    END IF;

    -- Histórico de movimentação (de onde o animal saiu), antes de limpar lote/pasto
    INSERT INTO public.historico_movimentacao_animal
        (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id, data_movimentacao,
         motivo, requer_gta, gta_confirmada, user_id, fazenda_origem_id)
    SELECT p_tenant_id, a.fazenda_id, a.id, a.lote_id, NULL,
           (p_data::timestamp AT TIME ZONE 'America/Sao_Paulo'),
           'BAIXA ' || v_tipo || coalesce(' — ' || v_motivo, ''),
           false, false, auth.uid(), a.fazenda_id
      FROM public.animais a
     WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id;

    UPDATE public.animais a
       SET status       = v_status,
           lote_id      = NULL,
           pasto_id     = NULL,
           baixa_data   = p_data,
           baixa_tipo   = v_tipo,
           baixa_motivo = v_motivo,
           baixa_causa  = v_causa
     WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id;
    GET DIAGNOSTICS v_antes = ROW_COUNT;

    -- Resumo da operação na auditoria (o trigger de animais já registra cada UPDATE)
    INSERT INTO public.audit_logs (tenant_id, user_id, action, entity, description, new_data, created_at)
    VALUES (p_tenant_id, auth.uid(), 'BAIXA', 'animais',
            'Baixa (' || v_tipo || ') de ' || v_antes || ' animal(is) em ' || to_char(p_data, 'DD/MM/YYYY'),
            jsonb_build_object('tipo', v_tipo, 'status', v_status, 'data', p_data, 'motivo', v_motivo,
                               'causa', v_causa, 'animais', to_jsonb(p_animal_ids)), now());

    RETURN jsonb_build_object('baixados', v_antes, 'status', v_status);
END;
$function$;

REVOKE ALL ON FUNCTION public.rpc_baixar_animal(uuid, uuid[], text, date, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_baixar_animal(uuid, uuid[], text, date, text, text) TO authenticated, service_role;

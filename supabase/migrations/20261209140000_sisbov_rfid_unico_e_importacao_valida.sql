-- SISBOV fase 1: identificação individual (RFID) única e validada.
--
--  * Índice único por tenant no RFID normalizado (só dígitos) entre animais não excluídos: o mesmo
--    chip não pode identificar dois animais (hoje nada impedia).
--  * A importação de rebanho passa a validar o RFID (15 dígitos, repetido na planilha, já cadastrado)
--    e a apontar a linha, em vez de falhar no meio da gravação.
-- Dados existentes foram conferidos antes: nenhum RFID duplicado ou fora do formato.

CREATE UNIQUE INDEX IF NOT EXISTS ux_animais_tenant_rfid
  ON public.animais (tenant_id, (regexp_replace(brinco_eletronico, '\D', '', 'g')))
  WHERE deleted_at IS NULL
    AND brinco_eletronico IS NOT NULL
    AND length(regexp_replace(brinco_eletronico, '\D', '', 'g')) >= 15;

CREATE OR REPLACE FUNCTION public.rpc_importar_animais(p_tenant_id uuid, p_fazenda_id uuid, p_linhas jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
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
        SELECT l.linha, l.brinco, 'Brinco eletrônico (RFID) deve ter 15 dígitos.'
          FROM l WHERE nullif(btrim(l.brinco_eletronico), '') IS NOT NULL
           AND length(regexp_replace(l.brinco_eletronico, '\D', '', 'g')) <> 15
        UNION ALL
        SELECT l.linha, l.brinco, 'Brinco eletrônico (RFID) repetido neste lote de linhas.'
          FROM l WHERE length(regexp_replace(coalesce(l.brinco_eletronico, ''), '\D', '', 'g')) = 15
           AND (SELECT count(*) FROM l l2
                 WHERE regexp_replace(coalesce(l2.brinco_eletronico, ''), '\D', '', 'g')
                     = regexp_replace(l.brinco_eletronico, '\D', '', 'g')) > 1
        UNION ALL
        SELECT l.linha, l.brinco, 'Já existe um animal com este brinco eletrônico (RFID) no rebanho.'
          FROM l WHERE length(regexp_replace(coalesce(l.brinco_eletronico, ''), '\D', '', 'g')) = 15
           AND EXISTS (SELECT 1 FROM public.animais a
                        WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
                          AND regexp_replace(coalesce(a.brinco_eletronico, ''), '\D', '', 'g')
                            = regexp_replace(l.brinco_eletronico, '\D', '', 'g'))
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

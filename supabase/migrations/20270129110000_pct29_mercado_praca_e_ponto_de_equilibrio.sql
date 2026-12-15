-- =====================================================================
-- PCT-29 (MER-02 e MER-03): preço da praça do cliente e ponto de equilíbrio por lote
--
--  MER-02: fazendas ganha praça e base (diferença em R$/@ frente ao indicador de São Paulo).
--          fn_preco_boi_praca() escolhe o preço: cotação do cliente (5 dias) → ofertas vigentes da praça,
--          a valor à vista → indicador + base → indicador puro, sempre dizendo a origem.
--  MER-03: mercado_ponto_equilibrio() junta, para um lote ou a fazenda, o custo do motor único
--          (get_dashboard_custeio / resultado_lote do PCT-15), as @ atuais, a idade das pesagens, o preço da
--          praça e as sugestões de despesa de venda e frete. Nenhuma função do PCT-15 é alterada.
-- =====================================================================

ALTER TABLE public.fazendas
    ADD COLUMN IF NOT EXISTS praca_uf       char(2),
    ADD COLUMN IF NOT EXISTS praca_nome     text,
    ADD COLUMN IF NOT EXISTS base_boi_gordo numeric(10, 2);
ALTER TABLE public.fazendas DROP CONSTRAINT IF EXISTS fazendas_base_boi_gordo_faixa;
ALTER TABLE public.fazendas ADD CONSTRAINT fazendas_base_boi_gordo_faixa
    CHECK (base_boi_gordo IS NULL OR base_boi_gordo BETWEEN -200 AND 200);
COMMENT ON COLUMN public.fazendas.base_boi_gordo IS
    'R$/@ que a praça da fazenda paga a mais (+) ou a menos (−) que o indicador do boi gordo de São Paulo. Nulo = não informada.';

-- "Cáceres - MT" e "caceres/mt" são a mesma praça
CREATE OR REPLACE FUNCTION public.fn_mercado_norm_praca(p text)
RETURNS text LANGUAGE sql IMMUTABLE SET search_path = public
AS $$
    SELECT NULLIF(btrim(regexp_replace(
        translate(lower(COALESCE(p, '')), 'áàâãäéèêëíìîïóòôõöúùûüç', 'aaaaaeeeeiiiiooooouuuuc'),
        '[^a-z0-9]+', ' ', 'g')), '')
$$;
REVOKE ALL ON FUNCTION public.fn_mercado_norm_praca(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_mercado_norm_praca(text) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.mercado_salvar_praca(
    p_fazenda_id uuid, p_praca_uf text, p_praca_nome text, p_base numeric)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
    v_tenant uuid;
    v_uf     text := upper(NULLIF(btrim(p_praca_uf), ''));
BEGIN
    SELECT f.tenant_id INTO v_tenant FROM fazendas f WHERE f.id = p_fazenda_id;
    IF v_tenant IS NULL OR NOT auth_helpers.pode_acessar_tenant(v_tenant) THEN
        RAISE EXCEPTION 'Fazenda não encontrada.' USING ERRCODE = '42501';
    END IF;
    PERFORM auth_helpers.exige_fazenda(p_fazenda_id);
    IF NOT fn_pode_modulo('mercado', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode alterar a praça da fazenda.' USING ERRCODE = '42501';
    END IF;
    IF v_uf IS NOT NULL AND v_uf !~ '^[A-Z]{2}$' THEN
        RAISE EXCEPTION 'Estado inválido: use a sigla com duas letras.' USING ERRCODE = 'P0001';
    END IF;
    IF p_base IS NOT NULL AND p_base NOT BETWEEN -200 AND 200 THEN
        RAISE EXCEPTION 'A base deve ficar entre −R$ 200 e +R$ 200 por arroba.' USING ERRCODE = 'P0001';
    END IF;
    UPDATE fazendas
       SET praca_uf = v_uf, praca_nome = NULLIF(btrim(left(p_praca_nome, 120)), ''), base_boi_gordo = round(p_base, 2)
     WHERE id = p_fazenda_id;
END $$;
REVOKE ALL ON FUNCTION public.mercado_salvar_praca(uuid, text, text, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mercado_salvar_praca(uuid, text, text, numeric) TO authenticated;

CREATE OR REPLACE FUNCTION public.fn_preco_boi_praca(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
AS $$
DECLARE
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_taxa   numeric := 1.0;    -- % ao mês para trazer oferta a prazo a valor à vista
    f        fazendas%ROWTYPE;
    v_ind    numeric; v_ind_data date;
    v_valor  numeric; v_data date; v_origem text; v_n int := 0;
    v_praca  text; v_uf text;
BEGIN
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF NOT (fn_pode_modulo('mercado', 'read') OR fn_pode_modulo('financeiro', 'read')) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Mercado.' USING ERRCODE = '42501';
    END IF;
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    -- Visão de todas as fazendas: só há uma praça quando a empresa tem uma fazenda só
    IF p_fazenda_id IS NULL AND (SELECT count(*) FROM fazendas x WHERE x.tenant_id = p_tenant_id) = 1 THEN
        SELECT x.id INTO p_fazenda_id FROM fazendas x WHERE x.tenant_id = p_tenant_id;
    END IF;
    IF p_fazenda_id IS NOT NULL THEN
        SELECT * INTO f FROM fazendas x WHERE x.id = p_fazenda_id AND x.tenant_id = p_tenant_id;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Fazenda não encontrada.' USING ERRCODE = '42501';
        END IF;
    END IF;
    v_praca := COALESCE(NULLIF(btrim(f.praca_nome), ''), NULLIF(btrim(f.municipio), ''));
    v_uf    := COALESCE(NULLIF(btrim(f.praca_uf), ''), NULLIF(btrim(f.uf), ''));

    IF fn_mercado_coleta_ativa() THEN
        SELECT q.value, q.date INTO v_ind, v_ind_data
          FROM market_quotes q WHERE q.indicator = 'boi_gordo_cepea' ORDER BY q.date DESC LIMIT 1;
    END IF;

    -- (a) preço que o próprio cliente lançou nos últimos 5 dias; o da fazenda vem antes do geral
    SELECT c.value, c.date, 'COTACAO_CLIENTE' INTO v_valor, v_data, v_origem
      FROM mercado_cotacoes_cliente c
     WHERE c.tenant_id = p_tenant_id AND c.indicator = 'boi_gordo_cepea'
       AND c.date BETWEEN v_hoje - 5 AND v_hoje
       AND (c.fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
     ORDER BY (c.fazenda_id IS NULL), c.date DESC LIMIT 1;

    -- (b) média das ofertas vigentes de boi gordo da praça, a valor à vista. Sem validade, vale 15 dias.
    IF v_valor IS NULL AND v_praca IS NOT NULL THEN
        SELECT round(avg(o.preco / power(1 + v_taxa / 100, o.prazo_dias / 30.0)), 2), max(o.data_oferta), count(*)
          INTO v_valor, v_data, v_n
          FROM market_ofertas o
         WHERE o.tenant_id = p_tenant_id AND o.categoria = 'BOI_GORDO' AND o.unidade = 'R$/@'
           AND o.data_oferta <= v_hoje
           AND COALESCE(o.validade, o.data_oferta + 15) >= v_hoje
           AND fn_mercado_norm_praca(o.praca) IN (fn_mercado_norm_praca(v_praca),
                                                  fn_mercado_norm_praca(v_praca || ' ' || COALESCE(v_uf, '')));
        v_origem := CASE WHEN v_valor IS NOT NULL THEN 'OFERTAS' END;
    END IF;

    -- (c) e (d) indicador de São Paulo, com ou sem a base da praça
    IF v_valor IS NULL AND v_ind IS NOT NULL THEN
        v_valor := v_ind + COALESCE(f.base_boi_gordo, 0);
        v_data := v_ind_data;
        v_origem := CASE WHEN f.base_boi_gordo IS NULL THEN 'INDICADOR_SP_SEM_BASE' ELSE 'INDICADOR_COM_BASE' END;
    END IF;

    RETURN jsonb_build_object(
        'valor', v_valor, 'data', v_data, 'origem', v_origem,
        'indicador_valor', v_ind, 'indicador_data', v_ind_data,
        'base', f.base_boi_gordo, 'praca_nome', v_praca, 'praca_uf', v_uf,
        'fazenda_id', f.id, 'fazenda_nome', f.nome, 'ofertas', v_n, 'taxa_mensal_pct', v_taxa);
END $$;
REVOKE ALL ON FUNCTION public.fn_preco_boi_praca(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_preco_boi_praca(uuid, uuid) TO authenticated;

-- Sugestão de base: quanto a fazenda recebeu a mais/menos que o indicador nas vendas de machos em 12 meses
CREATE OR REPLACE FUNCTION public.mercado_base_sugerida(p_fazenda_id uuid)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
AS $$
DECLARE
    v_tenant uuid; v_rend numeric; v_out jsonb;
BEGIN
    SELECT f.tenant_id INTO v_tenant FROM fazendas f WHERE f.id = p_fazenda_id;
    IF v_tenant IS NULL OR NOT auth_helpers.pode_acessar_tenant(v_tenant) THEN
        RAISE EXCEPTION 'Fazenda não encontrada.' USING ERRCODE = '42501';
    END IF;
    PERFORM auth_helpers.exige_fazenda(p_fazenda_id);
    IF NOT fn_mercado_coleta_ativa() OR NOT (fn_pode_modulo('vendas', 'read') OR fn_pode_modulo('financeiro', 'read')) THEN
        RETURN jsonb_build_object('base', NULL, 'vendas', 0);
    END IF;
    v_rend := fn_pecuaria_parametro(v_tenant, 'rendimentoCarcaca', 40, 65, 52);

    SELECT jsonb_build_object('base', round(avg(v.preco - q.value), 2), 'vendas', count(*),
                              'de', min(v.data), 'ate', max(v.data))
      INTO v_out
      FROM (SELECT r.data,
                   -- @ viva (30 kg) convertida para @ de carcaça (15 kg), a unidade do indicador
                   CASE r.acerto_base WHEN 'CARCACA' THEN r.preco_acerto
                                      ELSE r.preco_acerto * 0.5 / (v_rend / 100) END AS preco
              FROM romaneios r
             WHERE r.tenant_id = v_tenant AND r.fazenda_id = p_fazenda_id
               AND r.status = 'Concluído' AND COALESCE(r.tipo_destino, 'ABATE') IN ('ABATE', 'VENDA')
               AND r.acerto_base IN ('CARCACA', 'PESO_VIVO') AND r.preco_acerto > 0
               AND r.data >= current_date - 365
               AND NOT EXISTS (SELECT 1 FROM romaneios_animais ra JOIN animais a ON a.id = ra.animal_id
                                WHERE ra.romaneio_id = r.id AND upper(COALESCE(a.sexo, '')) LIKE 'F%')) v
     CROSS JOIN LATERAL (SELECT m.value FROM market_quotes m
                          WHERE m.indicator = 'boi_gordo_cepea' AND m.date BETWEEN v.data - 6 AND v.data
                          ORDER BY m.date DESC LIMIT 1) q;
    RETURN v_out;
END $$;
REVOKE ALL ON FUNCTION public.mercado_base_sugerida(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mercado_base_sugerida(uuid) TO authenticated;

-- Lotes com animal vivo, do mais pesado para o mais leve (o primeiro é o padrão do painel)
CREATE OR REPLACE FUNCTION public.mercado_lotes_equilibrio(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL)
RETURNS TABLE (lote_id uuid, nome text, finalidade text, cabecas integer, peso_medio numeric)
LANGUAGE sql STABLE SET search_path = public     -- invoker: vale a RLS de lotes e animais
AS $$
    SELECT l.id, l.nome, l.finalidade, count(*)::int,
           round(avg(COALESCE(NULLIF(a.peso_atual, 0), NULLIF(a.peso_inicial, 0))), 1)
      FROM lotes l
      JOIN animais a ON a.lote_id = l.id AND a.tenant_id = l.tenant_id AND a.deleted_at IS NULL
                    AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
     WHERE l.tenant_id = p_tenant_id AND l.deleted_at IS NULL
       AND (p_fazenda_id IS NULL OR l.fazenda_id = p_fazenda_id)
     GROUP BY l.id, l.nome, l.finalidade
     ORDER BY 5 DESC NULLS LAST, l.nome
$$;
REVOKE ALL ON FUNCTION public.mercado_lotes_equilibrio(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mercado_lotes_equilibrio(uuid, uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.mercado_ponto_equilibrio(
    p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL, p_lote_id uuid DEFAULT NULL,
    p_rendimento_pct numeric DEFAULT 52, p_custo_fixo_dia numeric DEFAULT 0)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
AS $$
DECLARE
    v_rend   numeric := CASE WHEN p_rendimento_pct BETWEEN 40 AND 65 THEN p_rendimento_pct ELSE 52 END;
    v_preco  jsonb; v_cust jsonb; v_res jsonb; v_pesos jsonb;
    v_oper   numeric := 0;
    v_desp   numeric; v_frete numeric; v_fazenda_lote uuid;
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_gmd    numeric;
BEGIN
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF NOT fn_pode_modulo('financeiro', 'read') THEN
        RETURN jsonb_build_object('sem_permissao', true);
    END IF;

    IF p_lote_id IS NOT NULL THEN
        SELECT l.fazenda_id INTO v_fazenda_lote FROM lotes l
         WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id AND l.deleted_at IS NULL;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Lote não encontrado.' USING ERRCODE = 'P0001';
        END IF;
        p_fazenda_id := COALESCE(v_fazenda_lote, p_fazenda_id);      -- a praça é a da fazenda do lote
    END IF;
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_preco := fn_preco_boi_praca(p_tenant_id, p_fazenda_id);
    v_cust  := get_dashboard_custeio(p_tenant_id, p_fazenda_id, v_rend, (v_preco->>'valor')::numeric,
                                     GREATEST(COALESCE(p_custo_fixo_dia, 0), 0), p_lote_id);

    IF p_lote_id IS NOT NULL THEN
        v_res := resultado_lote(p_lote_id);
        -- diária do confinamento é custo do lote (fora dos animais): entra a parte de quem ainda está nele
        v_oper := COALESCE((v_res->>'custo_operacional_confinamento')::numeric, 0)
                  * COALESCE((v_res->>'cabecas_atuais')::numeric, 0)
                  / NULLIF(COALESCE((v_res->>'cabecas_atuais')::numeric, 0) + COALESCE((v_res->>'vendidas')::numeric, 0), 0);
    END IF;

    SELECT jsonb_build_object(
               'peso_medio', round(avg(p.peso), 1),
               'data_peso_mais_antiga', min(p.ultima),
               'data_peso_mais_recente', max(p.ultima),
               'animais_sem_pesagem', count(*) FILTER (WHERE p.ultima IS NULL))
      INTO v_pesos
      FROM (SELECT COALESCE(NULLIF(a.peso_atual, 0), NULLIF(a.peso_inicial, 0)) AS peso,
                   (SELECT max(w.data_pesagem) FROM pesagens w WHERE w.animal_id = a.id AND w.deleted_at IS NULL) AS ultima
              FROM animais a
             WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
               AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
               AND (p_lote_id IS NULL OR a.lote_id = p_lote_id)
               AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)) p;

    -- ganho de peso dos últimos 30 dias: mesma conta de calculate_herd_gmd, com recorte por lote
    SELECT round(sum(x.ganho) / NULLIF(sum(x.dias), 0)::numeric, 3) INTO v_gmd
      FROM (SELECT w.data_pesagem, w.peso - lag(w.peso) OVER o AS ganho, w.data_pesagem - lag(w.data_pesagem) OVER o AS dias
              FROM pesagens w
              JOIN animais a ON a.id = w.animal_id AND a.tenant_id = w.tenant_id AND a.deleted_at IS NULL
                            AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
             WHERE w.tenant_id = p_tenant_id AND w.deleted_at IS NULL
               AND (p_lote_id IS NULL OR a.lote_id = p_lote_id)
               AND (p_fazenda_id IS NULL OR w.fazenda_id = p_fazenda_id)
            WINDOW o AS (PARTITION BY w.animal_id ORDER BY w.data_pesagem, w.created_at)) x
     WHERE x.dias > 0 AND x.data_pesagem > v_hoje - 30 AND x.data_pesagem <= v_hoje
       AND x.ganho / x.dias::numeric BETWEEN -5 AND 5;

    SELECT c.funrural_aliquota_venda INTO v_desp FROM tenant_config_fiscal c WHERE c.tenant_id = p_tenant_id;

    -- frete de venda por @: só fretes com peso informado; o peso do frete é vivo
    SELECT round(sum(v.custo_total) / NULLIF(sum(v.peso_kg * v_rend / 100 / 15), 0), 2) INTO v_frete
      FROM vw_frota_fretes v
     WHERE v.tenant_id = p_tenant_id AND v.tipo = 'VENDA' AND v.peso_kg > 0 AND v.custo_total > 0
       AND v.data >= current_date - 365
       AND (p_fazenda_id IS NULL OR v.fazenda_id = p_fazenda_id);

    RETURN v_cust || v_pesos || jsonb_build_object(
        'lote_id', p_lote_id,
        'lote_nome', v_res->>'lote_nome',
        'preco', v_preco,
        'custo_confinamento', round(COALESCE(v_oper, 0), 2),
        'gmd_30d', v_gmd,
        'custo_fixo_parametro', fn_pecuaria_parametro(p_tenant_id, 'custoFixoCabDia', 0, 1000, 0),
        'despesa_venda_pct', v_desp,
        'frete_venda_arroba', v_frete);
END $$;
REVOKE ALL ON FUNCTION public.mercado_ponto_equilibrio(uuid, uuid, uuid, numeric, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mercado_ponto_equilibrio(uuid, uuid, uuid, numeric, numeric) TO authenticated;

-- PCT-36 (MER-11) — a taxa que traz oferta a prazo a valor à vista (antes fixa em 1% ao mês em
-- fn_preco_boi_praca) passa a ser parâmetro do cliente `taxaDescontoPrazoMes` (0 a 10, padrão 1),
-- o mesmo que a lista de ofertas usa na tela (Admin > Bovinocultura). Partiu da definição viva.
-- Só muda a origem de v_taxa; permissão, fazenda_efetiva e demais regras ficam iguais.

CREATE OR REPLACE FUNCTION public.fn_preco_boi_praca(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_taxa   numeric;    -- % ao mês: parâmetro do cliente (PCT-36)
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
    v_taxa := public.fn_pecuaria_parametro(p_tenant_id, 'taxaDescontoPrazoMes', 0, 10, 1);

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
END $function$;

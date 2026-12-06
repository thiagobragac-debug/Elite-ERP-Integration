-- Dashboard de Bovinocultura (Intelligence Hub) — regras de negócio no servidor.
--
-- Antes: o estoque contava animais EXCLUÍDOS e VENDIDOS (32 vs 11 reais), a carência
-- contava EVENTOS de sanidade (incluindo carência de leite) e o custo/@ + margem vinham
-- de uma view com custo inventado (R$ 1/kg de nutrição, sanidade = 0, R$ 1,50/dia fixo)
-- e de uma coluna inexistente (valor_arroba_venda) — a tela mostrava sempre R$ 0,00.
--
-- Agora:
--  * get_dashboard_resumo  → rebanho na fazenda + animais em carência de ABATE (mesma regra
--                            do embarque no romaneio: animal, sanidade_animais ou lote).
--  * get_dashboard_custeio → custo/@ e margem por cabeça só com CUSTO REGISTRADO
--                            (compra + nutrição + sanidade aplicadas), em @ de CARCAÇA.
--
-- Rodar em C:\Saas:  npx supabase db query --linked -f supabase/migrations/20261206170000_dashboard_bovinocultura_regras_no_servidor.sql
-- (NÃO usar `supabase db push` — migration list está dessincronizado.)

-- 1) Rebanho na fazenda + carência de abate por ANIMAL
CREATE OR REPLACE FUNCTION public.get_dashboard_resumo(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_auth_tenant UUID;
    v_result JSONB;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    WITH rebanho AS (
        SELECT a.id, a.lote_id, UPPER(a.status) AS status
        FROM public.animais a
        WHERE a.tenant_id = v_auth_tenant
          AND a.deleted_at IS NULL
          AND UPPER(a.status) IN ('ATIVO', 'QUARENTENA')
          AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
    ),
    manejos_em_carencia AS (
        SELECT s.id, s.animal_id, s.lote_id
        FROM public.sanidade s
        WHERE s.tenant_id = v_auth_tenant
          AND s.deleted_at IS NULL
          AND s.status = 'REALIZADO'
          AND GREATEST(COALESCE(s.carencia_dias, 0), COALESCE(s.carencia_abate_dias, 0)) > 0
          AND s.data_manejo
              + (GREATEST(COALESCE(s.carencia_dias, 0), COALESCE(s.carencia_abate_dias, 0)) * interval '1 day')
              >= CURRENT_DATE
    ),
    animais_em_carencia AS (
        -- animal direto no manejo
        SELECT m.animal_id AS animal_id FROM manejos_em_carencia m WHERE m.animal_id IS NOT NULL
        UNION
        -- animais tratados (sanidade_animais)
        SELECT sa.animal_id
        FROM manejos_em_carencia m
        JOIN public.sanidade_animais sa ON sa.sanidade_id = m.id
        UNION
        -- manejo de lote sem lista de animais: vale para o lote todo
        SELECT r.id
        FROM manejos_em_carencia m
        JOIN rebanho r ON r.lote_id = m.lote_id
        WHERE m.animal_id IS NULL
          AND m.lote_id IS NOT NULL
          AND NOT EXISTS (SELECT 1 FROM public.sanidade_animais sa2 WHERE sa2.sanidade_id = m.id)
    )
    SELECT jsonb_build_object(
        'cabecas',    (SELECT COUNT(*) FROM rebanho),
        'ativos',     (SELECT COUNT(*) FROM rebanho WHERE status = 'ATIVO'),
        'quarentena', (SELECT COUNT(*) FROM rebanho WHERE status = 'QUARENTENA'),
        'carencia_animais', (SELECT COUNT(*) FROM rebanho r WHERE r.id IN (SELECT animal_id FROM animais_em_carencia))
    ) INTO v_result;

    RETURN v_result;
END;
$$;

-- 2) Custo por @ e margem por cabeça — só com custo REGISTRADO, em @ de carcaça
--    p_rendimento_pct: rendimento de carcaça (configurável por tenant; padrão 52)
--    p_preco_arroba:   R$/@ de carcaça (CEPEA); NULL => margem fica NULL (sem inventar preço)
--    p_custo_fixo_dia: R$/cab/dia de custo fixo (padrão 0: não estima o que não foi registrado)
CREATE OR REPLACE FUNCTION public.get_dashboard_custeio(
    p_tenant_id uuid,
    p_fazenda_id uuid DEFAULT NULL,
    p_rendimento_pct numeric DEFAULT 52,
    p_preco_arroba numeric DEFAULT NULL,
    p_custo_fixo_dia numeric DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_auth_tenant UUID;
    v_rend NUMERIC;
    v_fixo NUMERIC;
    v_result JSONB;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    v_rend := CASE WHEN p_rendimento_pct BETWEEN 40 AND 65 THEN p_rendimento_pct ELSE 52 END;
    v_fixo := GREATEST(COALESCE(p_custo_fixo_dia, 0), 0);

    WITH animal_custo AS (
        SELECT a.id,
               COALESCE(NULLIF(a.peso_atual, 0), NULLIF(a.peso_inicial, 0), 0) AS peso,
               COALESCE(a.valor_compra, 0)
                 + COALESCE((SELECT SUM(c.valor_total_aplicado) FROM public.custos_animal c
                              WHERE c.animal_id = a.id AND c.tenant_id = v_auth_tenant), 0)
                 + COALESCE((SELECT SUM(sa.valor_total_aplicado) FROM public.sanidade_animais sa
                              WHERE sa.animal_id = a.id AND sa.tenant_id = v_auth_tenant), 0)
                 + (v_fixo * GREATEST((CURRENT_DATE - a.created_at::date), 0)) AS custo
        FROM public.animais a
        WHERE a.tenant_id = v_auth_tenant
          AND a.deleted_at IS NULL
          AND UPPER(a.status) IN ('ATIVO', 'QUARENTENA')
          AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
    ),
    base AS (
        -- só entra quem tem peso E custo registrado; sem custo, o "custo/@" seria fictício
        SELECT id, peso, custo, (peso * v_rend / 100.0 / 15.0) AS arrobas
        FROM animal_custo
        WHERE peso > 0 AND custo > 0
    )
    SELECT jsonb_build_object(
        'animais_total',     (SELECT COUNT(*) FROM animal_custo),
        'animais_na_base',   (SELECT COUNT(*) FROM base),
        'animais_sem_custo', (SELECT COUNT(*) FROM animal_custo WHERE custo <= 0 OR peso <= 0),
        'custo_total',       COALESCE((SELECT SUM(custo) FROM base), 0),
        'arrobas_carcaca',   COALESCE((SELECT SUM(arrobas) FROM base), 0),
        'custo_arroba',      (SELECT SUM(custo) / NULLIF(SUM(arrobas), 0) FROM base),
        'margem_cabeca',     CASE WHEN p_preco_arroba IS NULL OR p_preco_arroba <= 0 THEN NULL
                                  ELSE (SELECT AVG(arrobas * p_preco_arroba - custo) FROM base) END,
        'rendimento_pct',    v_rend,
        'preco_arroba',      p_preco_arroba
    ) INTO v_result;

    RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.get_dashboard_resumo(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_dashboard_resumo(uuid, uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.get_dashboard_custeio(uuid, uuid, numeric, numeric, numeric) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_dashboard_custeio(uuid, uuid, numeric, numeric, numeric) TO authenticated;

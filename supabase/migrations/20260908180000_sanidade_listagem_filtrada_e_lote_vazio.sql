-- =============================================================================
-- Sanidade: listagem filtrada no BANCO + recusa de manejo em lote sem animais
-- (revisão de código 2026-12-06)
--
-- 1) public.sanidade_listar_filtrado: busca por texto (título, produto, brinco, nome do
--    animal, lote, produto do estoque) e filtro "apenas bloqueados" agora rodam em SQL.
--    Antes o navegador resolvia ids (limite de 200 por tipo e de 1000 linhas do PostgREST)
--    e os mandava de volta na URL (.or/.in), o que truncava resultados e podia estourar
--    o limite de URL. SECURITY INVOKER: a RLS continua valendo; o tenant é filtrado também.
--
-- 2) register_health_event / rpc_confirm_health_event: manejo REALIZADO em lote sem
--    nenhum animal ATIVO/QUARENTENA era gravado sem baixa de estoque e sem erro.
--    Agora levanta exceção (a transação inteira é desfeita). Aplicado por patch sobre o
--    corpo atual das funções (mesmo padrão de 20260908170000); idempotente.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

CREATE OR REPLACE FUNCTION public.sanidade_listar_filtrado(
    p_tenant_id          UUID,
    p_fazenda_id         UUID,
    p_termo              TEXT,
    p_apenas_bloqueados  BOOLEAN,
    p_status             TEXT,
    p_tipos              TEXT[],
    p_aba_protocolos     BOOLEAN,
    p_data_ini           DATE,
    p_data_fim           DATE,
    p_min_carencia       INT,
    p_hoje               DATE,
    p_limit              INT,
    p_offset             INT
) RETURNS JSONB
LANGUAGE sql
STABLE
SET search_path = public
AS $$
    WITH par AS (
        SELECT CASE
                 WHEN btrim(COALESCE(p_termo, '')) = '' THEN NULL
                 ELSE '%' || replace(replace(replace(btrim(p_termo), '\', '\\'), '%', '\%'), '_', '\_') || '%'
               END AS termo
    ),
    base AS (
        SELECT s.*
          FROM sanidade s
          CROSS JOIN par
          LEFT JOIN animais  a  ON a.id  = s.animal_id
          LEFT JOIN lotes    l  ON l.id  = s.lote_id
          LEFT JOIN produtos pr ON pr.id = s.produto_id
         WHERE s.tenant_id = p_tenant_id
           AND (p_fazenda_id IS NULL OR s.fazenda_id = p_fazenda_id)
           AND s.deleted_at IS NULL
           AND (p_status IS NULL OR s.status = p_status)
           AND (p_tipos IS NULL OR lower(s.tipo) = ANY (p_tipos))
           AND (NOT COALESCE(p_aba_protocolos, FALSE) OR lower(s.tipo) = 'protocolo')
           AND (p_data_ini IS NULL OR s.data_manejo >= p_data_ini)
           AND (p_data_fim IS NULL OR s.data_manejo <= p_data_fim)
           AND (COALESCE(p_min_carencia, 0) <= 0
                OR GREATEST(COALESCE(s.carencia_abate_dias, 0), COALESCE(s.carencia_dias, 0)) >= p_min_carencia)
           AND (NOT COALESCE(p_apenas_bloqueados, FALSE)
                OR (s.status = 'REALIZADO'
                    AND GREATEST(COALESCE(s.carencia_abate_dias, 0), COALESCE(s.carencia_dias, 0)) > 0
                    -- bloqueado até manejo + carência INCLUSIVE; liberado no dia seguinte
                    AND p_hoje <= s.data_manejo + GREATEST(COALESCE(s.carencia_abate_dias, 0), COALESCE(s.carencia_dias, 0))))
           AND (par.termo IS NULL
                OR s.titulo  ILIKE par.termo
                OR s.produto ILIKE par.termo
                OR a.brinco  ILIKE par.termo
                OR a.nome    ILIKE par.termo
                OR l.nome    ILIKE par.termo
                OR pr.nome   ILIKE par.termo)
    )
    SELECT jsonb_build_object(
        'total', (SELECT count(*) FROM base),
        'rows', COALESCE((
            SELECT jsonb_agg(x.j ORDER BY x.data_manejo DESC, x.id)
              FROM (
                    SELECT b.id, b.data_manejo,
                           to_jsonb(b)
                           || jsonb_build_object(
                                'animais', CASE WHEN a.id IS NULL THEN NULL
                                                ELSE jsonb_build_object('brinco', a.brinco, 'nome', a.nome) END,
                                'lotes',   CASE WHEN l.id IS NULL THEN NULL
                                                ELSE jsonb_build_object('nome', l.nome) END
                              ) AS j
                      FROM base b
                      LEFT JOIN animais a ON a.id = b.animal_id
                      LEFT JOIN lotes   l ON l.id = b.lote_id
                     ORDER BY b.data_manejo DESC, b.id
                     LIMIT GREATEST(COALESCE(p_limit, 20), 1)
                    OFFSET GREATEST(COALESCE(p_offset, 0), 0)
                   ) x
        ), '[]'::jsonb)
    );
$$;

REVOKE ALL ON FUNCTION public.sanidade_listar_filtrado(UUID, UUID, TEXT, BOOLEAN, TEXT, TEXT[], BOOLEAN, DATE, DATE, INT, DATE, INT, INT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.sanidade_listar_filtrado(UUID, UUID, TEXT, BOOLEAN, TEXT, TEXT[], BOOLEAN, DATE, DATE, INT, DATE, INT, INT) TO authenticated, service_role;


DO $patch$
DECLARE
    r        RECORD;
    v_def    TEXT;
    v_alvo   CONSTANT TEXT := 'FOR v_animal IN (SELECT id, peso_atual FROM animais WHERE lote_id = v_lote_id';
    v_check  CONSTANT TEXT :=
        E'IF NOT EXISTS (SELECT 1 FROM animais WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant\n'
        || E'                          AND status IN (''ATIVO'', ''QUARENTENA'') AND deleted_at IS NULL) THEN\n'
        || E'            RAISE EXCEPTION ''O lote não tem animais ativos para receber o manejo sanitário.'';\n'
        || E'        END IF;\n'
        || E'        ';
BEGIN
    FOR r IN
        SELECT * FROM (VALUES
            ('public.register_health_event(json,uuid,uuid)'),
            ('public.rpc_confirm_health_event(uuid,uuid,uuid)')
        ) AS t(assinatura)
    LOOP
        v_def := pg_get_functiondef(r.assinatura::regprocedure);

        IF position('não tem animais ativos' IN v_def) > 0 THEN
            RAISE NOTICE '% já tem a checagem de lote vazio.', r.assinatura;
            CONTINUE;
        END IF;
        IF position(v_alvo IN v_def) = 0 THEN
            RAISE EXCEPTION 'Não achei o laço de animais do lote em %.', r.assinatura;
        END IF;

        v_def := replace(v_def, v_alvo, v_check || v_alvo);
        EXECUTE v_def;
    END LOOP;
END
$patch$;

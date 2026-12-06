-- =============================================================================
-- Nutrição — estorno de trato passa a exigir permissão no servidor
-- (revisão 2026-12-06, 3ª parte; depende de 20260906140000)
--
-- A matriz de permissões por perfil (profiles.perfil_id → perfis_usuario.permissoes)
-- só era avaliada no navegador (usePermissions.can). fn_pode_modulo reproduz essa
-- mesma regra no banco; estornar_trato a usa para ação 'delete' em 'bovinocultura'.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

CREATE OR REPLACE FUNCTION public.fn_pode_modulo(p_modulo TEXT, p_acao TEXT)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_role      TEXT;
    v_perfil    UUID;
    v_tenant    UUID;
    v_perm      JSONB;
    v_mod       TEXT := lower(p_modulo);
    v_pai       TEXT := split_part(lower(p_modulo), '_', 1);
    v_acao      TEXT := lower(p_acao);
    v_acoes     JSONB;
BEGIN
    SELECT p.role::TEXT, p.perfil_id, p.tenant_id INTO v_role, v_perfil, v_tenant
      FROM profiles p WHERE p.id = auth.uid();
    IF NOT FOUND THEN RETURN FALSE; END IF;

    -- Mesmos papéis de passe livre do navegador (ADMIN_ROLES).
    IF upper(v_role) IN ('SAAS_ADMIN', 'ADMIN', 'ADMINISTRADOR') THEN RETURN TRUE; END IF;

    IF v_perfil IS NULL THEN RETURN FALSE; END IF;
    SELECT u.permissoes INTO v_perm FROM perfis_usuario u WHERE u.id = v_perfil AND u.tenant_id = v_tenant;
    IF v_perm IS NULL THEN RETURN FALSE; END IF;

    -- Legado: lista simples de strings.
    IF jsonb_typeof(v_perm) = 'array' THEN
        RETURN EXISTS (
            SELECT 1 FROM jsonb_array_elements_text(v_perm) e(s)
             WHERE lower(e.s) = v_mod OR lower(e.s) = 'all' OR lower(e.s) = v_pai
                OR lower(e.s) = v_mod || '_' || v_acao
        );
    END IF;

    -- Atual: { modulo: ['read','write','delete'] }. 'pecuaria' é alias de 'bovinocultura'.
    IF jsonb_typeof(v_perm) = 'object' THEN
        SELECT kv.value INTO v_acoes
          FROM jsonb_each(v_perm) kv
         WHERE lower(kv.key) = v_mod
            OR lower(kv.key) = v_pai
            OR (v_pai = 'bovinocultura' AND lower(kv.key) = 'pecuaria')
         ORDER BY (lower(kv.key) = v_mod) DESC
         LIMIT 1;
        IF v_acoes IS NULL OR jsonb_typeof(v_acoes) <> 'array' THEN RETURN FALSE; END IF;
        RETURN EXISTS (SELECT 1 FROM jsonb_array_elements_text(v_acoes) e(s) WHERE lower(e.s) = v_acao);
    END IF;

    RETURN FALSE;
END;
$$;

REVOKE ALL ON FUNCTION public.fn_pode_modulo(TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_pode_modulo(TEXT, TEXT) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.estornar_trato(p_tenant_id UUID, p_trato_id UUID, p_motivo TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_auth_tenant UUID;
    v_hoje        DATE := (timezone('America/Sao_Paulo', now()))::DATE;
    v_fazenda     UUID;
    v_dieta_nome  TEXT;
    v_snap        JSONB;
    v_n_nutri     INT;
    v_n_mov       INT := 0;
    m             RECORD;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    -- A matriz de perfis só era conferida na tela; aqui o servidor também exige
    -- a permissão de exclusão do módulo (quem chama a RPC direto não a burla).
    IF NOT public.fn_pode_modulo('bovinocultura', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para estornar tratos.';
    END IF;
    IF p_trato_id IS NULL THEN
        RAISE EXCEPTION 'Informe o trato a estornar.';
    END IF;
    IF p_motivo IS NULL OR length(btrim(p_motivo)) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do estorno (mínimo 5 caracteres).';
    END IF;

    -- Trava as linhas do trato: dois estornos simultâneos não devolvem o estoque duas vezes.
    PERFORM 1 FROM nutricao_animais
     WHERE tenant_id = v_auth_tenant AND trato_id = p_trato_id
       FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Trato não encontrado ou já estornado.';
    END IF;

    SELECT n.fazenda_id, d.nome INTO v_fazenda, v_dieta_nome
      FROM nutricao_animais n LEFT JOIN dietas d ON d.id = n.dieta_id
     WHERE n.tenant_id = v_auth_tenant AND n.trato_id = p_trato_id
     LIMIT 1;

    SELECT jsonb_build_object(
               'nutricao_animais', COALESCE((SELECT jsonb_agg(to_jsonb(n)) FROM nutricao_animais n
                                              WHERE n.tenant_id = v_auth_tenant AND n.trato_id = p_trato_id), '[]'::jsonb),
               'custos_animal',    COALESCE((SELECT jsonb_agg(to_jsonb(c)) FROM custos_animal c
                                              WHERE c.tenant_id = v_auth_tenant AND c.trato_id = p_trato_id), '[]'::jsonb),
               'movimentacoes',    COALESCE((SELECT jsonb_agg(to_jsonb(x)) FROM movimentacoes_estoque x
                                              WHERE x.tenant_id = v_auth_tenant AND x.tipo = 'SAIDA'
                                                AND x.observacao = 'trato_id:' || p_trato_id::TEXT), '[]'::jsonb)
           ) INTO v_snap;

    -- Devolve ao estoque exatamente o que saiu (mesma quantidade, mesmo depósito,
    -- mesmo custo): a média ponderada do depósito não se altera.
    FOR m IN
        SELECT x.produto_id, x.deposito_id, x.fazenda_id, x.quantidade, x.custo_unitario
          FROM movimentacoes_estoque x
         WHERE x.tenant_id = v_auth_tenant
           AND x.tipo = 'SAIDA'
           AND x.observacao = 'trato_id:' || p_trato_id::TEXT
    LOOP
        BEGIN
            INSERT INTO movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, tipo,
                quantidade, custo_unitario, data_movimentacao,
                origem_destino, responsavel, observacao
            ) VALUES (
                v_auth_tenant, m.fazenda_id, m.produto_id, m.deposito_id, 'ENTRADA',
                m.quantidade, m.custo_unitario, v_hoje,
                'Estorno de Trato Animal [Dieta: ' || COALESCE(v_dieta_nome, '?') || ']',
                'Sistema Automático',
                'estorno_trato_id:' || p_trato_id::TEXT || ' | ' || left(btrim(p_motivo), 200)
            );
        EXCEPTION WHEN OTHERS THEN
            IF SQLERRM LIKE '%imutável%' THEN
                RAISE EXCEPTION 'Não foi possível estornar: o histórico de estoque desse insumo já tem movimentações posteriores e é imutável. Faça um ajuste de inventário.';
            END IF;
            RAISE;
        END;
        v_n_mov := v_n_mov + 1;
    END LOOP;

    INSERT INTO nutricao_estornos (tenant_id, fazenda_id, trato_id, motivo, snapshot)
    VALUES (v_auth_tenant, v_fazenda, p_trato_id, btrim(p_motivo), v_snap);

    DELETE FROM custos_animal WHERE tenant_id = v_auth_tenant AND trato_id = p_trato_id;
    DELETE FROM nutricao_animais WHERE tenant_id = v_auth_tenant AND trato_id = p_trato_id;
    GET DIAGNOSTICS v_n_nutri = ROW_COUNT;

    RETURN jsonb_build_object('estornado', TRUE, 'registros', v_n_nutri, 'movimentacoes_devolvidas', v_n_mov);
END;
$$;

REVOKE ALL ON FUNCTION public.estornar_trato(UUID, UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.estornar_trato(UUID, UUID, TEXT) TO authenticated, service_role;

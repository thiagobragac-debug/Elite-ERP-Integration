-- =============================================================================
-- Sanidade: fazenda validada no servidor, depósito escolhido no carrinho e
-- verificação de que a trava de permissão continua nas RPCs (revisão 2026-12-07)
--
-- 1) register_health_event / rpc_confirm_health_event: p_fazenda_id só era comparado
--    com depósitos; um id de fazenda de OUTRO tenant (ou inexistente) era gravado em
--    sanidade.fazenda_id. Agora a fazenda precisa existir no tenant da sessão.
--
-- 2) register_health_event: o carrinho (ConsumptionCart) mostra uma coluna "Depósito",
--    mas a RPC ignorava a escolha e baixava sempre do depósito mais antigo da fazenda.
--    Agora, se o item trouxer `deposito_id`, a baixa sai desse depósito (precisa ser do
--    tenant, ativo e da fazenda ou geral); sem `deposito_id` o comportamento é o antigo.
--    (rpc_confirm_health_event continua usando o mais antigo: o registro PENDENTE não
--    guarda o depósito.)
--
-- 3) Ao final, a migration FALHA se alguma das três RPCs de sanidade estiver sem a
--    checagem fn_pode_modulo — protege contra uma recriação futura a partir de corpo
--    antigo que apagaria a trava de permissão em silêncio.
--
-- Aplicação por patch sobre o corpo atual (padrão de 20260908170000/180000), idempotente.
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

DO $patch$
DECLARE
    r        RECORD;
    v_def    TEXT;

    v_anchor_tenant CONSTANT TEXT :=
        E'RAISE EXCEPTION ''Acesso Negado: tenant_id não corresponde à sessão.'';\n    END IF;\n';
    v_check_fazenda CONSTANT TEXT :=
        E'    IF p_fazenda_id IS NULL OR NOT EXISTS (\n'
        || E'        SELECT 1 FROM fazendas WHERE id = p_fazenda_id AND tenant_id = v_auth_tenant\n'
        || E'    ) THEN\n'
        || E'        RAISE EXCEPTION ''Fazenda não encontrada neste tenant.'';\n'
        || E'    END IF;\n';

    v_decl_ant CONSTANT TEXT := E'    v_prod_leite INT;\nBEGIN\n';
    v_decl_new CONSTANT TEXT := E'    v_prod_leite INT;\n    v_deposito_req UUID;\nBEGIN\n';

    v_dep_ant CONSTANT TEXT :=
        E'            SELECT id INTO v_deposito_id\n'
        || E'            FROM depositos\n'
        || E'            WHERE tenant_id = v_auth_tenant\n'
        || E'              AND deleted_at IS NULL\n'
        || E'              AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL)\n'
        || E'            ORDER BY (fazenda_id IS NOT DISTINCT FROM p_fazenda_id) DESC, created_at, id\n'
        || E'            LIMIT 1;\n';
    v_dep_new CONSTANT TEXT :=
        E'            v_deposito_req := NULLIF(item->>''deposito_id'', '''')::UUID;\n'
        || E'            IF v_deposito_req IS NOT NULL THEN\n'
        || E'                SELECT id INTO v_deposito_id\n'
        || E'                FROM depositos\n'
        || E'                WHERE id = v_deposito_req\n'
        || E'                  AND tenant_id = v_auth_tenant\n'
        || E'                  AND deleted_at IS NULL\n'
        || E'                  AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL);\n'
        || E'                IF v_deposito_id IS NULL THEN\n'
        || E'                    RAISE EXCEPTION ''Depósito inválido para esta fazenda.'';\n'
        || E'                END IF;\n'
        || E'            ELSE\n'
        || E'            SELECT id INTO v_deposito_id\n'
        || E'            FROM depositos\n'
        || E'            WHERE tenant_id = v_auth_tenant\n'
        || E'              AND deleted_at IS NULL\n'
        || E'              AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL)\n'
        || E'            ORDER BY (fazenda_id IS NOT DISTINCT FROM p_fazenda_id) DESC, created_at, id\n'
        || E'            LIMIT 1;\n'
        || E'            END IF;\n';
BEGIN
    FOR r IN
        SELECT * FROM (VALUES
            ('public.register_health_event(json,uuid,uuid)', TRUE),
            ('public.rpc_confirm_health_event(uuid,uuid,uuid)', FALSE)
        ) AS t(assinatura, grava_com_deposito)
    LOOP
        v_def := pg_get_functiondef(r.assinatura::regprocedure);

        -- (1) fazenda do tenant
        IF position('Fazenda não encontrada neste tenant' IN v_def) = 0 THEN
            IF position(v_anchor_tenant IN v_def) = 0 THEN
                RAISE EXCEPTION 'Não achei a checagem de tenant em %.', r.assinatura;
            END IF;
            v_def := replace(v_def, v_anchor_tenant, v_anchor_tenant || v_check_fazenda);
        END IF;

        -- (2) depósito escolhido (só no registro)
        IF r.grava_com_deposito AND position('v_deposito_req' IN v_def) = 0 THEN
            IF position(v_decl_ant IN v_def) = 0 OR position(v_dep_ant IN v_def) = 0 THEN
                RAISE EXCEPTION 'Não achei o ponto de patch do depósito em %.', r.assinatura;
            END IF;
            v_def := replace(v_def, v_decl_ant, v_decl_new);
            v_def := replace(v_def, v_dep_ant, v_dep_new);
        END IF;

        EXECUTE v_def;
    END LOOP;
END
$patch$;


-- (3) guarda: as três RPCs precisam manter a checagem de permissão do módulo
DO $guard$
DECLARE
    r RECORD;
BEGIN
    FOR r IN
        SELECT * FROM (VALUES
            ('public.register_health_event(json,uuid,uuid)'),
            ('public.rpc_confirm_health_event(uuid,uuid,uuid)'),
            ('public.rpc_delete_health_event(uuid,uuid)')
        ) AS t(assinatura)
    LOOP
        IF position('fn_pode_modulo' IN pg_get_functiondef(r.assinatura::regprocedure)) = 0 THEN
            RAISE EXCEPTION '% está sem a checagem fn_pode_modulo (trava de permissão perdida).', r.assinatura;
        END IF;
    END LOOP;
END
$guard$;

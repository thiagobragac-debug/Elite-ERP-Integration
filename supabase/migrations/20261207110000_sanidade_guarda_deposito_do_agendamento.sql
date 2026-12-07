-- =============================================================================
-- Sanidade: o depósito escolhido no carrinho passa a valer também para manejos
-- AGENDADOS (PENDENTE) que são confirmados depois (revisão 2026-12-07)
--
-- Antes: register_health_event honrava `deposito_id` só quando o manejo já nascia
-- REALIZADO. Um manejo PENDENTE não guardava o depósito, e rpc_confirm_health_event
-- baixava sempre do depósito mais antigo da fazenda.
--
-- Agora:
--  * sanidade.deposito_id (nova coluna, opcional, FK para depositos);
--  * register_health_event valida o depósito escolhido (tenant, ativo, fazenda ou geral)
--    ANTES de gravar e o guarda na linha, em qualquer status;
--  * rpc_confirm_health_event baixa do depósito guardado; se ele sumiu/foi excluído,
--    cai no depósito mais antigo da fazenda (comportamento anterior).
--
-- Aplicação por patch sobre o corpo atual das funções (padrão de 20260908170000/180000 e
-- 20261207103000), idempotente. Falha se perder a checagem fn_pode_modulo.
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

ALTER TABLE public.sanidade
    ADD COLUMN IF NOT EXISTS deposito_id UUID REFERENCES public.depositos(id) ON DELETE SET NULL;

COMMENT ON COLUMN public.sanidade.deposito_id IS
    'Depósito escolhido para a baixa de estoque do manejo (usado na confirmação de agendados).';


DO $patch$
DECLARE
    v_def TEXT;

    -- register_health_event
    r_ins  CONSTANT TEXT := E'        INSERT INTO sanidade (\n';
    r_ins_n CONSTANT TEXT :=
        E'        v_deposito_req := NULLIF(item->>''deposito_id'', '''')::UUID;\n'
        || E'        IF v_deposito_req IS NOT NULL AND NOT EXISTS (\n'
        || E'            SELECT 1 FROM depositos\n'
        || E'             WHERE id = v_deposito_req AND tenant_id = v_auth_tenant AND deleted_at IS NULL\n'
        || E'               AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL)\n'
        || E'        ) THEN\n'
        || E'            RAISE EXCEPTION ''Depósito inválido para esta fazenda.'';\n'
        || E'        END IF;\n\n';
    r_cols CONSTANT TEXT := E'            created_at, updated_at\n        ) VALUES (\n';
    r_cols_n CONSTANT TEXT := E'            deposito_id, created_at, updated_at\n        ) VALUES (\n';
    r_vals CONSTANT TEXT := E'            NOW(), NOW()\n        ) RETURNING id INTO v_sanidade_id;\n';
    r_vals_n CONSTANT TEXT := E'            v_deposito_req, NOW(), NOW()\n        ) RETURNING id INTO v_sanidade_id;\n';

    -- rpc_confirm_health_event
    c_decl CONSTANT TEXT := E'    p_deposito_id UUID;\nBEGIN\n';
    c_decl_n CONSTANT TEXT := E'    p_deposito_id UUID;\n    v_deposito_sel UUID;\nBEGIN\n';
    c_sel CONSTANT TEXT :=
        E'    SELECT animal_id, lote_id, data_manejo, produto_id, dose\n'
        || E'    INTO v_animal_id, v_lote_id, v_data_manejo, v_produto_id, v_dose_txt\n';
    c_sel_n CONSTANT TEXT :=
        E'    SELECT animal_id, lote_id, data_manejo, produto_id, dose, deposito_id\n'
        || E'    INTO v_animal_id, v_lote_id, v_data_manejo, v_produto_id, v_dose_txt, v_deposito_sel\n';
    c_dep CONSTANT TEXT :=
        E'        SELECT id INTO p_deposito_id\n'
        || E'        FROM depositos\n'
        || E'        WHERE tenant_id = v_auth_tenant\n'
        || E'          AND deleted_at IS NULL\n'
        || E'          AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL)\n'
        || E'        ORDER BY (fazenda_id IS NOT DISTINCT FROM p_fazenda_id) DESC, created_at, id\n'
        || E'        LIMIT 1;\n';
    c_dep_n CONSTANT TEXT :=
        E'        IF v_deposito_sel IS NOT NULL THEN\n'
        || E'            SELECT id INTO p_deposito_id\n'
        || E'            FROM depositos\n'
        || E'            WHERE id = v_deposito_sel AND tenant_id = v_auth_tenant AND deleted_at IS NULL;\n'
        || E'        END IF;\n'
        || E'        IF p_deposito_id IS NULL THEN\n'
        || c_dep
        || E'        END IF;\n';
BEGIN
    -- register_health_event
    v_def := pg_get_functiondef('public.register_health_event(json,uuid,uuid)'::regprocedure);
    IF position('deposito_id, created_at, updated_at' IN v_def) = 0 THEN
        IF position(r_ins IN v_def) = 0 OR position(r_cols IN v_def) = 0 OR position(r_vals IN v_def) = 0
           OR position('v_deposito_req' IN v_def) = 0 THEN
            RAISE EXCEPTION 'Não achei os pontos de patch em register_health_event.';
        END IF;
        v_def := replace(v_def, r_ins, r_ins_n || r_ins);
        v_def := replace(v_def, r_cols, r_cols_n);
        v_def := replace(v_def, r_vals, r_vals_n);
        EXECUTE v_def;
    END IF;

    -- rpc_confirm_health_event
    v_def := pg_get_functiondef('public.rpc_confirm_health_event(uuid,uuid,uuid)'::regprocedure);
    IF position('v_deposito_sel' IN v_def) = 0 THEN
        IF position(c_decl IN v_def) = 0 OR position(c_sel IN v_def) = 0 OR position(c_dep IN v_def) = 0 THEN
            RAISE EXCEPTION 'Não achei os pontos de patch em rpc_confirm_health_event.';
        END IF;
        v_def := replace(v_def, c_decl, c_decl_n);
        v_def := replace(v_def, c_sel, c_sel_n);
        v_def := replace(v_def, c_dep, c_dep_n);
        EXECUTE v_def;
    END IF;
END
$patch$;


-- guarda: as três RPCs mantêm a checagem de permissão do módulo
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

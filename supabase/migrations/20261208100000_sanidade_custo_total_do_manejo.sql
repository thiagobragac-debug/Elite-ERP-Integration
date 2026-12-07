-- =============================================================================
-- Sanidade: sanidade.custo passa a guardar o CUSTO TOTAL do manejo (revisão 2026-12-08)
--
-- Problema: a dose digitada no carrinho é POR ANIMAL e register_health_event baixa
-- (dose × nº de animais) do estoque e grava em sanidade_animais o custo real por animal,
-- mas `sanidade.custo` guardava só o custo de UM animal (custo_medio × dose). Num lote de
-- 6 animais com 54 ml a R$ 0,60/ml a tela mostrava R$ 32,40 e o custo real era R$ 194,40.
--
-- O que muda:
--  1) register_health_event: ao final de cada item REALIZADO com fármaco do cadastro,
--     sanidade.custo = SOMA(sanidade_animais.valor_total_aplicado) do próprio manejo
--     (valor exato, inclusive dose por peso, ex.: "2 ml/100kg").
--  2) rpc_confirm_health_event: ao confirmar um agendado (PENDENTE -> REALIZADO) faz o mesmo.
--  3) Retroativo (conservador): registros REALIZADOS que têm MAIS DE UMA aplicação em
--     sanidade_animais (lotes) e custo diferente da soma passam a refletir a soma.
--     Registros individuais e registros sem aplicações ficam como estão.
--
-- Nada muda em quem lê sanidade.custo como "custo do manejo" (só a edição do registro, que
-- agora também não zera mais o custo — ver HealthManagement.tsx). O custeio por animal
-- continua vindo de sanidade_animais.
--
-- Aplicação por patch sobre o corpo ATUAL das funções (padrão de 20261207103000/110000),
-- idempotente; falha se perder a checagem fn_pode_modulo.
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

DO $patch$
DECLARE
    v_def TEXT;

    -- register_health_event: fim do laço de itens
    r_fim CONSTANT TEXT :=
        E'        END IF;\n    END LOOP;\nEND;\n';
    r_fim_n CONSTANT TEXT :=
        E'        END IF;\n\n'
        || E'        -- Custo TOTAL do manejo (soma dos animais atendidos); antes era o de um animal só.\n'
        || E'        IF v_produto_id IS NOT NULL THEN\n'
        || E'            UPDATE sanidade\n'
        || E'               SET custo = COALESCE((SELECT SUM(valor_total_aplicado) FROM sanidade_animais\n'
        || E'                                      WHERE sanidade_id = v_sanidade_id), custo)\n'
        || E'             WHERE id = v_sanidade_id AND tenant_id = v_auth_tenant;\n'
        || E'        END IF;\n'
        || E'    END LOOP;\nEND;\n';

    -- rpc_confirm_health_event: UPDATE de status
    c_upd CONSTANT TEXT :=
        E'    UPDATE sanidade SET status = ''REALIZADO'', updated_at = NOW() WHERE id = p_id AND tenant_id = v_auth_tenant;\n';
    c_upd_n CONSTANT TEXT :=
        E'    UPDATE sanidade\n'
        || E'       SET status = ''REALIZADO'',\n'
        || E'           custo = CASE WHEN v_produto_id IS NOT NULL\n'
        || E'                        THEN COALESCE((SELECT SUM(valor_total_aplicado) FROM sanidade_animais\n'
        || E'                                        WHERE sanidade_id = p_id), custo)\n'
        || E'                        ELSE custo END,\n'
        || E'           updated_at = NOW()\n'
        || E'     WHERE id = p_id AND tenant_id = v_auth_tenant;\n';
BEGIN
    -- register_health_event
    v_def := pg_get_functiondef('public.register_health_event(json,uuid,uuid)'::regprocedure);
    IF position('Custo TOTAL do manejo' IN v_def) = 0 THEN
        IF array_length(string_to_array(v_def, r_fim), 1) <> 2 THEN
            RAISE EXCEPTION 'Não achei (ou achei mais de um) ponto de patch no fim de register_health_event.';
        END IF;
        v_def := replace(v_def, r_fim, r_fim_n);
        EXECUTE v_def;
    END IF;

    -- rpc_confirm_health_event
    v_def := pg_get_functiondef('public.rpc_confirm_health_event(uuid,uuid,uuid)'::regprocedure);
    IF position('SELECT SUM(valor_total_aplicado)' IN v_def) = 0 THEN
        IF position(c_upd IN v_def) = 0 THEN
            RAISE EXCEPTION 'Não achei o ponto de patch em rpc_confirm_health_event.';
        END IF;
        v_def := replace(v_def, c_upd, c_upd_n);
        EXECUTE v_def;
    END IF;
END
$patch$;


-- (3) Retroativo: manejos coletivos REALIZADOS passam a mostrar o custo total.
UPDATE public.sanidade s
   SET custo = t.total
  FROM (
        SELECT sa.sanidade_id, SUM(sa.valor_total_aplicado) AS total, COUNT(*) AS n
          FROM public.sanidade_animais sa
         GROUP BY sa.sanidade_id
       ) t
 WHERE t.sanidade_id = s.id
   AND t.n > 1
   AND s.status = 'REALIZADO'
   AND s.deleted_at IS NULL
   AND COALESCE(s.custo, 0) IS DISTINCT FROM COALESCE(t.total, 0);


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

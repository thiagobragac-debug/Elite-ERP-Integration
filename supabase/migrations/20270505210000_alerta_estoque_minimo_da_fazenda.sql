-- Lote 15 (igual ao G11): o aviso diário de estoque ignorava o mínimo definido só na fazenda e somava depósito de terceiros.
CREATE OR REPLACE FUNCTION public.fn_alertas_operacionais_push()
 RETURNS TABLE(tenant_id uuid, user_id uuid, corpo text, url text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth_helpers', 'auth'
AS $function$
#variable_conflict use_column
DECLARE
    u record;
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_antes text := current_setting('request.jwt.claims', true);
    v_faz uuid[];
    v_car int; v_est int; v_man int; v_rec int;
    v_partes text[];
BEGIN
    FOR u IN SELECT DISTINCT s.user_id, s.tenant_id
               FROM push_subscriptions s
               JOIN profiles p ON p.id = s.user_id AND p.tenant_id = s.tenant_id
               JOIN auth.users au ON au.id = s.user_id AND (au.banned_until IS NULL OR au.banned_until <= now())
    LOOP
        -- as permissões são resolvidas como se fosse o próprio usuário
        PERFORM set_config('request.jwt.claims',
                           jsonb_build_object('sub', u.user_id, 'role', 'authenticated', 'aal', 'aal2')::text, true);
        IF auth_helpers.tenant_suspenso() THEN CONTINUE; END IF;
        v_faz := auth_helpers.fazendas_do_usuario();
        v_car := 0; v_est := 0; v_man := 0; v_rec := 0;

        IF public.fn_pode_ler_modulo_ou_tela('bovinocultura') THEN
            SELECT count(*) INTO v_car FROM (
                SELECT c.animal_id FROM public.fn_animais_em_carencia_abate(u.tenant_id, v_hoje) c
                  JOIN animais a ON a.id = c.animal_id AND a.tenant_id = u.tenant_id AND a.deleted_at IS NULL
                   AND upper(a.status) IN ('ATIVO', 'QUARENTENA') AND (v_faz IS NULL OR a.fazenda_id = ANY (v_faz))
                 GROUP BY c.animal_id HAVING max(c.liberacao) = v_hoje) x;
        END IF;
        IF public.fn_pode_modulo('logistica', 'read') THEN
            SELECT count(*) INTO v_est FROM produtos p
             WHERE p.tenant_id = u.tenant_id AND p.deleted_at IS NULL AND p.is_active IS NOT FALSE
               AND ( -- mínimo geral do produto, sem o que está em depósito de terceiros (mesma conta do painel)
                    (p.estoque_minimo > 0 AND (v_faz IS NULL OR p.fazenda_id IS NULL OR p.fazenda_id = ANY (v_faz))
                     AND (SELECT COALESCE(sum(s.quantidade), 0) FROM saldos_estoque s
                            JOIN depositos dp ON dp.id = s.deposito_id AND dp.deleted_at IS NULL AND NOT dp.de_terceiros
                           WHERE s.tenant_id = p.tenant_id AND s.produto_id = p.id) < p.estoque_minimo)
                    -- mínimo definido só em uma fazenda
                    OR EXISTS (SELECT 1 FROM produto_parametros_fazenda pf
                                WHERE pf.tenant_id = p.tenant_id AND pf.produto_id = p.id AND pf.estoque_minimo > 0
                                  AND (v_faz IS NULL OR pf.fazenda_id = ANY (v_faz))
                                  AND (SELECT COALESCE(sum(s.quantidade), 0) FROM saldos_estoque s
                                         JOIN depositos dp ON dp.id = s.deposito_id AND dp.deleted_at IS NULL AND NOT dp.de_terceiros
                                        WHERE s.tenant_id = p.tenant_id AND s.produto_id = p.id AND dp.fazenda_id = pf.fazenda_id) < pf.estoque_minimo));
            -- EST-05: chegou, foi conferido e ainda não entrou no saldo (falta lançar a nota)
            SELECT count(*) INTO v_rec FROM recebimentos_compra r
             WHERE r.tenant_id = u.tenant_id AND r.status = 'PENDENTE' AND r.nota_id IS NULL
               AND r.data_recebimento <= v_hoje - 2
               AND (v_faz IS NULL OR r.fazenda_id IS NULL OR r.fazenda_id = ANY (v_faz));
        END IF;
        IF public.fn_pode_modulo('frota', 'read') THEN
            SELECT count(DISTINCT v.maquina_id) INTO v_man FROM vw_frota_plano_preventivo v
             WHERE v.tenant_id = u.tenant_id AND v.ativo AND v.situacao = 'VENCIDA' AND v.os_aberta_id IS NULL
               AND v.maquina_status IS DISTINCT FROM 'inactive'
               AND (v_faz IS NULL OR v.fazenda_id = ANY (v_faz));
        END IF;

        v_partes := ARRAY[]::text[];
        IF v_car > 0 THEN v_partes := v_partes || format(CASE WHEN v_car = 1 THEN '%s animal no último dia de carência' ELSE '%s animais no último dia de carência' END, v_car); END IF;
        IF v_est > 0 THEN v_partes := v_partes || format(CASE WHEN v_est = 1 THEN '%s produto abaixo do estoque mínimo' ELSE '%s produtos abaixo do estoque mínimo' END, v_est); END IF;
        IF v_man > 0 THEN v_partes := v_partes || format(CASE WHEN v_man = 1 THEN '%s máquina com revisão vencida' ELSE '%s máquinas com revisão vencida' END, v_man); END IF;
        IF v_rec > 0 THEN v_partes := v_partes || format(CASE WHEN v_rec = 1 THEN '%s recebimento esperando a nota (fora do saldo)' ELSE '%s recebimentos esperando a nota (fora do saldo)' END, v_rec); END IF;
        IF cardinality(v_partes) > 0 THEN
            tenant_id := u.tenant_id; user_id := u.user_id;
            corpo := array_to_string(v_partes, ' · ');
            url := CASE WHEN v_car > 0 THEN '/bovinocultura/sanidade'
                        WHEN v_man > 0 THEN '/frota/manutencao'
                        WHEN v_est = 0 AND v_rec > 0 THEN '/estoque/recebimento' ELSE '/estoque' END;
            RETURN NEXT;
        END IF;
    END LOOP;
    PERFORM set_config('request.jwt.claims', COALESCE(v_antes, ''), true);
END $function$;

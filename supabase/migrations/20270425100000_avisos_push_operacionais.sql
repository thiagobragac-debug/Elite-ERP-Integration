-- Aviso diário no celular: carência que termina, estoque abaixo do mínimo e revisão vencida.
-- Só recebe quem ativou a notificação no aparelho (push_subscriptions), e só o que o seu perfil e as suas fazendas veem.
CREATE OR REPLACE FUNCTION public.fn_alertas_operacionais_push()
RETURNS TABLE(tenant_id uuid, user_id uuid, corpo text, url text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, auth_helpers, auth AS $$
#variable_conflict use_column
DECLARE
    u record;
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_antes text := current_setting('request.jwt.claims', true);
    v_faz uuid[];
    v_car int; v_est int; v_man int;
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
        v_car := 0; v_est := 0; v_man := 0;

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
               AND p.estoque_minimo > 0 AND COALESCE(p.estoque_atual, 0) < p.estoque_minimo
               AND (v_faz IS NULL OR p.fazenda_id IS NULL OR p.fazenda_id = ANY (v_faz));
        END IF;
        IF public.fn_pode_modulo('frota', 'read') THEN
            SELECT count(DISTINCT v.maquina_id) INTO v_man FROM vw_frota_plano_preventivo v
             WHERE v.tenant_id = u.tenant_id AND v.ativo AND v.situacao = 'VENCIDA' AND v.os_aberta_id IS NULL
               AND v.maquina_status IS DISTINCT FROM 'inactive'
               AND (v_faz IS NULL OR v.fazenda_id = ANY (v_faz));
        END IF;

        v_partes := ARRAY[]::text[];
        IF v_car > 0 THEN v_partes := v_partes || format('%s animal(is) no último dia de carência', v_car); END IF;
        IF v_est > 0 THEN v_partes := v_partes || format('%s produto(s) abaixo do estoque mínimo', v_est); END IF;
        IF v_man > 0 THEN v_partes := v_partes || format('%s máquina(s) com revisão vencida', v_man); END IF;
        IF cardinality(v_partes) > 0 THEN
            tenant_id := u.tenant_id; user_id := u.user_id;
            corpo := array_to_string(v_partes, ' · ');
            url := CASE WHEN v_car > 0 THEN '/bovinocultura/sanidade'
                        WHEN v_man > 0 THEN '/frota/manutencao' ELSE '/estoque' END;
            RETURN NEXT;
        END IF;
    END LOOP;
    PERFORM set_config('request.jwt.claims', COALESCE(v_antes, ''), true);
END $$;
-- se passa por outro usuário: só o servidor chama
REVOKE ALL ON FUNCTION public.fn_alertas_operacionais_push() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_alertas_operacionais_push() TO service_role;

SELECT cron.schedule('alertas-operacionais-push', '0 10 * * *', $cron$
  SELECT net.http_post(
    url     := 'https://nmirpozhgcoabcjwgvqk.supabase.co/functions/v1/alertas-operacionais-push',
    headers := jsonb_build_object('Content-Type', 'application/json',
                                  'x-cron-key', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'cepea_cron_key')),
    body    := '{}'::jsonb);
$cron$);

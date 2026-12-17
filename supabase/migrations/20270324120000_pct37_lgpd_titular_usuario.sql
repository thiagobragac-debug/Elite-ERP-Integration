-- PCT-37 / ADM-13: LGPD além do cadastro de parceiros.
--  (a) tarefa diária que processa as anonimizações agendadas (a função existente exige sessão; esta roda sem sessão)
--  (b) titular usuário do sistema: "Baixar meus dados" e "Excluir minha conta" (bloqueia o último administrador)
--  (e) termos_aceites (versão, data e IP) + RPC de aceite
--  (f) retenção: dados antigos de audit_logs (old_data/new_data) são apagados depois de 5 anos; fica ação, entidade, usuário e data
-- Não recria funções vivas: só cria funções novas. REVOKE de anon/PUBLIC e GRANT só a authenticated onde há sessão.

-- (a) anonimizações agendadas, para todos os tenants, sem sessão (só o postgres/cron executa)
CREATE OR REPLACE FUNCTION public.lgpd_processar_agendadas_cron()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE r record; v_feitas int := 0; v_puladas int := 0; v_ret jsonb;
BEGIN
    FOR r IN SELECT * FROM lgpd_anonimizacoes_agendadas WHERE liberar_em <= current_date FOR UPDATE LOOP
        v_ret := public.fn_lgpd_retencao_sisbov(r.tenant_id, r.parceiro_id);
        IF public.fn_lgpd_contas_abertas(r.tenant_id, r.parceiro_id) > 0
           OR (v_ret->>'ativos')::int > 0
           OR COALESCE(NULLIF(v_ret->>'liberar_em', '')::date, current_date) > current_date THEN
            v_puladas := v_puladas + 1;   -- surgiu pendência nova: continua agendada
        ELSE
            PERFORM public.fn_lgpd_anonimizar_core(r.tenant_id, r.parceiro_id, r.motivo);
            v_feitas := v_feitas + 1;
        END IF;
    END LOOP;
    RETURN jsonb_build_object('anonimizados', v_feitas, 'adiados', v_puladas);
END;
$function$;
REVOKE ALL ON FUNCTION public.lgpd_processar_agendadas_cron() FROM PUBLIC, anon, authenticated;

-- (f) retenção da auditoria
CREATE OR REPLACE FUNCTION public.lgpd_reter_auditoria()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_n integer;
BEGIN
    UPDATE audit_logs SET old_data = NULL, new_data = NULL
     WHERE created_at < now() - interval '5 years' AND (old_data IS NOT NULL OR new_data IS NOT NULL);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RETURN v_n;
END;
$function$;
REVOKE ALL ON FUNCTION public.lgpd_reter_auditoria() FROM PUBLIC, anon, authenticated;

-- (e) aceite dos termos
CREATE TABLE IF NOT EXISTS public.termos_aceites (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id    uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    versao     text NOT NULL,
    aceito_em  timestamptz NOT NULL DEFAULT now(),
    ip         text,
    UNIQUE (user_id, versao)
);
ALTER TABLE public.termos_aceites ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS termos_aceites_select ON public.termos_aceites;
CREATE POLICY termos_aceites_select ON public.termos_aceites FOR SELECT TO authenticated
    USING (user_id = auth.uid() OR auth_helpers.is_saas_admin());
REVOKE ALL ON public.termos_aceites FROM anon, authenticated;
GRANT SELECT ON public.termos_aceites TO authenticated;

CREATE OR REPLACE FUNCTION public.registrar_aceite_termos(p_versao text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_ip text;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF COALESCE(btrim(p_versao), '') = '' THEN
        RAISE EXCEPTION 'Informe a versão dos termos.' USING ERRCODE = '22023';
    END IF;
    BEGIN
        v_ip := split_part(COALESCE(current_setting('request.headers', true)::json ->> 'x-forwarded-for', ''), ',', 1);
    EXCEPTION WHEN OTHERS THEN v_ip := NULL;
    END;
    INSERT INTO termos_aceites (user_id, versao, ip)
    VALUES (auth.uid(), left(btrim(p_versao), 40), NULLIF(btrim(v_ip), ''))
    ON CONFLICT (user_id, versao) DO NOTHING;
END;
$function$;

CREATE OR REPLACE FUNCTION public.termos_aceitos_ate_agora()
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    SELECT versao FROM termos_aceites WHERE user_id = auth.uid() ORDER BY aceito_em DESC LIMIT 1;
$function$;

-- (b) titular usuário: baixar os próprios dados
CREATE OR REPLACE FUNCTION public.lgpd_exportar_meus_dados()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
DECLARE v_uid uuid := auth.uid();
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    RETURN jsonb_build_object(
        'gerado_em', now(),
        'cadastro', (SELECT to_jsonb(x) FROM (SELECT p.id, p.full_name, p.email, p.role, p.tenant_id, p.created_at
                                                FROM profiles p WHERE p.id = v_uid) x),
        'organizacoes', COALESCE((SELECT jsonb_agg(jsonb_build_object('tenant_id', m.tenant_id, 'papel', m.role, 'ativo', m.ativo))
                                    FROM tenant_membros m WHERE m.user_id = v_uid), '[]'::jsonb),
        'aceites_de_termos', COALESCE((SELECT jsonb_agg(jsonb_build_object('versao', a.versao, 'aceito_em', a.aceito_em, 'ip', a.ip)
                                         ORDER BY a.aceito_em) FROM termos_aceites a WHERE a.user_id = v_uid), '[]'::jsonb),
        'ultimas_acoes', COALESCE((SELECT jsonb_agg(l ORDER BY l.created_at DESC)
                                     FROM (SELECT created_at, action, entity, description FROM audit_logs
                                            WHERE user_id = v_uid ORDER BY created_at DESC LIMIT 1000) l), '[]'::jsonb)
    );
END;
$function$;

-- (b) titular usuário: eliminar a própria conta (mesmo caminho de admin_remover_membro, mas para si)
CREATE OR REPLACE FUNCTION public.lgpd_excluir_minha_conta()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
DECLARE v_uid uuid := auth.uid(); m record;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF EXISTS (SELECT 1 FROM profiles WHERE id = v_uid AND upper(role::text) = 'SAAS_ADMIN') THEN
        RAISE EXCEPTION 'A conta do administrador do SaaS não pode ser excluída por aqui.' USING ERRCODE = '42501';
    END IF;
    -- o último administrador ativo de cada organização não sai: transfira a administração antes
    FOR m IN SELECT * FROM tenant_membros WHERE user_id = v_uid LOOP
        IF upper(coalesce(m.role, '')) IN ('ADMIN', 'ADMINISTRADOR') AND m.ativo
           AND NOT public.fn_outro_admin_ativo(m.tenant_id, v_uid) THEN
            RAISE EXCEPTION 'Você é a única pessoa administradora ativa de uma organização. Torne outra pessoa administradora antes de excluir sua conta.'
                USING ERRCODE = 'P0001';
        END IF;
    END LOOP;
    DELETE FROM tenant_membros WHERE user_id = v_uid;
    DELETE FROM profiles WHERE id = v_uid;
    DELETE FROM auth.users WHERE id = v_uid;
    RETURN jsonb_build_object('ok', true);
END;
$function$;

REVOKE ALL ON FUNCTION public.registrar_aceite_termos(text), public.termos_aceitos_ate_agora(),
    public.lgpd_exportar_meus_dados(), public.lgpd_excluir_minha_conta() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_aceite_termos(text), public.termos_aceitos_ate_agora(),
    public.lgpd_exportar_meus_dados(), public.lgpd_excluir_minha_conta() TO authenticated;

-- agendamentos (idempotente)
DO $$
BEGIN
    PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname IN ('lgpd-anonimizacoes', 'lgpd-reter-auditoria');
    PERFORM cron.schedule('lgpd-anonimizacoes', '30 3 * * *', 'select public.lgpd_processar_agendadas_cron()');
    PERFORM cron.schedule('lgpd-reter-auditoria', '0 4 1 * *', 'select public.lgpd_reter_auditoria()');
END $$;

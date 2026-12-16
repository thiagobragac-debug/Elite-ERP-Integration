-- PCT-37 / SAAS-23 (comunicação de ciclo de vida), UX-11 (chaves de API) e UX-06 (edição simultânea).
-- Só objetos novos; nenhuma função viva é recriada.

-- ── SAAS-23: o que já foi enviado (não repete) e o que está para enviar ───────────────────────────────────
CREATE TABLE IF NOT EXISTS public.notificacoes_enviadas (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id  uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
    tipo       text NOT NULL,
    ref_id     text NOT NULL,
    destino    text,
    enviado_em timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, tipo, ref_id)
);
ALTER TABLE public.notificacoes_enviadas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.notificacoes_enviadas FROM anon, authenticated;

-- Quem deve receber o quê agora (a Edge Function `notify` envia e grava em notificacoes_enviadas). Só service_role.
CREATE OR REPLACE FUNCTION public.notificacoes_pendentes()
 RETURNS TABLE (tenant_id uuid, tipo text, ref_id text, email text, nome text, dados jsonb)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
    WITH base AS (
        SELECT t.id, t.nome, t.email, t.plano, t.status, t.trial_ends_at, t.created_at, t.updated_at
          FROM tenants t
         WHERE COALESCE(t.is_demo, false) = false AND COALESCE(t.is_template, false) = false AND t.email IS NOT NULL
    ), eventos AS (
        SELECT b.id, 'boas_vindas'::text AS tipo, b.id::text AS ref, '{}'::jsonb AS dados
          FROM base b WHERE b.created_at > now() - interval '3 days'
        UNION ALL
        SELECT b.id, 'trial_3_dias', to_char(b.trial_ends_at, 'YYYY-MM-DD'), jsonb_build_object('fim', b.trial_ends_at)
          FROM base b WHERE b.plano ILIKE '%trial%' AND b.trial_ends_at::date = current_date + 3
        UNION ALL
        SELECT b.id, 'trial_fim', to_char(b.trial_ends_at, 'YYYY-MM-DD'), jsonb_build_object('fim', b.trial_ends_at)
          FROM base b WHERE b.plano ILIKE '%trial%' AND b.trial_ends_at <= now() AND b.trial_ends_at > now() - interval '3 days'
        UNION ALL
        SELECT b.id, 'fatura_emitida', i.id::text, jsonb_build_object('valor', i.amount, 'vencimento', i.due_date, 'plano', i.plan_name)
          FROM base b JOIN saas_invoices i ON i.tenant_id = b.id
         WHERE i.status = 'pendente' AND i.created_at > now() - interval '3 days'
        UNION ALL
        SELECT b.id, 'fatura_atrasada', i.id::text, jsonb_build_object('valor', i.amount, 'vencimento', i.due_date)
          FROM base b JOIN saas_invoices i ON i.tenant_id = b.id WHERE i.status = 'atrasado'
        UNION ALL
        SELECT b.id, 'pagamento_confirmado', i.id::text, jsonb_build_object('valor', i.amount, 'pago_em', i.paid_at)
          FROM base b JOIN saas_invoices i ON i.tenant_id = b.id
         WHERE i.status = 'pago' AND i.paid_at > now() - interval '3 days'
        UNION ALL
        SELECT b.id, 'acesso_somente_leitura', to_char(b.updated_at, 'YYYY-MM-DD'), '{}'::jsonb
          FROM base b WHERE b.status = 'somente_leitura' AND b.updated_at > now() - interval '3 days'
        UNION ALL
        SELECT b.id, 'acesso_suspenso', to_char(b.updated_at, 'YYYY-MM-DD'), '{}'::jsonb
          FROM base b WHERE b.status = 'suspenso' AND b.updated_at > now() - interval '3 days'
        UNION ALL
        SELECT b.id, 'aprovacao_pendente', q.id::text, jsonb_build_object('descricao', q.description, 'valor', q.amount)
          FROM base b JOIN approval_queue q ON q.tenant_id = b.id
         WHERE q.status = 'pending' AND q.created_at > now() - interval '1 day'
    )
    SELECT b.id, e.tipo, e.ref, b.email, b.nome, e.dados
      FROM eventos e JOIN base b ON b.id = e.id
     WHERE NOT EXISTS (SELECT 1 FROM notificacoes_enviadas n WHERE n.tenant_id = e.id AND n.tipo = e.tipo AND n.ref_id = e.ref);
$function$;
REVOKE ALL ON FUNCTION public.notificacoes_pendentes() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.notificacoes_pendentes() TO service_role;

-- ── UX-11: chaves de API de leitura (guarda só o hash; a chave aparece uma vez) ───────────────────────────
CREATE TABLE IF NOT EXISTS public.api_keys (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id   uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
    nome        text NOT NULL,
    prefixo     text NOT NULL,
    hash        text NOT NULL UNIQUE,
    escopos     text[] NOT NULL DEFAULT ARRAY['animais', 'pesagens', 'contas-pagar', 'contas-receber'],
    criado_por  uuid,
    criado_em   timestamptz NOT NULL DEFAULT now(),
    ultimo_uso  timestamptz,
    revogada_em timestamptz
);
CREATE TABLE IF NOT EXISTS public.api_chamadas (
    key_id uuid NOT NULL REFERENCES public.api_keys(id) ON DELETE CASCADE,
    ts     timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS api_chamadas_key_ts ON public.api_chamadas (key_id, ts DESC);
ALTER TABLE public.api_keys ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.api_chamadas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.api_keys, public.api_chamadas FROM anon, authenticated;
GRANT SELECT (id, nome, prefixo, escopos, criado_em, ultimo_uso, revogada_em) ON public.api_keys TO authenticated;
DROP POLICY IF EXISTS api_keys_select ON public.api_keys;
CREATE POLICY api_keys_select ON public.api_keys FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('admin_config', 'read'));

CREATE OR REPLACE FUNCTION public.api_key_criar(p_nome text, p_escopos text[] DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE v_t uuid := auth_helpers.get_auth_tenant(); v_chave text; v_id uuid; v_ok text[] := ARRAY['animais', 'pesagens', 'contas-pagar', 'contas-receber'];
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF NOT public.fn_pode_modulo('admin_config', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: sem permissão para criar chaves de API.' USING ERRCODE = '42501';
    END IF;
    IF COALESCE(btrim(p_nome), '') = '' THEN
        RAISE EXCEPTION 'Dê um nome à chave.' USING ERRCODE = '22023';
    END IF;
    IF (SELECT count(*) FROM api_keys WHERE tenant_id = v_t AND revogada_em IS NULL) >= 10 THEN
        RAISE EXCEPTION 'Limite de 10 chaves ativas. Revogue uma antes de criar outra.' USING ERRCODE = 'P0001';
    END IF;
    v_chave := 'tz_' || replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
    INSERT INTO api_keys (tenant_id, nome, prefixo, hash, escopos, criado_por)
    VALUES (v_t, left(btrim(p_nome), 80), left(v_chave, 8), encode(sha256(convert_to(v_chave, 'UTF8')), 'hex'),
            COALESCE(ARRAY(SELECT e FROM unnest(p_escopos) e WHERE e = ANY (v_ok)), v_ok), auth.uid())
    RETURNING id INTO v_id;
    PERFORM public.registrar_auditoria('CRIAR_CHAVE_API', 'api_keys', v_id, 'Chave de API criada: ' || left(btrim(p_nome), 80));
    RETURN jsonb_build_object('id', v_id, 'chave', v_chave);
END;
$function$;

CREATE OR REPLACE FUNCTION public.api_key_revogar(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE v_t uuid := auth_helpers.get_auth_tenant();
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF NOT public.fn_pode_modulo('admin_config', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: sem permissão para revogar chaves de API.' USING ERRCODE = '42501';
    END IF;
    UPDATE api_keys SET revogada_em = now() WHERE id = p_id AND tenant_id = v_t AND revogada_em IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Chave não encontrada ou já revogada.' USING ERRCODE = 'P0001';
    END IF;
    PERFORM public.registrar_auditoria('REVOGAR_CHAVE_API', 'api_keys', p_id, 'Chave de API revogada');
END;
$function$;

-- usado pela Edge Function api-v1 (service_role): valida a chave, aplica o limite e carimba o uso
CREATE OR REPLACE FUNCTION public.api_key_validar(p_hash text, p_limite_por_minuto int DEFAULT 120)
 RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE k api_keys%ROWTYPE; v_n int;
BEGIN
    SELECT * INTO k FROM api_keys WHERE hash = p_hash AND revogada_em IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'motivo', 'chave_invalida');
    END IF;
    SELECT count(*) INTO v_n FROM api_chamadas WHERE key_id = k.id AND ts > now() - interval '1 minute';
    IF v_n >= p_limite_por_minuto THEN
        RETURN jsonb_build_object('ok', false, 'motivo', 'limite');
    END IF;
    INSERT INTO api_chamadas (key_id) VALUES (k.id);
    DELETE FROM api_chamadas WHERE key_id = k.id AND ts < now() - interval '1 day';
    UPDATE api_keys SET ultimo_uso = now() WHERE id = k.id;
    RETURN jsonb_build_object('ok', true, 'tenant_id', k.tenant_id, 'escopos', k.escopos);
END;
$function$;

REVOKE ALL ON FUNCTION public.api_key_criar(text, text[]), public.api_key_revogar(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.api_key_criar(text, text[]), public.api_key_revogar(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.api_key_validar(text, int) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.api_key_validar(text, int) TO service_role;

-- ── UX-06: controle otimista nos cadastros principais ────────────────────────────────────────────────────
-- Garante updated_at e o gatilho (o app envia o updated_at lido e só grava se ele não mudou).
DO $$
DECLARE t text;
BEGIN
    FOREACH t IN ARRAY ARRAY['animais', 'lotes', 'pastos', 'parceiros', 'produtos', 'contas_pagar', 'contas_receber']
    LOOP
        EXECUTE format('ALTER TABLE public.%I ADD COLUMN IF NOT EXISTS updated_at timestamptz DEFAULT now()', t);
        EXECUTE format('UPDATE public.%I SET updated_at = COALESCE(updated_at, now()) WHERE updated_at IS NULL', t);
        IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid = ('public.' || t)::regclass AND NOT tgisinternal
                        AND pg_get_triggerdef(oid) ILIKE '%updated_at%') THEN
            EXECUTE format('CREATE TRIGGER trg_pct37_updated_at BEFORE UPDATE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.set_updated_at()', t);
        END IF;
    END LOOP;
END $$;

-- bloqueio por registro nunca foi usado por tela nenhuma
DROP TABLE IF EXISTS public.record_locks;

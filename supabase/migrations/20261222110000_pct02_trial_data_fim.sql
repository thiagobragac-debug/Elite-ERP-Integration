-- PCT-02 · SAAS-05 — teste grátis com data de fim gravada (a mesma data vale no servidor e na tela).
--
-- Antes: o servidor contava 14 dias a partir de `created_at` (e ignorava planos com "porteira"), a tela lia uma
-- coluna que não existe (`tenant.plan`) e nunca mostrava aviso nem muro.
-- Depois: `tenants.trial_ends_at`; `fn_pode_modulo` e a tela leem a mesma coluna.
--
-- Depende da migration 20261222100000 (SAAS-06): a recriação de `fn_pode_modulo` parte da versão dela.
--
-- Cadastro: um gatilho BEFORE INSERT (e na troca de plano para teste) grava `trial_ends_at = now() + 14 dias` quando o plano é de teste e a data não
-- veio preenchida. Cobre `register_new_tenant`, `create_initial_tenant_and_farm`, o painel do dono e qualquer
-- Edge Function, sem reescrever nenhuma delas.

ALTER TABLE public.tenants ADD COLUMN IF NOT EXISTS trial_ends_at timestamptz;

-- Quem já está em teste: mesma data que o servidor já aplicava (criação + 14 dias).
UPDATE public.tenants
   SET trial_ends_at = created_at + interval '14 days'
 WHERE trial_ends_at IS NULL AND plano ILIKE '%trial%' AND created_at IS NOT NULL;

CREATE OR REPLACE FUNCTION public.tenants_define_fim_do_teste()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.trial_ends_at IS NULL AND NEW.plano ILIKE '%trial%' THEN
      NEW.trial_ends_at := COALESCE(NEW.created_at, now()) + interval '14 days';
    END IF;
  -- Cliente que o dono muda para um plano de teste depois do cadastro: novo prazo de 14 dias (a data antiga, de um
  -- teste anterior, venceria na hora). Se o dono já informou a data junto, vale a dele.
  ELSIF NEW.plano ILIKE '%trial%' AND OLD.plano IS DISTINCT FROM NEW.plano
        AND OLD.plano NOT ILIKE '%trial%'
        AND NEW.trial_ends_at IS NOT DISTINCT FROM OLD.trial_ends_at THEN
    NEW.trial_ends_at := now() + interval '14 days';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tenants_define_fim_do_teste ON public.tenants;
CREATE TRIGGER tenants_define_fim_do_teste
  BEFORE INSERT OR UPDATE OF plano ON public.tenants
  FOR EACH ROW EXECUTE FUNCTION public.tenants_define_fim_do_teste();

-- O cliente não estende o próprio teste (PCT-02: + trial_ends_at). Resto igual à versão do SAAS-06.
CREATE OR REPLACE FUNCTION public.tenants_protege_colunas()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
BEGIN
    -- Só vale para chamada direta pela API. SAAS_ADMIN, service_role, migrations e
    -- RPCs SECURITY DEFINER (current_user = dono) passam.
    IF current_user NOT IN ('authenticated', 'anon') THEN
        RETURN NEW;
    END IF;
    IF auth_helpers.is_saas_admin() THEN
        RETURN NEW;
    END IF;
    IF NEW.plano       IS DISTINCT FROM OLD.plano
       OR NEW.status       IS DISTINCT FROM OLD.status
       OR NEW.status_motivo IS DISTINCT FROM OLD.status_motivo
       OR NEW.valid_until  IS DISTINCT FROM OLD.valid_until
       OR NEW.plano_pendente IS DISTINCT FROM OLD.plano_pendente
       OR NEW.trial_ends_at IS DISTINCT FROM OLD.trial_ends_at      -- PCT-02 (SAAS-05)
       OR NEW.is_demo      IS DISTINCT FROM OLD.is_demo
       OR NEW.is_template  IS DISTINCT FROM OLD.is_template
       OR NEW.type         IS DISTINCT FROM OLD.type
       OR NEW.gateway_ids  IS DISTINCT FROM OLD.gateway_ids THEN
        RAISE EXCEPTION 'Plano, status e dados de cobrança só podem ser alterados pela administração da plataforma.'
            USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
END;
$function$;

-- fn_pode_modulo: o fim do teste vem da coluna (e não mais de created_at + 14 dias); sem o teste de "porteira".
-- (versão do SAAS-06; muda só o bloco marcado PCT-02/SAAS-05)
CREATE OR REPLACE FUNCTION public.fn_pode_modulo(p_modulo text, p_acao text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_role      TEXT;
    v_perfil    UUID;
    v_tenant    UUID;
    v_perm      JSONB;
    v_mod       TEXT := lower(p_modulo);
    v_pai       TEXT := split_part(lower(p_modulo), '_', 1);
    v_acao      TEXT := lower(p_acao);
    v_acoes     JSONB;
    v_plano     TEXT;
    v_fim_teste TIMESTAMPTZ;                                       -- PCT-02 (SAAS-05)
    v_status    TEXT;
BEGIN
    SELECT p.role::TEXT, p.perfil_id, p.tenant_id INTO v_role, v_perfil, v_tenant
      FROM profiles p WHERE p.id = auth.uid();
    IF NOT FOUND THEN RETURN FALSE; END IF;

    IF upper(v_role) = 'SAAS_ADMIN' THEN RETURN TRUE; END IF;

    -- Cliente em somente consulta / bloqueado / cancelado e teste vencido: só leitura. admin_* segue liberado.
    IF v_acao <> 'read' AND v_mod NOT LIKE 'admin\_%' AND v_tenant IS NOT NULL THEN
        SELECT t.plano, t.trial_ends_at, t.status INTO v_plano, v_fim_teste, v_status
          FROM tenants t WHERE t.id = v_tenant;
        IF v_status IN ('somente_leitura', 'suspenso', 'cancelado') THEN
            RETURN FALSE;
        END IF;
        IF v_plano ILIKE '%trial%' AND v_fim_teste IS NOT NULL AND now() >= v_fim_teste THEN
            RETURN FALSE;
        END IF;
    END IF;

    IF upper(v_role) IN ('ADMIN', 'ADMINISTRADOR') THEN RETURN TRUE; END IF;

    IF v_perfil IS NULL THEN RETURN FALSE; END IF;
    SELECT u.permissoes INTO v_perm FROM perfis_usuario u WHERE u.id = v_perfil AND u.tenant_id = v_tenant;
    IF v_perm IS NULL THEN RETURN FALSE; END IF;

    IF jsonb_typeof(v_perm) = 'array' THEN
        RETURN EXISTS (
            SELECT 1 FROM jsonb_array_elements_text(v_perm) e(s)
             WHERE lower(e.s) = v_mod OR lower(e.s) = 'all' OR lower(e.s) = v_pai
                OR lower(e.s) = v_mod || '_' || v_acao
        );
    END IF;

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
$function$;

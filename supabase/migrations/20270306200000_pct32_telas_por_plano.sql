-- PCT-32 (SAN-23): fn_pode_modulo passa a conferir, para escrita, se a tela de Pecuária/Bovinocultura consta no plano — SOMENTE para plano
-- que marcar settings.restringir_telas_no_servidor = true. Padrão desligado: comportamento de hoje preservado para todos os planos e tenants.
-- Parte da definição VIVA de 15/12/2026 (com PCT-02 trial/suspenso e EST-26). AVISAR O PCT-04 (permissões): função de permissão de todos os módulos.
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
    v_mods_plano JSONB;
    v_nomes     TEXT[];
    v_tela      TEXT;
    v_cfg       JSONB;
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

        -- EST-26: módulo-pai fora do plano contratado.
        v_nomes := CASE v_pai
            WHEN 'logistica' THEN ARRAY['Estoque']
            WHEN 'compras'   THEN ARRAY['Compra & Cotação', 'Compras & Cotação']
            ELSE NULL END;
        IF v_nomes IS NOT NULL AND v_plano IS NOT NULL THEN
            SELECT s.modules INTO v_mods_plano FROM saas_plans s WHERE s.name = v_plano LIMIT 1;
            IF v_mods_plano IS NOT NULL AND jsonb_typeof(v_mods_plano) = 'array'
               AND jsonb_array_length(v_mods_plano) > 0
               AND NOT (v_mods_plano ?| v_nomes) THEN
                RETURN FALSE;
            END IF;
        END IF;

        -- PCT-32 (SAN-23): tela de Pecuária/Bovinocultura fora do plano. Só vale quando o PLANO marca explicitamente
        -- settings.restringir_telas_no_servidor = true (padrão desligado: ninguém perde o que usa hoje); plano sem lista de
        -- módulos não restringe; a leitura continua liberada (histórico em downgrade).
        v_tela := CASE v_mod
            WHEN 'bovinocultura_sanidade'     THEN 'Sanidade'
            WHEN 'bovinocultura_reproducao'   THEN 'Reprodução'
            WHEN 'bovinocultura_romaneios'    THEN 'Embarques & Romaneios'
            WHEN 'bovinocultura_nutricao'     THEN 'Nutrição'
            WHEN 'bovinocultura_lotes'        THEN 'Lotes'
            WHEN 'bovinocultura_confinamento' THEN 'Confinamento'
            WHEN 'bovinocultura_animais'      THEN 'Animais'
            WHEN 'bovinocultura_pastos'       THEN 'Pastos'
            WHEN 'bovinocultura_pesagem'      THEN 'Pesagens & GMD'
            ELSE NULL END;
        IF v_tela IS NOT NULL AND v_plano IS NOT NULL THEN
            SELECT s.modules, COALESCE(s.settings, '{}'::jsonb) INTO v_mods_plano, v_cfg
              FROM saas_plans s WHERE s.name = v_plano LIMIT 1;
            IF v_mods_plano IS NOT NULL AND jsonb_typeof(v_mods_plano) = 'array'
               AND jsonb_array_length(v_mods_plano) > 0
               AND jsonb_typeof(v_cfg) = 'object'
               AND lower(COALESCE(v_cfg->>'restringir_telas_no_servidor', 'false')) = 'true'
               AND NOT (v_mods_plano ?| ARRAY['Bovinocultura:' || v_tela, 'Pecuária:' || v_tela]) THEN
                RETURN FALSE;
            END IF;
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

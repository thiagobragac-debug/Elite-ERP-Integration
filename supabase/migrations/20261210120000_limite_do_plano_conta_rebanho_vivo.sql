-- Limite de animais do plano: conta o rebanho, não o histórico.
--
-- O plano é vendido em "cabeças" e a tela de Animais compara o limite com o rebanho vivo, mas o
-- servidor contava todo animal não excluído — inclusive VENDIDO, ABATIDO e MORTO. Quem engorda e
-- vende (recria/confinamento) estourava o plano pelo giro: 500 cabeças no pasto, 600 já vendidas
-- no ano, e o cadastro/compra/nascimento passava a ser recusado com o botão habilitado na tela.
-- A única saída era excluir animais vendidos, perdendo rastreabilidade e resultado.
--
-- Regra nova (uma função, usada pelos dois pontos de checagem):
--   conta para o limite = animal não excluído cujo status NÃO é de saída
--   (VENDIDO, ABATIDO, MORTO, DESCARTADO, EXTRAVIADO, TRANSFERIDO, EXCLUIDO).
--   ATIVO, QUARENTENA, EM_EMBARQUE e EM_TRANSITO continuam contando.
--
-- De quebra, fn_animais_vagas (pré-checagem de compra e importação) passa a somar os add-ons de
-- animais, como o gatilho já fazia: antes ela podia recusar uma compra que o gatilho aceitaria.
--
-- As duas funções abaixo partem da definição em produção (lida do banco em 2026-12-07).
--
-- Atenção: NUNCA aplicar com "supabase db push".
-- Aplicar com: npx supabase db query --linked -f <este arquivo>

CREATE OR REPLACE FUNCTION public.fn_animais_no_rebanho(p_tenant_id uuid)
RETURNS integer
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
    SELECT count(*)::int
      FROM public.animais a
     WHERE a.tenant_id = p_tenant_id
       AND a.deleted_at IS NULL
       AND upper(coalesce(a.status, 'ATIVO')) NOT IN
           ('VENDIDO', 'ABATIDO', 'MORTO', 'DESCARTADO', 'EXTRAVIADO', 'TRANSFERIDO', 'EXCLUIDO');
$function$;

COMMENT ON FUNCTION public.fn_animais_no_rebanho(uuid) IS
    'Animais que contam para o limite do plano: não excluídos e fora dos status de saída.';

-- Recebe o tenant por parâmetro e roda como dono: só as funções do servidor podem chamar.
REVOKE ALL ON FUNCTION public.fn_animais_no_rebanho(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.fn_animais_no_rebanho(uuid) FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.enforce_tenant_animal_limit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_limit INT;
    v_count INT;
    v_plano_nome TEXT;
BEGIN
    SELECT plano INTO v_plano_nome FROM public.tenants WHERE id = NEW.tenant_id;
    IF v_plano_nome IS NULL THEN
        RETURN NEW;
    END IF;

    SELECT animals_limit INTO v_limit FROM public.saas_plans WHERE name = v_plano_nome LIMIT 1;
    v_limit := COALESCE(v_limit, 0);

    -- 0 = ilimitado (trial/demo/plano admin/sem plano cadastrado).
    IF v_limit > 0 THEN
        v_limit := v_limit + public.fn_addon_total(NEW.tenant_id, 'animals');
        -- Só o rebanho conta: vendidos, abatidos e mortos ficam no histórico sem ocupar vaga.
        v_count := public.fn_animais_no_rebanho(NEW.tenant_id);
        IF v_count >= v_limit THEN
            RAISE EXCEPTION 'Limite de % animais no rebanho atingido para o plano %. Contrate um add-on ou mude de plano.', v_limit, v_plano_nome;
        END IF;
    END IF;

    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_animais_vagas(p_tenant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_plano  text;
    v_limit  int;
    v_count  int;
BEGIN
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;

    SELECT t.plano INTO v_plano FROM public.tenants t WHERE t.id = p_tenant_id;
    IF v_plano IS NULL THEN
        RETURN jsonb_build_object('ilimitado', true);
    END IF;

    BEGIN
        SELECT sp.animals_limit INTO v_limit FROM public.saas_plans sp WHERE sp.name = v_plano LIMIT 1;
    EXCEPTION WHEN undefined_table OR undefined_column THEN
        v_limit := NULL;
    END;
    -- Mesma regra do gatilho enforce_tenant_animal_limit: sem limite cadastrado ou 0 = ilimitado.
    v_limit := coalesce(v_limit, 0);
    IF v_limit <= 0 THEN
        RETURN jsonb_build_object('ilimitado', true);
    END IF;
    v_limit := v_limit + public.fn_addon_total(p_tenant_id, 'animals');

    v_count := public.fn_animais_no_rebanho(p_tenant_id);

    RETURN jsonb_build_object('limite', v_limit, 'usados', v_count, 'vagas', greatest(v_limit - v_count, 0));
END;
$function$;

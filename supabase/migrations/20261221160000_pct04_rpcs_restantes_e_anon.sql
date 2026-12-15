-- PCT-04 (rodada final): RPCs e tabelas que ainda escapavam da checagem de módulo no servidor.
--
-- 1. ANON: dezenas de funções SECURITY DEFINER do schema public eram executáveis pelo papel anon (EXECUTE herdado
--    de PUBLIC). Várias guardam com "auth.uid() IS NOT NULL AND ..." (a sessão nula é a porta para migrations e
--    jobs), então quem tem só a chave pública (sem login) passava pela guarda: foi confirmado que
--    rpc_delete_health_event executava o corpo sem sessão. Agora só o papel authenticated (e service_role)
--    executa; ficam abertas ao anon apenas register_new_tenant (cadastro logo após o signUp) e check_ip_banned
--    (consultada antes do login).
-- 2. recalcular_custos_animal e rebuild_kardex_fn: chamada direta exige logistica:write; a chamada pelo gatilho
--    (pg_trigger_depth() > 0) segue como antes.
-- 3. get_lotes_estoque e get_saldo_insumos_deposito: leitura exige módulo que consulta estoque.
-- 4. categorias_sistema (e fn_categoria_financeira): escrita só para quem escreve em algum módulo; leitura
--    continua do tenant.

-- Ação em módulo OU em qualquer chave de tela dele (perfil com só bovinocultura_sanidade, frota_manutencao...).
CREATE OR REPLACE FUNCTION public.fn_pode_acao_modulo_ou_tela(p_pai text, p_acao text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_perm jsonb;
    v_pai  text := lower(p_pai);
    v_acao text := lower(p_acao);
BEGIN
    IF public.fn_pode_modulo(p_pai, p_acao) THEN
        RETURN true;
    END IF;
    SELECT u.permissoes INTO v_perm
      FROM public.profiles p
      JOIN public.perfis_usuario u ON u.id = p.perfil_id AND u.tenant_id = p.tenant_id
     WHERE p.id = auth.uid();
    IF v_perm IS NULL THEN
        RETURN false;
    END IF;
    IF jsonb_typeof(v_perm) = 'object' THEN
        RETURN EXISTS (
            SELECT 1 FROM jsonb_each(v_perm) kv
             WHERE left(lower(kv.key), length(v_pai) + 1) = v_pai || '_'
               AND jsonb_typeof(kv.value) = 'array'
               AND EXISTS (SELECT 1 FROM jsonb_array_elements_text(kv.value) e(s) WHERE lower(e.s) = v_acao));
    ELSIF jsonb_typeof(v_perm) = 'array' THEN
        RETURN EXISTS (SELECT 1 FROM jsonb_array_elements_text(v_perm) e(s)
                        WHERE left(lower(e.s), length(v_pai) + 1) = v_pai || '_');
    END IF;
    RETURN false;
END
$function$;

REVOKE EXECUTE ON FUNCTION public.fn_pode_acao_modulo_ou_tela(text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_pode_acao_modulo_ou_tela(text, text) TO authenticated;

-- Quem grava cadastros básicos compartilhados (categorias): escreve em qualquer módulo operacional.
CREATE OR REPLACE FUNCTION public.fn_pode_gravar_cadastro_basico()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT public.fn_pode_acao_modulo_ou_tela('financeiro', 'write')
      OR public.fn_pode_acao_modulo_ou_tela('compras', 'write')
      OR public.fn_pode_acao_modulo_ou_tela('comercial', 'write')
      OR public.fn_pode_acao_modulo_ou_tela('logistica', 'write')
      OR public.fn_pode_acao_modulo_ou_tela('bovinocultura', 'write')
      OR public.fn_pode_acao_modulo_ou_tela('frota', 'write')
$function$;

REVOKE EXECUTE ON FUNCTION public.fn_pode_gravar_cadastro_basico() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_pode_gravar_cadastro_basico() TO authenticated;

CREATE OR REPLACE FUNCTION public.recalcular_custos_animal(p_produto_id uuid, p_data_inicio date, p_novo_custo_medio numeric)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
BEGIN
    IF auth.uid() IS NOT NULL AND pg_trigger_depth() = 0 AND NOT public.fn_pode_modulo('logistica', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para recalcular o custo dos animais.' USING ERRCODE = '42501';
    END IF;
    /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND NOT auth_helpers.is_saas_admin() AND NOT EXISTS (SELECT 1 FROM public.produtos pr WHERE pr.id = p_produto_id AND pr.tenant_id = auth_helpers.get_auth_tenant()) THEN RAISE EXCEPTION 'Acesso Negado: produto de outro tenant.' USING ERRCODE = '42501'; END IF; 
  UPDATE public.custos_animal
  SET
    valor_unitario_aplicado = p_novo_custo_medio,
    valor_total_aplicado    = quantidade_consumida * p_novo_custo_medio
  WHERE produto_id = p_produto_id
    AND data_consumo >= p_data_inicio;

  UPDATE public.sanidade_animais
  SET
    valor_unitario_aplicado = p_novo_custo_medio,
    valor_total_aplicado    = quantidade_dose * p_novo_custo_medio
  WHERE produto_id = p_produto_id
    AND data_aplicacao >= p_data_inicio;
END;
$function$;

CREATE OR REPLACE FUNCTION public.rebuild_kardex_fn(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_estoque_atual numeric := 0;
    v_custo_medio numeric := 0;
    v_nova_quantidade numeric;
    v_origem_custo numeric;
    v_origem_tipo text;
    r RECORD;
BEGIN
    IF auth.uid() IS NOT NULL AND pg_trigger_depth() = 0 AND NOT public.fn_pode_modulo('logistica', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para reconstruir o saldo de estoque.' USING ERRCODE = '42501';
    END IF;
    /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;
    IF p_deposito_id IS NULL THEN
        RETURN;
    END IF;

    FOR r IN
        SELECT id, tipo, quantidade, custo_unitario, origem, observacao
        FROM public.movimentacoes_estoque
        WHERE tenant_id = p_tenant_id
          AND produto_id = p_produto_id
          AND deposito_id = p_deposito_id
        ORDER BY data_movimentacao ASC, created_at ASC
    LOOP
        IF r.tipo = 'ENTRADA' THEN
            v_nova_quantidade := v_estoque_atual + r.quantidade;
            IF v_nova_quantidade > 0 THEN
                v_custo_medio := ((v_estoque_atual * v_custo_medio) + (r.quantidade * COALESCE(r.custo_unitario, 0))) / v_nova_quantidade;
            END IF;
            v_estoque_atual := v_nova_quantidade;

        ELSIF r.tipo IN ('SAIDA', 'CONSUMO') THEN
            v_nova_quantidade := v_estoque_atual - r.quantidade;

            -- Estorno de uma ENTRADA: retira da média o valor que aquela entrada trouxe.
            IF r.tipo = 'SAIDA' AND COALESCE(r.observacao, '') ~ '^estorno_de:[0-9a-fA-F-]{36}$' THEN
                SELECT tipo, COALESCE(custo_unitario, 0)
                  INTO v_origem_tipo, v_origem_custo
                  FROM public.movimentacoes_estoque
                 WHERE id = substring(r.observacao from 12)::uuid
                   AND tenant_id = p_tenant_id;
                IF v_origem_tipo IN ('ENTRADA', 'in') AND v_nova_quantidade > 0 THEN
                    v_custo_medio := GREATEST(
                        ((v_estoque_atual * v_custo_medio) - (r.quantidade * v_origem_custo)) / v_nova_quantidade,
                        0);
                END IF;
            END IF;
            -- Saída comum não muda o custo médio. O custo da linha é definido no INSERT
            -- (fn_movimentacao_prepara); o razão é imutável e NÃO é tocado aqui.
            v_estoque_atual := v_nova_quantidade;
        END IF;
    END LOOP;

    INSERT INTO public.saldos_estoque (tenant_id, produto_id, deposito_id, quantidade, custo_medio, valor_total)
    VALUES (p_tenant_id, p_produto_id, p_deposito_id, v_estoque_atual, v_custo_medio, v_estoque_atual * v_custo_medio)
    ON CONFLICT (produto_id, deposito_id)
    DO UPDATE SET
        quantidade = EXCLUDED.quantidade,
        custo_medio = EXCLUDED.custo_medio,
        valor_total = EXCLUDED.valor_total,
        updated_at = now();

    UPDATE public.produtos
    SET
        estoque_atual = (SELECT SUM(quantidade) FROM public.saldos_estoque WHERE produto_id = p_produto_id),
        custo_medio = COALESCE((
            SELECT SUM(custo_medio * quantidade) / NULLIF(SUM(quantidade), 0)
            FROM public.saldos_estoque
            WHERE produto_id = p_produto_id AND quantidade > 0
        ), custo_medio)
    WHERE id = p_produto_id;

    -- O custo do consumo (sanidade, trato) fica congelado no lançamento: não é reescrito aqui.
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_lotes_estoque(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_produto_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(produto_id uuid, produto_nome text, deposito_id uuid, lote text, validade date, quantidade numeric, dias_para_vencer integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_estoque() THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar lotes de estoque.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.is_saas_admin() THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    RETURN QUERY
    SELECT g.pid, g.pnome, g.did, s.lote, s.validade, s.quantidade,
           CASE WHEN s.validade IS NULL THEN NULL ELSE (s.validade - v_hoje)::int END
      FROM (
            SELECT DISTINCT m.produto_id AS pid, m.deposito_id AS did, p.nome AS pnome
              FROM movimentacoes_estoque m
              JOIN produtos p ON p.id = m.produto_id AND p.deleted_at IS NULL
             WHERE m.tenant_id = p_tenant_id
               AND m.deposito_id IS NOT NULL
               AND COALESCE(m.status, 'CONCLUIDO') = 'CONCLUIDO'
               AND m.deleted_at IS NULL
               AND NULLIF(NULLIF(btrim(m.lote), ''), 'GERAL') IS NOT NULL
               AND (p_fazenda_id IS NULL OR m.fazenda_id = p_fazenda_id)
               AND (p_produto_id IS NULL OR m.produto_id = p_produto_id)
           ) g
     CROSS JOIN LATERAL public.fn_simula_lotes(p_tenant_id, g.pid, g.did) s
     WHERE s.papel = 'SALDO'
     ORDER BY g.pid, g.did, s.validade NULLS LAST, s.lote;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_saldo_insumos_deposito(p_tenant_id uuid, p_deposito_id uuid, p_produto_ids uuid[])
 RETURNS TABLE(produto_id uuid, saldo numeric, unidade text, fator_kg numeric, saldo_kg numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_estoque() THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o saldo de insumos.' USING ERRCODE = '42501';
    END IF;
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    RETURN QUERY
    SELECT
        p.id,
        COALESCE(s.saldo, 0),
        p.unidade_medida,
        public.fn_fator_kg_produto(p.unidade_medida, p.peso_unitario_kg),
        COALESCE(s.saldo, 0) * public.fn_fator_kg_produto(p.unidade_medida, p.peso_unitario_kg)
    FROM produtos p
    LEFT JOIN LATERAL (
        SELECT SUM(
            CASE
                WHEN m.tipo = 'ENTRADA'                      THEN m.quantidade
                WHEN m.tipo = 'AJUSTE' AND m.quantidade > 0  THEN m.quantidade
                WHEN m.tipo = 'SAIDA'                        THEN -m.quantidade
                WHEN m.tipo = 'TRANSFERENCIA'                THEN -m.quantidade
                ELSE 0
            END
        ) AS saldo
        FROM movimentacoes_estoque m
        WHERE m.tenant_id = v_auth_tenant
          AND m.produto_id = p.id
          AND m.deposito_id = p_deposito_id
    ) s ON TRUE
    WHERE p.tenant_id = v_auth_tenant
      AND p.id = ANY (p_produto_ids);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_categoria_financeira(p_tenant uuid, p_nome text, p_cor text DEFAULT '#64748b'::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_id   uuid;
    v_nome text := btrim(coalesce(p_nome, ''));
BEGIN
    IF p_tenant IS NULL OR v_nome = '' THEN
        RETURN NULL;
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant() THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_gravar_cadastro_basico() THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para criar categorias.' USING ERRCODE = '42501';
    END IF;

    SELECT c.id INTO v_id
      FROM categorias_sistema c
     WHERE c.tenant_id = p_tenant AND c.modulo = 'financeiro' AND lower(btrim(c.nome)) = lower(v_nome)
     ORDER BY c.created_at
     LIMIT 1;
    IF v_id IS NOT NULL THEN
        RETURN v_id;
    END IF;

    -- Duas compras simultâneas não criam a categoria em dobro.
    PERFORM pg_advisory_xact_lock(hashtext('categoria_financeira:' || p_tenant::text || ':' || lower(v_nome)));
    SELECT c.id INTO v_id
      FROM categorias_sistema c
     WHERE c.tenant_id = p_tenant AND c.modulo = 'financeiro' AND lower(btrim(c.nome)) = lower(v_nome)
     ORDER BY c.created_at
     LIMIT 1;
    IF v_id IS NULL THEN
        INSERT INTO categorias_sistema (tenant_id, modulo, nome, cor, is_active, tipo_item)
        VALUES (p_tenant, 'financeiro', v_nome, p_cor, true, 'ambos')
        RETURNING id INTO v_id;
    END IF;
    RETURN v_id;
END;
$function$;

-- categorias_sistema: a política única "ALL" dava escrita a qualquer usuário do tenant.
DROP POLICY IF EXISTS strict_global_tenant_isolation ON public.categorias_sistema;
DROP POLICY IF EXISTS categorias_sistema_select ON public.categorias_sistema;
DROP POLICY IF EXISTS categorias_sistema_insert ON public.categorias_sistema;
DROP POLICY IF EXISTS categorias_sistema_update ON public.categorias_sistema;
DROP POLICY IF EXISTS categorias_sistema_delete ON public.categorias_sistema;
CREATE POLICY categorias_sistema_select ON public.categorias_sistema FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
CREATE POLICY categorias_sistema_insert ON public.categorias_sistema FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND (SELECT public.fn_pode_gravar_cadastro_basico())));
CREATE POLICY categorias_sistema_update ON public.categorias_sistema FOR UPDATE TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND (SELECT public.fn_pode_gravar_cadastro_basico())))
    WITH CHECK (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND (SELECT public.fn_pode_gravar_cadastro_basico())));
CREATE POLICY categorias_sistema_delete ON public.categorias_sistema FOR DELETE TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND (SELECT public.fn_pode_gravar_cadastro_basico())));

-- Fecha o anon nas funções SECURITY DEFINER (exceto as duas que o cadastro/login usam sem sessão).
DO $$
DECLARE r record;
BEGIN
    FOR r IN
        SELECT p.oid::regprocedure AS sig
          FROM pg_proc p
         WHERE p.pronamespace = 'public'::regnamespace
           AND p.prokind = 'f'
           AND p.prosecdef
           AND p.prorettype <> 'trigger'::regtype
           AND p.proname NOT IN ('register_new_tenant', 'check_ip_banned')
           AND has_function_privilege('anon', p.oid, 'EXECUTE')
    LOOP
        EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon', r.sig);
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated, service_role', r.sig);
    END LOOP;
END $$;

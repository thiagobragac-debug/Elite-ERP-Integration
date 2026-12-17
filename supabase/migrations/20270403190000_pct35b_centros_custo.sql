-- PCT-35b / FIN-15: centro de custo deixa de ser lista fixa de 5 textos e vira cadastro por tenant.
-- Compatível: o texto gravado em contas_pagar/contas_receber.centro_custo continua valendo (Frota, Estoque e Compras
-- seguem gravando texto); um gatilho liga o texto ao cadastro (centro_custo_id) por `codigo`. Nada existente é reescrito.
-- Tudo NOVO (tabela, colunas, funções): REVOKE de PUBLIC/anon + GRANT a authenticated. Cenário: supabase/tests/cenario_pct35b_centros_custo.sql
CREATE TABLE IF NOT EXISTS public.centros_custo (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id  uuid NOT NULL,
    nome       text NOT NULL CHECK (length(btrim(nome)) BETWEEN 2 AND 80),
    codigo     text NOT NULL,          -- texto gravado nos títulos (legado: 'bovinocultura', 'frota'...)
    tipo       text NOT NULL CHECK (tipo IN ('FAZENDA', 'ATIVIDADE', 'LOTE', 'PASTO', 'MAQUINA', 'ADMINISTRATIVO')),
    ref_id     uuid,
    pai_id     uuid REFERENCES public.centros_custo (id) ON DELETE SET NULL,
    ativo      boolean NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_centros_custo_codigo ON public.centros_custo (tenant_id, lower(codigo));
CREATE UNIQUE INDEX IF NOT EXISTS uq_centros_custo_nome ON public.centros_custo (tenant_id, lower(nome));
ALTER TABLE public.centros_custo ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS centros_custo_select ON public.centros_custo;
CREATE POLICY centros_custo_select ON public.centros_custo FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('financeiro', 'read')));
DROP POLICY IF EXISTS suporte_restringe_super_admin ON public.centros_custo;
CREATE POLICY suporte_restringe_super_admin ON public.centros_custo AS RESTRICTIVE FOR ALL TO authenticated
    USING ((NOT auth_helpers.is_saas_admin()) OR tenant_id = auth_helpers.get_auth_tenant()
           OR tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[]))
    WITH CHECK ((NOT auth_helpers.is_saas_admin()) OR tenant_id = auth_helpers.get_auth_tenant()
           OR tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[]));
REVOKE ALL ON public.centros_custo FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.centros_custo TO authenticated;   -- escrita só pelas funções abaixo

ALTER TABLE public.contas_pagar   ADD COLUMN IF NOT EXISTS centro_custo_id uuid REFERENCES public.centros_custo (id) ON DELETE SET NULL;
ALTER TABLE public.contas_receber ADD COLUMN IF NOT EXISTS centro_custo_id uuid REFERENCES public.centros_custo (id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS idx_contas_pagar_centro   ON public.contas_pagar (tenant_id, centro_custo_id);
CREATE INDEX IF NOT EXISTS idx_contas_receber_centro ON public.contas_receber (tenant_id, centro_custo_id);

-- Os 5 centros que existiam como lista fixa (ATIVIDADE; "administrativo" é do tipo ADMINISTRATIVO) + um por fazenda.
CREATE OR REPLACE FUNCTION public.fn_centros_custo_semear(p_tenant uuid)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $$
    INSERT INTO public.centros_custo (tenant_id, nome, codigo, tipo)
    SELECT p_tenant, v.nome, v.codigo, v.tipo FROM (VALUES
        ('Bovinocultura (lotes / animais)', 'bovinocultura', 'ATIVIDADE'),
        ('Lavoura (talhões / glebas)', 'lavoura', 'ATIVIDADE'),
        ('Frota (tratores / máquinas)', 'frota', 'ATIVIDADE'),
        ('Infraestrutura / manutenção geral', 'infra', 'ATIVIDADE'),
        ('Administrativo', 'administrativo', 'ADMINISTRATIVO')) v(nome, codigo, tipo)
    ON CONFLICT DO NOTHING;
    INSERT INTO public.centros_custo (tenant_id, nome, codigo, tipo, ref_id)
    SELECT p_tenant, 'Fazenda ' || f.nome, 'fazenda:' || f.nome, 'FAZENDA', f.id
      FROM public.fazendas f WHERE f.tenant_id = p_tenant
    ON CONFLICT DO NOTHING;
$$;
REVOKE ALL ON FUNCTION public.fn_centros_custo_semear(uuid) FROM PUBLIC, anon, authenticated;

-- Liga o texto do título ao cadastro: igual ao código; senão o trecho antes de ":" ("Frota: Trator X" => frota).
CREATE OR REPLACE FUNCTION public.fn_titulo_liga_centro_custo()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $$
BEGIN
    IF NEW.centro_custo IS NULL OR btrim(NEW.centro_custo) = '' THEN
        NEW.centro_custo_id := NULL;
        RETURN NEW;
    END IF;
    SELECT c.id INTO NEW.centro_custo_id FROM public.centros_custo c
     WHERE c.tenant_id = NEW.tenant_id
       AND lower(c.codigo) IN (lower(btrim(NEW.centro_custo)), lower(btrim(split_part(NEW.centro_custo, ':', 1))))
     ORDER BY (lower(c.codigo) = lower(btrim(NEW.centro_custo))) DESC LIMIT 1;
    RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.fn_titulo_liga_centro_custo() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS trg_pagar_liga_centro_custo ON public.contas_pagar;
CREATE TRIGGER trg_pagar_liga_centro_custo BEFORE INSERT OR UPDATE OF centro_custo ON public.contas_pagar
    FOR EACH ROW EXECUTE FUNCTION public.fn_titulo_liga_centro_custo();
DROP TRIGGER IF EXISTS trg_receber_liga_centro_custo ON public.contas_receber;
CREATE TRIGGER trg_receber_liga_centro_custo BEFORE INSERT OR UPDATE OF centro_custo ON public.contas_receber
    FOR EACH ROW EXECUTE FUNCTION public.fn_titulo_liga_centro_custo();

-- Lista (semeia o padrão na primeira vez que o tenant usa) --------------------------------------------------------
CREATE OR REPLACE FUNCTION public.financeiro_centros_custo()
 RETURNS TABLE(id uuid, nome text, codigo text, tipo text, ref_id uuid, pai_id uuid, ativo boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_t uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.centros_custo c WHERE c.tenant_id = v_t) THEN
        PERFORM public.fn_centros_custo_semear(v_t);
    END IF;
    RETURN QUERY SELECT c.id, c.nome, c.codigo, c.tipo, c.ref_id, c.pai_id, c.ativo
                   FROM public.centros_custo c WHERE c.tenant_id = v_t ORDER BY c.ativo DESC, c.tipo, c.nome;
END $function$;
REVOKE ALL ON FUNCTION public.financeiro_centros_custo() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_centros_custo() TO authenticated, service_role;

-- Criar / renomear / inativar ---------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.financeiro_salvar_centro_custo(
    p_id uuid, p_nome text, p_tipo text DEFAULT 'ATIVIDADE', p_pai uuid DEFAULT NULL, p_ativo boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_t uuid := auth_helpers.get_tenant_efetivo();
    v_nome text := btrim(COALESCE(p_nome, ''));
    v_id uuid := p_id;
    v_cod text;
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode cadastrar centros de custo.' USING ERRCODE = '42501';
    END IF;
    IF length(v_nome) < 2 THEN RAISE EXCEPTION 'Informe o nome do centro de custo.' USING ERRCODE = '22023'; END IF;
    IF upper(COALESCE(p_tipo, '')) NOT IN ('FAZENDA', 'ATIVIDADE', 'LOTE', 'PASTO', 'MAQUINA', 'ADMINISTRATIVO') THEN
        RAISE EXCEPTION 'Tipo de centro de custo inválido.' USING ERRCODE = '22023';
    END IF;
    IF p_pai IS NOT NULL AND (p_pai = p_id OR NOT EXISTS (SELECT 1 FROM public.centros_custo WHERE id = p_pai AND tenant_id = v_t)) THEN
        RAISE EXCEPTION 'Centro de custo superior inválido.' USING ERRCODE = '22023';
    END IF;
    IF EXISTS (SELECT 1 FROM public.centros_custo WHERE tenant_id = v_t AND lower(nome) = lower(v_nome) AND id IS DISTINCT FROM p_id) THEN
        RAISE EXCEPTION 'Já existe um centro de custo com este nome.' USING ERRCODE = '23505';
    END IF;
    IF p_id IS NULL THEN
        -- o código novo é o próprio nome (é o que a lista grava no título)
        INSERT INTO public.centros_custo (tenant_id, nome, codigo, tipo, pai_id, ativo)
        VALUES (v_t, v_nome, v_nome, upper(p_tipo), p_pai, COALESCE(p_ativo, true)) RETURNING id, codigo INTO v_id, v_cod;
    ELSE
        -- renomear não muda o código: títulos antigos continuam ligados
        UPDATE public.centros_custo SET nome = v_nome, tipo = upper(p_tipo), pai_id = p_pai, ativo = COALESCE(p_ativo, true)
         WHERE id = p_id AND tenant_id = v_t RETURNING codigo INTO v_cod;
        IF NOT FOUND THEN RAISE EXCEPTION 'Centro de custo não encontrado.' USING ERRCODE = '23503'; END IF;
    END IF;
    RETURN jsonb_build_object('id', v_id, 'codigo', v_cod, 'nome', v_nome);
END $function$;
REVOKE ALL ON FUNCTION public.financeiro_salvar_centro_custo(uuid, text, text, uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_salvar_centro_custo(uuid, text, text, uuid, boolean) TO authenticated, service_role;

-- Resultado por centro (realizado = pago/recebido no período; previsto = em aberto com vencimento no período) -------
CREATE OR REPLACE FUNCTION public.financeiro_resultado_por_centro(p_inicio date, p_fim date, p_fazenda uuid DEFAULT NULL)
 RETURNS TABLE(centro_id uuid, centro_nome text, tipo text, receita_realizada numeric, despesa_realizada numeric,
               resultado_realizado numeric, receita_prevista numeric, despesa_prevista numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE v_t uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF p_inicio IS NULL OR p_fim IS NULL OR p_fim < p_inicio THEN
        RAISE EXCEPTION 'Informe o período.' USING ERRCODE = '22023';
    END IF;
    p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);
    RETURN QUERY
    WITH mov AS (
        SELECT cp.centro_custo_id AS cid,
               0::numeric AS rr,
               COALESCE(sum(COALESCE(cp.valor_baixado, cp.valor_total)) FILTER (
                   WHERE cp.status = 'PAGO' AND cp.data_pagamento::date BETWEEN p_inicio AND p_fim), 0) AS dr,
               0::numeric AS rp,
               COALESCE(sum(cp.valor_total) FILTER (
                   WHERE cp.status = 'PENDENTE' AND cp.data_vencimento BETWEEN p_inicio AND p_fim), 0) AS dp
          FROM public.contas_pagar cp
         WHERE cp.tenant_id = v_t AND (p_fazenda IS NULL OR cp.fazenda_id = p_fazenda)
         GROUP BY cp.centro_custo_id
        UNION ALL
        SELECT cr.centro_custo_id,
               COALESCE(sum(COALESCE(cr.valor_baixado, cr.valor_total)) FILTER (
                   WHERE cr.status = 'RECEBIDO' AND cr.data_recebimento::date BETWEEN p_inicio AND p_fim), 0),
               0::numeric,
               COALESCE(sum(cr.valor_total) FILTER (
                   WHERE cr.status = 'PENDENTE' AND cr.data_vencimento BETWEEN p_inicio AND p_fim), 0),
               0::numeric
          FROM public.contas_receber cr
         WHERE cr.tenant_id = v_t AND (p_fazenda IS NULL OR cr.fazenda_id = p_fazenda)
         GROUP BY cr.centro_custo_id
    )
    SELECT m.cid, COALESCE(c.nome, 'Sem centro de custo'), COALESCE(c.tipo, '-'),
           sum(m.rr), sum(m.dr), sum(m.rr) - sum(m.dr), sum(m.rp), sum(m.dp)
      FROM mov m LEFT JOIN public.centros_custo c ON c.id = m.cid
     GROUP BY m.cid, c.nome, c.tipo
    HAVING sum(m.rr) + sum(m.dr) + sum(m.rp) + sum(m.dp) <> 0
     ORDER BY (sum(m.rr) - sum(m.dr)) DESC, 2;
END $function$;
REVOKE ALL ON FUNCTION public.financeiro_resultado_por_centro(date, date, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_resultado_por_centro(date, date, uuid) TO authenticated, service_role;

-- Carga inicial + preenchimento do que já existe -------------------------------------------------------------------
DO $$
DECLARE r record;
BEGIN
    FOR r IN SELECT DISTINCT tenant_id FROM public.fazendas WHERE tenant_id IS NOT NULL LOOP
        PERFORM public.fn_centros_custo_semear(r.tenant_id);
    END LOOP;
END $$;
UPDATE public.contas_pagar t SET centro_custo_id = c.id FROM public.centros_custo c
 WHERE t.centro_custo_id IS NULL AND t.centro_custo IS NOT NULL AND c.tenant_id = t.tenant_id
   AND lower(c.codigo) IN (lower(btrim(t.centro_custo)), lower(btrim(split_part(t.centro_custo, ':', 1))));
UPDATE public.contas_receber t SET centro_custo_id = c.id FROM public.centros_custo c
 WHERE t.centro_custo_id IS NULL AND t.centro_custo IS NOT NULL AND c.tenant_id = t.tenant_id
   AND lower(c.codigo) IN (lower(btrim(t.centro_custo)), lower(btrim(split_part(t.centro_custo, ':', 1))));

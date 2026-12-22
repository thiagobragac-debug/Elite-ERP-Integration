-- FIN-14: contas a pagar recorrentes, linha digitável do boleto (com dígitos verificadores) e prorrogação.

-- ── Linha digitável ─────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_boleto_dv10(p text) RETURNS int
LANGUAGE sql IMMUTABLE STRICT SET search_path TO 'public' AS $$
    SELECT (10 - (sum(x / 10 + x % 10) % 10))::int % 10
      FROM (SELECT substr(reverse(p), i, 1)::int * CASE WHEN i % 2 = 1 THEN 2 ELSE 1 END AS x
              FROM generate_series(1, length(p)) i) s
$$;

-- soma do módulo 11 (pesos 2..9 da direita para a esquerda), devolvendo o resto
CREATE OR REPLACE FUNCTION public.fn_boleto_resto11(p text) RETURNS int
LANGUAGE sql IMMUTABLE STRICT SET search_path TO 'public' AS $$
    SELECT (sum(substr(reverse(p), i, 1)::int * (2 + (i - 1) % 8)) % 11)::int
      FROM generate_series(1, length(p)) i
$$;

CREATE OR REPLACE FUNCTION public.fn_boleto_valido(p text) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE SET search_path TO 'public' AS $$
DECLARE
    d text := regexp_replace(COALESCE(p, ''), '[^0-9]', '', 'g');
    barras text := '';
    bloco text;
    dv int;
    r int;
    i int;
BEGIN
    IF length(d) = 47 THEN
        IF public.fn_boleto_dv10(substr(d, 1, 9)) <> substr(d, 10, 1)::int
           OR public.fn_boleto_dv10(substr(d, 11, 10)) <> substr(d, 21, 1)::int
           OR public.fn_boleto_dv10(substr(d, 22, 10)) <> substr(d, 32, 1)::int THEN
            RETURN false;
        END IF;
        dv := 11 - public.fn_boleto_resto11(substr(d, 1, 4) || substr(d, 34, 14) || substr(d, 5, 5) || substr(d, 11, 10) || substr(d, 22, 10));
        IF dv IN (0, 10, 11) THEN dv := 1; END IF;
        RETURN dv = substr(d, 33, 1)::int;
    ELSIF length(d) = 48 AND left(d, 1) = '8' AND substr(d, 3, 1) IN ('6', '7', '8', '9') THEN
        -- arrecadação (água, luz, impostos): 4 blocos de 11 + DV; 6/7 = módulo 10, 8/9 = módulo 11
        FOR i IN 0..3 LOOP
            bloco := substr(d, i * 12 + 1, 11);
            IF substr(d, 3, 1) IN ('6', '7') THEN
                dv := public.fn_boleto_dv10(bloco);
            ELSE
                r := public.fn_boleto_resto11(bloco);
                dv := CASE WHEN r IN (0, 1) THEN 0 WHEN r = 10 THEN 1 ELSE 11 - r END;
            END IF;
            IF dv <> substr(d, i * 12 + 12, 1)::int THEN RETURN false; END IF;
            barras := barras || bloco;
        END LOOP;
        bloco := substr(barras, 1, 3) || substr(barras, 5);
        IF substr(d, 3, 1) IN ('6', '7') THEN
            dv := public.fn_boleto_dv10(bloco);
        ELSE
            r := public.fn_boleto_resto11(bloco);
            dv := CASE WHEN r IN (0, 1) THEN 0 WHEN r = 10 THEN 1 ELSE 11 - r END;
        END IF;
        RETURN dv = substr(barras, 4, 1)::int;
    END IF;
    RETURN false;
END $$;

-- ── Recorrências ────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.contas_recorrentes (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
    fazenda_id uuid NOT NULL REFERENCES public.fazendas(id) ON DELETE CASCADE,
    fornecedor_id uuid REFERENCES public.parceiros(id) ON DELETE SET NULL,
    categoria_id uuid REFERENCES public.categorias_sistema(id) ON DELETE SET NULL,
    descricao text NOT NULL CHECK (btrim(descricao) <> ''),
    valor numeric(14,2) NOT NULL CHECK (valor > 0),
    metodo_pagamento text,
    centro_custo text,
    unidade text NOT NULL DEFAULT 'MES' CHECK (unidade IN ('DIA', 'SEMANA', 'MES')),
    intervalo int NOT NULL DEFAULT 1 CHECK (intervalo BETWEEN 1 AND 365),
    inicio date NOT NULL,
    fim date CHECK (fim IS NULL OR fim >= inicio),
    reajuste_pct numeric(6,2) NOT NULL DEFAULT 0 CHECK (reajuste_pct BETWEEN -50 AND 100),
    reajuste_meses int NOT NULL DEFAULT 12 CHECK (reajuste_meses BETWEEN 1 AND 60),
    gerado_ate date,
    ativo boolean NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS contas_recorrentes_tenant_idx ON public.contas_recorrentes (tenant_id, ativo);

ALTER TABLE public.contas_recorrentes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.contas_recorrentes FROM anon, authenticated;
GRANT SELECT ON public.contas_recorrentes TO authenticated;
CREATE POLICY contas_recorrentes_select ON public.contas_recorrentes FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant()
           AND public.fn_pode_modulo('financeiro_operacoes', 'read')));
CREATE POLICY restricao_fazenda ON public.contas_recorrentes AS RESTRICTIVE FOR ALL TO authenticated
    USING ((SELECT auth_helpers.fazendas_do_usuario()) IS NULL
           OR fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]));
CREATE POLICY suporte_restringe_super_admin ON public.contas_recorrentes AS RESTRICTIVE FOR ALL TO authenticated
    USING ((NOT (SELECT auth_helpers.is_saas_admin())) OR tenant_id = (SELECT auth_helpers.get_auth_tenant())
           OR tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[]));

ALTER TABLE public.contas_pagar
    ADD COLUMN IF NOT EXISTS recorrencia_id uuid REFERENCES public.contas_recorrentes(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS recorrencia_data date,
    ADD COLUMN IF NOT EXISTS linha_digitavel text;
CREATE UNIQUE INDEX IF NOT EXISTS contas_pagar_recorrencia_uq
    ON public.contas_pagar (recorrencia_id, recorrencia_data) WHERE recorrencia_id IS NOT NULL;
ALTER TABLE public.contas_pagar DROP CONSTRAINT IF EXISTS contas_pagar_linha_digitavel_chk;
ALTER TABLE public.contas_pagar ADD CONSTRAINT contas_pagar_linha_digitavel_chk
    CHECK (linha_digitavel IS NULL OR public.fn_boleto_valido(linha_digitavel));

-- Gera os títulos que vencem até 3 meses à frente. Uso interno (cron e a função abaixo).
CREATE OR REPLACE FUNCTION public.fn_recorrencias_gerar(p_tenant uuid DEFAULT NULL, p_fazendas uuid[] DEFAULT NULL, p_id uuid DEFAULT NULL)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    r public.contas_recorrentes%ROWTYPE;
    v_data date;
    v_limite date := (current_date + interval '3 months')::date;
    v_meses int;
    v_valor numeric;
    v_total int := 0;
    n int;
BEGIN
    FOR r IN
        SELECT c.* FROM public.contas_recorrentes c JOIN public.tenants t ON t.id = c.tenant_id
         WHERE c.ativo
           AND (p_tenant IS NULL OR c.tenant_id = p_tenant)
           AND (p_fazendas IS NULL OR c.fazenda_id = ANY (p_fazendas))
           AND (p_id IS NULL OR c.id = p_id)
           AND COALESCE(t.status, '') NOT IN ('somente_leitura', 'suspenso', 'cancelado')
         FOR UPDATE OF c
    LOOP
        n := 0;
        LOOP
            v_data := CASE r.unidade
                WHEN 'DIA' THEN r.inicio + n * r.intervalo
                WHEN 'SEMANA' THEN r.inicio + n * r.intervalo * 7
                ELSE (r.inicio + make_interval(months => n * r.intervalo))::date END;
            n := n + 1;
            EXIT WHEN v_data > v_limite OR (r.fim IS NOT NULL AND v_data > r.fim) OR n > 2000;
            CONTINUE WHEN r.gerado_ate IS NOT NULL AND v_data <= r.gerado_ate;
            v_meses := (extract(year FROM age(v_data, r.inicio)) * 12 + extract(month FROM age(v_data, r.inicio)))::int;
            v_valor := round(r.valor * power(1 + r.reajuste_pct / 100.0, v_meses / r.reajuste_meses), 2);
            BEGIN
                INSERT INTO public.contas_pagar (tenant_id, fazenda_id, fornecedor_id, categoria_id, descricao, valor_total,
                       data_vencimento, data_emissao, status, metodo_pagamento, centro_custo, recorrencia_id, recorrencia_data)
                VALUES (r.tenant_id, r.fazenda_id, r.fornecedor_id, r.categoria_id,
                        left(r.descricao, 185) || ' (' || to_char(v_data, CASE WHEN r.unidade = 'MES' THEN 'MM/YYYY' ELSE 'DD/MM/YYYY' END) || ')',
                        v_valor, v_data, v_data, 'PENDENTE', r.metodo_pagamento, r.centro_custo, r.id, v_data)
                ON CONFLICT (recorrencia_id, recorrencia_data) WHERE recorrencia_id IS NOT NULL DO NOTHING;
            EXCEPTION WHEN OTHERS THEN
                -- período fechado, alçada etc.: para aqui e tenta de novo na próxima geração
                RAISE WARNING 'Recorrência %: % não gerada (%).', r.id, v_data, SQLERRM;
                EXIT;
            END;
            UPDATE public.contas_recorrentes SET gerado_ate = v_data WHERE id = r.id;
            v_total := v_total + 1;
        END LOOP;
    END LOOP;
    RETURN v_total;
END $function$;
REVOKE ALL ON FUNCTION public.fn_recorrencias_gerar(uuid, uuid[], uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.financeiro_gerar_recorrentes()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_tenant uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RETURN 0;
    END IF;
    RETURN public.fn_recorrencias_gerar(v_tenant, auth_helpers.fazendas_do_usuario(), NULL);
END $function$;
REVOKE ALL ON FUNCTION public.financeiro_gerar_recorrentes() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_gerar_recorrentes() TO authenticated;

CREATE OR REPLACE FUNCTION public.financeiro_salvar_recorrencia(p_id uuid, p_dados jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_fazendas uuid[] := auth_helpers.fazendas_do_usuario();
    v public.contas_recorrentes%ROWTYPE;
    v_ant public.contas_recorrentes%ROWTYPE;
    v_geradas int;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode lançar no Financeiro.' USING ERRCODE = '42501';
    END IF;
    v := jsonb_populate_record(NULL::public.contas_recorrentes, p_dados);
    IF btrim(COALESCE(v.descricao, '')) = '' OR COALESCE(v.valor, 0) <= 0 OR v.inicio IS NULL THEN
        RAISE EXCEPTION 'Informe descrição, valor e primeiro vencimento.' USING ERRCODE = '22023';
    END IF;
    PERFORM 1 FROM public.fazendas WHERE id = v.fazenda_id AND tenant_id = v_tenant;
    IF NOT FOUND OR (v_fazendas IS NOT NULL AND NOT v.fazenda_id = ANY (v_fazendas)) THEN
        RAISE EXCEPTION 'Selecione uma fazenda permitida.' USING ERRCODE = '22023';
    END IF;
    IF v.fornecedor_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.parceiros WHERE id = v.fornecedor_id AND tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Fornecedor inválido.' USING ERRCODE = '22023';
    END IF;
    IF v.categoria_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.categorias_sistema WHERE id = v.categoria_id AND tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Categoria inválida.' USING ERRCODE = '22023';
    END IF;

    IF p_id IS NULL THEN
        IF v.inicio < current_date - 31 THEN
            RAISE EXCEPTION 'O primeiro vencimento não pode ter mais de 31 dias de atraso.' USING ERRCODE = '22023';
        END IF;
        INSERT INTO public.contas_recorrentes (tenant_id, fazenda_id, fornecedor_id, categoria_id, descricao, valor,
               metodo_pagamento, centro_custo, unidade, intervalo, inicio, fim, reajuste_pct, reajuste_meses)
        VALUES (v_tenant, v.fazenda_id, v.fornecedor_id, v.categoria_id, btrim(v.descricao), round(v.valor, 2),
                v.metodo_pagamento, v.centro_custo, COALESCE(v.unidade, 'MES'), COALESCE(v.intervalo, 1), v.inicio, v.fim,
                COALESCE(v.reajuste_pct, 0), COALESCE(v.reajuste_meses, 12))
        RETURNING * INTO v;
    ELSE
        SELECT * INTO v_ant FROM public.contas_recorrentes
         WHERE id = p_id AND tenant_id = v_tenant AND (v_fazendas IS NULL OR fazenda_id = ANY (v_fazendas)) FOR UPDATE;
        IF NOT FOUND THEN RAISE EXCEPTION 'Recorrência não encontrada.' USING ERRCODE = '22023'; END IF;
        -- títulos já gerados não mudam; a regra vale para os próximos. Início e periodicidade ficam fixos.
        UPDATE public.contas_recorrentes SET fazenda_id = v.fazenda_id, fornecedor_id = v.fornecedor_id,
               categoria_id = v.categoria_id, descricao = btrim(v.descricao), valor = round(v.valor, 2),
               metodo_pagamento = v.metodo_pagamento, centro_custo = v.centro_custo, fim = v.fim,
               reajuste_pct = COALESCE(v.reajuste_pct, 0), reajuste_meses = COALESCE(v.reajuste_meses, 12),
               updated_at = now()
         WHERE id = p_id RETURNING * INTO v;
    END IF;
    v_geradas := public.fn_recorrencias_gerar(v_tenant, NULL, v.id);
    PERFORM public.fn_alcada_audita(v_tenant, 'contas_recorrentes', v.id,
            CASE WHEN p_id IS NULL THEN 'INSERT' ELSE 'UPDATE' END, 'Conta recorrente: ' || v.descricao,
            CASE WHEN p_id IS NULL THEN NULL ELSE to_jsonb(v_ant) END, to_jsonb(v));
    RETURN jsonb_build_object('id', v.id, 'geradas', v_geradas);
END $function$;
REVOKE ALL ON FUNCTION public.financeiro_salvar_recorrencia(uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_salvar_recorrencia(uuid, jsonb) TO authenticated;

CREATE OR REPLACE FUNCTION public.financeiro_encerrar_recorrencia(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_fazendas uuid[] := auth_helpers.fazendas_do_usuario();
    v_desc text;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode lançar no Financeiro.' USING ERRCODE = '42501';
    END IF;
    UPDATE public.contas_recorrentes SET ativo = false, updated_at = now()
     WHERE id = p_id AND tenant_id = v_tenant AND (v_fazendas IS NULL OR fazenda_id = ANY (v_fazendas))
    RETURNING descricao INTO v_desc;
    IF NOT FOUND THEN RAISE EXCEPTION 'Recorrência não encontrada.' USING ERRCODE = '22023'; END IF;
    PERFORM public.fn_alcada_audita(v_tenant, 'contas_recorrentes', p_id, 'UPDATE', 'Recorrência encerrada: ' || v_desc, NULL, NULL);
END $function$;
REVOKE ALL ON FUNCTION public.financeiro_encerrar_recorrencia(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_encerrar_recorrencia(uuid) TO authenticated;

-- ── Prorrogação ─────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.contas_pagar_prorrogacoes (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
    conta_pagar_id uuid NOT NULL REFERENCES public.contas_pagar(id) ON DELETE CASCADE,
    vencimento_anterior date NOT NULL,
    vencimento_novo date NOT NULL,
    juros numeric(14,2) NOT NULL DEFAULT 0,
    motivo text NOT NULL,
    user_id uuid,
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS contas_pagar_prorrogacoes_titulo_idx ON public.contas_pagar_prorrogacoes (conta_pagar_id);
ALTER TABLE public.contas_pagar_prorrogacoes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.contas_pagar_prorrogacoes FROM anon, authenticated;
GRANT SELECT ON public.contas_pagar_prorrogacoes TO authenticated;
-- quem enxerga o título (RLS de contas_pagar, com fazenda e suporte) enxerga o histórico dele
CREATE POLICY contas_pagar_prorrogacoes_select ON public.contas_pagar_prorrogacoes FOR SELECT TO authenticated
    USING (EXISTS (SELECT 1 FROM public.contas_pagar c WHERE c.id = conta_pagar_id));

CREATE OR REPLACE FUNCTION public.financeiro_prorrogar_titulo(p_id uuid, p_vencimento date, p_motivo text, p_juros numeric DEFAULT 0)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    t public.contas_pagar%ROWTYPE;
    v_juros numeric := round(COALESCE(p_juros, 0), 2);
    v_motivo text := btrim(COALESCE(p_motivo, ''));
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode alterar títulos no Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF length(v_motivo) < 10 THEN
        RAISE EXCEPTION 'Informe o motivo da prorrogação (mínimo de 10 letras).' USING ERRCODE = '22023';
    END IF;
    SELECT * INTO t FROM public.contas_pagar WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Título não encontrado.' USING ERRCODE = '22023'; END IF;
    IF COALESCE(t.status, 'PENDENTE') <> 'PENDENTE' THEN
        RAISE EXCEPTION 'Só títulos em aberto podem ser prorrogados.' USING ERRCODE = '22023';
    END IF;
    IF p_vencimento IS NULL OR p_vencimento <= t.data_vencimento OR p_vencimento > '2100-12-31' THEN
        RAISE EXCEPTION 'O novo vencimento precisa ser depois do atual.' USING ERRCODE = '22023';
    END IF;
    IF v_juros < 0 THEN RAISE EXCEPTION 'Juros não pode ser negativo.' USING ERRCODE = '22023'; END IF;
    IF v_juros > 0 AND public.fn_titulo_origem('PAGAR', p_id) IS NOT NULL THEN
        RAISE EXCEPTION 'Este título veio de outro módulo: o valor muda pela origem. Prorrogue sem juros.' USING ERRCODE = '22023';
    END IF;

    UPDATE public.contas_pagar SET data_vencimento = p_vencimento, valor_total = valor_total + v_juros WHERE id = p_id;
    INSERT INTO public.contas_pagar_prorrogacoes (tenant_id, conta_pagar_id, vencimento_anterior, vencimento_novo, juros, motivo, user_id)
    VALUES (v_tenant, p_id, t.data_vencimento, p_vencimento, v_juros, v_motivo, auth.uid());
    PERFORM public.fn_alcada_audita(v_tenant, 'contas_pagar', p_id, 'UPDATE', 'Título prorrogado: ' || v_motivo,
            jsonb_build_object('data_vencimento', t.data_vencimento, 'valor_total', t.valor_total),
            jsonb_build_object('data_vencimento', p_vencimento, 'valor_total', t.valor_total + v_juros));
END $function$;
REVOKE ALL ON FUNCTION public.financeiro_prorrogar_titulo(uuid, date, text, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_prorrogar_titulo(uuid, date, text, numeric) TO authenticated;

-- geração diária (além da geração ao abrir Contas a Pagar)
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
        PERFORM cron.schedule('financeiro-recorrencias', '20 4 * * *', 'SELECT public.fn_recorrencias_gerar()');
    END IF;
END $$;

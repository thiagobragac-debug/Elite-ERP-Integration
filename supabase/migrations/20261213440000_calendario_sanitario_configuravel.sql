-- =============================================================================
-- Calendário sanitário CONFIGURÁVEL (2026-12-13)
--
-- O sistema NÃO traz calendário oficial: a obrigatoriedade varia por estado e muda (aftosa, brucelose,
-- PNIB). Cada fazenda/veterinário cadastra o que vale para ela; a tabela nasce vazia.
--
-- Cada item diz: qual manejo (texto que deve aparecer no título do manejo sanitário), para quem
-- (categoria e/ou sexo, faixa de idade em meses) e de quanto em quanto tempo (intervalo; vazio = dose única).
-- sanidade_calendario_pendencias() cruza com o que foi REALIZADO e devolve o que está vencido, a vencer
-- ou nunca feito. Só avisa: não bloqueia nenhuma operação.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

CREATE TABLE IF NOT EXISTS public.calendario_sanitario (
    id              uuid         NOT NULL DEFAULT gen_random_uuid(),
    tenant_id       uuid         NOT NULL,
    nome            text         NOT NULL,
    -- trecho que deve aparecer no título do manejo (sem diferenciar maiúsculas): "brucelose", "clostrid"...
    titulo_busca    text         NOT NULL,
    categoria       text,
    sexo            text,
    idade_min_meses integer      NOT NULL DEFAULT 0,
    idade_max_meses integer,
    intervalo_dias  integer,
    obrigatoria     boolean      NOT NULL DEFAULT false,
    ativo           boolean      NOT NULL DEFAULT true,
    observacao      text,
    created_at      timestamptz  NOT NULL DEFAULT now(),
    CONSTRAINT calendario_sanitario_pkey PRIMARY KEY (id),
    CONSTRAINT calendario_sanitario_tenant_fkey FOREIGN KEY (tenant_id) REFERENCES public.tenants(id) ON DELETE CASCADE,
    CONSTRAINT calendario_sanitario_nome_check CHECK (length(btrim(nome)) > 0),
    CONSTRAINT calendario_sanitario_busca_check CHECK (length(btrim(titulo_busca)) > 1),
    CONSTRAINT calendario_sanitario_sexo_check CHECK (sexo IS NULL OR sexo IN ('M', 'F')),
    CONSTRAINT calendario_sanitario_idade_check CHECK (
        idade_min_meses >= 0 AND (idade_max_meses IS NULL OR idade_max_meses >= idade_min_meses)),
    CONSTRAINT calendario_sanitario_intervalo_check CHECK (intervalo_dias IS NULL OR intervalo_dias BETWEEN 1 AND 3650)
);
CREATE UNIQUE INDEX IF NOT EXISTS ux_calendario_sanitario_nome ON public.calendario_sanitario (tenant_id, lower(btrim(nome)));

ALTER TABLE public.calendario_sanitario ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.calendario_sanitario TO authenticated;
GRANT ALL ON public.calendario_sanitario TO service_role;

DROP POLICY IF EXISTS calendario_sanitario_select ON public.calendario_sanitario;
DROP POLICY IF EXISTS calendario_sanitario_insert ON public.calendario_sanitario;
DROP POLICY IF EXISTS calendario_sanitario_update ON public.calendario_sanitario;
DROP POLICY IF EXISTS calendario_sanitario_delete ON public.calendario_sanitario;

CREATE POLICY calendario_sanitario_select ON public.calendario_sanitario FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
CREATE POLICY calendario_sanitario_insert ON public.calendario_sanitario FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('bovinocultura', 'write')));
CREATE POLICY calendario_sanitario_update ON public.calendario_sanitario FOR UPDATE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('bovinocultura', 'write')))
    WITH CHECK (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('bovinocultura', 'write')));
CREATE POLICY calendario_sanitario_delete ON public.calendario_sanitario FOR DELETE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('bovinocultura', 'delete')));

-- ─── Pendências: o que está vencido, a vencer ou nunca feito ─────────────────────
-- situacao: NUNCA (na faixa de idade e sem registro), VENCIDA, A_VENCER (dentro de p_dias_aviso dias).
-- Animal sem data de nascimento só entra em itens SEM faixa de idade (não dá para saber a idade).
-- Aplicação em lote (manejo sem animal, só lote_id) vale para os animais ATIVOS daquele lote.
CREATE OR REPLACE FUNCTION public.sanidade_calendario_pendencias(p_dias_aviso integer DEFAULT 30)
RETURNS TABLE (item_id uuid, item_nome text, obrigatoria boolean, animal_id uuid, brinco text, lote_id uuid,
               ultima_aplicacao date, vencimento date, situacao text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a sanidade.' USING ERRCODE = '42501';
    END IF;
    p_dias_aviso := GREATEST(0, LEAST(COALESCE(p_dias_aviso, 30), 365));

    RETURN QUERY
    WITH base AS (
        SELECT c.id AS cid, c.nome, c.obrigatoria AS obrig, c.intervalo_dias, c.idade_min_meses, c.idade_max_meses,
               a.id AS aid, a.brinco AS br, a.lote_id AS lid, a.data_nascimento,
               CASE WHEN a.data_nascimento IS NULL THEN NULL
                    ELSE (extract(year FROM age(v_hoje, a.data_nascimento)) * 12
                          + extract(month FROM age(v_hoje, a.data_nascimento)))::int END AS idade_meses,
               (SELECT max(s.data_manejo)::date FROM sanidade s
                 WHERE s.tenant_id = v_tenant AND s.deleted_at IS NULL AND upper(s.status) = 'REALIZADO'
                   AND (s.animal_id = a.id OR (s.animal_id IS NULL AND s.lote_id IS NOT NULL AND s.lote_id = a.lote_id))
                   AND lower(COALESCE(s.titulo, '')) LIKE '%' || lower(btrim(c.titulo_busca)) || '%') AS ultima
          FROM calendario_sanitario c
          JOIN animais a ON a.tenant_id = c.tenant_id AND a.deleted_at IS NULL AND upper(COALESCE(a.status, '')) = 'ATIVO'
         WHERE c.tenant_id = v_tenant AND c.ativo
           AND (c.categoria IS NULL OR lower(a.categoria::text) = lower(c.categoria))
           AND (c.sexo IS NULL OR upper(left(COALESCE(a.sexo::text, ''), 1)) = c.sexo)
    ), calc AS (
        SELECT b.*,
               CASE WHEN b.ultima IS NOT NULL AND b.intervalo_dias IS NOT NULL THEN b.ultima + b.intervalo_dias END AS venc,
               (b.idade_min_meses = 0 AND b.idade_max_meses IS NULL) AS sem_faixa
          FROM base b
    )
    SELECT k.cid, k.nome, k.obrig, k.aid, k.br, k.lid, k.ultima,
           CASE WHEN k.ultima IS NULL AND k.data_nascimento IS NOT NULL
                THEN (k.data_nascimento + make_interval(months => k.idade_min_meses))::date
                ELSE k.venc END,
           CASE WHEN k.ultima IS NULL THEN 'NUNCA'
                WHEN k.venc < v_hoje THEN 'VENCIDA'
                ELSE 'A_VENCER' END
      FROM calc k
     WHERE CASE
             WHEN k.ultima IS NULL THEN
                  (k.sem_faixa OR (k.idade_meses IS NOT NULL AND k.idade_meses >= k.idade_min_meses
                                   AND (k.idade_max_meses IS NULL OR k.idade_meses <= k.idade_max_meses)))
             WHEN k.venc IS NULL THEN FALSE            -- dose única já feita
             ELSE k.venc <= v_hoje + p_dias_aviso
           END
     ORDER BY k.obrig DESC, 9, 8 NULLS LAST;
END $$;

REVOKE ALL ON FUNCTION public.sanidade_calendario_pendencias(integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.sanidade_calendario_pendencias(integer) TO authenticated;

NOTIFY pgrst, 'reload schema';

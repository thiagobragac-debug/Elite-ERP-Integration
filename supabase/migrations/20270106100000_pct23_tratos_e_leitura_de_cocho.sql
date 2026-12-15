-- PCT-23 (NUT-02): cabeçalho do trato (número/horário, previsto, fornecido, sobra) e leitura de cocho por lote e dia.
--  * tratos: 1 linha por lote (ou animal) e trato. Os tratos antigos e a chave estrangeira entram na 20270106110000,
--    junto com o apply_nutrition_feed que grava aqui (antes disso a chave recusaria lançamentos).
--  * leituras_cocho: 1 nota por lote e dia, com o ajuste (%) que vale para o próximo trato.
--  * escrita só pelas funções abaixo (e por apply_nutrition_feed); a tela só lê.
-- sobra_kg NULL = sobra não pesada (diferente de zero). Sobra é descarte: não volta ao estoque nem abate custo.

CREATE TABLE IF NOT EXISTS public.tratos (
    id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id     uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
    fazenda_id    uuid REFERENCES public.fazendas(id),
    lote_id       uuid REFERENCES public.lotes(id) ON DELETE SET NULL,
    animal_id     uuid REFERENCES public.animais(id) ON DELETE SET NULL,
    dieta_id      uuid REFERENCES public.dietas(id) ON DELETE SET NULL,
    deposito_id   uuid REFERENCES public.depositos(id) ON DELETE SET NULL,
    data          date NOT NULL,
    numero_trato  smallint CHECK (numero_trato BETWEEN 1 AND 6),
    tratos_no_dia smallint CHECK (tratos_no_dia BETWEEN 1 AND 6),
    horario       time,
    previsto_kg   numeric CHECK (previsto_kg > 0),
    fornecido_kg  numeric NOT NULL CHECK (fornecido_kg >= 0),
    sobra_kg      numeric CHECK (sobra_kg >= 0),
    cabecas       integer,
    valor_total   numeric NOT NULL DEFAULT 0,
    observacao    text,
    created_by    uuid DEFAULT auth.uid(),
    created_at    timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT tratos_sobra_ate_o_fornecido CHECK (sobra_kg IS NULL OR sobra_kg <= fornecido_kg)
);
CREATE INDEX IF NOT EXISTS idx_tratos_lote_data ON public.tratos (tenant_id, lote_id, data DESC);
CREATE INDEX IF NOT EXISTS idx_tratos_data ON public.tratos (tenant_id, data DESC);

CREATE TABLE IF NOT EXISTS public.leituras_cocho (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id      uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
    fazenda_id     uuid REFERENCES public.fazendas(id),
    lote_id        uuid NOT NULL REFERENCES public.lotes(id) ON DELETE CASCADE,
    data           date NOT NULL,
    nota           smallint NOT NULL CHECK (nota BETWEEN -1 AND 4),
    ajuste_pct     numeric NOT NULL DEFAULT 0 CHECK (ajuste_pct BETWEEN -50 AND 50),
    observacao     text,
    registrada_por uuid DEFAULT auth.uid(),
    registrada_em  timestamptz NOT NULL DEFAULT now(),
    created_at     timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT leituras_cocho_uma_por_dia UNIQUE (tenant_id, lote_id, data)
);

-- Permissões: leitura do próprio cliente (com restrição de fazenda e de suporte); escrita só por função.
ALTER TABLE public.tratos ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.leituras_cocho ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.tratos, public.leituras_cocho FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.tratos, public.leituras_cocho TO authenticated;
GRANT ALL ON public.tratos, public.leituras_cocho TO service_role;

DO $$
DECLARE t text;
BEGIN
    FOREACH t IN ARRAY ARRAY['tratos', 'leituras_cocho'] LOOP
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_select', t);
        EXECUTE format($p$CREATE POLICY %I ON public.%I FOR SELECT TO authenticated
            USING ((tenant_id = auth_helpers.get_auth_tenant()) OR auth_helpers.is_saas_admin())$p$, t || '_select', t);
        EXECUTE format('DROP POLICY IF EXISTS restricao_fazenda ON public.%I', t);
        EXECUTE format($p$CREATE POLICY restricao_fazenda ON public.%I AS RESTRICTIVE FOR ALL
            USING ((fazenda_id IS NULL) OR ((SELECT auth_helpers.fazendas_do_usuario()) IS NULL)
                   OR (fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[])))
            WITH CHECK ((fazenda_id IS NULL) OR ((SELECT auth_helpers.fazendas_do_usuario()) IS NULL)
                   OR (fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[])))$p$, t);
        EXECUTE format('DROP POLICY IF EXISTS suporte_restringe_super_admin ON public.%I', t);
        EXECUTE format($p$CREATE POLICY suporte_restringe_super_admin ON public.%I AS RESTRICTIVE FOR ALL
            USING ((NOT (SELECT auth_helpers.is_saas_admin())) OR (tenant_id = (SELECT auth_helpers.get_auth_tenant()))
                   OR (tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[])))
            WITH CHECK ((NOT (SELECT auth_helpers.is_saas_admin())) OR (tenant_id = (SELECT auth_helpers.get_auth_tenant()))
                   OR (tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[])))$p$, t);
        EXECUTE format('DROP TRIGGER IF EXISTS a00_restricao_fazenda ON public.%I', t);
        EXECUTE format('CREATE TRIGGER a00_restricao_fazenda BEFORE INSERT OR DELETE OR UPDATE ON public.%I
                        FOR EACH ROW EXECUTE FUNCTION public.fn_restricao_fazenda_gatilho()', t);
        EXECUTE format('DROP TRIGGER IF EXISTS tr_audit_elite ON public.%I', t);
        EXECUTE format('CREATE TRIGGER tr_audit_elite AFTER INSERT OR DELETE OR UPDATE ON public.%I
                        FOR EACH ROW EXECUTE FUNCTION public.process_audit_log()', t);
    END LOOP;
END $$;

-- Animais do lote que recebem o trato. Ponto único: o lançamento e a leitura de cocho contam as mesmas cabeças.
CREATE OR REPLACE FUNCTION public.fn_trato_animais_do_lote(p_tenant_id uuid, p_lote_id uuid)
 RETURNS uuid[]
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
    SELECT COALESCE(array_agg(a.id), ARRAY[]::uuid[])
      FROM public.animais a
     WHERE a.lote_id = p_lote_id
       AND a.tenant_id = p_tenant_id
       AND UPPER(a.status) IN ('ATIVO', 'QUARENTENA')          -- PCT-13 (NUT-01): quarentena também come
       AND a.deleted_at IS NULL
       AND NOT EXISTS (SELECT 1 FROM public.lotes_compra c     -- comprado que ainda não chegou não recebe trato
                        WHERE c.id = a.lote_compra_id AND UPPER(c.status) IN ('PENDENTE', 'EM_TRANSITO'))
$function$;

-- Nota de cocho do lote no dia (grava por cima se já houver).
CREATE OR REPLACE FUNCTION public.registrar_leitura_cocho(
    p_tenant_id uuid, p_lote_id uuid, p_data date, p_nota integer, p_ajuste_pct numeric, p_observacao text DEFAULT NULL)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_fazenda uuid;
    v_id      uuid;
BEGIN
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_nutricao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar leitura de cocho.' USING ERRCODE = '42501';
    END IF;
    SELECT l.fazenda_id INTO v_fazenda FROM lotes l
     WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id AND l.deleted_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Lote não encontrado.';
    END IF;
    PERFORM auth_helpers.exige_fazenda(v_fazenda);
    IF p_data IS NULL OR p_data > (timezone('America/Sao_Paulo', now()))::date THEN
        RAISE EXCEPTION 'A data da leitura de cocho não pode estar no futuro.';
    END IF;
    IF p_nota IS NULL OR p_nota NOT BETWEEN -1 AND 4 THEN
        RAISE EXCEPTION 'Escolha a nota do cocho (de -1 a 4).';
    END IF;
    IF COALESCE(p_ajuste_pct, 0) NOT BETWEEN -50 AND 50 THEN
        RAISE EXCEPTION 'O ajuste do próximo trato deve ficar entre -50%% e +50%%.';
    END IF;

    INSERT INTO leituras_cocho (tenant_id, fazenda_id, lote_id, data, nota, ajuste_pct, observacao)
    VALUES (p_tenant_id, v_fazenda, p_lote_id, p_data, p_nota, COALESCE(p_ajuste_pct, 0), NULLIF(btrim(p_observacao), ''))
    ON CONFLICT (tenant_id, lote_id, data) DO UPDATE
       SET nota = EXCLUDED.nota, ajuste_pct = EXCLUDED.ajuste_pct, observacao = EXCLUDED.observacao,
           registrada_por = auth.uid(), registrada_em = now()
    RETURNING id INTO v_id;
    RETURN v_id;
END;
$function$;

-- Sobra pesada no cocho. Só registra o consumo real: não devolve estoque e não muda o custo (sobra é perda).
CREATE OR REPLACE FUNCTION public.registrar_sobra_trato(p_tenant_id uuid, p_trato_id uuid, p_sobra_kg numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    t public.tratos%ROWTYPE;
BEGIN
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_nutricao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar sobra de cocho.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO t FROM tratos WHERE id = p_trato_id AND tenant_id = p_tenant_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Trato não encontrado ou já estornado.';
    END IF;
    PERFORM auth_helpers.exige_fazenda(t.fazenda_id);
    IF p_sobra_kg < 0 OR p_sobra_kg > t.fornecido_kg THEN
        RAISE EXCEPTION 'A sobra deve ficar entre 0 e % kg (o que foi fornecido neste trato).', round(t.fornecido_kg, 1);
    END IF;
    UPDATE tratos SET sobra_kg = p_sobra_kg WHERE id = t.id;      -- NULL limpa a sobra lançada por engano
    RETURN jsonb_build_object('trato_id', t.id, 'fornecido_kg', t.fornecido_kg, 'sobra_kg', p_sobra_kg,
                              'consumo_kg', t.fornecido_kg - COALESCE(p_sobra_kg, 0));
END;
$function$;

-- Quadro de cocho do dia: por lote, cabeças, último dia tratado (base), leitura que ainda vale, trato de hoje e sobra.
-- Sal mineral fica fora: não há leitura de cocho de suplemento de consumo livre.
CREATE OR REPLACE FUNCTION public.get_cocho_dia(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL, p_data date DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_dia   date := COALESCE(p_data, (timezone('America/Sao_Paulo', now()))::date);
    v_lotes jsonb;
    v_res   jsonb;
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_nutricao', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a nutrição.' USING ERRCODE = '42501';
    END IF;

    WITH tr AS (
        SELECT t.* FROM tratos t LEFT JOIN dietas d ON d.id = t.dieta_id
         WHERE t.tenant_id = p_tenant_id AND t.lote_id IS NOT NULL
           AND t.data BETWEEN v_dia - 7 AND v_dia
           AND COALESCE(d.tipo, '') <> 'Sal Mineral'
    )
    SELECT jsonb_agg(x.j ORDER BY x.confinado DESC, x.nome) INTO v_lotes
      FROM (
        SELECT l.nome, c.confinado,
               jsonb_build_object(
                   'lote_id', l.id, 'nome', l.nome, 'confinado', c.confinado,
                   'cabecas', cardinality(an.ids), 'peso_medio', pm.peso,
                   'base', b.j, 'leitura', lv.j, 'leitura_do_dia', ld.j,
                   'em_manejo_de_cocho', EXISTS (SELECT 1 FROM leituras_cocho q WHERE q.tenant_id = p_tenant_id
                                                    AND q.lote_id = l.id AND q.data BETWEEN v_dia - 7 AND v_dia),
                   'hoje', h.j, 'ultimo_trato', ut.j
               ) AS j
          FROM lotes l
          CROSS JOIN LATERAL (SELECT public.fn_trato_animais_do_lote(p_tenant_id, l.id) AS ids) an
          CROSS JOIN LATERAL (SELECT public.fn_fase_custo_em(p_tenant_id, l.id, v_dia) = 'CONFINAMENTO' AS confinado) c
          LEFT JOIN LATERAL (SELECT round(avg(a.peso_atual) FILTER (WHERE a.peso_atual > 0), 1) AS peso
                               FROM animais a WHERE a.id = ANY (an.ids)) pm ON true
          -- base: a dieta com mais kg no último dia tratado ANTES do dia pedido (até 3 dias atrás)
          LEFT JOIN LATERAL (
              SELECT t.data, max(t.created_at) AS lancado_em,
                     jsonb_build_object('data', t.data, 'dieta_id', t.dieta_id, 'fornecido_kg', sum(t.fornecido_kg),
                                        'sobra_kg', sum(t.sobra_kg), 'cabecas', max(t.cabecas), 'tratos', count(*),
                                        'tratos_no_dia', COALESCE(max(t.tratos_no_dia), count(*))) AS j
                FROM tr t WHERE t.lote_id = l.id AND t.data < v_dia AND t.data >= v_dia - 3
               GROUP BY t.data, t.dieta_id ORDER BY t.data DESC, sum(t.fornecido_kg) DESC LIMIT 1) b ON true
          -- leitura que ainda não virou trato: posterior ao último trato do dia-base
          LEFT JOIN LATERAL (
              SELECT jsonb_build_object('data', q.data, 'nota', q.nota, 'ajuste_pct', q.ajuste_pct) AS j
                FROM leituras_cocho q
               WHERE q.tenant_id = p_tenant_id AND q.lote_id = l.id AND q.data BETWEEN v_dia - 3 AND v_dia
                 AND (b.data IS NULL OR q.data > b.data OR (q.data = b.data AND q.registrada_em > b.lancado_em))
               ORDER BY q.data DESC LIMIT 1) lv ON true
          LEFT JOIN LATERAL (
              SELECT jsonb_build_object('nota', q.nota, 'ajuste_pct', q.ajuste_pct, 'observacao', q.observacao) AS j
                FROM leituras_cocho q WHERE q.tenant_id = p_tenant_id AND q.lote_id = l.id AND q.data = v_dia) ld ON true
          LEFT JOIN LATERAL (
              SELECT jsonb_build_object('tratos', count(*),
                                        'numeros', COALESCE(jsonb_agg(t.numero_trato) FILTER (WHERE t.numero_trato IS NOT NULL), '[]'::jsonb),
                                        'previsto_kg', sum(t.previsto_kg), 'fornecido_kg', COALESCE(sum(t.fornecido_kg), 0),
                                        'fornecido_com_previsto_kg', sum(t.fornecido_kg) FILTER (WHERE t.previsto_kg IS NOT NULL)) AS j
                FROM tr t WHERE t.lote_id = l.id AND t.data = v_dia) h ON true
          LEFT JOIN LATERAL (
              SELECT jsonb_build_object('trato_id', t.id, 'data', t.data, 'numero_trato', t.numero_trato,
                                        'fornecido_kg', t.fornecido_kg, 'sobra_kg', t.sobra_kg) AS j
                FROM tr t WHERE t.lote_id = l.id
               ORDER BY t.data DESC, t.numero_trato DESC NULLS LAST, t.created_at DESC LIMIT 1) ut ON true
         WHERE l.tenant_id = p_tenant_id AND l.deleted_at IS NULL AND UPPER(l.status) = 'ATIVO'
           AND (p_fazenda_id IS NULL OR l.fazenda_id = p_fazenda_id)
           AND cardinality(an.ids) > 0
      ) x;

    -- Eficiência do trato (7 dias): só tratos com previsto. Sobra: só tratos em que ela foi pesada.
    SELECT jsonb_build_object(
               'previsto_kg', COALESCE(sum(t.previsto_kg), 0),
               'fornecido_kg', COALESCE(sum(t.fornecido_kg) FILTER (WHERE t.previsto_kg IS NOT NULL), 0),
               'eficiencia_pct', round(100 * sum(t.fornecido_kg) FILTER (WHERE t.previsto_kg IS NOT NULL) / NULLIF(sum(t.previsto_kg), 0), 1),
               'sobra_pct', round(100 * sum(t.sobra_kg) / NULLIF(sum(t.fornecido_kg) FILTER (WHERE t.sobra_kg IS NOT NULL), 0), 1))
      INTO v_res
      FROM tratos t
     WHERE t.tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR t.fazenda_id = p_fazenda_id)
       AND t.data BETWEEN v_dia - 6 AND v_dia;

    RETURN jsonb_build_object('data', v_dia, 'resumo', v_res, 'lotes', COALESCE(v_lotes, '[]'::jsonb));
END;
$function$;

REVOKE ALL ON FUNCTION public.fn_trato_animais_do_lote(uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.registrar_leitura_cocho(uuid, uuid, date, integer, numeric, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.registrar_sobra_trato(uuid, uuid, numeric) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_cocho_dia(uuid, uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_leitura_cocho(uuid, uuid, date, integer, numeric, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.registrar_sobra_trato(uuid, uuid, numeric) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_cocho_dia(uuid, uuid, date) TO authenticated, service_role;
NOTIFY pgrst, 'reload schema';

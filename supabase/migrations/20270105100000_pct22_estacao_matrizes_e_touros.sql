-- ============================================================================
-- PCT-22 / REP-02 — Estação de monta com matrizes expostas, lotes e touros
-- ----------------------------------------------------------------------------
-- Até aqui "vaca exposta" era deduzida do evento de cobertura: a fêmea posta com o touro a campo,
-- sem cobertura vista, ficava fora do denominador e a taxa de prenhez saía inflada.
--   1) estacao_monta_matrizes: quem foi exposta, quando entrou e saiu, de que lote.
--   2) estacao_monta_touros: touro (cadastrado ou só identificado), lote e período.
--   3) RPCs para incluir lote/matriz, retirar matriz, salvar e excluir touro (única via de escrita).
--   4) IATF/Monta concluída dentro da janela inclui a matriz sozinha (gatilho no evento, vale para
--      formulário, lote, protocolo e fila offline). Apagar a cobertura desfaz a inclusão automática.
-- Idempotente.
-- ============================================================================

ALTER TABLE public.estacoes_monta ADD COLUMN IF NOT EXISTS meta_desmama_pct numeric;
ALTER TABLE public.estacoes_monta DROP CONSTRAINT IF EXISTS estacoes_monta_meta_desmama_pct_check;
ALTER TABLE public.estacoes_monta ADD CONSTRAINT estacoes_monta_meta_desmama_pct_check
    CHECK (meta_desmama_pct IS NULL OR (meta_desmama_pct >= 0 AND meta_desmama_pct <= 100));

CREATE TABLE IF NOT EXISTS public.estacao_monta_matrizes (
    id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id            uuid NOT NULL REFERENCES public.tenants(id),
    fazenda_id           uuid NOT NULL REFERENCES public.fazendas(id),
    estacao_id           uuid NOT NULL REFERENCES public.estacoes_monta(id) ON DELETE CASCADE,
    animal_id            uuid NOT NULL REFERENCES public.animais(id) ON DELETE CASCADE,
    lote_id_na_entrada   uuid REFERENCES public.lotes(id) ON DELETE SET NULL,
    categoria_na_entrada text,
    data_entrada         date NOT NULL,
    data_saida           date,
    motivo_saida         text,
    origem               text NOT NULL DEFAULT 'INDIVIDUAL',
    created_at           timestamptz NOT NULL DEFAULT now(),
    created_by           uuid DEFAULT auth.uid(),
    CONSTRAINT estacao_monta_matrizes_unica UNIQUE (estacao_id, animal_id),
    CONSTRAINT estacao_monta_matrizes_origem CHECK (origem IN ('LOTE', 'INDIVIDUAL', 'COBERTURA', 'PROTOCOLO')),
    CONSTRAINT estacao_monta_matrizes_saida CHECK (data_saida IS NULL OR data_saida >= data_entrada)
);
CREATE INDEX IF NOT EXISTS idx_estacao_matrizes_animal ON public.estacao_monta_matrizes (animal_id);
CREATE INDEX IF NOT EXISTS idx_estacao_matrizes_tenant ON public.estacao_monta_matrizes (tenant_id, fazenda_id);

CREATE TABLE IF NOT EXISTS public.estacao_monta_touros (
    id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id     uuid NOT NULL REFERENCES public.tenants(id),
    fazenda_id    uuid NOT NULL REFERENCES public.fazendas(id),
    estacao_id    uuid NOT NULL REFERENCES public.estacoes_monta(id) ON DELETE CASCADE,
    animal_id     uuid REFERENCES public.animais(id) ON DELETE SET NULL,
    identificacao text NOT NULL,
    lote_id       uuid REFERENCES public.lotes(id) ON DELETE SET NULL,
    data_entrada  date NOT NULL,
    data_saida    date,
    created_at    timestamptz NOT NULL DEFAULT now(),
    created_by    uuid DEFAULT auth.uid(),
    CONSTRAINT estacao_monta_touros_identificacao CHECK (length(btrim(identificacao)) BETWEEN 1 AND 80),
    CONSTRAINT estacao_monta_touros_saida CHECK (data_saida IS NULL OR data_saida >= data_entrada)
);
CREATE INDEX IF NOT EXISTS idx_estacao_touros_estacao ON public.estacao_monta_touros (estacao_id);
CREATE INDEX IF NOT EXISTS idx_estacao_touros_tenant ON public.estacao_monta_touros (tenant_id, fazenda_id);

-- Leitura pelo tenant e pelas fazendas do usuário; escrita só pelas RPCs abaixo.
DO $rls$
DECLARE t text;
BEGIN
    FOREACH t IN ARRAY ARRAY['estacao_monta_matrizes', 'estacao_monta_touros'] LOOP
        EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
        EXECUTE format('REVOKE ALL ON public.%I FROM anon, authenticated', t);
        EXECUTE format('GRANT SELECT ON public.%I TO authenticated', t);
        EXECUTE format('GRANT ALL ON public.%I TO service_role', t);

        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_select', t);
        EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO authenticated
            USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin())', t || '_select', t);

        EXECUTE format('DROP POLICY IF EXISTS restricao_fazenda ON public.%I', t);
        EXECUTE format('CREATE POLICY restricao_fazenda ON public.%I AS RESTRICTIVE FOR ALL TO authenticated
            USING ((SELECT auth_helpers.fazendas_do_usuario()) IS NULL
                   OR fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]))
            WITH CHECK ((SELECT auth_helpers.fazendas_do_usuario()) IS NULL
                   OR fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]))', t);

        EXECUTE format('DROP POLICY IF EXISTS suporte_restringe_super_admin ON public.%I', t);
        EXECUTE format('CREATE POLICY suporte_restringe_super_admin ON public.%I AS RESTRICTIVE FOR ALL TO authenticated
            USING (NOT (SELECT auth_helpers.is_saas_admin())
                   OR tenant_id = (SELECT auth_helpers.get_auth_tenant())
                   OR tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[]))
            WITH CHECK (NOT (SELECT auth_helpers.is_saas_admin())
                   OR tenant_id = (SELECT auth_helpers.get_auth_tenant())
                   OR tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[]))', t);
    END LOOP;
END
$rls$;

-- ── Guarda comum das RPCs ───────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_estacao_monta_autoriza(p_estacao_id uuid, p_acao text)
RETURNS public.estacoes_monta
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_est public.estacoes_monta%ROWTYPE;
BEGIN
    SELECT * INTO v_est FROM estacoes_monta WHERE id = p_estacao_id AND deleted_at IS NULL;
    IF NOT FOUND OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(v_est.tenant_id)) THEN
        RAISE EXCEPTION 'Estação de monta não encontrada.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL THEN
        IF NOT public.fn_pode_modulo('bovinocultura_reproducao', p_acao) THEN
            RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para % a estação de monta.',
                CASE p_acao WHEN 'read' THEN 'ver' ELSE 'alterar' END USING ERRCODE = '42501';
        END IF;
        PERFORM auth_helpers.exige_fazenda(v_est.fazenda_id);
    END IF;
    RETURN v_est;
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_estacao_monta_autoriza(uuid, text) FROM PUBLIC, anon, authenticated;

-- ── Exposição automática ────────────────────────────────────────────────────
-- Põe a matriz na estação da fazenda cuja janela contém a data (se houver). Sem efeito se já está.
CREATE OR REPLACE FUNCTION public.fn_estacao_monta_expor(
    p_tenant uuid, p_fazenda uuid, p_animal uuid, p_data date, p_origem text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_estacao uuid;
BEGIN
    IF p_fazenda IS NULL OR p_data IS NULL OR p_animal IS NULL THEN
        RETURN;
    END IF;
    -- Duas estações na mesma época (novilhas e vacas, por ex.): vale a que já tem a matriz.
    SELECT e.id INTO v_estacao
      FROM estacoes_monta e
     WHERE e.tenant_id = p_tenant AND e.fazenda_id = p_fazenda AND e.deleted_at IS NULL
       AND p_data BETWEEN e.data_inicio AND e.data_fim
     ORDER BY EXISTS (SELECT 1 FROM estacao_monta_matrizes m
                       WHERE m.estacao_id = e.id AND m.animal_id = p_animal) DESC,
              e.data_inicio DESC, e.created_at DESC
     LIMIT 1;
    IF v_estacao IS NULL THEN
        RETURN;
    END IF;

    INSERT INTO estacao_monta_matrizes AS m (
        tenant_id, fazenda_id, estacao_id, animal_id, lote_id_na_entrada, categoria_na_entrada, data_entrada, origem)
    SELECT p_tenant, p_fazenda, v_estacao, a.id, a.lote_id, a.categoria, p_data, p_origem
      FROM animais a
     WHERE a.id = p_animal AND a.tenant_id = p_tenant
    ON CONFLICT (estacao_id, animal_id) DO UPDATE
       SET data_entrada = LEAST(m.data_entrada, EXCLUDED.data_entrada),
           -- coberta depois de retirada: voltou para a estação
           data_saida   = CASE WHEN m.data_saida < EXCLUDED.data_entrada THEN NULL ELSE m.data_saida END,
           motivo_saida = CASE WHEN m.data_saida < EXCLUDED.data_entrada THEN NULL ELSE m.motivo_saida END;
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_estacao_monta_expor(uuid, uuid, uuid, date, text) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.trg_cobertura_expoe_matriz()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_valia boolean := false;
    v_vale  boolean;
BEGIN
    v_vale := NEW.tipo_evento IN ('IATF', 'Monta') AND NEW.deleted_at IS NULL
              AND COALESCE(NEW.status, 'completed') = 'completed' AND NEW.animal_id IS NOT NULL;
    IF TG_OP = 'UPDATE' THEN
        v_valia := OLD.tipo_evento IN ('IATF', 'Monta') AND OLD.deleted_at IS NULL
                   AND COALESCE(OLD.status, 'completed') = 'completed' AND OLD.animal_id IS NOT NULL;
        IF v_valia AND (NOT v_vale OR NEW.data_evento <> OLD.data_evento OR NEW.animal_id <> OLD.animal_id) THEN
            -- A inclusão que só existia por causa desta cobertura sai junto com ela.
            DELETE FROM estacao_monta_matrizes m
             USING estacoes_monta e
             WHERE e.id = m.estacao_id AND m.animal_id = OLD.animal_id AND m.origem = 'COBERTURA'
               AND OLD.data_evento BETWEEN e.data_inicio AND e.data_fim
               AND NOT EXISTS (
                   SELECT 1 FROM eventos_reprodutivos x
                    WHERE x.animal_id = OLD.animal_id AND x.tenant_id = OLD.tenant_id AND x.deleted_at IS NULL
                      AND x.tipo_evento IN ('IATF', 'Monta') AND COALESCE(x.status, 'completed') = 'completed'
                      AND x.data_evento BETWEEN e.data_inicio AND e.data_fim);
        END IF;
    END IF;
    IF v_vale THEN
        PERFORM public.fn_estacao_monta_expor(NEW.tenant_id, NEW.fazenda_id, NEW.animal_id, NEW.data_evento, 'COBERTURA');
    END IF;
    RETURN NULL;
END;
$function$;
REVOKE ALL ON FUNCTION public.trg_cobertura_expoe_matriz() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_cobertura_expoe_matriz ON public.eventos_reprodutivos;
CREATE TRIGGER trg_cobertura_expoe_matriz
    AFTER INSERT OR UPDATE OF tipo_evento, data_evento, status, deleted_at, animal_id
    ON public.eventos_reprodutivos
    FOR EACH ROW EXECUTE FUNCTION public.trg_cobertura_expoe_matriz();

-- Estação criada (ou com datas alteradas) depois das coberturas: traz quem já foi coberta na janela.
CREATE OR REPLACE FUNCTION public.fn_estacao_monta_traz_cobertas(p_estacao_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_n int;
BEGIN
    INSERT INTO estacao_monta_matrizes (
        tenant_id, fazenda_id, estacao_id, animal_id, lote_id_na_entrada, categoria_na_entrada, data_entrada, origem)
    SELECT e.tenant_id, e.fazenda_id, e.id, a.id, a.lote_id, a.categoria, c.primeira, 'COBERTURA'
      FROM estacoes_monta e
      JOIN LATERAL (
            SELECT ev.animal_id, min(ev.data_evento) AS primeira
              FROM eventos_reprodutivos ev
             WHERE ev.tenant_id = e.tenant_id AND ev.fazenda_id = e.fazenda_id AND ev.deleted_at IS NULL
               AND ev.tipo_evento IN ('IATF', 'Monta') AND COALESCE(ev.status, 'completed') = 'completed'
               AND ev.data_evento BETWEEN e.data_inicio AND e.data_fim
             GROUP BY ev.animal_id) c ON true
      JOIN animais a ON a.id = c.animal_id AND a.tenant_id = e.tenant_id
     WHERE e.id = p_estacao_id AND e.deleted_at IS NULL
       AND NOT EXISTS (
            SELECT 1 FROM estacao_monta_matrizes o
              JOIN estacoes_monta oe ON oe.id = o.estacao_id AND oe.deleted_at IS NULL AND oe.id <> e.id
             WHERE o.animal_id = a.id AND oe.data_inicio <= e.data_fim AND oe.data_fim >= e.data_inicio)
    ON CONFLICT (estacao_id, animal_id) DO NOTHING;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RETURN v_n;
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_estacao_monta_traz_cobertas(uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.trg_estacao_traz_cobertas()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
    IF NEW.deleted_at IS NULL THEN
        PERFORM public.fn_estacao_monta_traz_cobertas(NEW.id);
    END IF;
    RETURN NULL;
END;
$function$;
REVOKE ALL ON FUNCTION public.trg_estacao_traz_cobertas() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_estacao_traz_cobertas ON public.estacoes_monta;
CREATE TRIGGER trg_estacao_traz_cobertas
    AFTER INSERT OR UPDATE OF data_inicio, data_fim ON public.estacoes_monta
    FOR EACH ROW EXECUTE FUNCTION public.trg_estacao_traz_cobertas();

-- ── RPC: incluir matrizes (lote inteiro ou seleção) ─────────────────────────
-- Recém-parida NÃO é recusada: em corte, a vaca com bezerro ao pé entra com o touro normalmente.
CREATE OR REPLACE FUNCTION public.estacao_monta_incluir_matrizes(
    p_estacao_id uuid, p_lote_id uuid DEFAULT NULL, p_animais uuid[] DEFAULT NULL, p_data date DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_est       public.estacoes_monta%ROWTYPE;
    v_hoje      date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data      date;
    v_ids       uuid[];
    v_recusadas jsonb;
    v_recusa_id uuid[];
    v_ja        int;
    v_n         int;
BEGIN
    v_est := public.fn_estacao_monta_autoriza(p_estacao_id, 'write');
    v_data := COALESCE(p_data, GREATEST(v_est.data_inicio, LEAST(v_hoje, v_est.data_fim)));
    IF v_data NOT BETWEEN v_est.data_inicio AND v_est.data_fim THEN
        RAISE EXCEPTION 'A data de entrada precisa estar dentro da estação (% a %).',
            to_char(v_est.data_inicio, 'DD/MM/YYYY'), to_char(v_est.data_fim, 'DD/MM/YYYY');
    END IF;

    IF p_lote_id IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM lotes l WHERE l.id = p_lote_id AND l.tenant_id = v_est.tenant_id
                          AND l.deleted_at IS NULL AND l.fazenda_id IS NOT DISTINCT FROM v_est.fazenda_id) THEN
            RAISE EXCEPTION 'Lote não encontrado na fazenda desta estação.';
        END IF;
        SELECT COALESCE(array_agg(a.id), '{}') INTO v_ids
          FROM animais a
         WHERE a.lote_id = p_lote_id AND a.tenant_id = v_est.tenant_id AND a.deleted_at IS NULL
           AND upper(COALESCE(a.status, '')) IN ('ATIVO', 'QUARENTENA')
           AND upper(left(COALESCE(a.sexo::text, ''), 1)) = 'F';
        IF cardinality(v_ids) = 0 THEN
            RAISE EXCEPTION 'Este lote não tem fêmeas ativas.';
        END IF;
    ELSE
        SELECT COALESCE(array_agg(DISTINCT x), '{}') INTO v_ids
          FROM unnest(COALESCE(p_animais, '{}')) x WHERE x IS NOT NULL;
        IF cardinality(v_ids) = 0 THEN
            RAISE EXCEPTION 'Escolha um lote ou ao menos uma matriz.';
        END IF;
    END IF;

    WITH sel AS (
        SELECT x.id, a.id AS aid, a.brinco, a.sexo, a.status, a.deleted_at, a.fazenda_id
          FROM unnest(v_ids) x(id)
          LEFT JOIN animais a ON a.id = x.id AND a.tenant_id = v_est.tenant_id
    ), motivos AS (
        SELECT s.id, 1 AS ordem,
               CASE WHEN s.aid IS NULL OR s.deleted_at IS NOT NULL THEN 'animal não encontrado'
                    WHEN upper(left(COALESCE(s.sexo::text, ''), 1)) <> 'F' THEN 'não é fêmea'
                    WHEN upper(COALESCE(s.status, '')) NOT IN ('ATIVO', 'QUARENTENA') THEN 'não está mais no rebanho'
                    WHEN s.fazenda_id IS DISTINCT FROM v_est.fazenda_id THEN 'está em outra fazenda' END AS motivo
          FROM sel s
        UNION ALL
        SELECT i.animal_id, 2,
               CASE i.motivo WHEN 'PRENHA' THEN 'prenha (' || i.detalhe || ')'
                             WHEN 'IDADE'  THEN 'abaixo da idade mínima (' || i.detalhe || ')'
                             ELSE 'abaixo do peso mínimo (' || i.detalhe || ')' END
          FROM public.fn_matrizes_inaptas_cobertura(v_est.tenant_id, v_ids, v_data, ARRAY['PRENHA', 'IDADE', 'PESO']) i
        UNION ALL
        SELECT o.animal_id, 3, 'já está na estação "' || oe.nome || '"'
          FROM estacao_monta_matrizes o
          JOIN estacoes_monta oe ON oe.id = o.estacao_id AND oe.deleted_at IS NULL AND oe.id <> v_est.id
         WHERE o.animal_id = ANY (v_ids) AND (o.data_saida IS NULL OR o.data_saida >= v_data)
           AND oe.data_inicio <= v_est.data_fim AND oe.data_fim >= v_est.data_inicio
    ), recusa AS (
        SELECT DISTINCT ON (m.id) m.id, m.motivo FROM motivos m
         WHERE m.motivo IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM estacao_monta_matrizes j
                            WHERE j.estacao_id = v_est.id AND j.animal_id = m.id AND j.data_saida IS NULL)
         ORDER BY m.id, m.ordem
    )
    SELECT COALESCE(array_agg(r.id), '{}'),
           COALESCE(jsonb_agg(jsonb_build_object('brinco', COALESCE(s.brinco, '?'), 'motivo', r.motivo) ORDER BY s.brinco), '[]')
      INTO v_recusa_id, v_recusadas
      FROM recusa r JOIN sel s ON s.id = r.id;

    SELECT count(*) INTO v_ja FROM estacao_monta_matrizes
     WHERE estacao_id = v_est.id AND animal_id = ANY (v_ids) AND data_saida IS NULL;

    INSERT INTO estacao_monta_matrizes AS m (
        tenant_id, fazenda_id, estacao_id, animal_id, lote_id_na_entrada, categoria_na_entrada, data_entrada, origem)
    SELECT v_est.tenant_id, v_est.fazenda_id, v_est.id, a.id, a.lote_id, a.categoria, v_data,
           CASE WHEN p_lote_id IS NOT NULL THEN 'LOTE' ELSE 'INDIVIDUAL' END
      FROM animais a
     WHERE a.id = ANY (v_ids) AND a.tenant_id = v_est.tenant_id AND a.id <> ALL (v_recusa_id)
    ON CONFLICT (estacao_id, animal_id) DO UPDATE
       SET data_saida = NULL, motivo_saida = NULL
     WHERE m.data_saida IS NOT NULL;
    GET DIAGNOSTICS v_n = ROW_COUNT;

    RETURN jsonb_build_object('incluidas', v_n, 'ja_estavam', v_ja, 'recusadas', v_recusadas);
END;
$function$;

-- ── RPC: retirar matriz (com motivo) ou desfazer inclusão errada ─────────────
CREATE OR REPLACE FUNCTION public.estacao_monta_retirar_matriz(
    p_id uuid, p_data date DEFAULT NULL, p_motivo text DEFAULT NULL, p_inclusao_errada boolean DEFAULT false)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_m    public.estacao_monta_matrizes%ROWTYPE;
    v_est  public.estacoes_monta%ROWTYPE;
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    SELECT * INTO v_m FROM estacao_monta_matrizes WHERE id = p_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Matriz não encontrada na estação.';
    END IF;
    v_est := public.fn_estacao_monta_autoriza(v_m.estacao_id, 'write');

    IF p_inclusao_errada THEN
        IF EXISTS (SELECT 1 FROM eventos_reprodutivos x
                    WHERE x.animal_id = v_m.animal_id AND x.tenant_id = v_est.tenant_id AND x.deleted_at IS NULL
                      AND x.tipo_evento IN ('IATF', 'Monta') AND COALESCE(x.status, 'completed') = 'completed'
                      AND x.data_evento BETWEEN v_est.data_inicio AND v_est.data_fim) THEN
            RAISE EXCEPTION 'Esta matriz tem cobertura lançada na estação, então foi exposta. Se a cobertura está errada, exclua o evento; se ela saiu, informe o motivo da saída.';
        END IF;
        DELETE FROM estacao_monta_matrizes WHERE id = p_id;
        RETURN;
    END IF;

    IF COALESCE(p_motivo, '') NOT IN ('Venda', 'Morte', 'Descarte', 'Doença', 'Troca de lote', 'Outro') THEN
        RAISE EXCEPTION 'Informe o motivo da saída.';
    END IF;
    IF COALESCE(p_data, v_hoje) < v_m.data_entrada OR COALESCE(p_data, v_hoje) > v_hoje THEN
        RAISE EXCEPTION 'A data de saída precisa ficar entre a entrada (%) e hoje.', to_char(v_m.data_entrada, 'DD/MM/YYYY');
    END IF;
    UPDATE estacao_monta_matrizes
       SET data_saida = COALESCE(p_data, v_hoje), motivo_saida = p_motivo
     WHERE id = p_id;
END;
$function$;

-- ── RPC: touros da estação ──────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.estacao_monta_salvar_touro(
    p_estacao_id uuid, p_id uuid, p_animal_id uuid, p_identificacao text, p_lote_id uuid,
    p_data_entrada date, p_data_saida date DEFAULT NULL)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_est   public.estacoes_monta%ROWTYPE;
    v_a     RECORD;
    v_ident text := NULLIF(btrim(COALESCE(p_identificacao, '')), '');
    v_id    uuid;
BEGIN
    v_est := public.fn_estacao_monta_autoriza(p_estacao_id, 'write');

    IF p_animal_id IS NOT NULL THEN
        SELECT brinco, nome, sexo, castrado, deleted_at INTO v_a
          FROM animais WHERE id = p_animal_id AND tenant_id = v_est.tenant_id;
        IF NOT FOUND OR v_a.deleted_at IS NOT NULL THEN
            RAISE EXCEPTION 'Touro não encontrado no rebanho.';
        END IF;
        IF upper(left(COALESCE(v_a.sexo::text, ''), 1)) <> 'M' OR COALESCE(v_a.castrado, false) THEN
            RAISE EXCEPTION 'O animal % não é macho inteiro: não pode entrar como touro.', v_a.brinco;
        END IF;
        v_ident := v_a.brinco || COALESCE(' · ' || NULLIF(btrim(v_a.nome), ''), '');
    END IF;
    IF v_ident IS NULL THEN
        RAISE EXCEPTION 'Escolha o touro do rebanho ou digite a identificação dele.';
    END IF;
    IF p_data_entrada IS NULL OR p_data_entrada NOT BETWEEN v_est.data_inicio AND v_est.data_fim THEN
        RAISE EXCEPTION 'A entrada do touro precisa estar dentro da estação (% a %).',
            to_char(v_est.data_inicio, 'DD/MM/YYYY'), to_char(v_est.data_fim, 'DD/MM/YYYY');
    END IF;
    IF p_data_saida IS NOT NULL AND p_data_saida < p_data_entrada THEN
        RAISE EXCEPTION 'A retirada do touro não pode ser anterior à entrada.';
    END IF;
    IF p_lote_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM lotes l WHERE l.id = p_lote_id AND l.tenant_id = v_est.tenant_id
           AND l.deleted_at IS NULL AND l.fazenda_id IS NOT DISTINCT FROM v_est.fazenda_id) THEN
        RAISE EXCEPTION 'Lote não encontrado na fazenda desta estação.';
    END IF;
    -- O mesmo touro não está em dois lugares ao mesmo tempo.
    IF p_animal_id IS NOT NULL AND EXISTS (
        SELECT 1 FROM estacao_monta_touros t JOIN estacoes_monta e ON e.id = t.estacao_id AND e.deleted_at IS NULL
         WHERE t.animal_id = p_animal_id AND t.tenant_id = v_est.tenant_id AND t.id IS DISTINCT FROM p_id
           AND t.data_entrada < COALESCE(p_data_saida, v_est.data_fim)
           AND COALESCE(t.data_saida, e.data_fim) > p_data_entrada) THEN
        RAISE EXCEPTION 'Este touro já está em outro lote nesse período. Informe a data de retirada de lá antes.';
    END IF;

    IF p_id IS NULL THEN
        INSERT INTO estacao_monta_touros (tenant_id, fazenda_id, estacao_id, animal_id, identificacao, lote_id, data_entrada, data_saida)
        VALUES (v_est.tenant_id, v_est.fazenda_id, v_est.id, p_animal_id, v_ident, p_lote_id, p_data_entrada, p_data_saida)
        RETURNING id INTO v_id;
    ELSE
        UPDATE estacao_monta_touros
           SET animal_id = p_animal_id, identificacao = v_ident, lote_id = p_lote_id,
               data_entrada = p_data_entrada, data_saida = p_data_saida
         WHERE id = p_id AND estacao_id = v_est.id
        RETURNING id INTO v_id;
        IF v_id IS NULL THEN
            RAISE EXCEPTION 'Touro não encontrado nesta estação.';
        END IF;
    END IF;
    RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.estacao_monta_excluir_touro(p_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_estacao uuid;
BEGIN
    SELECT estacao_id INTO v_estacao FROM estacao_monta_touros WHERE id = p_id;
    IF v_estacao IS NULL THEN
        RAISE EXCEPTION 'Touro não encontrado.';
    END IF;
    PERFORM public.fn_estacao_monta_autoriza(v_estacao, 'write');
    DELETE FROM estacao_monta_touros WHERE id = p_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.estacao_monta_incluir_matrizes(uuid, uuid, uuid[], date) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.estacao_monta_retirar_matriz(uuid, date, text, boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.estacao_monta_salvar_touro(uuid, uuid, uuid, text, uuid, date, date) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.estacao_monta_excluir_touro(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.estacao_monta_incluir_matrizes(uuid, uuid, uuid[], date) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.estacao_monta_retirar_matriz(uuid, date, text, boolean) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.estacao_monta_salvar_touro(uuid, uuid, uuid, text, uuid, date, date) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.estacao_monta_excluir_touro(uuid) TO authenticated, service_role;

-- Estações que já existem: recebem as matrizes cobertas na janela delas.
DO $bf$
DECLARE r record;
BEGIN
    FOR r IN SELECT id FROM estacoes_monta WHERE deleted_at IS NULL ORDER BY data_inicio LOOP
        PERFORM public.fn_estacao_monta_traz_cobertas(r.id);
    END LOOP;
END
$bf$;

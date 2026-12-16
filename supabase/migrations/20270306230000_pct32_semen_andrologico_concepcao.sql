-- PCT-32 (REP-12): touro e sêmen deixam de ser só texto livre.
--  1) eventos_reprodutivos ganha touro_animal_id e semen_produto_id; register_reproduction_event (refeita da definição viva) grava os dois
--     e trata produto da categoria "Sêmen" como insumo de estoque: baixa 1 dose por matriz, soma o custo no evento, mas não vira
--     medicamento (sem linha de sanidade, sem carência). Texto livre de touro/partida continua valendo para sêmen não controlado.
--  2) exames_andrologicos: exame do touro (APTO / APTO_COM_RESTRICAO / INAPTO) com validade (parâmetro validadeAndrologicoMeses, padrão 12);
--     touro_aviso_andrologico() diz se o touro tem exame válido numa data (só AVISA, não bloqueia).
--  3) reproducao_concepcao_por(): taxa de concepção por touro, partida de sêmen, inseminador ou protocolo.
-- Aplicar com: npx supabase db query --linked -f <este arquivo> (nunca db push).

ALTER TABLE public.eventos_reprodutivos
    ADD COLUMN IF NOT EXISTS touro_animal_id uuid REFERENCES public.animais(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS semen_produto_id uuid REFERENCES public.produtos(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS idx_eventos_repro_touro_animal ON public.eventos_reprodutivos (touro_animal_id) WHERE touro_animal_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.exames_andrologicos (
    id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id    uuid NOT NULL REFERENCES public.tenants(id),
    fazenda_id   uuid REFERENCES public.fazendas(id),
    animal_id    uuid NOT NULL REFERENCES public.animais(id) ON DELETE CASCADE,
    data_exame   date NOT NULL,
    resultado    text NOT NULL,
    validade     date NOT NULL,
    veterinario  text,
    observacoes  text,
    created_at   timestamptz NOT NULL DEFAULT now(),
    created_by   uuid DEFAULT auth.uid(),
    deleted_at   timestamptz,
    CONSTRAINT exames_andrologicos_resultado CHECK (resultado IN ('APTO', 'APTO_COM_RESTRICAO', 'INAPTO')),
    CONSTRAINT exames_andrologicos_validade CHECK (validade >= data_exame)
);
CREATE INDEX IF NOT EXISTS idx_exames_andrologicos_animal ON public.exames_andrologicos (animal_id, data_exame DESC);
CREATE INDEX IF NOT EXISTS idx_exames_andrologicos_tenant ON public.exames_andrologicos (tenant_id, fazenda_id);

DO $rls$
DECLARE t text := 'exames_andrologicos';
BEGIN
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM anon, authenticated', t);
    EXECUTE format('GRANT SELECT ON public.%I TO authenticated', t);
    EXECUTE format('GRANT ALL ON public.%I TO service_role', t);
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_select', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO authenticated
        USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin())', t || '_select', t);
    EXECUTE format('DROP POLICY IF EXISTS restricao_fazenda ON public.%I', t);
    EXECUTE format('CREATE POLICY restricao_fazenda ON public.%I AS RESTRICTIVE FOR ALL TO authenticated
        USING (fazenda_id IS NULL OR (SELECT auth_helpers.fazendas_do_usuario()) IS NULL
               OR fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]))
        WITH CHECK (fazenda_id IS NULL OR (SELECT auth_helpers.fazendas_do_usuario()) IS NULL
               OR fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]))', t);
    EXECUTE format('DROP POLICY IF EXISTS suporte_restringe_super_admin ON public.%I', t);
    EXECUTE format('CREATE POLICY suporte_restringe_super_admin ON public.%I AS RESTRICTIVE FOR ALL TO authenticated
        USING (NOT (SELECT auth_helpers.is_saas_admin())
               OR tenant_id = (SELECT auth_helpers.get_auth_tenant())
               OR tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[]))
        WITH CHECK (NOT (SELECT auth_helpers.is_saas_admin())
               OR tenant_id = (SELECT auth_helpers.get_auth_tenant())
               OR tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[]))', t);
END
$rls$;

CREATE OR REPLACE FUNCTION public.andrologico_registrar(
    p_animal_id uuid, p_data date, p_resultado text, p_veterinario text DEFAULT NULL,
    p_validade date DEFAULT NULL, p_observacoes text DEFAULT NULL)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_an RECORD;
    v_meses int;
    v_validade date;
    v_id uuid;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode lançar exame andrológico.' USING ERRCODE = '42501';
    END IF;
    IF p_resultado NOT IN ('APTO', 'APTO_COM_RESTRICAO', 'INAPTO') THEN
        RAISE EXCEPTION 'Resultado inválido: use APTO, APTO_COM_RESTRICAO ou INAPTO.';
    END IF;
    IF p_data IS NULL OR p_data > public.fn_hoje_tenant() THEN
        RAISE EXCEPTION 'A data do exame não pode estar no futuro.';
    END IF;
    SELECT id, brinco, sexo, fazenda_id, deleted_at INTO v_an FROM animais WHERE id = p_animal_id AND tenant_id = v_tenant;
    IF NOT FOUND OR v_an.deleted_at IS NOT NULL THEN
        RAISE EXCEPTION 'Animal não encontrado.';
    END IF;
    IF upper(COALESCE(v_an.sexo, '')) NOT IN ('M', 'MACHO') THEN
        RAISE EXCEPTION 'O exame andrológico é do touro: o animal escolhido não é macho.';
    END IF;
    IF v_an.fazenda_id IS NOT NULL AND NOT auth_helpers.pode_fazenda(v_an.fazenda_id) THEN
        RAISE EXCEPTION 'Acesso Negado: seu acesso não inclui a fazenda deste touro.' USING ERRCODE = '42501';
    END IF;
    v_meses := public.fn_pecuaria_parametro(v_tenant, 'validadeAndrologicoMeses', 1, 36, 12)::int;
    v_validade := COALESCE(p_validade, (p_data + make_interval(months => v_meses))::date);
    IF v_validade < p_data THEN
        RAISE EXCEPTION 'A validade não pode ser anterior à data do exame.';
    END IF;
    INSERT INTO exames_andrologicos (tenant_id, fazenda_id, animal_id, data_exame, resultado, validade, veterinario, observacoes)
    VALUES (v_tenant, v_an.fazenda_id, p_animal_id, p_data, p_resultado, v_validade, NULLIF(btrim(p_veterinario), ''), NULLIF(btrim(p_observacoes), ''))
    RETURNING id INTO v_id;
    RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.andrologico_excluir(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode excluir exame andrológico.' USING ERRCODE = '42501';
    END IF;
    UPDATE exames_andrologicos SET deleted_at = now()
     WHERE id = p_id AND tenant_id = v_tenant AND deleted_at IS NULL
       AND (fazenda_id IS NULL OR auth_helpers.pode_fazenda(fazenda_id));
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Exame não encontrado.';
    END IF;
END;
$function$;

-- Aviso (nunca bloqueia): o touro tem exame válido na data?
CREATE OR REPLACE FUNCTION public.touro_aviso_andrologico(p_animal_id uuid, p_data date DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_data date := COALESCE(p_data, public.fn_hoje_tenant());
    v_ex RECORD;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_reproducao', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a reprodução.' USING ERRCODE = '42501';
    END IF;
    SELECT e.* INTO v_ex FROM exames_andrologicos e
     WHERE e.tenant_id = v_tenant AND e.animal_id = p_animal_id AND e.deleted_at IS NULL AND e.data_exame <= v_data
     ORDER BY e.data_exame DESC, e.created_at DESC LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('tem_exame', false, 'apto', false, 'motivo', 'Sem exame andrológico registrado.');
    END IF;
    RETURN jsonb_build_object(
        'tem_exame', true,
        'data_exame', v_ex.data_exame, 'validade', v_ex.validade, 'resultado', v_ex.resultado,
        'apto', v_ex.resultado IN ('APTO', 'APTO_COM_RESTRICAO') AND v_ex.validade >= v_data,
        'motivo', CASE
            WHEN v_ex.resultado = 'INAPTO' THEN 'Último exame andrológico: INAPTO.'
            WHEN v_ex.validade < v_data THEN 'Exame andrológico vencido em ' || to_char(v_ex.validade, 'DD/MM/YYYY') || '.'
            WHEN v_ex.resultado = 'APTO_COM_RESTRICAO' THEN 'Apto com restrição (exame de ' || to_char(v_ex.data_exame, 'DD/MM/YYYY') || ').'
        END);
END;
$function$;

-- Taxa de concepção por touro / partida de sêmen / inseminador / protocolo.
-- Cada cobertura (IATF ou Monta) recebe o PRIMEIRO toque conclusivo (Prenha ou Vazia) entre ela e a próxima cobertura da mesma matriz;
-- sem toque no intervalo fica "sem diagnóstico" e fora do denominador. Taxa = prenhas ÷ (prenhas + vazias).
CREATE OR REPLACE FUNCTION public.reproducao_concepcao_por(
    p_dimensao text, p_estacao_id uuid DEFAULT NULL, p_fazenda_id uuid DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_ini date; v_fim date; v_faz uuid := p_fazenda_id;
    v_res jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_reproducao', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a reprodução.' USING ERRCODE = '42501';
    END IF;
    IF p_dimensao NOT IN ('touro', 'partida', 'inseminador', 'protocolo') THEN
        RAISE EXCEPTION 'Dimensão inválida: use touro, partida, inseminador ou protocolo.';
    END IF;
    IF p_estacao_id IS NOT NULL THEN
        SELECT e.data_inicio, e.data_fim, COALESCE(v_faz, e.fazenda_id) INTO v_ini, v_fim, v_faz
          FROM estacoes_monta e WHERE e.id = p_estacao_id AND e.tenant_id = v_tenant AND e.deleted_at IS NULL;
        IF NOT FOUND THEN RAISE EXCEPTION 'Estação não encontrada.'; END IF;
    END IF;
    IF v_faz IS NOT NULL AND NOT auth_helpers.pode_fazenda(v_faz) THEN
        RAISE EXCEPTION 'Acesso Negado: seu acesso não inclui esta fazenda.' USING ERRCODE = '42501';
    END IF;

    WITH cob AS (
        SELECT e.id, e.animal_id, e.data_evento,
               CASE p_dimensao
                    WHEN 'touro' THEN COALESCE(NULLIF(btrim(e.touro), ''), (SELECT a.brinco FROM animais a WHERE a.id = e.touro_animal_id))
                    WHEN 'partida' THEN NULLIF(btrim(e.partida_semen), '')
                    WHEN 'inseminador' THEN NULLIF(btrim(e.tecnico), '')
                    ELSE (SELECT pr.nome FROM protocolo_etapas pe JOIN protocolos_reprodutivos pr ON pr.id = pe.protocolo_id WHERE pe.id = e.protocolo_etapa_id)
               END AS grupo,
               lead(e.data_evento) OVER (PARTITION BY e.animal_id ORDER BY e.data_evento, e.created_at, e.id) AS prox_cob
          FROM eventos_reprodutivos e
         WHERE e.tenant_id = v_tenant AND e.deleted_at IS NULL AND (e.status = 'completed' OR e.status IS NULL)
           AND e.tipo_evento IN ('IATF', 'Monta')
           AND (v_faz IS NULL OR e.fazenda_id = v_faz) AND auth_helpers.pode_fazenda(e.fazenda_id)
    ),
    dia AS (
        SELECT c.*,
               (SELECT p.resultado FROM eventos_reprodutivos p
                 WHERE p.animal_id = c.animal_id AND p.tenant_id = v_tenant AND p.deleted_at IS NULL
                   AND (p.status = 'completed' OR p.status IS NULL) AND p.tipo_evento = 'Palpação' AND p.resultado IN ('Prenha', 'Vazia')
                   AND p.data_evento >= c.data_evento AND (c.prox_cob IS NULL OR p.data_evento < c.prox_cob)
                 ORDER BY p.data_evento, p.created_at LIMIT 1) AS diag
          FROM cob c
         WHERE (v_ini IS NULL OR c.data_evento BETWEEN v_ini AND v_fim)
    ),
    g AS (
        SELECT COALESCE(grupo, '(não informado)') AS grupo,
               count(*) AS coberturas,
               count(*) FILTER (WHERE diag = 'Prenha') AS prenhas,
               count(*) FILTER (WHERE diag = 'Vazia') AS vazias,
               count(*) FILTER (WHERE diag IS NULL) AS sem_diagnostico
          FROM dia GROUP BY 1
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'grupo', grupo, 'coberturas', coberturas, 'prenhas', prenhas, 'vazias', vazias, 'sem_diagnostico', sem_diagnostico,
               'taxa_pct', CASE WHEN prenhas + vazias > 0 THEN round(prenhas::numeric / (prenhas + vazias) * 100, 1) END)
               ORDER BY coberturas DESC, grupo), '[]'::jsonb)
      INTO v_res FROM g;
    RETURN jsonb_build_object('dimensao', p_dimensao, 'grupos', v_res);
END;
$function$;

REVOKE ALL ON FUNCTION public.andrologico_registrar(uuid, date, text, text, date, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.andrologico_excluir(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.touro_aviso_andrologico(uuid, date) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.reproducao_concepcao_por(text, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.andrologico_registrar(uuid, date, text, text, date, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.andrologico_excluir(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.touro_aviso_andrologico(uuid, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reproducao_concepcao_por(text, uuid, uuid) TO authenticated;

-- register_reproduction_event: definição viva (15/12/2026) + touro_animal_id/semen_produto_id + sêmen como insumo de estoque.
CREATE OR REPLACE FUNCTION public.register_reproduction_event(p_repro_payload jsonb, p_animal_id uuid, p_resultado text, p_produtos jsonb, p_insert_payload jsonb, p_event_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_event_id UUID := p_event_id;
    v_total_custo_repro NUMERIC := 0;
    v_produto JSONB;
    v_sanidade_id UUID;
    v_produto_db RECORD;
    v_custo_unit NUMERIC;
    v_qtd NUMERIC;
    v_tem_produtos BOOLEAN;
    v_substituir BOOLEAN := COALESCE((p_repro_payload->>'substituir_produtos')::BOOLEAN, false);
    v_fazenda UUID := NULLIF(p_insert_payload->>'fazenda_id', '')::UUID;
    v_tipo TEXT := p_repro_payload->>'tipo_evento';
    v_data_evento DATE := (p_repro_payload->>'data_evento')::DATE;
    v_dias INT := NULLIF(p_repro_payload->>'dias_gestacao', '')::INT;
    v_cobertura DATE := NULLIF(p_repro_payload->>'data_cobertura', '')::DATE;
    v_responsavel TEXT;
    v_animal RECORD;
    v_carencia INT;
    v_deposito UUID;
    v_is_storable BOOLEAN;
    v_prod_nome TEXT;
    v_inapta TEXT;
    v_crias JSONB;
    v_hoje DATE := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_sa_id UUID;
    v_cm_data NUMERIC;
    v_tem_hist BOOLEAN;
    v_retro BOOLEAN;
    v_terceiros BOOLEAN;
    v_custo_final NUMERIC;
    v_total_final NUMERIC := 0;
    v_ult_parto DATE;
    v_forcar BOOLEAN := COALESCE(lower(p_repro_payload->>'forcar') IN ('true', 't', '1'), false);
    v_eh_semen BOOLEAN;
BEGIN
    -- PCT-03c: o tenant efetivo e o do payload quando informado (sessao de suporte), senao o do usuario; a guarda confere o acesso.
    v_auth_tenant := COALESCE((p_insert_payload->>'tenant_id')::UUID, auth_helpers.get_auth_tenant());
    p_produtos := COALESCE(p_produtos, '[]'::jsonb);
    v_tem_produtos := jsonb_array_length(p_produtos) > 0;
    v_responsavel := COALESCE(NULLIF(p_repro_payload->>'tecnico', ''), 'Sistema Automático');

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar eventos reprodutivos.';
    END IF;
    -- Gravações em `sanidade` feitas aqui já foram autorizadas pela permissão de Reprodução (SAN-03).
    PERFORM set_config('tauze.origem_reproducao', '1', true);

    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(v_auth_tenant) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT id, brinco, sexo, status, deleted_at, fazenda_id INTO v_animal
      FROM animais WHERE id = p_animal_id AND tenant_id = v_auth_tenant;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Acesso Negado: animal não pertence ao tenant da sessão.';
    END IF;
    -- PCT-32 (REP-14): sem fazenda no payload (modo "todas as fazendas"), o evento fica na fazenda do animal;
    -- evento sem fazenda some da lista assim que uma fazenda é escolhida.
    IF v_fazenda IS NULL THEN
        v_fazenda := v_animal.fazenda_id;
    END IF;
    -- Evento reprodutivo é da matriz: fêmea, e viva (animal vendido/morto/excluído não recebe
    -- lançamento novo; a edição de um evento antigo continua permitida).
    IF upper(COALESCE(v_animal.sexo::text, '')) NOT IN ('F', 'FEMEA', 'FÊMEA') THEN
        RAISE EXCEPTION 'O animal % não é fêmea: eventos reprodutivos só podem ser lançados para matrizes.', COALESCE(v_animal.brinco, p_animal_id::text);
    END IF;
    IF p_event_id IS NULL AND (v_animal.deleted_at IS NOT NULL
                               OR upper(COALESCE(v_animal.status, '')) NOT IN ('ATIVO', 'QUARENTENA')) THEN
        RAISE EXCEPTION 'O animal % não está mais no rebanho (status: %); não é possível lançar novo evento.',
            COALESCE(v_animal.brinco, p_animal_id::text), COALESCE(v_animal.status, 'excluído');
    END IF;

    IF v_data_evento IS NULL THEN
        RAISE EXCEPTION 'A data do evento é obrigatória.';
    END IF;
    -- Desmama tem rotina própria (peso, peso ajustado, lote da cria): evento solto não desmamaria ninguém.
    IF v_tipo = 'Desmama' OR EXISTS (
        SELECT 1 FROM eventos_reprodutivos e
         WHERE e.id = p_event_id AND e.tenant_id = v_auth_tenant AND e.tipo_evento = 'Desmama') THEN
        RAISE EXCEPTION 'A desmama é lançada e corrigida em "Desmamar lote", no bezerro, com data e peso.';
    END IF;

    -- Cobertura nova e concluída em matriz inapta. Antes só o formulário avisava (e só para
    -- prenhez); o lançamento em lote e qualquer outra tela passavam direto.
    --   Monta: recusa se o último diagnóstico é Prenha.
    --   IATF : também recusa recém-parida e novilha abaixo da idade/peso mínimos.
    -- Editar um evento antigo continua livre (p_event_id preenchido).
    IF p_event_id IS NULL
       AND COALESCE(p_repro_payload->>'status', 'completed') = 'completed'
       AND v_tipo IN ('IATF', 'Monta') THEN
        v_inapta := public.fn_matrizes_inaptas_mensagem(
            v_auth_tenant, ARRAY[p_animal_id], v_data_evento,
            CASE WHEN v_tipo = 'IATF'
                 THEN ARRAY['PRENHA', 'POS_PARTO', 'IDADE', 'PESO']
                 ELSE ARRAY['PRENHA'] END);
        IF v_inapta IS NOT NULL THEN
            RAISE EXCEPTION 'Não é possível lançar % para esta matriz. % Corrija o histórico reprodutivo (toque "Vazia", parto ou aborto) antes de uma nova cobertura.',
                CASE WHEN v_tipo = 'IATF' THEN 'a inseminação' ELSE 'a monta' END, v_inapta;
        END IF;
    END IF;

    -- PCT-32 (REP-16): coerência do parto no servidor (parto novo e concluído; aborto não conta como parto).
    --   1. intervalo menor que 270 dias desde o último parto; 2. parto antes de 240 dias da cobertura informada.
    -- Quem tem permissão de aprovação pode forçar ("forcar": true) depois de conferir o brinco.
    IF v_tipo = 'Parto' AND p_event_id IS NULL
       AND COALESCE(p_repro_payload->>'status', 'completed') = 'completed'
       AND COALESCE(p_repro_payload->>'resultado', '') <> 'Aborto' THEN
        IF v_forcar AND auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'approve') THEN
            RAISE EXCEPTION 'Acesso Negado: lançar parto fora da regra exige permissão de aprovação em Reprodução.';
        END IF;
        IF NOT v_forcar THEN
            SELECT max(e.data_evento) INTO v_ult_parto FROM eventos_reprodutivos e
             WHERE e.tenant_id = v_auth_tenant AND e.animal_id = p_animal_id AND e.deleted_at IS NULL
               AND e.tipo_evento = 'Parto' AND COALESCE(e.status, 'completed') = 'completed'
               AND COALESCE(e.resultado, '') <> 'Aborto'
               AND e.data_evento > v_data_evento - 270 AND e.data_evento <> v_data_evento;
            IF v_ult_parto IS NOT NULL THEN
                RAISE EXCEPTION 'Intervalo de % dias desde o último parto desta matriz (menos de 270): confira o brinco e a data. Se estiver certo, peça a quem tem permissão de aprovação para lançar forçado.',
                    abs(v_data_evento - v_ult_parto) USING ERRCODE = 'P0001';
            END IF;
            IF v_cobertura IS NOT NULL AND v_data_evento - v_cobertura < 240 THEN
                RAISE EXCEPTION 'Parto com % dias desde a cobertura (menos de 240): classifique como Aborto ou corrija a data. Se estiver certo, peça a quem tem permissão de aprovação para lançar forçado.',
                    v_data_evento - v_cobertura USING ERRCODE = 'P0001';
            END IF;
        END IF;
    END IF;

    IF v_dias IS NOT NULL AND (v_dias < 0 OR v_dias > 300) THEN
        RAISE EXCEPTION 'Dias de gestação inválidos (0 a 300).';
    END IF;
    IF NULLIF(p_repro_payload->>'peso_nascimento', '') IS NOT NULL
       AND ((p_repro_payload->>'peso_nascimento')::NUMERIC <= 0 OR (p_repro_payload->>'peso_nascimento')::NUMERIC > 90) THEN
        RAISE EXCEPTION 'Peso ao nascer inválido (0 a 90 kg).';
    END IF;

    IF v_cobertura IS NULL THEN
        IF v_tipo IN ('IATF', 'Monta') THEN
            v_cobertura := v_data_evento;
        ELSIF v_tipo = 'Palpação' AND p_resultado = 'Prenha' THEN
            IF v_dias IS NOT NULL AND v_dias > 0 THEN
                v_cobertura := v_data_evento - v_dias;
            ELSE
                SELECT data_evento INTO v_cobertura
                  FROM eventos_reprodutivos
                 WHERE animal_id = p_animal_id
                   AND tenant_id = v_auth_tenant
                   AND deleted_at IS NULL
                   AND tipo_evento IN ('IATF', 'Monta')
                   AND COALESCE(status, 'completed') = 'completed'
                   AND data_evento <= v_data_evento
                   AND data_evento >= v_data_evento - 330
                   AND (v_event_id IS NULL OR id <> v_event_id)
                 ORDER BY data_evento DESC
                 LIMIT 1;
            END IF;
        END IF;
    END IF;

    IF v_tem_produtos THEN
        FOR v_produto IN SELECT * FROM jsonb_array_elements(p_produtos)
        LOOP
            v_qtd := (v_produto->>'quantidade')::NUMERIC;
            IF v_qtd IS NULL OR v_qtd <= 0 THEN
                RAISE EXCEPTION 'Quantidade do fármaco deve ser maior que zero.';
            END IF;
            SELECT COALESCE(NULLIF(custo_medio, 0), (v_produto->>'custo_medio')::NUMERIC, (v_produto->>'valor_unitario')::NUMERIC, 0),
                   is_storable, nome
              INTO v_custo_unit, v_is_storable, v_prod_nome
              FROM produtos
             WHERE id = (v_produto->>'produto_id')::UUID AND tenant_id = v_auth_tenant;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Fármaco não encontrado no cadastro de produtos.';
            END IF;
            -- Baixa de estoque só acontece com depósito: sem ele o fármaco seria "aplicado" sem sair do estoque.
            IF v_is_storable = TRUE AND NULLIF(v_produto->>'deposito_id', '') IS NULL THEN
                RAISE EXCEPTION 'Informe o depósito de onde sai o fármaco "%" para dar baixa no estoque.', COALESCE(v_prod_nome, 'selecionado');
            END IF;
            v_total_custo_repro := v_total_custo_repro + v_qtd * COALESCE(v_custo_unit, 0);
        END LOOP;
    END IF;

    IF v_event_id IS NOT NULL AND v_substituir THEN
        PERFORM public.reproducao_estornar_produtos(v_event_id, v_auth_tenant);
    END IF;

    IF v_event_id IS NOT NULL THEN
        UPDATE eventos_reprodutivos
        SET
            tipo_evento = v_tipo,
            status = p_repro_payload->>'status',
            resultado = p_repro_payload->>'resultado',
            ecc = NULLIF(p_repro_payload->>'ecc', '')::NUMERIC,
            touro = p_repro_payload->>'touro',
            touro_animal_id = NULLIF(p_repro_payload->>'touro_animal_id', '')::UUID,
            semen_produto_id = NULLIF(p_repro_payload->>'semen_produto_id', '')::UUID,
            observacoes = p_repro_payload->>'observacoes',
            data_evento = v_data_evento,
            data_cobertura = v_cobertura,
            data_parto_previsto = NULLIF(p_repro_payload->>'data_parto_previsto', '')::DATE,
            custo = CASE WHEN v_tem_produtos OR v_substituir THEN v_total_custo_repro ELSE custo END,
            dias_gestacao = v_dias,
            tecnico = p_repro_payload->>'tecnico',
            partida_semen = p_repro_payload->>'partida_semen',
            metodo_diagnostico = p_repro_payload->>'metodo_diagnostico',
            numero_fetos = p_repro_payload->>'numero_fetos',
            peso_nascimento = NULLIF(p_repro_payload->>'peso_nascimento', '')::NUMERIC,
            retencao_placenta = COALESCE((p_repro_payload->>'retencao_placenta')::BOOLEAN, false),
            dificuldade_parto = NULLIF(p_repro_payload->>'dificuldade_parto', '')::INT,
            teat_sealant = COALESCE((p_repro_payload->>'teat_sealant')::BOOLEAN, false),
            periodo_secagem = NULLIF(p_repro_payload->>'periodo_secagem', '')::INT,
            -- A lista de crias cadastradas (id_cria) é mantida por reproducao_registrar_crias.
            sexo_cria = COALESCE(p_repro_payload->>'sexo_cria', CASE WHEN v_tipo = 'Parto' THEN sexo_cria END),
            id_cria = COALESCE(p_repro_payload->>'id_cria', CASE WHEN v_tipo = 'Parto' THEN id_cria END)
        WHERE id = v_event_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Evento reprodutivo não encontrado ou já excluído.';
        END IF;
    ELSE
        INSERT INTO eventos_reprodutivos (
            animal_id, tipo_evento, status, resultado, ecc, touro, observacoes,
            data_evento, data_cobertura, data_parto_previsto, custo,
            dias_gestacao, tecnico, partida_semen, metodo_diagnostico, numero_fetos,
            peso_nascimento, retencao_placenta, dificuldade_parto, teat_sealant,
            periodo_secagem, sexo_cria, id_cria,
            touro_animal_id, semen_produto_id,
            tenant_id, fazenda_id
        )
        VALUES (
            p_animal_id,
            v_tipo,
            COALESCE(p_repro_payload->>'status', 'completed'),
            p_repro_payload->>'resultado',
            NULLIF(p_repro_payload->>'ecc', '')::NUMERIC,
            p_repro_payload->>'touro',
            p_repro_payload->>'observacoes',
            v_data_evento,
            v_cobertura,
            NULLIF(p_repro_payload->>'data_parto_previsto', '')::DATE,
            v_total_custo_repro,
            v_dias,
            p_repro_payload->>'tecnico',
            p_repro_payload->>'partida_semen',
            p_repro_payload->>'metodo_diagnostico',
            p_repro_payload->>'numero_fetos',
            NULLIF(p_repro_payload->>'peso_nascimento', '')::NUMERIC,
            COALESCE((p_repro_payload->>'retencao_placenta')::BOOLEAN, false),
            NULLIF(p_repro_payload->>'dificuldade_parto', '')::INT,
            COALESCE((p_repro_payload->>'teat_sealant')::BOOLEAN, false),
            NULLIF(p_repro_payload->>'periodo_secagem', '')::INT,
            p_repro_payload->>'sexo_cria',
            p_repro_payload->>'id_cria',
            NULLIF(p_repro_payload->>'touro_animal_id', '')::UUID,
            NULLIF(p_repro_payload->>'semen_produto_id', '')::UUID,
            v_auth_tenant,
            v_fazenda
        ) RETURNING id INTO v_event_id;
    END IF;

    -- REP-07: uma linha por cria (gemelar, natimorto em parto gemelar, sem brinco). O atalho antigo de
    -- cria única (criar_bezerro + id_cria) continua valendo para quem ainda envia assim (fila offline).
    IF v_tipo = 'Parto' AND COALESCE(p_repro_payload->>'status', 'completed') = 'completed' THEN
        v_crias := CASE
            WHEN jsonb_typeof(p_repro_payload->'crias') = 'array' THEN p_repro_payload->'crias'
            WHEN COALESCE((p_repro_payload->>'criar_bezerro')::BOOLEAN, false)
                 AND NULLIF(btrim(COALESCE(p_repro_payload->>'id_cria', '')), '') IS NOT NULL
                THEN jsonb_build_array(jsonb_build_object(
                        'brinco', p_repro_payload->>'id_cria', 'sexo', p_repro_payload->>'sexo_cria',
                        'peso_nascimento', p_repro_payload->>'peso_nascimento', 'vivo', true))
        END;
        PERFORM public.reproducao_registrar_crias(
            v_event_id, v_auth_tenant, v_crias,
            COALESCE((p_repro_payload->>'cadastrar_crias')::BOOLEAN, true),
            NULLIF(btrim(COALESCE(p_repro_payload->>'touro', '')), ''));
    END IF;

    PERFORM public.recalcular_fase_reprodutiva(p_animal_id, v_auth_tenant);

    IF v_tem_produtos THEN
        FOR v_produto IN SELECT * FROM jsonb_array_elements(p_produtos)
        LOOP
            SELECT id, is_storable, nome, custo_medio,
                   COALESCE(GREATEST(carencia_abate_dias, carencia_dias), carencia_abate_dias, carencia_dias, 0) AS carencia_abate,
                   COALESCE(carencia_leite_dias, 0) AS carencia_leite
              INTO v_produto_db
              FROM produtos
             WHERE id = (v_produto->>'produto_id')::UUID AND tenant_id = v_auth_tenant;

            v_qtd := (v_produto->>'quantidade')::NUMERIC;
            v_custo_unit := COALESCE(NULLIF(v_produto_db.custo_medio, 0), (v_produto->>'custo_medio')::NUMERIC, (v_produto->>'valor_unitario')::NUMERIC, 0);
            v_carencia := COALESCE(v_produto_db.carencia_abate, 0);
            v_deposito := NULLIF(v_produto->>'deposito_id', '')::UUID;
            v_sa_id := NULL;
            v_sanidade_id := NULL;
            -- REP-12: dose de sêmen sai do estoque e soma no custo do evento, mas NÃO é medicamento: sem linha de sanidade nem carência.
            SELECT EXISTS (
                SELECT 1 FROM produtos pr JOIN categorias_sistema cs ON cs.id IN (pr.categoria_id, pr.subcategoria_id)
                 WHERE pr.id = v_produto_db.id AND lower(translate(cs.nome, 'êéÊÉ', 'eeEE')) LIKE 'semen%'
            ) INTO v_eh_semen;

            IF v_deposito IS NOT NULL AND NOT EXISTS (
                SELECT 1 FROM depositos WHERE id = v_deposito AND tenant_id = v_auth_tenant
            ) THEN
                RAISE EXCEPTION 'Depósito inválido para a baixa de estoque.';
            END IF;

            -- D-10: o fármaco custa o custo médio do produto NA DATA do evento (lançamento retroativo),
            -- como no manejo sanitário. Sem histórico até a data, vale o custo atual (nunca zero).
            v_retro := FALSE;
            v_terceiros := v_deposito IS NOT NULL AND public.fn_deposito_de_terceiros(v_deposito);
            IF NOT v_terceiros AND v_data_evento < v_hoje THEN
                SELECT i.custo_medio, i.tem_historico INTO v_cm_data, v_tem_hist
                  FROM public.fn_custo_medio_em_info(v_auth_tenant, v_produto_db.id, v_deposito, v_data_evento) i;
                IF COALESCE(v_tem_hist, FALSE) AND COALESCE(v_cm_data, 0) > 0 THEN
                    v_custo_unit := v_cm_data;
                    v_retro := TRUE;
                END IF;
            END IF;

            IF NOT v_eh_semen THEN
                -- A carência do produto vale para a matriz tratada (abate e leite), como no manejo sanitário.
                INSERT INTO sanidade (
                    produto, produto_id, dose, data_manejo, animal_id, status, observacao, tenant_id, fazenda_id,
                    tipo, titulo, carencia_dias, carencia_abate_dias, carencia_leite_dias, deposito_id, veterinario
                ) VALUES (
                    COALESCE(v_produto_db.nome, 'Produto'),
                    v_produto_db.id,
                    v_qtd || ' un',
                    v_data_evento,
                    p_animal_id,
                    'REALIZADO',
                    'Fármaco aplicado em manejo reprodutivo [REF:' || v_event_id || ']',
                    v_auth_tenant,
                    v_fazenda,
                    'medicamento',
                    'Manejo reprodutivo — ' || COALESCE(v_tipo, 'evento'),
                    v_carencia, v_carencia, COALESCE(v_produto_db.carencia_leite, 0),
                    v_deposito,
                    NULLIF(p_repro_payload->>'tecnico', '')
                ) RETURNING id INTO v_sanidade_id;

                INSERT INTO sanidade_animais (
                    sanidade_id, animal_id, produto_id, quantidade_dose, valor_unitario_aplicado,
                    data_aplicacao, valor_total_aplicado, tenant_id, fazenda_id
                ) VALUES (
                    v_sanidade_id, p_animal_id, v_produto_db.id, v_qtd, v_custo_unit,
                    v_data_evento, v_qtd * v_custo_unit, v_auth_tenant, v_fazenda
                ) RETURNING id INTO v_sa_id;
            END IF;
            v_custo_final := v_custo_unit;

            IF v_produto_db.is_storable = TRUE AND v_deposito IS NOT NULL THEN
                IF v_retro THEN
                    PERFORM set_config('tauze.manter_custo', '1', true);
                END IF;
                INSERT INTO movimentacoes_estoque (
                    tenant_id, fazenda_id, produto_id, deposito_id, tipo,
                    quantidade, custo_unitario, data_movimentacao,
                    origem_destino, responsavel
                ) VALUES (
                    v_auth_tenant, v_fazenda, v_produto_db.id, v_deposito, 'SAIDA',
                    v_qtd, v_custo_unit, v_data_evento,
                    'Manejo Reprodutivo [REF:' || v_event_id || ']: ' || COALESCE(v_produto_db.nome, 'Fármaco'),
                    v_responsavel
                );
                PERFORM set_config('tauze.manter_custo', '', true);
                -- O animal leva o MESMO custo que o razão gravou (o gatilho do estoque decide o custo da
                -- saída; em depósito de terceiros é zero).
                SELECT m.custo_unitario INTO v_custo_final
                  FROM movimentacoes_estoque m
                 WHERE m.tenant_id = v_auth_tenant AND m.tipo = 'SAIDA' AND m.produto_id = v_produto_db.id
                   AND m.origem_destino LIKE '%[REF:' || v_event_id || ']%'
                 ORDER BY m.created_at DESC LIMIT 1;
                v_custo_final := COALESCE(v_custo_final, v_custo_unit);
            ELSIF v_terceiros THEN
                v_custo_final := 0;
            END IF;

            -- O gatilho trg_auto_custo_sanidade_animais troca o valor do INSERT pela média atual dos
            -- saldos; este UPDATE só das colunas valor_* não o dispara e deixa o custo certo.
            UPDATE sanidade_animais
               SET valor_unitario_aplicado = v_custo_final, valor_total_aplicado = v_qtd * v_custo_final
             WHERE id = v_sa_id;
            v_total_final := v_total_final + v_qtd * v_custo_final;
        END LOOP;

        UPDATE eventos_reprodutivos SET custo = v_total_final WHERE id = v_event_id AND tenant_id = v_auth_tenant;
    END IF;

    RETURN v_event_id;
END;
$function$;

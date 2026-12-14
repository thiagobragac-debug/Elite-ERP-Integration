-- PCT-15 · Fechamento do confinamento calculado no servidor (CONF-01, CONF-02, CONF-03).
--
-- Antes: GMD, dias de cocho e @ produzidas eram calculados no navegador e gravados como vinham; o custo do ciclo não
-- tinha aquisição nem operacional; não havia entrada, mortes nem saídas parciais.
-- Agora:
--  1. confinamento ganha: cabecas_entrada (gravada no check-in por gatilho), cabecas_saida, mortes, mortalidade_pct,
--     animal_dias e o custo por natureza (aquisição, nutrição, sanidade, operacional, outros).
--  2. fn_confinamento_fechamento() (interna) faz TODA a conta; previa_encerramento_confinamento() devolve a prévia
--     sem gravar; encerrar_ciclo_confinamento() (assinatura nova, sem números do navegador) grava o resultado.
--  3. A assinatura antiga continua existindo só como adaptador (ignora os números enviados) até o front novo estar
--     publicado em todo lugar; depois ela pode ser removida.
--  4. Parâmetro novo em fazendas.configuracoes.pecuaria: diariaOperacionalConfinamento (R$/cab/dia; padrão 0 = "não
--     informado"), lido por fn_pecuaria_parametro.
--
-- Fórmulas (CONF-01): dof_real = data_fim − data_inicio (mín. 1); gmd = (peso_final − peso_entrada) ÷ dof (nulo sem peso
-- de entrada; recusa > 5); @ produzidas = cabeças × (peso_final × rend − peso_entrada × (rend − 4)) ÷ 100 ÷ 15, com o
-- rendimento do parâmetro rendimentoCarcaca (padrão 52). custo_total_ciclo continua SEM a aquisição (PCT-14: o
-- confinamento mede o custo de engordar) e passa a somar o custo operacional; a aquisição fica em coluna própria.
-- Idempotente.

-- ── 1. Colunas e gatilho do check-in ────────────────────────────────────────────────────────────
ALTER TABLE public.confinamento
    ADD COLUMN IF NOT EXISTS cabecas_entrada   integer,
    ADD COLUMN IF NOT EXISTS cabecas_saida     integer,
    ADD COLUMN IF NOT EXISTS mortes            integer,
    ADD COLUMN IF NOT EXISTS mortalidade_pct   numeric,
    ADD COLUMN IF NOT EXISTS animal_dias       integer,
    ADD COLUMN IF NOT EXISTS custo_aquisicao   numeric,
    ADD COLUMN IF NOT EXISTS custo_nutricao    numeric,
    ADD COLUMN IF NOT EXISTS custo_sanidade    numeric,
    ADD COLUMN IF NOT EXISTS custo_operacional numeric,
    ADD COLUMN IF NOT EXISTS custo_outros      numeric;

CREATE OR REPLACE FUNCTION public.trg_confinamento_cabecas_entrada()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $fn$
BEGIN
    -- Cabeças que entraram = animais vivos do lote na data do check-in (base da mortalidade e do custo/cabeça).
    IF NEW.cabecas_entrada IS NULL AND NEW.lote_id IS NOT NULL THEN
        SELECT count(*) INTO NEW.cabecas_entrada
          FROM public.animais a
         WHERE a.tenant_id = NEW.tenant_id AND a.lote_id = NEW.lote_id AND a.deleted_at IS NULL
           AND upper(coalesce(a.status, '')) IN ('ATIVO', 'QUARENTENA');
    END IF;
    RETURN NEW;
END
$fn$;

DROP TRIGGER IF EXISTS trg_confinamento_cabecas_entrada ON public.confinamento;
CREATE TRIGGER trg_confinamento_cabecas_entrada
    BEFORE INSERT ON public.confinamento
    FOR EACH ROW EXECUTE FUNCTION public.trg_confinamento_cabecas_entrada();
REVOKE ALL ON FUNCTION public.trg_confinamento_cabecas_entrada() FROM PUBLIC, anon, authenticated;

-- ── 2. A conta do fechamento (interna) ──────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_confinamento_fechamento(p_tenant uuid, p_id uuid, p_data_fim date, p_peso_final numeric)
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $fn$
#variable_conflict use_column
DECLARE
    v_c       public.confinamento%ROWTYPE;
    v_rend    numeric := public.fn_pecuaria_parametro(p_tenant, 'rendimentoCarcaca', 40, 65, 52);
    v_diaria  numeric := public.fn_pecuaria_parametro(p_tenant, 'diariaOperacionalConfinamento', 0, 500, 0);
    v_dof     int;
    v_gmd     numeric;
    v_vivos   int;
    v_entrada int;
    v_saida   int;
    v_mortes  int;
    v_arrobas numeric;
    v_dias    numeric;
    v_aq      numeric;
    v_nu      numeric;
    v_sa      numeric;
    v_ou      numeric;
    v_op      numeric;
    v_tem     boolean;
    v_custo   numeric;
    v_pode_fin boolean := (auth.uid() IS NULL OR public.fn_pode_modulo('financeiro', 'read'));
    cr        public.resultado_lote_calc;
    v_margem  numeric;
BEGIN
    SELECT * INTO v_c FROM public.confinamento WHERE id = p_id AND tenant_id = p_tenant AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Curral não encontrado.';
    END IF;

    v_dof := GREATEST(1, p_data_fim - COALESCE(v_c.data_inicio, p_data_fim));
    IF COALESCE(v_c.peso_entrada, 0) > 0 AND p_peso_final IS NOT NULL THEN
        v_gmd := round((p_peso_final - v_c.peso_entrada) / v_dof, 3);
        IF v_gmd > 5 THEN
            RAISE EXCEPTION 'GMD de % kg/dia é impossível (máximo 5). Confira o peso de entrada (%), o peso de saída (%) e as datas.',
                replace(v_gmd::text, '.', ','), v_c.peso_entrada, p_peso_final;
        END IF;
    END IF;

    IF v_c.lote_id IS NULL THEN
        v_vivos := 0; v_mortes := 0; v_saida := 0;
    ELSE
        SELECT count(*) FILTER (WHERE a.lote_id = v_c.lote_id AND upper(coalesce(a.status, '')) IN ('ATIVO', 'QUARENTENA')),
               count(*) FILTER (WHERE upper(coalesce(a.baixa_tipo, '')) = 'MORTE'
                                  AND (v_c.data_inicio IS NULL OR a.baixa_data >= v_c.data_inicio) AND a.baixa_data <= p_data_fim),
               count(*) FILTER (WHERE upper(coalesce(a.status, '')) NOT IN ('MORTO', 'DESCARTADO', 'EXTRAVIADO'))
          INTO v_vivos, v_mortes, v_saida
          FROM public.animais a
         WHERE a.tenant_id = p_tenant AND a.deleted_at IS NULL AND COALESCE(a.lote_id, a.lote_saida_id) = v_c.lote_id;
    END IF;
    v_entrada := COALESCE(v_c.cabecas_entrada, v_saida + v_mortes);

    IF COALESCE(v_c.peso_entrada, 0) > 0 AND p_peso_final IS NOT NULL THEN
        v_arrobas := round(v_vivos * (p_peso_final * v_rend / 100.0 - v_c.peso_entrada * (v_rend - 4) / 100.0) / 15.0, 3);
    END IF;

    -- Animal-dias: presença de cada animal no lote dentro do ciclo (vw_frota_estadias_lote).
    SELECT COALESCE(sum(GREATEST(LEAST(e.fim, p_data_fim) - GREATEST(e.ini, COALESCE(v_c.data_inicio, e.ini)), 0)), 0)
      INTO v_dias
      FROM public.vw_frota_estadias_lote e
     WHERE e.tenant_id = p_tenant AND e.lote_id = v_c.lote_id;

    -- Custo do ciclo: tudo que o lote consumiu entre a entrada e a saída (motor único), por natureza.
    -- Aquisição à parte (não entra no custo do ciclo, PCT-14). Sem nenhum lançamento: desconhecido (NULL), não R$ 0.
    IF v_c.lote_id IS NOT NULL THEN
        SELECT sum(l.valor) FILTER (WHERE l.componente = 'AQUISICAO'),
               sum(l.valor) FILTER (WHERE l.componente = 'NUTRICAO' AND l.data BETWEEN COALESCE(v_c.data_inicio, DATE '1900-01-01') AND p_data_fim),
               sum(l.valor) FILTER (WHERE l.componente IN ('SANIDADE', 'SANIDADE_SERVICO') AND l.data BETWEEN COALESCE(v_c.data_inicio, DATE '1900-01-01') AND p_data_fim),
               sum(l.valor) FILTER (WHERE l.componente NOT IN ('AQUISICAO', 'NUTRICAO', 'SANIDADE', 'SANIDADE_SERVICO')
                                      AND l.data BETWEEN COALESCE(v_c.data_inicio, DATE '1900-01-01') AND p_data_fim),
               bool_or(l.componente <> 'AQUISICAO' AND l.data BETWEEN COALESCE(v_c.data_inicio, DATE '1900-01-01') AND p_data_fim)
          INTO v_aq, v_nu, v_sa, v_ou, v_tem
          FROM public.vw_custo_animal_lancamentos l
          JOIN public.animais a ON a.id = l.animal_id AND a.tenant_id = p_tenant
         WHERE l.tenant_id = p_tenant AND COALESCE(a.lote_id, a.lote_saida_id) = v_c.lote_id;
    END IF;
    v_op := round(v_diaria * v_dias, 2);
    IF COALESCE(v_tem, false) OR v_op > 0 THEN
        v_custo := round(COALESCE(v_nu, 0) + COALESCE(v_sa, 0) + COALESCE(v_ou, 0) + v_op, 2);
    END IF;

    -- Receita e margem (só com permissão do Financeiro): lê o MESMO resultado do lote (resultado_lote).
    IF v_pode_fin AND v_c.lote_id IS NOT NULL THEN
        SELECT * INTO cr FROM public.fn_resultado_lotes_calc(p_tenant, ARRAY[v_c.lote_id],
               CASE WHEN auth_helpers.fazendas_do_usuario() IS NULL THEN NULL ELSE v_c.fazenda_id END);
        IF cr.lote_id IS NOT NULL THEN
            v_margem := round(cr.receita - cr.custo_vendidos - cr.custo_perdas - v_op, 2);
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'dof_real', v_dof,
        'gmd_realizado', v_gmd,
        'cabecas', v_vivos,
        'arrobas_produzidas', v_arrobas,
        'rendimento_pct', v_rend,
        'cabecas_entrada', v_entrada,
        'cabecas_saida', v_saida,
        'mortes', v_mortes,
        'mortalidade_pct', CASE WHEN v_entrada > 0 THEN round(v_mortes::numeric / v_entrada * 100, 2) END,
        'animal_dias', v_dias,
        'custo_aquisicao', round(v_aq, 2),
        'custo_nutricao', round(v_nu, 2),
        'custo_sanidade', round(v_sa, 2),
        'custo_operacional', CASE WHEN v_diaria > 0 THEN v_op END,
        'custo_outros', round(v_ou, 2),
        'custo_total_ciclo', v_custo,
        'custo_cabeca_dia', CASE WHEN v_custo IS NOT NULL AND v_dias > 0 THEN round(v_custo / v_dias, 2) END,
        'diaria_operacional', v_diaria,
        'receita', CASE WHEN cr.lote_id IS NOT NULL THEN cr.receita END,
        'resultado_pendente_acerto', CASE WHEN cr.lote_id IS NOT NULL THEN (cr.vendidas = 0 OR cr.receita_estimada) END,
        'margem', v_margem,
        'margem_cabeca', CASE WHEN v_margem IS NOT NULL AND cr.vendidas > 0 THEN round(v_margem / cr.vendidas, 2) END
    );
END
$fn$;

REVOKE ALL ON FUNCTION public.fn_confinamento_fechamento(uuid, uuid, date, numeric) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_confinamento_fechamento(uuid, uuid, date, numeric) TO service_role;

-- ── Prévia (não grava) ──────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.previa_encerramento_confinamento(p_id uuid, p_tenant_id uuid, p_data_fim date, p_peso_final numeric)
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $fn$
DECLARE v_j jsonb;
BEGIN
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_confinamento', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o confinamento.' USING ERRCODE = '42501';
    END IF;
    IF p_data_fim IS NULL THEN
        RAISE EXCEPTION 'Informe a data de saída.';
    END IF;
    v_j := public.fn_confinamento_fechamento(p_tenant_id, p_id, p_data_fim, p_peso_final);
    -- Custo é dado financeiro: sem a permissão, só os números zootécnicos.
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        v_j := v_j - ARRAY['custo_aquisicao', 'custo_nutricao', 'custo_sanidade', 'custo_operacional', 'custo_outros',
                           'custo_total_ciclo', 'custo_cabeca_dia', 'receita', 'margem', 'margem_cabeca'];
    END IF;
    RETURN v_j;
END
$fn$;

REVOKE ALL ON FUNCTION public.previa_encerramento_confinamento(uuid, uuid, date, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.previa_encerramento_confinamento(uuid, uuid, date, numeric) TO authenticated, service_role;

-- ── Encerramento (assinatura nova) ──────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.encerrar_ciclo_confinamento(p_id uuid, p_tenant_id uuid, p_data_fim date, p_peso_final numeric, p_destino text, p_gta text, p_liberar_animais boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant   uuid := p_tenant_id;
    v_hoje     date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_ciclo    RECORD;
    v_destino  text := upper(btrim(COALESCE(p_destino, '')));
    v_bloq     int;
    v_lib      date;
    v_liberados int := 0;
    v_f        jsonb;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_confinamento', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para encerrar ciclos de confinamento.';
    END IF;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT id, lote_id, data_inicio, status INTO v_ciclo
      FROM confinamento
     WHERE id = p_id AND tenant_id = v_tenant AND deleted_at IS NULL
       FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Curral não encontrado.';
    END IF;
    IF v_ciclo.status = 'archived' THEN
        RAISE EXCEPTION 'Este curral não está mais ativo (já foi encerrado). Atualize a página.';
    END IF;

    IF p_data_fim IS NULL OR p_data_fim > v_hoje THEN
        RAISE EXCEPTION 'A data de saída não pode ser futura.';
    END IF;
    IF v_ciclo.data_inicio IS NOT NULL AND p_data_fim < v_ciclo.data_inicio THEN
        RAISE EXCEPTION 'A data de saída não pode ser anterior à entrada (%).', v_ciclo.data_inicio;
    END IF;
    IF p_peso_final IS NULL OR p_peso_final <= 0 OR p_peso_final > 1500 THEN
        RAISE EXCEPTION 'Peso médio de saída inválido (informe entre 1 e 1500 kg).';
    END IF;
    IF v_destino NOT IN ('ABATE', 'PASTO', 'VENDA', 'OUTRO') THEN
        RAISE EXCEPTION 'Destino inválido: %.', COALESCE(p_destino, '(vazio)');
    END IF;
    IF v_destino IN ('ABATE', 'VENDA') AND NULLIF(btrim(COALESCE(p_gta, '')), '') IS NULL THEN
        RAISE EXCEPTION 'A GTA é obrigatória para o destino selecionado.';
    END IF;

    -- Abate: animal em carência de abate na data de saída não pode sair (mesma regra do embarque).
    IF v_destino = 'ABATE' AND v_ciclo.lote_id IS NOT NULL THEN
        SELECT count(DISTINCT a.id), max(c.liberacao) INTO v_bloq, v_lib
          FROM public.fn_animais_em_carencia_abate(v_tenant, p_data_fim) c
          JOIN animais a ON a.id = c.animal_id AND a.tenant_id = v_tenant AND a.deleted_at IS NULL
                        AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
         WHERE a.lote_id = v_ciclo.lote_id;
        IF v_bloq > 0 THEN
            RAISE EXCEPTION 'Bloqueio sanitário: % animal(is) do lote estão em carência de abate (liberação em %). Aguarde a liberação ou escolha outro destino.',
                v_bloq, to_char(v_lib, 'DD/MM/YYYY');
        END IF;
    END IF;

    -- Tudo calculado aqui: nenhum número vindo do navegador vale (CONF-01).
    v_f := public.fn_confinamento_fechamento(v_tenant, p_id, p_data_fim, p_peso_final);

    UPDATE confinamento
       SET data_fim = p_data_fim,
           peso_final = p_peso_final,
           destino = v_destino,
           status = 'archived',
           gmd_realizado = (v_f->>'gmd_realizado')::numeric,
           dof_real = (v_f->>'dof_real')::int,
           arrobas_produzidas = (v_f->>'arrobas_produzidas')::numeric,
           custo_total_ciclo = (v_f->>'custo_total_ciclo')::numeric,
           cabecas_entrada = (v_f->>'cabecas_entrada')::int,
           cabecas_saida = (v_f->>'cabecas_saida')::int,
           mortes = (v_f->>'mortes')::int,
           mortalidade_pct = (v_f->>'mortalidade_pct')::numeric,
           animal_dias = (v_f->>'animal_dias')::numeric::int,
           custo_aquisicao = (v_f->>'custo_aquisicao')::numeric,
           custo_nutricao = (v_f->>'custo_nutricao')::numeric,
           custo_sanidade = (v_f->>'custo_sanidade')::numeric,
           custo_operacional = (v_f->>'custo_operacional')::numeric,
           custo_outros = (v_f->>'custo_outros')::numeric,
           gta = NULLIF(btrim(COALESCE(p_gta, '')), '')
     WHERE id = p_id;

    -- Recria/Pasto: só os animais VIVOS do lote saem do confinamento (vendido/morto/excluído ficam
    -- como estão). Abate e venda têm fluxo próprio (romaneio).
    IF v_destino = 'PASTO' AND COALESCE(p_liberar_animais, false) AND v_ciclo.lote_id IS NOT NULL THEN
        UPDATE animais SET lote_id = NULL
         WHERE tenant_id = v_tenant AND lote_id = v_ciclo.lote_id AND deleted_at IS NULL
           AND upper(status) IN ('ATIVO', 'QUARENTENA');
        GET DIAGNOSTICS v_liberados = ROW_COUNT;
    END IF;

    -- Custo e margem só voltam para quem lê o Financeiro (a função é DEFINER).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        v_f := v_f - ARRAY['custo_aquisicao', 'custo_nutricao', 'custo_sanidade', 'custo_operacional', 'custo_outros',
                           'custo_total_ciclo', 'custo_cabeca_dia', 'receita', 'margem', 'margem_cabeca'];
    END IF;
    RETURN v_f || jsonb_build_object('success', true, 'animais_liberados', v_liberados);
END;
$function$;

REVOKE ALL ON FUNCTION public.encerrar_ciclo_confinamento(uuid, uuid, date, numeric, text, text, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.encerrar_ciclo_confinamento(uuid, uuid, date, numeric, text, text, boolean) TO authenticated, service_role;

-- Assinatura antiga: adaptador. Os números do navegador (GMD, dias, @, custo) são ignorados.
CREATE OR REPLACE FUNCTION public.encerrar_ciclo_confinamento(p_id uuid, p_tenant_id uuid, p_data_fim date, p_peso_final numeric, p_destino text, p_gmd_realizado numeric, p_dof_real integer, p_arrobas_produzidas numeric, p_custo_total_ciclo numeric, p_gta text, p_liberar_animais boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    SELECT public.encerrar_ciclo_confinamento(p_id, p_tenant_id, p_data_fim, p_peso_final, p_destino, p_gta, p_liberar_animais)
$function$;

REVOKE ALL ON FUNCTION public.encerrar_ciclo_confinamento(uuid, uuid, date, numeric, text, numeric, integer, numeric, numeric, text, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.encerrar_ciclo_confinamento(uuid, uuid, date, numeric, text, numeric, integer, numeric, numeric, text, boolean) TO authenticated, service_role;

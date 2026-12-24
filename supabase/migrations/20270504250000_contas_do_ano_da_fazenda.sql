-- Lote 14: contas que não fechavam ao longo de um ano de fazenda (exploração de 24/12/2026).
do $guarda$
declare r record;
begin
  for r in select * from (values
    ('public.get_posicao_estoque(uuid,uuid,date)', 'a9dc5919e0073e84d74b1e340e0fcfc3'),
    ('public.get_kardex(uuid,uuid,uuid,date,date)', '456e7e37b8b1c8473bba45c7a0407a79'),
    ('public.trg_historico_mov_data_valida()', '01c66e019ec5f9f4de5c4b213be2d387'),
    ('public.fn_rebanho_periodo_aberto()', '8476135a9bd526ad25cd4f11d34928ed'),
    ('public.rpc_baixar_animal(uuid,uuid[],text,date,text,text,numeric,numeric,text)', '42366029c939d8becf6913235653fa4f'),
    ('public.custo_animal_itens(uuid,uuid)', 'e0c37f18f06810a96793a56ff0b6a693'),
    ('public.custo_animais_resumo(uuid,uuid[],uuid,uuid)', '82cdecadd09fab8901b1751fe26dbb31'),
    ('public.fn_recorrencias_gerar(uuid,uuid[],uuid)', 'efa50acb867ec8b0692f9f6bf90c25f1')
  ) x(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) <> r.m then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.f;
    end if;
  end loop;
end
$guarda$;
do $guarda$
declare r record;
begin
  for r in select * from (values
    ('public.process_romaneio_embarque(jsonb,uuid,uuid)', '996ba6ed670c43babd1f9a417223d09b', '20270504140000')
  ) x(f, m, arq) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) = r.m then
      raise exception 'Aplique antes a migration % (ela recria %).', r.arq, r.f;
    end if;
  end loop;
end
$guarda$;

-- G1. O ganho de peso já reconhecido mês a mês sai do resultado quando o animal sai (a venda traz o lucro inteiro); animal
-- no caminhão continua no rebanho; e cada mês pertence à fazenda em que o animal estava.
CREATE OR REPLACE FUNCTION public.financeiro_dre_economico(p_inicio date, p_fim date, p_fazenda uuid DEFAULT NULL::uuid, p_centro_custo text DEFAULT NULL::text)
 RETURNS TABLE(grupo text, linha text, mes date, valor numeric, qtd bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_t  uuid := auth_helpers.get_tenant_efetivo();
    v_cc text := NULLIF(lower(btrim(COALESCE(p_centro_custo, ''))), '');
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);
    IF p_inicio IS NULL OR p_fim IS NULL OR p_fim < p_inicio OR p_fim - p_inicio > 800 THEN
        RAISE EXCEPTION 'Informe um período válido (até 800 dias).' USING ERRCODE = '22023';
    END IF;

    -- depreciação: só sem filtro de centro de custo
    IF v_cc IS NULL THEN
        RETURN QUERY
        SELECT 'DEPRECIACAO'::text, 'Depreciação de máquinas (pelo uso ou pelo tempo, o que for maior)'::text, d.mes,
               -- período que corta o mês leva só a parte dos dias
               round(sum(d.valor * GREATEST(LEAST(d.fim, p_fim) - GREATEST(d.ini, p_inicio) + 1, 0) / (d.fim - d.ini + 1)), 2),
               count(DISTINCT d.maquina_id)
          FROM public.fn_frota_depreciacao_mensal(v_t, p_fim) d
         WHERE d.valor > 0 AND d.fim >= p_inicio AND d.ini <= p_fim
           AND (p_fazenda IS NULL OR d.fazenda_id = p_fazenda)
         GROUP BY d.mes
        HAVING round(sum(d.valor * GREATEST(LEAST(d.fim, p_fim) - GREATEST(d.ini, p_inicio) + 1, 0) / (d.fim - d.ini + 1)), 2) <> 0;
    END IF;

    -- variação do valor do rebanho (bovinocultura)
    IF v_cc IS NULL OR v_cc = 'bovinocultura' THEN
        RETURN QUERY
        WITH meses AS (
            SELECT gs::date AS m_ini,
                   LEAST((gs + interval '1 month - 1 day')::date, p_fim) AS m_fim,
                   GREATEST(gs::date, p_inicio) - 1 AS ref
              FROM generate_series(date_trunc('month', p_inicio::timestamp), date_trunc('month', p_fim::timestamp), interval '1 month') gs
        ), preco AS (
            SELECT mo.m_ini, mo.m_fim, mo.ref,
                   (SELECT q.value FROM public.vw_mercado_cotacoes q WHERE q.indicator = 'boi_gordo_cepea' AND q.principal AND q.date <= mo.m_fim ORDER BY q.date DESC LIMIT 1) AS p_fim,
                   (SELECT q.value FROM public.vw_mercado_cotacoes q WHERE q.indicator = 'boi_gordo_cepea' AND q.principal AND q.date <= mo.ref ORDER BY q.date DESC LIMIT 1) AS p_ref,
                   (SELECT q.value FROM public.vw_mercado_cotacoes q WHERE q.indicator = 'bezerro_ms_cepea' AND q.principal AND q.date <= mo.m_fim ORDER BY q.date DESC LIMIT 1) AS bz_fim,
                   (SELECT q.value FROM public.vw_mercado_cotacoes q WHERE q.indicator = 'bezerro_ms_cepea' AND q.principal AND q.date <= mo.ref ORDER BY q.date DESC LIMIT 1) AS bz_ref
              FROM meses mo
        ), base AS (
            SELECT pr.m_ini, a.id AS animal_id, (a.baixa_data IS NULL OR a.baixa_data > pr.m_fim) AS viva,
                   -- rendimento de carcaça configurável por fazenda (parâmetro rendimentoCarcaca; padrão 52%); @ = 15 kg de carcaça
                   public.fn_pecuaria_parametro(v_t, 'rendimentoCarcaca', 40, 65, 52, fz.fazenda_id) / 100.0 / 15.0 AS k,
                   public.fn_pecuaria_parametro(v_t, 'rendimentoCarcaca', 40, 65, 52, fr.fazenda_id) / 100.0 / 15.0 AS k_ref, a.peso_inicial, a.valor_compra, COALESCE(a.data_entrada, a.created_at::date) AS entrada,
                   pr.m_fim, pr.ref, pr.p_fim, pr.p_ref, pr.bz_fim, pr.bz_ref,
                   -- categoria (mesma regra de utils/valorRebanho): vaca gorda com 12% de deságio; bezerro por cabeça
                   CASE WHEN lower(COALESCE(a.categoria, '')) ~ '^(vaca|matriz)' THEN 0.88 ELSE 1 END AS f_cat,
                   lower(COALESCE(a.categoria, '')) ~ '^bezerr' AS bezerro
              FROM preco pr
              JOIN public.animais a ON a.tenant_id = v_t AND a.deleted_at IS NULL AND a.status <> 'EXCLUIDO'
               AND COALESCE(a.data_entrada, a.created_at::date) <= pr.m_fim
               AND (a.baixa_data > pr.m_fim OR (a.baixa_data IS NULL AND a.status IN ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO'))
                    -- saiu neste mês e já tinha variação reconhecida nos anteriores
                    OR (a.baixa_data BETWEEN pr.ref + 1 AND pr.m_fim AND COALESCE(a.data_entrada, a.created_at::date) <= pr.ref))
              -- fazenda em que o animal estava no fim do mês (ou no dia da saída) e na referência
              CROSS JOIN LATERAL (SELECT COALESCE((SELECT h.fazenda_origem_id FROM public.historico_movimentacao_animal h
                        WHERE h.animal_id = a.id AND h.fazenda_origem_id IS NOT NULL AND h.fazenda_id IS NOT NULL AND h.fazenda_origem_id <> h.fazenda_id
                          AND (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date > LEAST(pr.m_fim, COALESCE(a.baixa_data, pr.m_fim))
                        ORDER BY h.data_movimentacao, h.created_at LIMIT 1), a.fazenda_id) AS fazenda_id) fz
              CROSS JOIN LATERAL (SELECT COALESCE((SELECT h.fazenda_origem_id FROM public.historico_movimentacao_animal h
                        WHERE h.animal_id = a.id AND h.fazenda_origem_id IS NOT NULL AND h.fazenda_id IS NOT NULL AND h.fazenda_origem_id <> h.fazenda_id
                          AND (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date > pr.ref
                        ORDER BY h.data_movimentacao, h.created_at LIMIT 1), a.fazenda_id) AS fazenda_id) fr
             WHERE pr.p_fim IS NOT NULL AND (p_fazenda IS NULL OR fz.fazenda_id = p_fazenda)
               -- CPC 29: matrizes e touros também são ativo biológico e variam o resultado
        ), val AS (
            SELECT b.m_ini, b.animal_id, b.viva,
                   CASE WHEN b.bezerro AND b.bz_fim IS NOT NULL THEN b.bz_fim
                        ELSE COALESCE((SELECT p.peso FROM public.pesagens p WHERE p.animal_id = b.animal_id AND p.deleted_at IS NULL AND p.peso > 0
                                    AND p.data_pesagem <= b.m_fim ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1),
                                NULLIF(b.peso_inicial, 0)) * b.k * b.p_fim * b.f_cat
                   END AS v_fim,
                   CASE WHEN b.entrada <= b.ref THEN
                            CASE WHEN b.bezerro AND b.bz_fim IS NOT NULL THEN b.bz_ref
                                 ELSE COALESCE((SELECT p.peso FROM public.pesagens p WHERE p.animal_id = b.animal_id AND p.deleted_at IS NULL AND p.peso > 0
                                    AND p.data_pesagem <= b.ref ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1),
                                NULLIF(b.peso_inicial, 0)) * b.k_ref * b.p_ref * b.f_cat END
                        END AS v_ref,
                   CASE WHEN b.entrada > b.ref OR NOT b.viva THEN
                            COALESCE(NULLIF(b.valor_compra, 0),
                                     CASE WHEN b.bezerro AND b.bz_fim IS NOT NULL THEN (SELECT q.value FROM public.vw_mercado_cotacoes q WHERE q.indicator = 'bezerro_ms_cepea' AND q.principal AND q.date <= b.entrada ORDER BY q.date DESC LIMIT 1)
                                          ELSE NULLIF(b.peso_inicial, 0) * b.k * b.f_cat *
                                               (SELECT q.value FROM public.vw_mercado_cotacoes q WHERE q.indicator = 'boi_gordo_cepea' AND q.principal AND q.date <= b.entrada ORDER BY q.date DESC LIMIT 1)
                                     END)
                   END AS v_ent
              FROM base b
        )
        SELECT 'VAR_REBANHO'::text, 'Variação do valor do rebanho (a mercado, não realizada)'::text, v.m_ini,
               round(sum(CASE WHEN v.viva THEN v.v_fim - COALESCE(v.v_ref, v.v_ent) ELSE v.v_ent - v.v_ref END), 2), count(*)
          FROM val v
         WHERE CASE WHEN v.viva THEN v.v_fim - COALESCE(v.v_ref, v.v_ent) ELSE v.v_ent - v.v_ref END IS NOT NULL
         GROUP BY v.m_ini
        HAVING round(sum(CASE WHEN v.viva THEN v.v_fim - COALESCE(v.v_ref, v.v_ent) ELSE v.v_ent - v.v_ref END), 2) <> 0;
    END IF;
END $function$;

-- G6. Data do último fato de cada animal: entrada, pesagem, manejo, reprodução e transferência entre fazendas.
CREATE OR REPLACE FUNCTION public.fn_ultimo_registro_animal(p_animal uuid)
 RETURNS date
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  SELECT greatest(
    public.fn_data_entrada_animal(p_animal),
    (SELECT max(p.data_pesagem) FROM public.pesagens p WHERE p.animal_id = p_animal AND p.deleted_at IS NULL AND p.data_pesagem <= public.fn_hoje()),
    (SELECT max(s.data_manejo) FROM public.sanidade s WHERE s.animal_id = p_animal AND s.deleted_at IS NULL AND s.status = 'REALIZADO' AND s.data_manejo <= public.fn_hoje()),
    (SELECT max(e.data_evento::date) FROM public.eventos_reprodutivos e
      WHERE e.animal_id = p_animal AND e.deleted_at IS NULL AND e.data_evento::date <= public.fn_hoje()
        AND coalesce(lower(e.status), 'completed') NOT IN ('cancelled', 'draft', 'scheduled', 'planned')),
    (SELECT max((h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date) FROM public.historico_movimentacao_animal h
      WHERE h.animal_id = p_animal AND h.fazenda_origem_id IS NOT NULL AND h.fazenda_id IS NOT NULL AND h.fazenda_origem_id <> h.fazenda_id));
$function$;
REVOKE ALL ON FUNCTION public.fn_ultimo_registro_animal(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_ultimo_registro_animal(uuid) TO authenticated, service_role;
CREATE OR REPLACE FUNCTION public.rpc_baixar_animal(p_tenant_id uuid, p_animal_ids uuid[], p_tipo text, p_data date, p_motivo text DEFAULT NULL::text, p_causa text DEFAULT NULL::text, p_peso_kg numeric DEFAULT NULL::numeric, p_valor numeric DEFAULT NULL::numeric, p_documento text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_hoje    date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_tipo    text := upper(btrim(coalesce(p_tipo, '')));
    v_status  text;
    v_n       int;
    v_achados int;
    v_fora    int;
    v_antes   int;
    v_motivo  text := nullif(btrim(coalesce(p_motivo, '')), '');
    v_causa   text := nullif(btrim(coalesce(p_causa, '')), '');
    v_doc     text := nullif(btrim(coalesce(p_documento, '')), '');
    v_valor   numeric := p_valor;
    v_minima  date;
    v_brinco  text;
BEGIN
    PERFORM set_config('tauze.mover_animal', '1', true);  -- PCT-20g: troca de lote/pasto só por aqui
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_animais', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar baixa de animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;

    v_status := CASE v_tipo
                  WHEN 'MORTE'          THEN 'MORTO'
                  WHEN 'ABATE_INTERNO'  THEN 'ABATIDO'
                  WHEN 'ROUBO_EXTRAVIO' THEN 'EXTRAVIADO'
                  WHEN 'DOACAO'         THEN 'VENDIDO'
                  ELSE NULL
                END;
    IF v_status IS NULL THEN
        RAISE EXCEPTION 'Tipo de baixa inválido (use MORTE, ABATE_INTERNO, ROUBO_EXTRAVIO ou DOACAO). Descarte é uma marca no animal, não uma baixa.'
            USING ERRCODE = 'P0001';
    END IF;
    IF p_animal_ids IS NULL OR coalesce(array_length(p_animal_ids, 1), 0) = 0 THEN
        RAISE EXCEPTION 'Selecione ao menos um animal.' USING ERRCODE = 'P0001';
    END IF;
    IF array_length(p_animal_ids, 1) > 2000 THEN
        RAISE EXCEPTION 'Baixa limitada a 2000 animais por operação.' USING ERRCODE = 'P0001';
    END IF;
    IF p_data IS NULL THEN
        RAISE EXCEPTION 'Informe a data da baixa.' USING ERRCODE = 'P0001';
    END IF;
    IF p_data > v_hoje THEN
        RAISE EXCEPTION 'A data da baixa não pode ser futura.' USING ERRCODE = 'P0001';
    END IF;
    -- Mortalidade sem causa não serve para análise sanitária nem para auditoria.
    IF v_tipo = 'MORTE' AND (v_causa IS NULL OR char_length(v_causa) < 3) THEN
        RAISE EXCEPTION 'Informe a causa da morte (ex.: timpanismo, picada de cobra, pneumonia, desconhecida).'
            USING ERRCODE = 'P0001';
    END IF;
    IF p_peso_kg IS NOT NULL AND (p_peso_kg <= 0 OR p_peso_kg > 1500) THEN
        RAISE EXCEPTION 'Peso da baixa fora da faixa aceita (1 a 1500 kg).' USING ERRCODE = 'P0001';
    END IF;
    IF v_valor IS NOT NULL AND v_valor < 0 THEN
        RAISE EXCEPTION 'O valor da baixa não pode ser negativo.' USING ERRCODE = 'P0001';
    END IF;
    -- PCT-20f: indenização (morte/roubo/extravio) só se registra com o laudo ou B.O. que a sustenta.
    IF v_tipo IN ('MORTE', 'ROUBO_EXTRAVIO') AND v_valor > 0 AND (v_doc IS NULL OR char_length(v_doc) < 3) THEN
        RAISE EXCEPTION 'Indenização exige o nº do laudo ou B.O. (sem documento não há como reconhecer o ressarcimento).'
            USING ERRCODE = 'P0001';
    END IF;
    -- Abate para consumo é saída com peso (rancho de funcionários); doação não tem valor.
    IF v_tipo = 'ABATE_INTERNO' AND p_peso_kg IS NULL THEN
        RAISE EXCEPTION 'Informe o peso do animal abatido.' USING ERRCODE = 'P0001';
    END IF;
    IF v_tipo = 'DOACAO' THEN
        v_valor := 0;
    END IF;
    -- Em lote o peso e o valor valem por cabeça; uma baixa de vários animais com peso único não faz sentido.
    IF array_length(p_animal_ids, 1) > 1 AND (p_peso_kg IS NOT NULL OR v_doc IS NOT NULL) THEN
        IF (SELECT count(DISTINCT x) FROM unnest(p_animal_ids) x) > 1 THEN
            RAISE EXCEPTION 'Peso e documento são por animal: registre a baixa com esses campos animal por animal.'
                USING ERRCODE = 'P0001';
        END IF;
    END IF;

    -- Trava os animais e confere tenant/estado
    SELECT count(*) INTO v_achados
      FROM (SELECT a.id FROM public.animais a
             WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
             FOR UPDATE) t;
    v_n := (SELECT count(DISTINCT x) FROM unnest(p_animal_ids) x);
    IF v_achados <> v_n THEN
        RAISE EXCEPTION '% animal(is) não encontrado(s) neste tenant (ou já excluídos).', v_n - v_achados
            USING ERRCODE = 'P0001';
    END IF;

    SELECT count(*) INTO v_fora
      FROM public.animais a
     WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id
       AND upper(coalesce(a.status, '')) NOT IN ('ATIVO', 'QUARENTENA');
    IF v_fora > 0 THEN
        RAISE EXCEPTION '% animal(is) selecionado(s) não podem receber baixa: já baixados, vendidos, abatidos ou em embarque/trânsito.', v_fora
            USING ERRCODE = 'P0001';
    END IF;

    -- Abate na fazenda para consumo respeita a carência de abate como qualquer outro abate.
    IF v_tipo = 'ABATE_INTERNO' THEN
        SELECT count(DISTINCT c.animal_id) INTO v_fora
          FROM public.fn_animais_em_carencia_abate(p_tenant_id, p_data) c
         WHERE c.animal_id = ANY (p_animal_ids);
        IF v_fora > 0 THEN
            RAISE EXCEPTION '% animal(is) estão em carência de abate (vacina/medicamento recente) e não podem ser abatidos para consumo em %.',
                v_fora, to_char(p_data, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
        END IF;
    END IF;

    IF EXISTS (SELECT 1 FROM public.animais a
                WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id
                  AND a.data_nascimento IS NOT NULL AND p_data < a.data_nascimento) THEN
        RAISE EXCEPTION 'A data da baixa é anterior ao nascimento de algum animal selecionado.'
            USING ERRCODE = 'P0001';
    END IF;

    -- A baixa não pode vir antes do último fato registrado do animal (entrada, pesagem, manejo, evento reprodutivo):
    -- brinco trocado e data errada são os erros mais comuns e deixam o histórico incoerente.
    SELECT x.brinco, x.ultima
      INTO v_brinco, v_minima
      FROM (
        SELECT a.brinco, public.fn_ultimo_registro_animal(a.id) AS ultima
          FROM public.animais a
         WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id
      ) x
     WHERE x.ultima IS NOT NULL AND p_data < x.ultima
     ORDER BY x.ultima DESC
     LIMIT 1;
    IF v_minima IS NOT NULL THEN
        RAISE EXCEPTION 'A data da baixa (%) é anterior ao último registro do animal %: % (entrada, pesagem, manejo, reprodução ou transferência). Confira o brinco ou a data.',
            to_char(p_data, 'DD/MM/YYYY'), v_brinco, to_char(v_minima, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
    END IF;

    -- Histórico de movimentação (de onde o animal saiu), antes de limpar lote/pasto
    INSERT INTO public.historico_movimentacao_animal
        (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id, data_movimentacao,
         motivo, requer_gta, gta_confirmada, user_id, fazenda_origem_id)
    SELECT p_tenant_id, a.fazenda_id, a.id, a.lote_id, NULL,
           (p_data::timestamp AT TIME ZONE 'America/Sao_Paulo'),
           'BAIXA ' || v_tipo || coalesce(' — ' || v_motivo, ''),
           false, false, auth.uid(), a.fazenda_id
      FROM public.animais a
     WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id;

    UPDATE public.animais a
       SET status          = v_status,
           baixa_pasto_id  = a.pasto_id,
           lote_id         = NULL,
           pasto_id        = NULL,
           baixa_data      = p_data,
           baixa_tipo      = v_tipo,
           baixa_motivo    = v_motivo,
           baixa_causa     = v_causa,
           baixa_peso_kg   = p_peso_kg,
           baixa_valor     = v_valor,
           baixa_documento = v_doc
     WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id;
    GET DIAGNOSTICS v_antes = ROW_COUNT;

    -- Resumo da operação na auditoria (o trigger de animais já registra cada UPDATE)
    PERFORM public.registrar_auditoria(
        'BAIXA',
        'animais',
        NULL,
        'Baixa (' || v_tipo || ') de ' || v_antes || ' animal(is) em ' || to_char(p_data, 'DD/MM/YYYY'),
        NULL,
        jsonb_build_object('tipo', v_tipo, 'status', v_status, 'data', p_data, 'motivo', v_motivo,
                               'causa', v_causa, 'peso_kg', p_peso_kg, 'valor', v_valor, 'documento', v_doc,
                               'animais', to_jsonb(p_animal_ids)));

    RETURN jsonb_build_object('baixados', v_antes, 'status', v_status);
END;
$function$;

-- G2 e G6. O embarque confere a carência na data do embarque, e ela não vem antes do último fato do animal.
CREATE OR REPLACE FUNCTION public.process_romaneio_embarque(p_payload jsonb, p_tenant_id uuid, p_fazenda_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant   UUID;
    v_romaneio_id   UUID;
    v_item          JSONB;
    v_animal_id     UUID;
    v_animal_row    RECORD;
    v_tipo_destino  TEXT;
    v_comprador     TEXT;
    v_destino       TEXT;
    v_gta           TEXT;
    v_serie         TEXT;
    v_qtd           INT;
    v_distintos     INT;
    v_peso          NUMERIC;
    v_valor         NUMERIC;
    v_preco         NUMERIC;
    v_ids           UUID[];
    v_bloq          TEXT;
    v_bloq_qtd      INT;
    v_just          TEXT;
    v_faz_destino   UUID;  -- PCT-13
    v_brincos       TEXT;  -- PCT-13
    v_carencia_bloqueia BOOLEAN := false;  -- PCT-18 (VIVO-07)
    v_car_venda     JSONB := NULL;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda_id);

    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_romaneios', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para criar romaneios.';
    END IF;
    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM fazendas WHERE id = p_fazenda_id AND tenant_id = v_auth_tenant) THEN
        RAISE EXCEPTION 'Fazenda não encontrada neste tenant.';
    END IF;

    v_tipo_destino := upper(coalesce(p_payload->>'tipo_destino', ''));
    IF v_tipo_destino NOT IN ('VENDA', 'ABATE', 'TRANSFERENCIA') THEN
        RAISE EXCEPTION 'Informe o tipo de destino do embarque (Venda, Abate ou Transferência).';
    END IF;

    -- PCT-18 (VIVO-07, D-05): carência de abate só bloqueia VENDA de animal vivo se a fazenda escolheu "bloquear"
    -- (Configurações > Bovinocultura). Padrão: avisar e registrar. O ABATE continua sempre bloqueado.
    v_carencia_bloqueia := public.fn_pecuaria_parametro(v_auth_tenant, 'vendaVivaCarenciaBloqueia', 0, 1, 0) = 1;

    v_comprador := nullif(btrim(p_payload->'formData'->>'comprador'), '');
    v_destino   := nullif(btrim(p_payload->'formData'->>'destino'), '');
    v_gta       := nullif(btrim(p_payload->'formData'->>'gta_numero'), '');
    v_serie     := nullif(btrim(p_payload->'formData'->>'gta_serie'), '');
    IF v_comprador IS NULL THEN RAISE EXCEPTION 'Informe o comprador / destinatário.'; END IF;
    IF v_destino   IS NULL THEN RAISE EXCEPTION 'Informe o destino do embarque.'; END IF;
    IF v_gta       IS NULL THEN RAISE EXCEPTION 'O número da GTA é obrigatório para confirmar o embarque.'; END IF;

    IF jsonb_typeof(p_payload->'composicaoCarga') IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Selecione ao menos um animal para o embarque.';
    END IF;
    v_qtd := jsonb_array_length(p_payload->'composicaoCarga');
    IF v_qtd = 0 THEN
        RAISE EXCEPTION 'Selecione ao menos um animal para o embarque.';
    END IF;

    SELECT count(DISTINCT e->>'animal_id') INTO v_distintos
    FROM jsonb_array_elements(p_payload->'composicaoCarga') AS e;
    IF v_distintos <> v_qtd THEN
        RAISE EXCEPTION 'A carga contém o mesmo animal mais de uma vez.';
    END IF;

    v_valor := (p_payload->>'valorTotal')::NUMERIC;
    v_preco := (p_payload->>'preco_por_arroba')::NUMERIC;
    IF v_valor IS NULL OR v_valor < 0 THEN
        RAISE EXCEPTION 'Valor estimado da carga inválido.';
    END IF;
    IF v_preco IS NULL OR v_preco < 0 THEN
        RAISE EXCEPTION 'Preço por arroba inválido.';
    END IF;

    IF EXISTS (
        SELECT 1 FROM romaneios r
        WHERE r.tenant_id = v_auth_tenant
          AND r.gta_numero = v_gta
          AND coalesce(r.gta_serie, '') = coalesce(v_serie, '')
          AND r.status <> 'Cancelado'
    ) THEN
        RAISE EXCEPTION 'Já existe um romaneio ativo com a GTA % (série %). Cancele-o antes de reaproveitar o número.',
            v_gta, coalesce(v_serie, '—');
    END IF;

    -- Validação + trava dos animais (ordem por id evita deadlock entre embarques simultâneos).
    FOR v_item IN
        SELECT e FROM jsonb_array_elements(p_payload->'composicaoCarga') AS e
        ORDER BY e->>'animal_id'
    LOOP
        v_animal_id := (v_item->>'animal_id')::UUID;
        v_peso := (v_item->>'peso_kg')::NUMERIC;
        IF v_peso IS NULL OR v_peso <= 0 OR v_peso > 1500 THEN
            RAISE EXCEPTION 'Peso inválido para o animal % (informe entre 1 e 1500 kg).', v_item->>'brinco';
        END IF;

        SELECT id, brinco, status, lote_id, fazenda_id INTO v_animal_row
        FROM animais
        WHERE id = v_animal_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL
        FOR UPDATE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Animal % não encontrado neste tenant.', v_animal_id;
        END IF;
        IF v_animal_row.fazenda_id IS DISTINCT FROM p_fazenda_id THEN
            RAISE EXCEPTION 'O animal % (Brinco: %) pertence a outra fazenda e não pode ser embarcado aqui.',
                v_animal_id, v_animal_row.brinco;
        END IF;
        IF v_animal_row.status <> 'ATIVO' THEN
            RAISE EXCEPTION 'Animal % (Brinco: %) está com status % e não pode ser embarcado — só animais ATIVOS.',
                v_animal_id, v_animal_row.brinco, v_animal_row.status;
        END IF;
    END LOOP;

    SELECT a.id, a.brinco, public.fn_ultimo_registro_animal(a.id) AS ultima INTO v_animal_row
      FROM animais a
     WHERE a.tenant_id = v_auth_tenant AND a.id = ANY (SELECT (e->>'animal_id')::UUID FROM jsonb_array_elements(p_payload->'composicaoCarga') AS e)
       AND public.fn_ultimo_registro_animal(a.id) > COALESCE(nullif(p_payload->'formData'->>'data_embarque', '')::date, public.fn_hoje_tenant())
     ORDER BY 3 DESC LIMIT 1;
    IF FOUND THEN
        RAISE EXCEPTION 'A data do embarque é anterior ao último registro do animal %: % (entrada, pesagem, manejo, reprodução ou transferência). Confira o brinco ou a data.',
            v_animal_row.brinco, to_char(v_animal_row.ultima, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
    END IF;

    -- Carência de abate (manejo sanitário ou insumo da dieta/suplemento): a mesma regra da ficha e do confinamento.
    IF v_tipo_destino = 'ABATE' OR (v_tipo_destino = 'VENDA' AND v_carencia_bloqueia) THEN
        SELECT a.id, a.brinco, c.liberacao, c.manejo INTO v_animal_row
          FROM public.fn_animais_em_carencia_abate(v_auth_tenant, COALESCE(nullif(p_payload->'formData'->>'data_embarque', '')::date, public.fn_hoje_tenant())) c
          JOIN animais a ON a.id = c.animal_id AND a.tenant_id = v_auth_tenant
         WHERE c.animal_id = ANY (SELECT (e->>'animal_id')::UUID FROM jsonb_array_elements(p_payload->'composicaoCarga') AS e)
         ORDER BY c.liberacao DESC, a.brinco LIMIT 1;
        IF FOUND THEN
            RAISE EXCEPTION 'Bloqueio sanitário: o animal % (Brinco: %) está em período de carência de abate ativo e não pode ser embarcado (% — livre em %).',
                v_animal_row.id, v_animal_row.brinco, coalesce(v_animal_row.manejo, 'manejo sanitário'), to_char(v_animal_row.liberacao + 1, 'DD/MM/YYYY');
        END IF;
    END IF;

    -- PCT-18 (VIVO-07): venda de animal vivo em carência — permitida com confirmação; a lista e a data de liberação ficam no romaneio.
    IF v_tipo_destino = 'VENDA' AND NOT v_carencia_bloqueia THEN
        SELECT jsonb_agg(jsonb_build_object('animal_id', x.animal_id, 'brinco', x.brinco, 'liberacao', x.liberacao, 'manejo', x.manejo)
                         ORDER BY x.brinco)
          INTO v_car_venda
          FROM (SELECT c.animal_id, a.brinco, max(c.liberacao) AS liberacao, string_agg(DISTINCT c.manejo, ', ') AS manejo
                  FROM public.fn_animais_em_carencia_abate(v_auth_tenant, COALESCE(nullif(p_payload->'formData'->>'data_embarque', '')::date, public.fn_hoje_tenant())) c
                  JOIN animais a ON a.id = c.animal_id AND a.tenant_id = v_auth_tenant
                 WHERE c.animal_id = ANY (SELECT (e->>'animal_id')::UUID FROM jsonb_array_elements(p_payload->'composicaoCarga') AS e)
                 GROUP BY c.animal_id, a.brinco) x;
        IF v_car_venda IS NOT NULL AND coalesce((p_payload->>'confirma_carencia_venda')::boolean, false) IS NOT TRUE THEN
            RAISE EXCEPTION 'CARENCIA_VENDA_CONFIRMAR: % animal(is) em carência de abate (ex.: brinco %, livre em %). Confirme a venda do animal vivo ou remova-os.',
                jsonb_array_length(v_car_venda), v_car_venda->0->>'brinco', to_char((v_car_venda->0->>'liberacao')::date, 'DD/MM/YYYY')
                USING ERRCODE = 'P0001', HINT = 'CARENCIA_VENDA_CONFIRMAR';
        END IF;
    END IF;

    -- SAN-09: item do calendário sanitário marcado "bloqueia embarque" e pendente (nunca feito, vencido ou fora do prazo)
    -- trava o embarque. Quem tem permissão de escrita em sanidade libera com justificativa, que fica gravada e auditada.
    SELECT array_agg((e->>'animal_id')::UUID) INTO v_ids FROM jsonb_array_elements(p_payload->'composicaoCarga') AS e;
    SELECT count(DISTINCT b.animal_id),
           string_agg(DISTINCT '#' || b.brinco || ' (' || b.item_nome || ': ' || lower(replace(b.situacao, '_', ' ')) || ')', '; ')
      INTO v_bloq_qtd, v_bloq
      FROM public.fn_sanidade_bloqueios_embarque(v_auth_tenant, v_ids) b;
    v_just := nullif(btrim(p_payload->'override_sanitario'->>'justificativa'), '');
    IF v_bloq_qtd > 0 THEN
        IF v_just IS NULL THEN
            RAISE EXCEPTION 'Bloqueio sanitário (calendário): % animal(is) com manejo obrigatório pendente: %. Regularize o manejo ou libere com justificativa.',
                v_bloq_qtd, left(v_bloq, 400) USING ERRCODE = 'P0001', HINT = 'SANIDADE_BLOQUEIA_EMBARQUE';
        END IF;
        IF length(v_just) < 10 THEN
            RAISE EXCEPTION 'Informe uma justificativa de pelo menos 10 caracteres para liberar o embarque com pendência sanitária.';
        END IF;
        IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write') THEN
            RAISE EXCEPTION 'Acesso Negado: só quem tem permissão de escrita em sanidade pode liberar embarque com pendência sanitária.';
        END IF;
    ELSE
        v_just := NULL;
    END IF;

    -- PCT-13 (ROM-02): fazenda do grupo que recebe; sem ela, a transferência é para propriedade de terceiro.
    IF v_tipo_destino = 'TRANSFERENCIA' THEN
        v_faz_destino := nullif(p_payload->'formData'->>'fazenda_destino_id', '')::UUID;
        IF v_faz_destino = p_fazenda_id THEN
            RAISE EXCEPTION 'A fazenda de destino é a mesma de origem.';
        END IF;
        IF v_faz_destino IS NOT NULL THEN
            IF NOT EXISTS (SELECT 1 FROM fazendas WHERE id = v_faz_destino AND tenant_id = v_auth_tenant) THEN
                RAISE EXCEPTION 'Fazenda de destino não encontrada neste tenant.';
            END IF;
            v_brincos := public.fn_brincos_em_uso_na_fazenda(v_auth_tenant, v_ids, v_faz_destino);
            IF v_brincos IS NOT NULL THEN
                RAISE EXCEPTION 'Já existe animal com o mesmo brinco na fazenda de destino: %. Troque o brinco antes de transferir.', left(v_brincos, 300);
            END IF;
        END IF;
    END IF;

    -- codigo fica por conta do default da coluna (RM-AAAA-NNNN); a GTA vai em gta_numero.
    INSERT INTO romaneios (
        tenant_id, fazenda_id, comprador, comprador_cnpj, destino,
        data, status, animais_qtd, valor_estimado, nfe, gta_numero, gta_serie, gta_validade,
        placa, motorista, preco_por_arroba, tipo_veiculo, observacoes,
        especie_id, aptidao_id, fazenda_destino_id, tipo_destino, forma_preco, preco_negociado) VALUES (
        v_auth_tenant,
        p_fazenda_id,
        v_comprador,
        nullif(btrim(p_payload->'formData'->>'comprador_cnpj'), ''),
        v_destino,
        COALESCE((p_payload->'formData'->>'data_embarque')::DATE, public.fn_hoje_tenant()),
        'Pendente',
        v_qtd,
        v_valor,
        nullif(btrim(p_payload->'formData'->>'nfe_numero'), ''),
        v_gta,
        v_serie,
        nullif(p_payload->'formData'->>'gta_validade', '')::date,
        nullif(btrim(p_payload->'formData'->>'placa_veiculo'), ''),
        nullif(btrim(p_payload->'formData'->>'motorista'), ''),
        v_preco,
        COALESCE(nullif(p_payload->'formData'->>'tipo_veiculo', ''), 'TRUCK'),
        nullif(btrim(p_payload->'formData'->>'observacoes'), ''),
        p_payload->>'especie_id',
        p_payload->>'aptidao_id',
        v_faz_destino, v_tipo_destino, CASE WHEN upper(nullif(p_payload->>'forma_preco', '')) IN ('ARROBA','KG','CABECA','TOTAL') THEN upper(p_payload->>'forma_preco') END, nullif(p_payload->>'preco_negociado', '')::numeric) RETURNING id INTO v_romaneio_id;

    IF v_just IS NOT NULL THEN
        UPDATE romaneios
           SET sanidade_liberacao_motivo = v_just, sanidade_liberacao_por = auth.uid(), sanidade_liberacao_em = now()
         WHERE id = v_romaneio_id;
        PERFORM public.fn_alcada_audita(v_auth_tenant, 'romaneios', v_romaneio_id, 'LIBERACAO_SANITARIA',
            'Embarque liberado com pendência sanitária: ' || left(v_bloq, 300) || ' — ' || v_just,
            NULL, jsonb_build_object('animais', v_bloq_qtd, 'justificativa', v_just));
    END IF;

    IF v_car_venda IS NOT NULL THEN
        UPDATE romaneios SET carencia_venda = v_car_venda, carencia_venda_por = auth.uid(), carencia_venda_em = now()
         WHERE id = v_romaneio_id;
        PERFORM public.fn_alcada_audita(v_auth_tenant, 'romaneios', v_romaneio_id, 'VENDA_EM_CARENCIA',
            'Venda de animal vivo em carência de abate confirmada: ' || jsonb_array_length(v_car_venda) || ' animal(is).',
            NULL, jsonb_build_object('animais', v_car_venda));
    END IF;

    FOR v_item IN SELECT e FROM jsonb_array_elements(p_payload->'composicaoCarga') AS e
    LOOP
        INSERT INTO romaneios_animais (tenant_id, romaneio_id, animal_id, peso_embarque)
        VALUES (v_auth_tenant, v_romaneio_id, (v_item->>'animal_id')::UUID, (v_item->>'peso_kg')::NUMERIC);

        UPDATE animais
        SET status = 'EM_EMBARQUE', romaneio_id = v_romaneio_id
        WHERE id = (v_item->>'animal_id')::UUID AND tenant_id = v_auth_tenant AND status = 'ATIVO';
    END LOOP;

    -- Composição agregada (categoria + raça) para o PDF e o painel de detalhes.
    UPDATE romaneios r
    SET composicao_carga = (
        SELECT jsonb_agg(
                   jsonb_build_object(
                       'categoria',  g.categoria,
                       'raca',       g.raca,
                       'qtd',        g.qtd,
                       'peso_medio', g.peso_medio,
                       'peso_total', g.peso_total
                   )
                   ORDER BY g.qtd DESC, g.categoria
               )
        FROM (
            SELECT coalesce(a.categoria, 'Sem categoria') AS categoria,
                   coalesce(a.raca, 'Não informada')      AS raca,
                   count(*)                               AS qtd,
                   round(avg(ra.peso_embarque), 1)        AS peso_medio,
                   round(sum(ra.peso_embarque), 1)        AS peso_total
            FROM romaneios_animais ra
            JOIN animais a ON a.id = ra.animal_id
            WHERE ra.romaneio_id = v_romaneio_id
            GROUP BY 1, 2
        ) g
    )
    WHERE r.id = v_romaneio_id;

    RETURN v_romaneio_id;
END;
$function$;

-- G3. O custo do evento reprodutivo entra descontado do que já entrou pela sanidade (antes o sêmen sumia quando havia hormônio).
CREATE OR REPLACE VIEW public.vw_custo_animal_lancamentos WITH (security_invoker = true) AS
SELECT a.tenant_id,
    a.id AS animal_id,
    COALESCE(a.lote_id, a.lote_saida_id) AS lote_id,
    ((a.created_at AT TIME ZONE 'America/Sao_Paulo'::text))::date AS data,
    'AQUISICAO'::text AS componente,
    a.valor_compra AS valor,
    'animais'::text AS origem,
    a.id AS origem_id,
    NULL::text AS fase
   FROM animais a
  WHERE ((a.deleted_at IS NULL) AND (COALESCE(a.valor_compra, (0)::numeric) > (0)::numeric))
UNION ALL
 SELECT c.tenant_id,
    c.animal_id,
    COALESCE(c.lote_id, a.lote_id, a.lote_saida_id) AS lote_id,
    c.data_consumo AS data,
    'NUTRICAO'::text AS componente,
    c.valor_total_aplicado AS valor,
    'custos_animal'::text AS origem,
    c.id AS origem_id,
    fn_fase_custo_em(c.tenant_id, COALESCE(c.lote_id, a.lote_id, a.lote_saida_id), c.data_consumo) AS fase
   FROM (custos_animal c
     JOIN animais a ON (((a.id = c.animal_id) AND (a.deleted_at IS NULL))))
  WHERE (COALESCE(c.valor_total_aplicado, (0)::numeric) <> (0)::numeric)
UNION ALL
 SELECT sa.tenant_id,
    sa.animal_id,
    COALESCE(s.lote_id, a.lote_id, a.lote_saida_id) AS lote_id,
    COALESCE(sa.data_aplicacao, s.data_manejo) AS data,
    'SANIDADE'::text AS componente,
    sa.valor_total_aplicado AS valor,
    'sanidade_animais'::text AS origem,
    sa.id AS origem_id,
    fn_fase_custo_em(sa.tenant_id, COALESCE(s.lote_id, a.lote_id, a.lote_saida_id), COALESCE(sa.data_aplicacao, s.data_manejo)) AS fase
   FROM ((sanidade_animais sa
     JOIN sanidade s ON (((s.id = sa.sanidade_id) AND (s.deleted_at IS NULL) AND (upper(COALESCE(s.status, ''::text)) = 'REALIZADO'::text))))
     JOIN animais a ON (((a.id = sa.animal_id) AND (a.deleted_at IS NULL))))
  WHERE (COALESCE(sa.valor_total_aplicado, (0)::numeric) <> (0)::numeric)
UNION ALL
 SELECT s.tenant_id,
    x.animal_id,
    COALESCE(s.lote_id, a.lote_id, a.lote_saida_id) AS lote_id,
    s.data_manejo AS data,
    'SANIDADE_SERVICO'::text AS componente,
    (s.custo / (x.n)::numeric) AS valor,
    'sanidade'::text AS origem,
    s.id AS origem_id,
    fn_fase_custo_em(s.tenant_id, COALESCE(s.lote_id, a.lote_id, a.lote_saida_id), s.data_manejo) AS fase
   FROM ((sanidade s
     CROSS JOIN LATERAL ( SELECT sa.animal_id,
            count(*) OVER () AS n
           FROM sanidade_animais sa
          WHERE (sa.sanidade_id = s.id)
        UNION ALL
         SELECT s.animal_id,
            1
          WHERE ((s.animal_id IS NOT NULL) AND (NOT (EXISTS ( SELECT 1
                   FROM sanidade_animais sa
                  WHERE (sa.sanidade_id = s.id)))))) x)
     JOIN animais a ON (((a.id = x.animal_id) AND (a.deleted_at IS NULL))))
  WHERE ((s.produto_id IS NULL) AND (COALESCE(s.custo, (0)::numeric) > (0)::numeric) AND (s.deleted_at IS NULL) AND (upper(COALESCE(s.status, ''::text)) = 'REALIZADO'::text) AND (NOT (EXISTS ( SELECT 1
           FROM sanidade_animais sx
          WHERE ((sx.sanidade_id = s.id) AND (COALESCE(sx.valor_total_aplicado, (0)::numeric) <> (0)::numeric))))))
UNION ALL
 SELECT e.tenant_id,
    e.animal_id,
    COALESCE(a.lote_id, a.lote_saida_id) AS lote_id,
    e.data_evento AS data,
    'REPRODUCAO'::text AS componente,
    (e.custo - sr.ja_lancado) AS valor,
    'eventos_reprodutivos'::text AS origem,
    e.id AS origem_id,
    fn_fase_custo_em(e.tenant_id, COALESCE(a.lote_id, a.lote_saida_id), e.data_evento) AS fase
   FROM (eventos_reprodutivos e
     JOIN animais a ON (((a.id = e.animal_id) AND (a.deleted_at IS NULL))))
     CROSS JOIN LATERAL ( SELECT COALESCE(sum(COALESCE(( SELECT sum(sa.valor_total_aplicado) FROM sanidade_animais sa WHERE sa.sanidade_id = s.id AND sa.animal_id = e.animal_id),
                    CASE WHEN s.produto_id IS NULL THEN s.custo END, 0::numeric)), 0::numeric) AS ja_lancado
           FROM sanidade s
          WHERE s.tenant_id = e.tenant_id AND s.deleted_at IS NULL AND upper(COALESCE(s.status, ''::text)) = 'REALIZADO'::text AND s.observacao ~~ (('%[REF:'::text || e.id) || ']%'::text)) sr
  WHERE e.deleted_at IS NULL AND COALESCE(e.custo, 0::numeric) - sr.ja_lancado > 0.005
UNION ALL
 SELECT m.tenant_id,
    m.animal_id,
    COALESCE(m.lote_pecuario_id, a.lote_id, a.lote_saida_id) AS lote_id,
    m.data_movimentacao AS data,
    'ESTOQUE'::text AS componente,
    (m.quantidade * COALESCE(m.custo_unitario, (0)::numeric)) AS valor,
    'movimentacoes_estoque'::text AS origem,
    m.id AS origem_id,
    fn_fase_custo_em(m.tenant_id, COALESCE(m.lote_pecuario_id, a.lote_id, a.lote_saida_id), m.data_movimentacao) AS fase
   FROM (movimentacoes_estoque m
     JOIN animais a ON (((a.id = m.animal_id) AND (a.deleted_at IS NULL))))
  WHERE ((m.deleted_at IS NULL) AND (m.animal_id IS NOT NULL) AND (m.tipo = ANY (ARRAY['SAIDA'::text, 'CONSUMO'::text])) AND (COALESCE(m.observacao, ''::text) !~~ 'estorno_de:%'::text) AND (COALESCE(m.observacao, ''::text) !~~ 'trato_id:%'::text) AND (COALESCE(m.origem_destino, ''::text) !~~ '%[REF:%'::text) AND (COALESCE((m.quantidade * COALESCE(m.custo_unitario, (0)::numeric)), (0)::numeric) <> (0)::numeric) AND (NOT (EXISTS ( SELECT 1
           FROM movimentacoes_estoque x
          WHERE ((x.tenant_id = m.tenant_id) AND (x.observacao = ('estorno_de:'::text || m.id)))))))
UNION ALL
 SELECT m.tenant_id,
    es.animal_id,
    m.lote_pecuario_id AS lote_id,
    m.data_movimentacao AS data,
    'ESTOQUE'::text AS componente,
    ((m.quantidade * COALESCE(m.custo_unitario, (0)::numeric)) / (count(*) OVER (PARTITION BY m.id))::numeric) AS valor,
    'movimentacoes_estoque'::text AS origem,
    m.id AS origem_id,
    fn_fase_custo_em(m.tenant_id, m.lote_pecuario_id, m.data_movimentacao) AS fase
   FROM (movimentacoes_estoque m
     JOIN vw_frota_estadias_lote es ON (((es.lote_id = m.lote_pecuario_id) AND (es.tenant_id = m.tenant_id) AND (m.data_movimentacao >= es.ini) AND (m.data_movimentacao <= es.fim))))
  WHERE ((m.deleted_at IS NULL) AND (m.animal_id IS NULL) AND (m.lote_pecuario_id IS NOT NULL) AND (m.tipo = ANY (ARRAY['SAIDA'::text, 'CONSUMO'::text])) AND (COALESCE(m.observacao, ''::text) !~~ 'estorno_de:%'::text) AND (COALESCE(m.observacao, ''::text) !~~ 'trato_id:%'::text) AND (COALESCE(m.origem_destino, ''::text) !~~ '%[REF:%'::text) AND (COALESCE((m.quantidade * COALESCE(m.custo_unitario, (0)::numeric)), (0)::numeric) <> (0)::numeric) AND (NOT (EXISTS ( SELECT 1
           FROM movimentacoes_estoque x
          WHERE ((x.tenant_id = m.tenant_id) AND (x.observacao = ('estorno_de:'::text || m.id)))))))
UNION ALL
 SELECT v.tenant_id,
    v.animal_id,
    v.lote_id,
    ap.data,
    'MAQUINARIO'::text AS componente,
    v.custo_rateado AS valor,
    'frota_apontamentos'::text AS origem,
    v.apontamento_id AS origem_id,
    fn_fase_custo_em(v.tenant_id, v.lote_id, ap.data) AS fase
   FROM (vw_frota_maquinario_animal v
     JOIN frota_apontamentos ap ON ((ap.id = v.apontamento_id)))
  WHERE (COALESCE(v.custo_rateado, (0)::numeric) <> (0)::numeric)
UNION ALL
 SELECT v.tenant_id,
    v.animal_id,
    v.lote_id,
    f.data,
    'FRETE'::text AS componente,
    v.custo_rateado AS valor,
    'frota_fretes'::text AS origem,
    v.frete_id AS origem_id,
    fn_fase_custo_em(v.tenant_id, v.lote_id, f.data) AS fase
   FROM (vw_frota_frete_animal v
     JOIN frota_fretes f ON ((f.id = v.frete_id)))
  WHERE (COALESCE(v.custo_rateado, (0)::numeric) <> (0)::numeric)
UNION ALL
 SELECT v.tenant_id,
    v.animal_id,
    COALESCE(v.lote_destino_id, a.lote_id, a.lote_saida_id) AS lote_id,
    v.data,
    'DESPESA'::text AS componente,
    v.valor,
    'categorias_sistema'::text AS origem,
    v.categoria_id AS origem_id,
    fn_fase_custo_em(v.tenant_id, COALESCE(v.lote_destino_id, a.lote_id, a.lote_saida_id), v.data) AS fase
   FROM (vw_custo_despesa_animal v
     JOIN animais a ON (((a.id = v.animal_id) AND (a.deleted_at IS NULL))))
  WHERE (COALESCE(v.valor, (0)::numeric) <> (0)::numeric)
UNION ALL
 SELECT v.tenant_id,
    v.animal_id,
    COALESCE(a.lote_id, a.lote_saida_id) AS lote_id,
    ap.data,
    'MAQUINARIO'::text AS componente,
    v.custo_rateado AS valor,
    'frota_apontamentos'::text AS origem,
    v.apontamento_id AS origem_id,
    fn_fase_custo_em(v.tenant_id, COALESCE(a.lote_id, a.lote_saida_id), ap.data) AS fase
   FROM ((vw_pasto_maquinario_animal v
     JOIN frota_apontamentos ap ON ((ap.id = v.apontamento_id)))
     JOIN animais a ON (((a.id = v.animal_id) AND (a.deleted_at IS NULL))))
  WHERE (COALESCE(v.custo_rateado, (0)::numeric) <> (0)::numeric)
UNION ALL
 SELECT v.tenant_id,
    v.animal_id,
    COALESCE(a.lote_id, a.lote_saida_id) AS lote_id,
    v.data,
    'PASTO'::text AS componente,
    v.custo_rateado AS valor,
    v.origem,
    v.origem_id,
    fn_fase_custo_em(v.tenant_id, COALESCE(a.lote_id, a.lote_saida_id), v.data) AS fase
   FROM (vw_pasto_custo_animal v
     JOIN animais a ON (((a.id = v.animal_id) AND (a.deleted_at IS NULL))))
  WHERE (COALESCE(v.custo_rateado, (0)::numeric) <> (0)::numeric);

-- G4. Posição de estoque e ficha do item com a mesma conta do saldo na devolução ao fornecedor.
CREATE OR REPLACE FUNCTION public.get_posicao_estoque(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_data date DEFAULT NULL::date)
 RETURNS TABLE(produto_id uuid, produto_nome text, unidade text, deposito_id uuid, deposito_nome text, quantidade numeric, custo_medio numeric, valor numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_data date := COALESCE(p_data, (now() AT TIME ZONE 'America/Sao_Paulo')::date);
    v_saldo numeric; v_custo numeric; v_novo numeric; v_origem_tipo text; v_origem_custo numeric;
    v_par RECORD; r RECORD;
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_estoque() THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar a posição do estoque.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    FOR v_par IN
        SELECT DISTINCT m.produto_id AS pid, m.deposito_id AS did, p.nome AS pnome, p.unidade AS punid, d.nome AS dnome
          FROM public.movimentacoes_estoque m
          JOIN public.produtos p ON p.id = m.produto_id
          JOIN public.depositos d ON d.id = m.deposito_id
         WHERE m.tenant_id = p_tenant_id AND m.deposito_id IS NOT NULL AND m.data_movimentacao <= v_data
           AND (p_fazenda_id IS NULL OR d.fazenda_id = p_fazenda_id)
         ORDER BY p.nome, d.nome
    LOOP
        v_saldo := 0; v_custo := 0;
        FOR r IN
            SELECT m.tipo AS m_tipo, m.quantidade AS m_qtd, m.custo_unitario AS m_custo, m.observacao AS m_obs, m.origem AS m_origem
              FROM public.movimentacoes_estoque m
             WHERE m.tenant_id = p_tenant_id AND m.produto_id = v_par.pid AND m.deposito_id = v_par.did
               AND m.data_movimentacao <= v_data
             ORDER BY m.data_movimentacao ASC, m.created_at ASC
        LOOP
            IF r.m_tipo = 'ENTRADA' THEN
                v_novo := v_saldo + r.m_qtd;
                IF v_saldo <= 0 THEN
                    IF v_novo > 0 THEN v_custo := COALESCE(r.m_custo, 0); END IF;
                ELSIF v_novo > 0 THEN
                    v_custo := ((v_saldo * v_custo) + (r.m_qtd * COALESCE(r.m_custo, 0))) / v_novo;
                END IF;
                v_saldo := v_novo;
            ELSIF r.m_tipo IN ('SAIDA', 'CONSUMO') THEN
                v_novo := v_saldo - r.m_qtd;
                IF r.m_tipo = 'SAIDA' AND COALESCE(r.m_obs, '') ~ '^estorno_de:[0-9a-fA-F-]{36}$' THEN
                    SELECT o.tipo, COALESCE(o.custo_unitario, 0) INTO v_origem_tipo, v_origem_custo
                      FROM public.movimentacoes_estoque o
                     WHERE o.id = substring(r.m_obs from 12)::uuid AND o.tenant_id = p_tenant_id;
                    IF v_origem_tipo IN ('ENTRADA', 'in') AND v_novo > 0 THEN
                        v_custo := GREATEST(((v_saldo * v_custo) - (r.m_qtd * v_origem_custo)) / v_novo, 0);
                    END IF;
                END IF;
                -- EST-07: devolução ao fornecedor sai pelo custo da própria entrada (a mesma conta do saldo)
                IF r.m_tipo = 'SAIDA' AND r.m_origem = 'DEVOLUCAO_COMPRA' AND v_novo > 0 THEN
                    v_custo := GREATEST(((v_saldo * v_custo) - (r.m_qtd * COALESCE(r.m_custo, 0))) / v_novo, 0);
                END IF;
                v_saldo := v_novo;
            END IF;
        END LOOP;
        IF v_saldo <> 0 THEN
            RETURN QUERY SELECT v_par.pid, v_par.pnome, v_par.punid, v_par.did, v_par.dnome, v_saldo, v_custo, v_saldo * v_custo;
        END IF;
    END LOOP;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_kardex(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid, p_de date DEFAULT NULL::date, p_ate date DEFAULT NULL::date)
 RETURNS TABLE(ordem integer, mov_id uuid, data_movimentacao date, created_at timestamp with time zone, tipo text, origem_destino text, lote text, quantidade numeric, custo_unitario numeric, saldo numeric, custo_medio numeric, valor_saldo numeric, saldo_anterior boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_saldo numeric := 0;
    v_custo numeric := 0;
    v_novo numeric;
    v_origem_tipo text;
    v_origem_custo numeric;
    v_ordem integer := 0;
    v_emitiu_anterior boolean := FALSE;
    r RECORD;
BEGIN
    PERFORM auth_helpers.exige_deposito(p_deposito_id);
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_estoque() THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar a ficha do item.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    FOR r IN
        SELECT m.id AS m_id, m.tipo AS m_tipo, m.quantidade AS m_qtd, m.custo_unitario AS m_custo, m.observacao AS m_obs, m.origem AS m_origem,
               m.data_movimentacao AS m_data, m.created_at AS m_criado, m.origem_destino AS m_od, m.lote AS m_lote
          FROM public.movimentacoes_estoque m
         WHERE m.tenant_id = p_tenant_id AND m.produto_id = p_produto_id AND m.deposito_id = p_deposito_id
         ORDER BY m.data_movimentacao ASC, m.created_at ASC
    LOOP
        -- Primeira linha do intervalo: o saldo que vinha antes.
        IF p_de IS NOT NULL AND r.m_data >= p_de AND NOT v_emitiu_anterior THEN
            v_emitiu_anterior := TRUE;
            RETURN QUERY SELECT 0, NULL::uuid, p_de, NULL::timestamptz, 'SALDO_ANTERIOR'::text, 'Saldo anterior'::text,
                                NULL::text, NULL::numeric, NULL::numeric, v_saldo, v_custo, v_saldo * v_custo, TRUE;
        END IF;

        IF r.m_tipo = 'ENTRADA' THEN
            v_novo := v_saldo + r.m_qtd;
            IF v_saldo <= 0 THEN
                IF v_novo > 0 THEN v_custo := COALESCE(r.m_custo, 0); END IF;
            ELSIF v_novo > 0 THEN
                v_custo := ((v_saldo * v_custo) + (r.m_qtd * COALESCE(r.m_custo, 0))) / v_novo;
            END IF;
            v_saldo := v_novo;
        ELSIF r.m_tipo IN ('SAIDA', 'CONSUMO') THEN
            v_novo := v_saldo - r.m_qtd;
            IF r.m_tipo = 'SAIDA' AND COALESCE(r.m_obs, '') ~ '^estorno_de:[0-9a-fA-F-]{36}$' THEN
                SELECT o.tipo, COALESCE(o.custo_unitario, 0) INTO v_origem_tipo, v_origem_custo
                  FROM public.movimentacoes_estoque o
                 WHERE o.id = substring(r.m_obs from 12)::uuid AND o.tenant_id = p_tenant_id;
                IF v_origem_tipo IN ('ENTRADA', 'in') AND v_novo > 0 THEN
                    v_custo := GREATEST(((v_saldo * v_custo) - (r.m_qtd * v_origem_custo)) / v_novo, 0);
                END IF;
            END IF;
            -- EST-07: devolução ao fornecedor sai pelo custo da própria entrada (a mesma conta do saldo)
            IF r.m_tipo = 'SAIDA' AND r.m_origem = 'DEVOLUCAO_COMPRA' AND v_novo > 0 THEN
                v_custo := GREATEST(((v_saldo * v_custo) - (r.m_qtd * COALESCE(r.m_custo, 0))) / v_novo, 0);
            END IF;
            v_saldo := v_novo;
        END IF;

        IF (p_de IS NULL OR r.m_data >= p_de) AND (p_ate IS NULL OR r.m_data <= p_ate) THEN
            v_ordem := v_ordem + 1;
            RETURN QUERY SELECT v_ordem, r.m_id, r.m_data, r.m_criado, r.m_tipo, r.m_od, r.m_lote,
                                r.m_qtd, r.m_custo, v_saldo, v_custo, v_saldo * v_custo, FALSE;
        END IF;
        IF p_ate IS NOT NULL AND r.m_data > p_ate THEN
            EXIT;
        END IF;
    END LOOP;
END;
$function$;

-- G5. Transferência também respeita o mês fechado do rebanho da fazenda de origem.
CREATE OR REPLACE FUNCTION public.trg_historico_mov_data_valida()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_hoje    date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_data    date := (NEW.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date;
  v_entrada date;
  v_ultima  date;
  v_brinco  text;
BEGIN
  IF NEW.data_movimentacao IS NULL OR NEW.animal_id IS NULL THEN
    RETURN NEW;
  END IF;

  SELECT a.brinco, COALESCE(a.data_entrada, (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date)
    INTO v_brinco, v_entrada
    FROM public.animais a WHERE a.id = NEW.animal_id;

  -- tolerância de fuso: rotinas do servidor que usam public.fn_hoje() (UTC) gravam o dia seguinte depois das 21h em Brasília
  IF v_data > GREATEST(v_hoje, (now() AT TIME ZONE 'UTC')::date) THEN
    RAISE EXCEPTION 'Data da movimentação (%) está no futuro. Informe hoje ou uma data passada.',
      to_char(v_data, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
  END IF;
  IF v_entrada IS NOT NULL AND v_data < v_entrada THEN
    RAISE EXCEPTION 'Animal %: a data da movimentação (%) é anterior à entrada dele na fazenda (%).',
      v_brinco, to_char(v_data, 'DD/MM/YYYY'), to_char(v_entrada, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
  END IF;

  SELECT max((h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date)
    INTO v_ultima
    FROM public.historico_movimentacao_animal h
   WHERE h.animal_id = NEW.animal_id AND h.id IS DISTINCT FROM NEW.id;
  -- a ordem vale para entrada/troca de lote; a saída (baixa, romaneio) tem a data do fato e já é conferida por quem baixa
  IF NEW.lote_destino_id IS NOT NULL AND v_ultima IS NOT NULL AND v_data < v_ultima THEN
    RAISE EXCEPTION 'Animal %: a data da movimentação (%) é anterior à última movimentação dele (%). Use uma data igual ou posterior.',
      v_brinco, to_char(v_data, 'DD/MM/YYYY'), to_char(v_ultima, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
  END IF;
  -- REB-30: mês já fechado do rebanho não recebe movimentação nova (reabrir o período antes)
  IF auth.uid() IS NOT NULL AND EXISTS (
       SELECT 1 FROM public.periodos_rebanho p
        WHERE p.tenant_id = NEW.tenant_id AND p.status = 'FECHADO'
          AND (p.fazenda_id IS NULL OR p.fazenda_id = NEW.fazenda_id OR p.fazenda_id = NEW.fazenda_origem_id)
          AND p.ano = extract(year FROM v_data)::int AND p.mes = extract(month FROM v_data)::int) THEN
    RAISE EXCEPTION 'REBANHO_PERIODO_FECHADO: % está em mês já fechado do rebanho. Peça a reabertura a quem tem permissão de administração.',
      to_char(v_data, 'DD/MM/YYYY') USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_rebanho_periodo_aberto()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_col text := TG_ARGV[0];
  v_data date; v_tenant uuid; v_fazenda uuid; r jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;

  FOR r IN
    SELECT x FROM unnest(ARRAY[
      CASE WHEN TG_OP IN ('UPDATE', 'DELETE') THEN to_jsonb(OLD) END,
      CASE WHEN TG_OP IN ('INSERT', 'UPDATE') THEN to_jsonb(NEW) END
    ]) AS t(x)
    WHERE x IS NOT NULL
  LOOP
    v_data := NULLIF(r ->> v_col, '')::date;
    IF v_data IS NULL THEN CONTINUE; END IF;
    v_tenant := (r ->> 'tenant_id')::uuid;
    v_fazenda := NULLIF(r ->> 'fazenda_id', '')::uuid;
    IF EXISTS (
      SELECT 1 FROM public.periodos_rebanho p
       WHERE p.tenant_id = v_tenant
         AND p.status = 'FECHADO'
         AND (p.fazenda_id IS NULL OR p.fazenda_id = v_fazenda OR p.fazenda_id = NULLIF(r ->> 'fazenda_origem_id', '')::uuid)
         AND p.ano = extract(year FROM v_data)::int
         AND p.mes = extract(month FROM v_data)::int
    ) THEN
      RAISE EXCEPTION 'REBANHO_PERIODO_FECHADO: o mês %/% do rebanho está fechado. Peça a reabertura a quem tem permissão de administração.',
        lpad(extract(month FROM v_data)::int::text, 2, '0'), extract(year FROM v_data)::int
        USING ERRCODE = '42501';
    END IF;
  END LOOP;

  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END $function$;

-- G7. A permanência no lote começa quando o gado chega, não quando a compra foi lançada.
CREATE OR REPLACE VIEW public.vw_frota_estadias_lote WITH (security_invoker = true) AS
WITH ev_in AS (
         SELECT h.animal_id,
            h.lote_destino_id AS lote_id,
            ((h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo'::text))::date AS ini
           FROM historico_movimentacao_animal h
          WHERE (h.lote_destino_id IS NOT NULL)
        ), ev_out AS (
         SELECT h.animal_id,
            h.lote_origem_id AS lote_id,
            ((h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo'::text))::date AS d
           FROM historico_movimentacao_animal h
          WHERE (h.lote_origem_id IS NOT NULL)
        )
 SELECT a.tenant_id,
    a.id AS animal_id,
    e.lote_id,
    e.ini,
    COALESCE(( SELECT min(o.d) AS min
           FROM ev_out o
          WHERE ((o.animal_id = e.animal_id) AND (o.lote_id = e.lote_id) AND (o.d >= e.ini))),
        CASE
            WHEN (a.lote_id = e.lote_id) THEN COALESCE(a.baixa_data, (timezone('America/Sao_Paulo'::text, now()))::date)
            ELSE COALESCE(a.baixa_data, e.ini)
        END) AS fim
   FROM (ev_in e
     JOIN animais a ON ((a.id = e.animal_id)))
  WHERE (a.deleted_at IS NULL)
UNION ALL
 SELECT a.tenant_id,
    a.id AS animal_id,
    o.lote_id,
    GREATEST((a.created_at AT TIME ZONE 'America/Sao_Paulo'::text)::date, a.data_entrada) AS ini,
    o.d AS fim
   FROM (ev_out o
     JOIN animais a ON ((a.id = o.animal_id)))
  WHERE ((a.deleted_at IS NULL) AND (NOT (EXISTS ( SELECT 1
           FROM ev_in e
          WHERE ((e.animal_id = o.animal_id) AND (e.lote_id = o.lote_id) AND (e.ini <= o.d))))))
UNION ALL
 SELECT a.tenant_id,
    a.id AS animal_id,
    a.lote_id,
    GREATEST((a.created_at AT TIME ZONE 'America/Sao_Paulo'::text)::date, a.data_entrada) AS ini,
    COALESCE(a.baixa_data, (timezone('America/Sao_Paulo'::text, now()))::date) AS fim
   FROM animais a
  WHERE ((a.deleted_at IS NULL) AND (a.lote_id IS NOT NULL) AND (a.status IS DISTINCT FROM 'A_CHEGAR'::text) AND (NOT (EXISTS ( SELECT 1
           FROM ev_in e
          WHERE ((e.animal_id = a.id) AND (e.lote_id = a.lote_id))))));

-- L1. Centavos do rateio da compra.
CREATE OR REPLACE FUNCTION public.rpc_concluir_compra_animais(p_tenant_id uuid, p_lote_id uuid, p_data_chegada date DEFAULT NULL::date, p_peso_chegada_kg numeric DEFAULT NULL::numeric, p_pasto_id uuid DEFAULT NULL::uuid, p_mortos uuid[] DEFAULT NULL::uuid[], p_valor_final numeric DEFAULT NULL::numeric, p_gta_numero text DEFAULT NULL::text, p_sem_gta_motivo text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_hoje        date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_status      text;
    v_exige       boolean;
    v_prev        date;
    v_data_compra date;
    v_peso_compra numeric;
    v_chegada     date;
    v_liberados   int := 0;
    v_n           int;
    v_base        numeric;
    v_quebra_pct  numeric := NULL;
    v_n_pes       int := 0;
    v_fator       numeric;
    -- mortes no transporte
    v_mortos      uuid[] := '{}';
    v_n_mortos    int := 0;
    v_ok          int;
    v_total       int;
    v_custo_total numeric;
    v_vivos       int;
    -- pasto
    v_pasto_faz   uuid;
    v_no_pasto    int := 0;
    -- PCT-18 (CPA-02): acerto pelo peso de chegada / morte por conta do vendedor
    v_forma       text;
    v_preco_neg   numeric;
    v_preco_arr   numeric;
    v_preco_kg    numeric;
    v_base_peso   text;
    v_quebra_comb numeric;
    v_morte_conta text;
    v_val_ant     numeric;
    v_val_orig    numeric;
    v_desc        numeric;
    v_qtd_lote    int;
    v_peso_orig   numeric;
    v_forn        uuid;
    v_frete       numeric;
    v_frete_por   text;
    v_comissao    numeric;
    v_lote_dest   uuid;
    v_custo_apl   numeric;
    v_ret_ant     numeric;
    v_ret_novo    numeric;
    v_cheio       numeric;
    v_val_novo    numeric := NULL;
    v_recalc      boolean := false;
    v_vivos_fim   int;
    v_alvo        numeric;
    v_pago_np     numeric;
    v_baixado     numeric;
    v_aberto_tot  numeric;
    v_aberto_novo numeric;
    v_custo_novo  numeric;
    v_soma_vivos  numeric := 0;
    v_acum        numeric;
    v_novo        numeric;
    v_ult         uuid;
    -- PCT-25d: a nota de entrada gerada na compra acompanha o valor acertado
    v_nota_id     uuid;
    v_dif_nota    numeric;
    r             record;

BEGIN
    PERFORM set_config('tauze.mover_animal', '1', true);  -- PCT-20g: troca de lote/pasto só por aqui
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_compras', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar a chegada de compras.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;

    SELECT l.status, coalesce(l.exige_quarentena, false), l.data_chegada, l.data_compra, l.peso_total_kg
      INTO v_status, v_exige, v_prev, v_data_compra, v_peso_compra
      FROM public.lotes_compra l
     WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id
     FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Compra não encontrada.';
    END IF;
    IF upper(coalesce(v_status, '')) NOT IN ('PENDENTE', 'EM_TRANSITO') THEN
        RAISE EXCEPTION 'Só é possível registrar a chegada de compras Pendentes ou Em Trânsito (status atual: %).', v_status
            USING ERRCODE = 'P0001';
    END IF;

    -- CPG-02: a GTA acompanha o gado. Vale a da compra ou a digitada agora; sem ela, só com justificativa.
    IF nullif(btrim(coalesce(p_gta_numero, '')), '') IS NOT NULL THEN
        UPDATE public.lotes_compra SET gta_numero = btrim(p_gta_numero), sem_gta_motivo = NULL
         WHERE id = p_lote_id AND tenant_id = p_tenant_id;
    ELSIF NOT EXISTS (SELECT 1 FROM public.lotes_compra l WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id
                         AND coalesce(nullif(btrim(l.gta_numero), ''), nullif(btrim(l.gta), '')) IS NOT NULL) THEN
        IF length(btrim(coalesce(p_sem_gta_motivo, ''))) < 10 THEN
            RAISE EXCEPTION 'GTA_OBRIGATORIA: informe o número da GTA ou explique por que os animais chegaram sem ela (mínimo 10 letras).'
                USING ERRCODE = 'P0001';
        END IF;
        UPDATE public.lotes_compra SET sem_gta_motivo = btrim(p_sem_gta_motivo)
         WHERE id = p_lote_id AND tenant_id = p_tenant_id;
    END IF;

    -- A data informada na chegada prevalece sobre a "previsão" gravada na compra.
    v_chegada := coalesce(p_data_chegada, v_prev, v_hoje);
    IF v_chegada > v_hoje THEN
        RAISE EXCEPTION 'A data de chegada não pode ser futura.' USING ERRCODE = 'P0001';
    END IF;
    IF v_data_compra IS NOT NULL AND v_chegada < v_data_compra THEN
        RAISE EXCEPTION 'A chegada não pode ser anterior à data da compra (%).',
            to_char(v_data_compra, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
    END IF;

    -- V-12: a partir daqui o gado está na fazenda. Passa por QUARENTENA e, se a compra não exige
    -- quarentena, vira ATIVO mais abaixo (o fluxo que já existia).
    UPDATE public.animais a
       SET status = 'QUARENTENA'
     WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
       AND a.deleted_at IS NULL AND a.status = 'A_CHEGAR';

    -- ── Mortes no transporte ────────────────────────────────────────────────
    SELECT coalesce(array_agg(DISTINCT x), '{}') INTO v_mortos
      FROM unnest(coalesce(p_mortos, '{}'::uuid[])) AS x
     WHERE x IS NOT NULL;
    v_n_mortos := coalesce(array_length(v_mortos, 1), 0);

    IF v_n_mortos > 0 THEN
        SELECT count(*) INTO v_ok
          FROM public.animais a
         WHERE a.id = ANY (v_mortos) AND a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');
        IF v_ok <> v_n_mortos THEN
            RAISE EXCEPTION 'Há animal informado como morto que não pertence a esta compra (ou já foi baixado).'
                USING ERRCODE = 'P0001';
        END IF;

        SELECT count(*), coalesce(sum(coalesce(a.valor_compra, 0)), 0)
          INTO v_total, v_custo_total
          FROM public.animais a
         WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');

        PERFORM public.rpc_baixar_animal(p_tenant_id, v_mortos, 'MORTE', v_chegada,
                                         'Morte no transporte da compra', 'Transporte');

        -- O que foi pago pelo lote é absorvido por quem chegou vivo.
        v_vivos := v_total - v_n_mortos;
        IF v_vivos > 0 AND v_custo_total > 0 THEN
            -- CPG-03: o rateio por peso feito no cadastro continua valendo; sem valor no animal, partes iguais
            SELECT coalesce(sum(a.valor_compra), 0) INTO v_soma_vivos FROM public.animais a
             WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');
            UPDATE public.animais a
               SET valor_compra = round(v_custo_total * CASE WHEN v_soma_vivos > 0 THEN coalesce(a.valor_compra, 0) / v_soma_vivos ELSE 1.0 / v_vivos END, 2)
             WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
               AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');
            -- os centavos do arredondamento ficam com o animal de maior valor: a soma fecha com o que foi pago
            UPDATE public.animais a
               SET valor_compra = a.valor_compra + s.sobra
              FROM (SELECT (array_agg(b.id ORDER BY b.valor_compra DESC, b.id))[1] AS id, round(v_custo_total, 2) - sum(b.valor_compra) AS sobra
                      FROM public.animais b
                     WHERE b.tenant_id = p_tenant_id AND b.lote_compra_id = p_lote_id AND b.deleted_at IS NULL AND b.status IN ('QUARENTENA', 'ATIVO')) s
             WHERE a.id = s.id AND s.sobra <> 0;
            UPDATE public.animais a
               SET valor_compra = 0
             WHERE a.id = ANY (v_mortos) AND a.tenant_id = p_tenant_id;
        END IF;
    END IF;

    -- ── Peso de chegada (opcional): quebra de transporte + pesagem de chegada por animal ──
    IF p_peso_chegada_kg IS NOT NULL THEN
        IF p_peso_chegada_kg <= 0 THEN
            RAISE EXCEPTION 'O peso de chegada deve ser maior que zero.' USING ERRCODE = 'P0001';
        END IF;

        SELECT count(*), coalesce(sum(coalesce(a.peso_inicial, a.peso_atual, 0)), 0)
          INTO v_n, v_base
          FROM public.animais a
         WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');

        IF v_n > 0 THEN
            IF p_peso_chegada_kg / v_n < 5 OR p_peso_chegada_kg / v_n > 1500 THEN
                RAISE EXCEPTION 'Peso de chegada incompatível com % animais (média de % kg).',
                    v_n, round(p_peso_chegada_kg / v_n, 1) USING ERRCODE = 'P0001';
            END IF;

            -- Base da quebra: peso da balança da compra; sem ele (ou com mortes, quando o peso
            -- da compra inclui quem não chegou), a soma dos pesos de entrada dos vivos.
            IF coalesce(v_peso_compra, 0) > 0 AND v_n_mortos = 0 THEN
                v_quebra_pct := round((v_peso_compra - p_peso_chegada_kg) / v_peso_compra * 100, 2);
            ELSIF v_base > 0 THEN
                v_quebra_pct := round((v_base - p_peso_chegada_kg) / v_base * 100, 2);
            END IF;

            v_fator := CASE WHEN v_base > 0 THEN p_peso_chegada_kg / v_base ELSE NULL END;

            -- Peso rateado pela proporção de cada animal na entrada (sem base: média igual).
            -- Mesmo dia da pesagem de entrada: atualiza a pesagem existente.
            INSERT INTO public.pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao)
            SELECT p_tenant_id, a.fazenda_id, a.id,
                   least(1500, greatest(5, round(
                       CASE WHEN v_fator IS NOT NULL
                            THEN coalesce(a.peso_inicial, a.peso_atual, 0) * v_fator
                            ELSE p_peso_chegada_kg / v_n END, 1))),
                   v_chegada, 'Pesagem de chegada — compra'
              FROM public.animais a
             WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
               AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO')
            ON CONFLICT (tenant_id, animal_id, data_pesagem) WHERE deleted_at IS NULL
            DO UPDATE SET peso = EXCLUDED.peso, observacao = EXCLUDED.observacao;
            GET DIAGNOSTICS v_n_pes = ROW_COUNT;

            -- O peso de ENTRADA na fazenda é o de chegada: o desempenho (ganho, GMD) passa a ser
            -- medido a partir dele. O peso da balança do vendedor fica guardado em peso_origem_kg.
            UPDATE public.animais a
               SET peso_origem_kg = coalesce(a.peso_origem_kg, a.peso_inicial),
                   peso_inicial   = p.peso
              FROM public.pesagens p
             WHERE p.animal_id = a.id AND p.tenant_id = p_tenant_id
               AND p.data_pesagem = v_chegada AND p.deleted_at IS NULL
               AND a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
               AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');

            -- A "pesagem de entrada" gerada na compra (balança do vendedor, outra data) sai do
            -- histórico: junto com a de chegada ela virava perda de peso e derrubava o GMD.
            UPDATE public.pesagens p
               SET deleted_at = now()
              FROM public.animais a
             WHERE p.animal_id = a.id AND p.tenant_id = p_tenant_id AND p.deleted_at IS NULL
               AND p.observacao = 'Pesagem de entrada — compra'
               AND p.data_pesagem < v_chegada
               AND a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id;
        END IF;
    END IF;

    -- ── Pasto de destino (opcional) ─────────────────────────────────────────
    IF p_pasto_id IS NOT NULL THEN
        SELECT pa.fazenda_id INTO v_pasto_faz
          FROM public.pastos pa
         WHERE pa.id = p_pasto_id AND pa.tenant_id = p_tenant_id AND pa.deleted_at IS NULL;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Pasto de destino não encontrado.' USING ERRCODE = 'P0001';
        END IF;
        IF EXISTS (SELECT 1 FROM public.animais a
                    WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
                      AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO')
                      AND a.fazenda_id IS DISTINCT FROM v_pasto_faz) THEN
            RAISE EXCEPTION 'O pasto escolhido é de outra fazenda: os animais desta compra entram na fazenda de destino.'
                USING ERRCODE = 'P0001';
        END IF;

        INSERT INTO public.pasto_movimentacoes
            (tenant_id, fazenda_id, animal_id, pasto_origem_id, pasto_destino_id, data_entrada, motivo, user_id)
        SELECT p_tenant_id, a.fazenda_id, a.id, a.pasto_id, p_pasto_id, v_chegada, 'Chegada de compra', auth.uid()
          FROM public.animais a
         WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO')
           AND a.pasto_id IS DISTINCT FROM p_pasto_id;

        -- O gatilho de animais recusa pasto em reforma/carência com a mensagem própria.
        UPDATE public.animais a
           SET pasto_id = p_pasto_id
         WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO')
           AND a.pasto_id IS DISTINCT FROM p_pasto_id;
        GET DIAGNOSTICS v_no_pasto = ROW_COUNT;
    END IF;

    IF NOT v_exige THEN
        UPDATE public.animais a
           SET status = 'ATIVO'
         WHERE a.tenant_id = p_tenant_id
           AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL
           AND a.status = 'QUARENTENA';
        GET DIAGNOSTICS v_liberados = ROW_COUNT;
    END IF;

    -- ── PCT-18 (CPA-02): a quantidade recebida do lote de destino desconta os mortos ──
    SELECT l.forma_negociacao, l.preco_negociado, l.preco_arroba, l.base_peso, l.quebra_combinada_pct,
           l.morte_por_conta, coalesce(l.valor_total, 0), coalesce(l.valor_original, l.valor_total, 0),
           coalesce(l.valor_desconto, 0), coalesce(l.quantidade_cabecas, 0), coalesce(l.peso_total_kg, 0),
           l.fornecedor_id, coalesce(l.valor_frete, 0), l.frete_por_conta, coalesce(l.comissao_corretor, 0),
           l.lote_destino_id, coalesce(l.lote_custo_aplicado, 0), coalesce(l.funrural_retido, 0)
      INTO v_forma, v_preco_neg, v_preco_arr, v_base_peso, v_quebra_comb, v_morte_conta, v_val_ant, v_val_orig,
           v_desc, v_qtd_lote, v_peso_orig, v_forn, v_frete, v_frete_por, v_comissao, v_lote_dest, v_custo_apl, v_ret_ant
      FROM public.lotes_compra l
     WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id;
    v_base_peso   := coalesce(v_base_peso, 'ORIGEM');
    v_morte_conta := coalesce(v_morte_conta, 'COMPRADOR');

    SELECT count(*) INTO v_vivos_fim
      FROM public.animais a
     WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
       AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');

    IF v_n_mortos > 0 AND v_lote_dest IS NOT NULL THEN
        UPDATE public.lotes l
           SET quantidade_recebida = greatest(coalesce(l.quantidade_recebida, 0) - v_n_mortos, 0),
               custo_por_cabeca    = round(coalesce(l.custo_total_aquisicao, 0)
                                           / nullif(greatest(coalesce(l.quantidade_recebida, 0) - v_n_mortos, 0), 0), 2)
         WHERE l.id = v_lote_dest AND l.tenant_id = p_tenant_id;
        UPDATE public.lotes_compra
           SET lote_qtd_aplicada = greatest(coalesce(lote_qtd_aplicada, 0) - v_n_mortos, 0)
         WHERE id = p_lote_id AND tenant_id = p_tenant_id;
    END IF;

    -- ── PCT-18 (CPA-02): acerto do valor pela base de peso combinada e/ou morte por conta do vendedor ──
    IF v_base_peso = 'DESTINO' AND p_peso_chegada_kg IS NULL THEN
        RAISE EXCEPTION 'ACERTO_PESO: esta compra foi fechada pelo peso de chegada. Informe o peso total dos animais que chegaram.'
            USING ERRCODE = 'P0001';
    END IF;
    IF p_valor_final IS NOT NULL AND p_valor_final <= 0 THEN
        RAISE EXCEPTION 'O valor final da compra deve ser maior que zero.' USING ERRCODE = 'P0001';
    END IF;

    IF v_base_peso <> 'ORIGEM' OR (v_morte_conta = 'VENDEDOR' AND v_n_mortos > 0) OR p_valor_final IS NOT NULL THEN
        v_preco_kg := CASE v_forma
                        WHEN 'KG'     THEN coalesce(v_preco_neg, v_preco_arr / 30)
                        WHEN 'ARROBA' THEN coalesce(v_preco_neg, v_preco_arr) / 30
                      END;
        IF p_valor_final IS NOT NULL THEN
            v_val_novo := round(p_valor_final, 2);
        ELSE
            IF v_base_peso = 'DESTINO' THEN
                IF v_vivos_fim <= 0 OR coalesce(v_preco_kg, 0) <= 0 THEN
                    RAISE EXCEPTION 'ACERTO_PESO: sem animais vivos ou sem preço combinado para recalcular o valor da compra.'
                        USING ERRCODE = 'P0001';
                END IF;
                -- o peso de chegada é só dos vivos: a média por cabeça vale para o lote todo; se a morte
                -- for do vendedor, o valor volta a cobrir só os vivos (abaixo).
                v_cheio := v_preco_kg * (p_peso_chegada_kg / v_vivos_fim) * v_qtd_lote;
            ELSIF v_base_peso = 'ORIGEM_COM_QUEBRA' THEN
                IF coalesce(v_preco_kg, 0) <= 0 THEN
                    RAISE EXCEPTION 'ACERTO_PESO: falta o preço combinado para recalcular o valor da compra.' USING ERRCODE = 'P0001';
                END IF;
                v_cheio := v_preco_kg * v_peso_orig * (1 - coalesce(v_quebra_comb, 0) / 100);
            ELSE
                v_cheio := v_val_orig;
            END IF;
            IF v_morte_conta = 'VENDEDOR' AND v_n_mortos > 0 AND v_qtd_lote > 0 THEN
                v_val_novo := round(v_cheio * v_vivos_fim / v_qtd_lote, 2);
            ELSE
                v_val_novo := round(v_cheio, 2);
            END IF;
        END IF;
        IF v_val_novo <= 0 THEN
            RAISE EXCEPTION 'ACERTO_PESO: o valor recalculado da compra ficou zerado. Confira o peso e o preço.' USING ERRCODE = 'P0001';
        END IF;
        v_recalc := abs(v_val_novo - v_val_ant) >= 0.01;
    END IF;

    IF v_recalc THEN
        -- retenção de Funrural acompanha o valor (mesma proporção sobre valor − desconto)
        v_ret_novo := CASE WHEN v_ret_ant > 0 AND (v_val_ant - v_desc) > 0
                           THEN round(v_ret_ant * (v_val_novo - v_desc) / (v_val_ant - v_desc), 2) ELSE 0 END;
        v_alvo := (v_val_novo - v_desc) - v_ret_novo;
        IF v_alvo <= 0 THEN
            RAISE EXCEPTION 'ACERTO_VALOR: o desconto e a retenção deixam o valor ao vendedor zerado. Confira o valor final.' USING ERRCODE = 'P0001';
        END IF;

        -- parcelas do vendedor: só as abertas são reescritas; o que já foi pago/baixado fica
        SELECT coalesce(sum(c.valor_total) FILTER (WHERE c.status <> 'PENDENTE'), 0),
               coalesce(sum(coalesce(c.valor_baixado, 0)) FILTER (WHERE c.status = 'PENDENTE'), 0),
               coalesce(sum(c.valor_total - coalesce(c.valor_baixado, 0)) FILTER (WHERE c.status = 'PENDENTE'), 0)
          INTO v_pago_np, v_baixado, v_aberto_tot
          FROM public.contas_pagar c
         WHERE c.tenant_id = p_tenant_id AND c.compra_id = p_lote_id
           AND c.fornecedor_id IS NOT DISTINCT FROM v_forn AND c.parcela_num IS NOT NULL;
        v_aberto_novo := v_alvo - v_pago_np - v_baixado;
        IF v_aberto_tot > 0 THEN
            IF v_aberto_novo <= 0 THEN
                RAISE EXCEPTION 'ACERTO_VALOR: o novo valor ao vendedor (R$ %) é menor que o já pago (R$ %). Estorne o pagamento no Financeiro antes de registrar a chegada.',
                    v_alvo, v_pago_np + v_baixado USING ERRCODE = 'P0001';
            END IF;
            v_acum := 0;
            SELECT c.id INTO v_ult FROM public.contas_pagar c
             WHERE c.tenant_id = p_tenant_id AND c.compra_id = p_lote_id AND c.status = 'PENDENTE'
               AND c.fornecedor_id IS NOT DISTINCT FROM v_forn AND c.parcela_num IS NOT NULL
             ORDER BY c.data_vencimento DESC, c.parcela_num DESC NULLS LAST, c.id DESC LIMIT 1;
            FOR r IN SELECT c.id, c.valor_total, coalesce(c.valor_baixado, 0) AS baix, c.valor_original
                       FROM public.contas_pagar c
                      WHERE c.tenant_id = p_tenant_id AND c.compra_id = p_lote_id AND c.status = 'PENDENTE'
                        AND c.fornecedor_id IS NOT DISTINCT FROM v_forn AND c.parcela_num IS NOT NULL
                      ORDER BY c.data_vencimento, c.parcela_num, c.id
            LOOP
                IF r.id = v_ult THEN
                    v_novo := r.baix + (v_aberto_novo - v_acum);
                ELSE
                    v_novo := r.baix + round((r.valor_total - r.baix) * v_aberto_novo / v_aberto_tot, 2);
                    v_acum := v_acum + (v_novo - r.baix);
                END IF;
                IF v_novo <= 0 THEN
                    RAISE EXCEPTION 'ACERTO_VALOR: uma parcela do vendedor ficaria sem valor. Confira o valor final.' USING ERRCODE = 'P0001';
                END IF;
                UPDATE public.contas_pagar
                   SET valor_total    = v_novo,
                       valor_original = CASE WHEN valor_original IS NOT DISTINCT FROM r.valor_total THEN v_novo ELSE valor_original END
                 WHERE id = r.id;
            END LOOP;
        ELSIF abs(v_alvo - v_pago_np) > 0.01 THEN
            RAISE EXCEPTION 'ACERTO_VALOR: as parcelas do vendedor já foram pagas. Estorne o pagamento no Financeiro antes de registrar a chegada com acerto.'
                USING ERRCODE = 'P0001';
        END IF;

        -- títulos de Funrural/SENAR retidos acompanham a nova retenção
        IF v_ret_ant > 0 THEN
            IF EXISTS (SELECT 1 FROM public.contas_pagar c
                        WHERE c.tenant_id = p_tenant_id AND c.compra_id = p_lote_id AND c.fornecedor_id IS NULL
                          AND (c.descricao LIKE 'Funrural INSS/RAT retido - compra de gado%' OR c.descricao LIKE 'SENAR retido - compra de gado%')
                          AND c.status <> 'PENDENTE') THEN
                RAISE EXCEPTION 'ACERTO_VALOR: o Funrural desta compra já foi recolhido. Estorne o recolhimento antes de registrar a chegada com acerto.'
                    USING ERRCODE = 'P0001';
            END IF;
            v_acum := 0;
            FOR r IN SELECT c.id, c.valor_total, row_number() OVER (ORDER BY c.valor_total DESC, c.id) AS rn
                       FROM public.contas_pagar c
                      WHERE c.tenant_id = p_tenant_id AND c.compra_id = p_lote_id AND c.fornecedor_id IS NULL
                        AND (c.descricao LIKE 'Funrural INSS/RAT retido - compra de gado%' OR c.descricao LIKE 'SENAR retido - compra de gado%')
                      ORDER BY c.valor_total DESC, c.id
            LOOP
                v_novo := round(r.valor_total * v_ret_novo / v_ret_ant, 2);
                v_acum := v_acum + v_novo;
                UPDATE public.contas_pagar SET valor_total = v_novo,
                       valor_original = CASE WHEN valor_original IS NOT DISTINCT FROM r.valor_total THEN v_novo ELSE valor_original END
                 WHERE id = r.id;
            END LOOP;
            -- centavos de arredondamento ficam no maior título
            IF v_acum <> v_ret_novo THEN
                UPDATE public.contas_pagar SET valor_total = valor_total + (v_ret_novo - v_acum)
                 WHERE id = (SELECT c.id FROM public.contas_pagar c
                              WHERE c.tenant_id = p_tenant_id AND c.compra_id = p_lote_id AND c.fornecedor_id IS NULL
                                AND (c.descricao LIKE 'Funrural INSS/RAT retido - compra de gado%' OR c.descricao LIKE 'SENAR retido - compra de gado%')
                              ORDER BY c.valor_total DESC, c.id LIMIT 1);
            END IF;
        END IF;

        -- custo de aquisição: os que chegaram vivos absorvem o novo total (mortos ficam com zero)
        v_custo_novo := greatest(0, v_val_novo - v_desc)
                        + CASE WHEN v_frete_por = 'FOB' THEN v_frete ELSE 0 END + v_comissao;
        IF v_vivos_fim > 0 THEN
            SELECT coalesce(sum(a.valor_compra), 0) INTO v_soma_vivos FROM public.animais a
             WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');
            UPDATE public.animais a
               SET valor_compra = round(v_custo_novo * CASE WHEN v_soma_vivos > 0 THEN coalesce(a.valor_compra, 0) / v_soma_vivos ELSE 1.0 / v_vivos_fim END, 2)
             WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
               AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');
            -- os centavos do arredondamento ficam com o animal de maior valor: a soma fecha com o que foi pago
            UPDATE public.animais a
               SET valor_compra = a.valor_compra + s.sobra
              FROM (SELECT (array_agg(b.id ORDER BY b.valor_compra DESC, b.id))[1] AS id, round(v_custo_novo, 2) - sum(b.valor_compra) AS sobra
                      FROM public.animais b
                     WHERE b.tenant_id = p_tenant_id AND b.lote_compra_id = p_lote_id AND b.deleted_at IS NULL AND b.status IN ('QUARENTENA', 'ATIVO')) s
             WHERE a.id = s.id AND s.sobra <> 0;
        END IF;
        IF v_lote_dest IS NOT NULL THEN
            UPDATE public.lotes l
               SET custo_total_aquisicao = greatest(coalesce(l.custo_total_aquisicao, 0) - v_custo_apl + v_custo_novo, 0),
                   custo_por_cabeca      = round(greatest(coalesce(l.custo_total_aquisicao, 0) - v_custo_apl + v_custo_novo, 0)
                                                 / nullif(l.quantidade_recebida, 0), 2)
             WHERE l.id = v_lote_dest AND l.tenant_id = p_tenant_id;
        END IF;

        -- PCT-25d: a nota de entrada gerada na compra acompanha o novo valor (mesma diferenca no bruto e no liquido)
        SELECT l.nota_entrada_id INTO v_nota_id FROM public.lotes_compra l WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id;
        v_dif_nota := v_val_novo - v_val_ant;
        IF v_nota_id IS NOT NULL AND v_dif_nota <> 0 THEN
            UPDATE public.notas_entrada n
               SET valor_total   = n.valor_total + v_dif_nota,
                   valor_liquido = n.valor_liquido + v_dif_nota,
                   observacoes   = btrim(coalesce(n.observacoes, '') || E' \n' || 'Valor acertado na chegada (' || to_char(v_chegada, 'DD/MM/YYYY') || '): de R$ '
                                         || to_char(v_val_ant, 'FM999999990.00') || ' para R$ ' || to_char(v_val_novo, 'FM999999990.00') || '.', E' \n')
             WHERE n.id = v_nota_id AND n.tenant_id = p_tenant_id;
        END IF;

        UPDATE public.lotes_compra
           SET valor_total              = v_val_novo,
               valor_original           = coalesce(valor_original, v_val_ant),
               funrural_retido          = v_ret_novo,
               lote_custo_aplicado      = CASE WHEN v_lote_dest IS NOT NULL THEN v_custo_novo ELSE lote_custo_aplicado END,
               acerto_chegada_em        = now(),
               acerto_chegada_diferenca = v_val_novo - v_val_ant
         WHERE id = p_lote_id AND tenant_id = p_tenant_id;
    END IF;

    UPDATE public.lotes_compra
       SET status                = 'CONCLUIDO',
           data_chegada          = v_chegada,
           peso_chegada_kg       = coalesce(p_peso_chegada_kg, peso_chegada_kg),
           quebra_transporte_pct = coalesce(v_quebra_pct, quebra_transporte_pct),
           pasto_destino_id      = coalesce(p_pasto_id, pasto_destino_id),
           mortos_transporte     = CASE WHEN v_n_mortos > 0 THEN v_n_mortos ELSE mortos_transporte END
     WHERE id = p_lote_id AND tenant_id = p_tenant_id;

    RETURN jsonb_build_object(
        'animais_liberados', v_liberados,
        'mantidos_em_quarentena', v_exige,
        'peso_chegada_kg', p_peso_chegada_kg,
        'quebra_transporte_pct', v_quebra_pct,
        'pesagens', v_n_pes,
        'mortos', v_n_mortos,
        'no_pasto', v_no_pasto,
        'valor_anterior', v_val_ant,
        'valor_final', CASE WHEN v_recalc THEN v_val_novo ELSE v_val_ant END,
        'valor_recalculado', v_recalc
    );
END;
$function$;

-- L2. O dia é o do Brasil também entre 21h e meia-noite.
CREATE OR REPLACE FUNCTION public.custo_animal_itens(p_tenant_id uuid, p_animal_id uuid)
 RETURNS TABLE(data date, componente text, valor numeric, descricao text, fase text, origem text, origem_id uuid)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_fim_cria date;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT a.fazenda_id FROM public.animais a WHERE a.id = p_animal_id));

    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver custos.' USING ERRCODE = '42501';
    END IF;

    -- Bezerro nascido: o custo anterior à desmama não entra (D-06), igual a custo_animais_resumo.
    SELECT CASE WHEN lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda')
                 AND (a.data_desmama IS NOT NULL OR a.data_nascimento IS NOT NULL)
                THEN COALESCE(a.data_desmama, a.data_nascimento + public.fn_pecuaria_parametro(p_tenant_id, 'diasDesmama', 90, 365, 205)::int) END
      INTO v_fim_cria
      FROM public.animais a WHERE a.id = p_animal_id AND a.tenant_id = p_tenant_id;

    RETURN QUERY
    SELECT l.data, l.componente, l.valor,
           CASE l.componente
               WHEN 'AQUISICAO' THEN 'Compra do animal'
               WHEN 'NUTRICAO' THEN COALESCE((SELECT d.nome FROM public.custos_animal c
                                               JOIN public.dietas d ON d.id = c.dieta_id WHERE c.id = l.origem_id), 'Trato')
               WHEN 'SANIDADE' THEN COALESCE((SELECT COALESCE(s.titulo, s.produto) FROM public.sanidade_animais sa
                                               JOIN public.sanidade s ON s.id = sa.sanidade_id WHERE sa.id = l.origem_id), 'Manejo sanitário')
               WHEN 'SANIDADE_SERVICO' THEN COALESCE((SELECT s.titulo FROM public.sanidade s WHERE s.id = l.origem_id), 'Serviço sanitário')
               WHEN 'REPRODUCAO' THEN COALESCE((SELECT e.tipo_evento FROM public.eventos_reprodutivos e WHERE e.id = l.origem_id), 'Manejo reprodutivo')
               WHEN 'ESTOQUE' THEN COALESCE((SELECT p.nome FROM public.movimentacoes_estoque m
                                              JOIN public.produtos p ON p.id = m.produto_id WHERE m.id = l.origem_id), 'Insumo do estoque')
               WHEN 'MAQUINARIO' THEN 'Maquinário do lote'
               WHEN 'FRETE' THEN 'Frete do lote'
               WHEN 'PASTO' THEN COALESCE(
                    (SELECT 'Manejo do pasto ' || ps.nome FROM public.pasto_manejos pm JOIN public.pastos ps ON ps.id = pm.pasto_id WHERE pm.id = l.origem_id),
                    (SELECT 'Reforma do pasto ' || ps.nome FROM public.reforma_etapas re JOIN public.reformas_pasto rp ON rp.id = re.reforma_id
                       JOIN public.pastos ps ON ps.id = rp.pasto_id WHERE re.id = l.origem_id), 'Pasto') || ' (rateio por UA-dia)'
               WHEN 'DESPESA' THEN COALESCE((SELECT k.nome FROM public.categorias_sistema k WHERE k.id = l.origem_id), 'Despesa sem categoria') || ' (rateio do mês)'
               ELSE l.componente
           END,
           l.fase, l.origem, l.origem_id
      FROM public.vw_custo_animal_lancamentos l
     WHERE l.tenant_id = p_tenant_id AND l.animal_id = p_animal_id
       AND NOT (v_fim_cria IS NOT NULL AND l.data IS NOT NULL AND l.data < v_fim_cria)
    UNION ALL
    -- custo de formação do bezerro nascido: o mesmo valor que custo_animais_resumo soma
    SELECT COALESCE(a.data_desmama, a.data_nascimento + public.fn_pecuaria_parametro(p_tenant_id, 'diasDesmama', 90, 365, 205)::int),
           'REPRODUCAO'::text, f.valor::numeric, 'Formação do bezerro (até a desmama)'::text, NULL::text, 'animais'::text, a.id
      FROM public.animais a
     CROSS JOIN LATERAL (SELECT public.fn_pecuaria_parametro(p_tenant_id, 'custoFormacaoBezerro', 0, 1000000, 0, a.fazenda_id) AS valor) f
     WHERE a.id = p_animal_id AND a.tenant_id = p_tenant_id AND a.deleted_at IS NULL AND f.valor > 0 AND COALESCE(a.valor_compra, 0) <= 0
       AND lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda')
       AND (COALESCE(a.data_desmama, a.data_nascimento + public.fn_pecuaria_parametro(p_tenant_id, 'diasDesmama', 90, 365, 205)::int) <= public.fn_hoje()
            OR upper(coalesce(a.status, '')) IN ('VENDIDO', 'ABATIDO'))
     ORDER BY 1 DESC NULLS LAST, 2;
END
$function$;

CREATE OR REPLACE FUNCTION public.custo_animais_resumo(p_tenant_id uuid, p_animal_ids uuid[] DEFAULT NULL::uuid[], p_lote_id uuid DEFAULT NULL::uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(animal_id uuid, aquisicao numeric, nutricao numeric, sanidade numeric, reproducao numeric, estoque numeric, maquinario numeric, frete numeric, despesas numeric, total numeric, status text, lote_id uuid, e_perda boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_desmama int;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    -- Custo é dado financeiro: sem a permissão, nada é calculado.
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver custos.' USING ERRCODE = '42501';
    END IF;
    v_desmama := public.fn_pecuaria_parametro(p_tenant_id, 'diasDesmama', 90, 365, 205)::int;

    RETURN QUERY
    WITH alvo AS (
        SELECT a.id, a.status AS st, COALESCE(a.lote_id, a.lote_saida_id) AS lote,
               -- bezerro nascido na fazenda: custo zero até a desmama real (data_desmama) ou, sem ela, nascimento + diasDesmama (D-06)
               CASE WHEN lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda')
                     AND (a.data_desmama IS NOT NULL OR a.data_nascimento IS NOT NULL)
                    THEN COALESCE(a.data_desmama, a.data_nascimento + v_desmama) END AS fim_cria,
               -- custo de formação (parâmetro da fazenda): entra no bezerro nascido já desmamado ou vendido.
               -- É gerencial: não altera valor_compra, DRE de resultado nem LCDPR.
               CASE WHEN lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda')
                     AND (COALESCE(a.data_desmama, a.data_nascimento + v_desmama) <= public.fn_hoje()
                          OR upper(coalesce(a.status, '')) IN ('VENDIDO', 'ABATIDO'))
                     AND COALESCE(a.valor_compra, 0) <= 0  -- V-11: valor de implantação digitado substitui a formação
                    THEN public.fn_pecuaria_parametro(p_tenant_id, 'custoFormacaoBezerro', 0, 1000000, 0, a.fazenda_id)
                    ELSE 0 END AS formacao
          FROM public.animais a
         WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
           AND (p_animal_ids IS NULL OR a.id = ANY (p_animal_ids))
           AND (p_lote_id IS NULL OR COALESCE(a.lote_id, a.lote_saida_id) = p_lote_id)
           AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
    ), soma AS (
        SELECT l.animal_id AS aid,
               sum(l.valor) FILTER (WHERE l.componente = 'AQUISICAO') AS aq,
               sum(l.valor) FILTER (WHERE l.componente = 'NUTRICAO') AS nu,
               sum(l.valor) FILTER (WHERE l.componente IN ('SANIDADE', 'SANIDADE_SERVICO')) AS sa,
               sum(l.valor) FILTER (WHERE l.componente = 'REPRODUCAO') AS re,
               sum(l.valor) FILTER (WHERE l.componente IN ('ESTOQUE', 'PASTO')) AS es,
               sum(l.valor) FILTER (WHERE l.componente = 'MAQUINARIO') AS ma,
               sum(l.valor) FILTER (WHERE l.componente = 'FRETE') AS fr,
               sum(l.valor) FILTER (WHERE l.componente = 'DESPESA') AS de,
               sum(l.valor) AS tot
          FROM public.vw_custo_animal_lancamentos l
          JOIN alvo al0 ON al0.id = l.animal_id
         WHERE l.tenant_id = p_tenant_id
           AND (p_animal_ids IS NULL OR l.animal_id = ANY (p_animal_ids))
           AND NOT (al0.fim_cria IS NOT NULL AND l.data IS NOT NULL AND l.data < al0.fim_cria)
         GROUP BY l.animal_id
    )
    SELECT al.id,
           COALESCE(s.aq, 0), COALESCE(s.nu, 0), COALESCE(s.sa, 0), COALESCE(s.re, 0) + al.formacao,
           COALESCE(s.es, 0), COALESCE(s.ma, 0), COALESCE(s.fr, 0), COALESCE(s.de, 0),
           COALESCE(s.tot, 0) + al.formacao,
           al.st,
           al.lote,
           upper(coalesce(al.st, '')) IN ('MORTO', 'DESCARTADO', 'EXTRAVIADO')
      FROM alvo al
      LEFT JOIN soma s ON s.aid = al.id;
END
$function$;

CREATE OR REPLACE FUNCTION public.fn_recorrencias_gerar(p_tenant uuid DEFAULT NULL::uuid, p_fazendas uuid[] DEFAULT NULL::uuid[], p_id uuid DEFAULT NULL::uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    r public.contas_recorrentes%ROWTYPE;
    v_data date;
    v_limite date := (public.fn_hoje() + interval '3 months')::date;
    v_meses int;
    v_valor numeric;
    v_total int := 0;
    v_emissao date;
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
            -- mês fechado não recebe lançamento: a conta entra com a data de hoje e o vencimento original
            v_emissao := CASE WHEN v_data < public.fn_hoje() AND NOT public.fn_periodo_contabil_aberto(r.tenant_id, r.fazenda_id, v_data)
                              THEN public.fn_hoje() ELSE v_data END;
            BEGIN
                IF r.tipo = 'RECEBER' THEN
                  INSERT INTO public.contas_receber (tenant_id, fazenda_id, cliente_id, categoria_id, descricao, valor_total,
                         data_vencimento, data_emissao, status, metodo_recebimento, centro_custo, recorrencia_id, recorrencia_data)
                  VALUES (r.tenant_id, r.fazenda_id, r.fornecedor_id, r.categoria_id,
                          left(r.descricao, 185) || ' (' || to_char(v_data, CASE WHEN r.unidade = 'MES' THEN 'MM/YYYY' ELSE 'DD/MM/YYYY' END) || ')',
                          v_valor, v_data, v_emissao, 'PENDENTE', r.metodo_pagamento, r.centro_custo, r.id, v_data)
                  ON CONFLICT (recorrencia_id, recorrencia_data) WHERE recorrencia_id IS NOT NULL DO NOTHING;
                ELSE
                INSERT INTO public.contas_pagar (tenant_id, fazenda_id, fornecedor_id, categoria_id, descricao, valor_total,
                       data_vencimento, data_emissao, status, metodo_pagamento, centro_custo, recorrencia_id, recorrencia_data)
                VALUES (r.tenant_id, r.fazenda_id, r.fornecedor_id, r.categoria_id,
                        left(r.descricao, 185) || ' (' || to_char(v_data, CASE WHEN r.unidade = 'MES' THEN 'MM/YYYY' ELSE 'DD/MM/YYYY' END) || ')',
                        v_valor, v_data, v_emissao, 'PENDENTE', r.metodo_pagamento, r.centro_custo, r.id, v_data)
                ON CONFLICT (recorrencia_id, recorrencia_data) WHERE recorrencia_id IS NOT NULL DO NOTHING;
                END IF;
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

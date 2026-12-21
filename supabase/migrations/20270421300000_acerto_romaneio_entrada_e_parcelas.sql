-- FIN-08: acerto de gado com entrada + N parcelas.
-- O romaneio passa a poder ter VÁRIOS títulos a receber (entrada e parcelas). A trava de duplicidade continua valendo para a
-- parcela principal (parcela 1): o índice único agora só cobre o título de parcela_num nula ou 1. Refazer o acerto junta as
-- parcelas ainda abertas e reaplica o parcelamento; parcela já recebida bloqueia, como antes.
DROP INDEX IF EXISTS public.uq_contas_receber_romaneio;
CREATE UNIQUE INDEX uq_contas_receber_romaneio ON public.contas_receber (romaneio_id)
  WHERE romaneio_id IS NOT NULL AND coalesce(parcela_num, 1) = 1;

CREATE OR REPLACE FUNCTION public.fn_romaneio_parcelar_titulo(p_id uuid, p_tenant uuid, p_parcelas jsonb, p_liquido numeric, p_data date)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
    v_entrada numeric; v_n int; v_pv date; v_int int; v_tot int; v_resta numeric; v_val numeric; v_i int; v_off int;
    v_first public.contas_receber%ROWTYPE; v_j jsonb; v_venc date; v_acum numeric := 0;
BEGIN
    IF p_parcelas IS NULL OR jsonb_typeof(p_parcelas) <> 'object' THEN RETURN; END IF;
    v_entrada := coalesce(nullif(p_parcelas->>'entrada', '')::numeric, 0);
    v_n       := coalesce(nullif(p_parcelas->>'parcelas', '')::int, 1);
    v_int     := coalesce(nullif(p_parcelas->>'intervalo_dias', '')::int, 30);
    v_pv      := coalesce(nullif(p_parcelas->>'primeiro_vencimento', '')::date, p_data + 30);
    IF v_entrada < 0 OR v_n < 1 OR v_n > 60 OR v_int < 1 OR v_int > 365 THEN
        RAISE EXCEPTION 'Parcelamento inválido: entrada não negativa, de 1 a 60 parcelas e intervalo de 1 a 365 dias.';
    END IF;
    IF v_entrada >= p_liquido THEN
        RAISE EXCEPTION 'A entrada (R$ %) deve ser menor que o valor líquido do acerto (R$ %).', v_entrada, p_liquido;
    END IF;
    IF v_pv < p_data THEN
        RAISE EXCEPTION 'O primeiro vencimento não pode ser anterior à data do acerto.';
    END IF;
    IF v_entrada = 0 AND v_n = 1 THEN RETURN; END IF;

    SELECT * INTO v_first FROM public.contas_receber
     WHERE romaneio_id = p_id AND tenant_id = p_tenant ORDER BY created_at, id LIMIT 1 FOR UPDATE;
    IF NOT FOUND THEN RETURN; END IF;

    v_tot   := v_n + CASE WHEN v_entrada > 0 THEN 1 ELSE 0 END;
    v_resta := round(p_liquido - v_entrada, 2);
    v_off   := 0;
    FOR v_i IN 1..v_tot LOOP
        IF v_entrada > 0 AND v_i = 1 THEN
            v_val := v_entrada; v_venc := p_data;
        ELSE
            v_off := v_off + 1;
            v_val := CASE WHEN v_off = v_n THEN round(v_resta - v_acum, 2) ELSE round(v_resta / v_n, 2) END;
            v_acum := v_acum + v_val;
            v_venc := v_pv + (v_off - 1) * v_int;
        END IF;
        IF v_i = 1 THEN
            UPDATE public.contas_receber
               SET valor_total = v_val, data_vencimento = v_venc, parcela_num = 1, parcela_total = v_tot,
                   descricao = v_first.descricao || CASE WHEN v_entrada > 0 THEN ' - entrada' ELSE ' - parcela 1/' || v_tot END
             WHERE id = v_first.id;
        ELSE
            v_j := (to_jsonb(v_first) - 'id' - 'created_at' - 'updated_at')
                   || jsonb_build_object('id', gen_random_uuid(), 'created_at', now(), 'updated_at', now(), 'valor_total', v_val, 'data_vencimento', v_venc, 'parcela_num', v_i, 'parcela_total', v_tot,
                                         'status', 'PENDENTE', 'valor_baixado', 0, 'valor_pago', 0,
                                         'descricao', v_first.descricao || ' - parcela ' || v_i || '/' || v_tot);
            IF to_jsonb(v_first) ? 'valor_original' THEN v_j := v_j || jsonb_build_object('valor_original', v_val); END IF;
            INSERT INTO public.contas_receber SELECT (jsonb_populate_record(NULL::public.contas_receber, v_j)).*;
        END IF;
    END LOOP;
    -- recalcula a comissão por parcela (o gatilho do título cuida; o sync garante o conjunto)
    PERFORM public.fn_romaneio_sync_comissao(p_id);
END $function$;
REVOKE ALL ON FUNCTION public.fn_romaneio_parcelar_titulo(uuid, uuid, jsonb, numeric, date) FROM PUBLIC, anon, authenticated;

-- registrar_acerto_romaneio
CREATE OR REPLACE FUNCTION public.registrar_acerto_romaneio(p_id uuid, p_tenant_id uuid, p_acerto jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant   uuid;
    v_hoje          date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_rom           record;
    v_status_final  text;
    v_vivos         integer;
    v_peso_emb      numeric;
    v_todos_peso    boolean;
    v_base          text;
    v_data          date;
    v_venc          date;
    v_preco         numeric;
    v_carcaca       numeric;
    v_peso_vivo     numeric;
    v_bruto         numeric;
    v_bonus         numeric;
    v_desc          numeric;
    v_funrural      numeric;
    v_funrural_pct  numeric;
    v_liquido       numeric;
    v_rend          numeric;
    v_arrobas       numeric;
    v_obs           text;
    v_titulo        record;
    v_cliente       uuid;
    v_categoria     uuid;
    v_descricao     text;
    v_dif           numeric;
    v_ajuste        uuid;
    v_titulo_novo   boolean := false;
    -- PCT-18 (ROM-04 / VIVO-09)
    v_ajustes       jsonb;
    v_g_bonus       numeric;
    v_g_desc        numeric;
    v_own_bonus     numeric := 0;
    v_own_desc      numeric := 0;
    v_calc          jsonb := '[]'::jsonb;
    v_cat           record;
    v_n_cat         int;
    v_cab_inf       int;
    v_motivo_div    text;
    v_funrural_base numeric;
    v_base_cfg      text;
    v_base_esperada numeric;
    v_n_ani         int;
    r               record;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzr.fazenda_id FROM public.romaneios zzr WHERE zzr.id = p_id));

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_romaneios', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para lançar o acerto de romaneios.';
    END IF;

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF p_acerto IS NULL OR jsonb_typeof(p_acerto) <> 'object' THEN
        RAISE EXCEPTION 'Informe os dados do acerto.';
    END IF;

    SELECT * INTO v_rom
      FROM romaneios
     WHERE id = p_id AND tenant_id = v_auth_tenant
       FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Romaneio não encontrado.';
    END IF;
    IF v_rom.status IS DISTINCT FROM 'Concluído' THEN
        RAISE EXCEPTION 'O acerto só pode ser lançado depois da chegada (romaneio Concluído). Status atual: %.', coalesce(v_rom.status, '—');
    END IF;
    IF v_rom.tipo_destino IS NULL OR v_rom.tipo_destino NOT IN ('ABATE', 'VENDA') THEN
        RAISE EXCEPTION 'Só romaneios de abate ou venda têm acerto (transferência entre fazendas não gera receita).';
    END IF;
    v_status_final := CASE v_rom.tipo_destino WHEN 'VENDA' THEN 'VENDIDO' ELSE 'ABATIDO' END;

    -- Animais que chegaram vivos (os mortos no transporte ficaram como MORTO) e o peso de embarque.
    SELECT count(*), coalesce(sum(coalesce(ra.peso_embarque, 0)), 0), coalesce(bool_and(coalesce(ra.peso_embarque, 0) > 0), false)
      INTO v_vivos, v_peso_emb, v_todos_peso
      FROM animais a
      LEFT JOIN romaneios_animais ra ON ra.animal_id = a.id AND ra.romaneio_id = p_id
     WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final;
    IF v_vivos = 0 THEN
        RAISE EXCEPTION 'Este romaneio não tem animais % para acertar.', lower(v_status_final);
    END IF;

    -- ── Dados informados ─────────────────────────────────────────────────────
    v_base := upper(btrim(coalesce(p_acerto->>'base', '')));
    IF v_base NOT IN ('CARCACA', 'PESO_VIVO', 'CABECA', 'VALOR', 'CATEGORIA', 'ANIMAL') THEN
        RAISE EXCEPTION 'Forma de apuração inválida. Use carcaça do lote, por categoria, por animal, peso vivo, por cabeça ou valor fechado.';
    END IF;

    v_data := coalesce(nullif(p_acerto->>'data_acerto', '')::date, v_hoje);
    IF v_data > v_hoje THEN
        RAISE EXCEPTION 'A data do acerto não pode ser futura.';
    END IF;
    IF v_rom.data_chegada IS NOT NULL AND v_data < v_rom.data_chegada THEN
        RAISE EXCEPTION 'A data do acerto não pode ser anterior à chegada (%).', to_char(v_rom.data_chegada, 'DD/MM/YYYY');
    END IF;

    v_venc := nullif(p_acerto->>'data_vencimento', '')::date;
    IF v_venc IS NOT NULL AND v_rom.data IS NOT NULL AND v_venc < v_rom.data THEN
        RAISE EXCEPTION 'O vencimento não pode ser anterior ao embarque (%).', to_char(v_rom.data, 'DD/MM/YYYY');
    END IF;

    v_preco        := nullif(p_acerto->>'preco', '')::numeric;
    v_carcaca      := nullif(p_acerto->>'peso_carcaca_kg', '')::numeric;
    v_peso_vivo    := nullif(p_acerto->>'peso_vivo_kg', '')::numeric;
    v_bonus        := coalesce(nullif(p_acerto->>'bonificacoes', '')::numeric, 0);
    v_desc         := coalesce(nullif(p_acerto->>'descontos', '')::numeric, 0);
    v_funrural     := coalesce(nullif(p_acerto->>'funrural', '')::numeric, 0);
    v_funrural_pct := nullif(p_acerto->>'funrural_pct', '')::numeric;
    v_obs          := nullif(btrim(coalesce(p_acerto->>'observacao', '')), '');

    IF v_bonus < 0 OR v_desc < 0 OR v_funrural < 0 THEN
        RAISE EXCEPTION 'Bonificações, descontos e Funrural não podem ser negativos.';
    END IF;
    IF v_funrural_pct IS NOT NULL AND (v_funrural_pct < 0 OR v_funrural_pct > 10) THEN
        RAISE EXCEPTION 'Percentual de Funrural/Senar inválido (0 a 10%%).';
    END IF;
    IF v_obs IS NOT NULL AND char_length(v_obs) > 500 THEN
        RAISE EXCEPTION 'A observação do acerto deve ter no máximo 500 caracteres.';
    END IF;
    -- PCT-18 (ROM-04): bonificações e descontos em linhas nomeadas; quando vierem, a soma delas vale no lugar dos totais.
    v_ajustes := p_acerto->'ajustes';
    IF v_ajustes IS NOT NULL AND jsonb_typeof(v_ajustes) = 'array' AND jsonb_array_length(v_ajustes) > 0 THEN
        IF EXISTS (SELECT 1 FROM jsonb_to_recordset(v_ajustes) AS j(tipo text, descricao text, valor numeric)
                    WHERE upper(coalesce(j.tipo, '')) NOT IN ('BONIFICACAO', 'DESCONTO')
                       OR coalesce(j.valor, 0) <= 0 OR nullif(btrim(coalesce(j.descricao, '')), '') IS NULL) THEN
            RAISE EXCEPTION 'Cada bonificação ou desconto precisa de descrição e valor maior que zero.';
        END IF;
        SELECT coalesce(sum(j.valor) FILTER (WHERE upper(j.tipo) = 'BONIFICACAO'), 0),
               coalesce(sum(j.valor) FILTER (WHERE upper(j.tipo) = 'DESCONTO'), 0)
          INTO v_bonus, v_desc
          FROM jsonb_to_recordset(v_ajustes) AS j(tipo text, descricao text, valor numeric);
    ELSE
        v_ajustes := NULL;
    END IF;
    v_g_bonus := v_bonus;
    v_g_desc  := v_desc;
    v_funrural_base := nullif(p_acerto->>'funrural_base', '')::numeric;
    v_cab_inf := nullif(p_acerto->>'cabecas_abatidas', '')::int;
    v_motivo_div := nullif(btrim(coalesce(p_acerto->>'divergencia_motivo', '')), '');


    -- ── Valor bruto conforme a forma de apuração ─────────────────────────────
    IF v_base = 'CARCACA' THEN
        IF coalesce(v_carcaca, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o peso de carcaça total do lote (kg).';
        END IF;
        IF coalesce(v_preco, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o preço da arroba no acerto.';
        END IF;
        v_arrobas := v_carcaca / 15;
        v_bruto   := round(v_arrobas * v_preco, 2);
        IF v_peso_emb > 0 AND v_todos_peso THEN
            v_rend := round(v_carcaca / v_peso_emb * 100, 2);
            IF v_rend < 35 OR v_rend > 70 THEN
                RAISE EXCEPTION 'Rendimento de % %% fora do plausível (35 a 70%%): peso de carcaça % kg para % kg embarcados. Informe o peso de carcaça TOTAL do lote, em kg.',
                    replace(v_rend::text, '.', ','), round(v_carcaca), round(v_peso_emb);
            END IF;
        END IF;
        v_peso_vivo := NULL;
    ELSIF v_base = 'PESO_VIVO' THEN
        IF coalesce(v_peso_vivo, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o peso vivo total de balança (kg).';
        END IF;
        IF coalesce(v_preco, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o preço por kg vivo.';
        END IF;
        IF v_peso_vivo > 1500 * v_vivos THEN
            RAISE EXCEPTION 'Peso vivo de % kg é incompatível com % animal(is).', round(v_peso_vivo), v_vivos;
        END IF;
        v_arrobas := v_peso_vivo / 30;
        v_bruto   := round(v_peso_vivo * v_preco, 2);
        v_carcaca := NULL;
    ELSIF v_base = 'CABECA' THEN
        IF coalesce(v_preco, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o preço por cabeça.';
        END IF;
        v_bruto     := round(v_preco * v_vivos, 2);
        v_carcaca   := NULL;
        v_peso_vivo := NULL;
    ELSIF v_base = 'CATEGORIA' THEN
        IF p_acerto->'categorias' IS NULL OR jsonb_typeof(p_acerto->'categorias') <> 'array'
           OR jsonb_array_length(p_acerto->'categorias') = 0 THEN
            RAISE EXCEPTION 'Informe ao menos uma categoria no acerto (cabeças, kg de carcaça e preço da arroba).';
        END IF;
        v_bruto := 0; v_carcaca := 0; v_n_cat := 0; v_cab_inf := 0;
        FOR v_cat IN SELECT btrim(c.categoria) AS categoria, c.cabecas, c.peso_carcaca_kg, c.preco_arroba
                       FROM jsonb_to_recordset(p_acerto->'categorias') AS c(categoria text, cabecas int, peso_carcaca_kg numeric, preco_arroba numeric)
        LOOP
            IF coalesce(v_cat.categoria, '') = '' OR coalesce(v_cat.cabecas, 0) <= 0
               OR coalesce(v_cat.peso_carcaca_kg, 0) <= 0 OR coalesce(v_cat.preco_arroba, 0) <= 0 THEN
                RAISE EXCEPTION 'Cada categoria precisa de nome, cabeças, kg de carcaça e preço da arroba maiores que zero.';
            END IF;
            v_bruto   := v_bruto + round(v_cat.peso_carcaca_kg / 15 * v_cat.preco_arroba, 2);
            v_carcaca := v_carcaca + v_cat.peso_carcaca_kg;
            v_cab_inf := v_cab_inf + v_cat.cabecas;
            v_n_cat   := v_n_cat + 1;
        END LOOP;
        IF (SELECT count(DISTINCT lower(btrim(c.categoria))) FROM jsonb_to_recordset(p_acerto->'categorias') AS c(categoria text)) <> v_n_cat THEN
            RAISE EXCEPTION 'Há categoria repetida no acerto.';
        END IF;
        -- toda categoria do acerto existe entre os animais do romaneio e vice-versa
        IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_acerto->'categorias') AS c(categoria text)
                    WHERE NOT EXISTS (SELECT 1 FROM animais a WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant
                                         AND a.status = v_status_final
                                         AND lower(btrim(coalesce(a.categoria, 'Sem categoria'))) = lower(btrim(c.categoria)))) THEN
            RAISE EXCEPTION 'Há categoria no acerto que não existe entre os animais deste romaneio.';
        END IF;
        IF EXISTS (SELECT 1 FROM animais a
                    WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final
                      AND NOT EXISTS (SELECT 1 FROM jsonb_to_recordset(p_acerto->'categorias') AS c(categoria text)
                                       WHERE lower(btrim(c.categoria)) = lower(btrim(coalesce(a.categoria, 'Sem categoria'))))) THEN
            RAISE EXCEPTION 'Há animal de categoria que ficou fora do acerto. Inclua todas as categorias do romaneio.';
        END IF;
        v_arrobas := v_carcaca / 15;
        v_preco   := round(v_bruto / v_arrobas, 2);   -- preço médio da arroba
        IF v_peso_emb > 0 AND v_todos_peso THEN
            v_rend := round(v_carcaca / v_peso_emb * 100, 2);
            IF v_rend < 35 OR v_rend > 70 THEN
                RAISE EXCEPTION 'RENDIMENTO_PLAUSIVEL: rendimento de % %% fora do plausível (35 a 70%%): % kg de carcaça para % kg embarcados.',
                    replace(v_rend::text, '.', ','), round(v_carcaca), round(v_peso_emb);
            END IF;
        END IF;
        v_peso_vivo := NULL;
        -- valor de cada animal = parte do valor da sua categoria, pelo peso de embarque
        SELECT coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'bruto', x.bruto, 'preco', x.preco)), '[]'::jsonb) INTO v_calc
          FROM (
            SELECT an.id, cats.preco,
                   round(cats.valor * CASE WHEN tot.sp > 0 THEN an.peso / tot.sp ELSE 1.0 / tot.n END, 2) AS bruto
              FROM (SELECT a.id, lower(btrim(coalesce(a.categoria, 'Sem categoria'))) AS cat, coalesce(ra.peso_embarque, 0) AS peso
                      FROM animais a LEFT JOIN romaneios_animais ra ON ra.animal_id = a.id AND ra.romaneio_id = p_id
                     WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final) an
              JOIN (SELECT lower(btrim(c.categoria)) AS cat, c.preco_arroba AS preco,
                           round(c.peso_carcaca_kg / 15 * c.preco_arroba, 2) AS valor
                      FROM jsonb_to_recordset(p_acerto->'categorias') AS c(categoria text, peso_carcaca_kg numeric, preco_arroba numeric)) cats
                ON cats.cat = an.cat
              JOIN (SELECT lower(btrim(coalesce(a.categoria, 'Sem categoria'))) AS cat, count(*) AS n, sum(coalesce(ra.peso_embarque, 0)) AS sp
                      FROM animais a LEFT JOIN romaneios_animais ra ON ra.animal_id = a.id AND ra.romaneio_id = p_id
                     WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final
                     GROUP BY 1) tot
                ON tot.cat = an.cat
          ) x;
    ELSIF v_base = 'ANIMAL' THEN
        IF p_acerto->'animais' IS NULL OR jsonb_typeof(p_acerto->'animais') <> 'array' THEN
            RAISE EXCEPTION 'Informe o peso de carcaça de cada animal.';
        END IF;
        SELECT count(*), count(DISTINCT j.animal_id) INTO v_n_ani, v_n_cat
          FROM jsonb_to_recordset(p_acerto->'animais') AS j(animal_id uuid);
        IF v_n_ani <> v_n_cat THEN
            RAISE EXCEPTION 'Há animal repetido na lista do acerto.';
        END IF;
        IF v_n_ani <> v_vivos THEN
            RAISE EXCEPTION 'A lista do acerto tem % animal(is), mas o romaneio tem % para acertar. Informe todos.', v_n_ani, v_vivos;
        END IF;
        IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_acerto->'animais') AS j(animal_id uuid)
                    WHERE NOT EXISTS (SELECT 1 FROM animais a WHERE a.id = j.animal_id AND a.romaneio_id = p_id
                                         AND a.tenant_id = v_auth_tenant AND a.status = v_status_final)) THEN
            RAISE EXCEPTION 'Há animal na lista do acerto que não pertence a este romaneio.';
        END IF;
        v_bruto := 0; v_carcaca := 0; v_own_bonus := 0; v_own_desc := 0;
        FOR r IN SELECT j.animal_id, j.peso_carcaca_kg AS kg, j.preco_arroba AS preco, coalesce(j.bonificacao, 0) AS bon,
                        coalesce(j.desconto, 0) AS des, coalesce(ra.peso_embarque, 0) AS pe, a.brinco,
                        jsonb_strip_nulls(jsonb_build_object('acabamento', nullif(btrim(coalesce(j.acabamento, '')), ''),
                                'denticao', nullif(btrim(coalesce(j.denticao, '')), ''),
                                'conformacao', nullif(btrim(coalesce(j.conformacao, '')), ''),
                                'observacao', nullif(btrim(coalesce(j.observacao, '')), ''))) AS classif
                   FROM jsonb_to_recordset(p_acerto->'animais') AS j(animal_id uuid, peso_carcaca_kg numeric, preco_arroba numeric,
                            acabamento text, denticao text, conformacao text, observacao text, bonificacao numeric, desconto numeric)
                   JOIN animais a ON a.id = j.animal_id
                   LEFT JOIN romaneios_animais ra ON ra.animal_id = j.animal_id AND ra.romaneio_id = p_id
        LOOP
            IF coalesce(r.kg, 0) <= 0 OR coalesce(r.preco, 0) <= 0 OR r.bon < 0 OR r.des < 0 THEN
                RAISE EXCEPTION 'O animal % precisa de peso de carcaça e preço da arroba maiores que zero (bonificação e desconto não podem ser negativos).', r.brinco;
            END IF;
            IF r.pe > 0 AND (r.kg / r.pe * 100 < 35 OR r.kg / r.pe * 100 > 70) THEN
                RAISE EXCEPTION 'RENDIMENTO_PLAUSIVEL: animal %: % kg de carcaça para % kg embarcados dá % %% (aceito de 35 a 70%%).',
                    r.brinco, r.kg, r.pe, replace(round(r.kg / r.pe * 100, 1)::text, '.', ',');
            END IF;
            v_bruto     := v_bruto + round(r.kg / 15 * r.preco, 2);
            v_carcaca   := v_carcaca + r.kg;
            v_own_bonus := v_own_bonus + r.bon;
            v_own_desc  := v_own_desc + r.des;
            v_calc := v_calc || jsonb_build_object('id', r.animal_id, 'bruto', round(r.kg / 15 * r.preco, 2), 'preco', r.preco,
                        'kg', r.kg, 'bon', r.bon, 'des', r.des,
                        'rend', CASE WHEN r.pe > 0 THEN round(r.kg / r.pe * 100, 2) END, 'classif', r.classif);
        END LOOP;
        IF nullif(p_acerto->>'peso_carcaca_kg', '') IS NOT NULL
           AND abs((p_acerto->>'peso_carcaca_kg')::numeric - v_carcaca) > 0.5 THEN
            RAISE EXCEPTION 'CARCACA_SOMA: a soma dos animais (% kg) não bate com o peso de carcaça total informado (% kg).',
                v_carcaca, (p_acerto->>'peso_carcaca_kg')::numeric;
        END IF;
        v_arrobas := v_carcaca / 15;
        v_preco   := round(v_bruto / v_arrobas, 2);
        v_bonus   := v_bonus + v_own_bonus;
        v_desc    := v_desc + v_own_desc;
        v_cab_inf := v_n_ani;
        IF v_peso_emb > 0 AND v_todos_peso THEN
            v_rend := round(v_carcaca / v_peso_emb * 100, 2);
        END IF;
        v_peso_vivo := NULL;
    ELSE
        v_bruto := nullif(p_acerto->>'valor_bruto', '')::numeric;
        IF coalesce(v_bruto, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o valor bruto do acerto.';
        END IF;
        v_bruto     := round(v_bruto, 2);
        v_preco     := NULL;
        v_carcaca   := NULL;
        v_peso_vivo := NULL;
    END IF;

    v_bonus    := round(v_bonus, 2);
    v_desc     := round(v_desc, 2);
    v_funrural := round(v_funrural, 2);
    v_liquido  := v_bruto + v_bonus - v_desc - v_funrural;
    IF v_liquido <= 0 THEN
        RAISE EXCEPTION 'O valor líquido do acerto precisa ser maior que zero (bruto % + bonificações % - descontos % - Funrural %).',
            v_bruto, v_bonus, v_desc, v_funrural;
    END IF;

    -- PCT-18 (ROM-04): divergência entre cabeças que chegaram e cabeças abatidas/informadas pelo frigorífico
    IF v_cab_inf IS NOT NULL AND v_cab_inf <> v_vivos THEN
        IF v_motivo_div IS NULL OR char_length(v_motivo_div) < 5 THEN
            RAISE EXCEPTION 'DIVERGENCIA_CABECAS: o frigorífico informou % cabeça(s), mas % chegaram vivas. Explique a diferença (mínimo 5 letras).',
                v_cab_inf, v_vivos;
        END IF;
    ELSE
        v_motivo_div := NULL;
    END IF;

    -- PCT-18 (VIVO-09): base do Funrural/Senar explícita e conforme a Configuração fiscal
    IF v_funrural_base IS NOT NULL THEN
        SELECT c.funrural_venda_base INTO v_base_cfg FROM public.tenant_config_fiscal c WHERE c.tenant_id = v_auth_tenant;
        v_base_cfg := coalesce(v_base_cfg, 'BRUTO_BONIF');
        v_base_esperada := v_bruto
            + CASE WHEN v_base_cfg IN ('BRUTO_BONIF', 'BRUTO_BONIF_DESC') THEN v_bonus ELSE 0 END
            - CASE WHEN v_base_cfg = 'BRUTO_BONIF_DESC' THEN v_desc ELSE 0 END;
        IF abs(v_funrural_base - v_base_esperada) > 0.02 THEN
            RAISE EXCEPTION 'FUNRURAL_BASE: a base do Funrural informada (R$ %) não é a da Configuração fiscal (R$ %).',
                v_funrural_base, round(v_base_esperada, 2);
        END IF;
        IF v_funrural_pct IS NOT NULL AND abs(v_funrural - round(v_funrural_base * v_funrural_pct / 100, 2)) > 0.02 THEN
            RAISE EXCEPTION 'FUNRURAL_BASE: o Funrural (R$ %) não confere com % %% sobre a base de R$ %.',
                v_funrural, v_funrural_pct, v_funrural_base;
        END IF;
    END IF;

    -- ── Conta a receber ──────────────────────────────────────────────────────
    v_descricao := 'Venda de animais - Romaneio ' || coalesce(v_rom.codigo, left(p_id::text, 8))
        || ' (' || CASE v_rom.tipo_destino WHEN 'ABATE' THEN 'abate' ELSE 'venda' END
        || ') - ' || coalesce(nullif(btrim(v_rom.comprador), ''), 'comprador não informado')
        || ' - ' || v_vivos || ' cab. (acerto de ' || to_char(v_data, 'DD/MM/YYYY') || ')';

    SELECT * INTO v_titulo
      FROM contas_receber
     WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant
     ORDER BY created_at
     LIMIT 1
       FOR UPDATE;

    IF FOUND THEN
        IF upper(coalesce(v_titulo.status, '')) <> 'PENDENTE' THEN
            RAISE EXCEPTION 'A conta a receber deste romaneio já foi baixada (status %). Estorne o recebimento no Financeiro antes de lançar ou refazer o acerto.',
                coalesce(v_titulo.status, '—');
        END IF;
        -- FIN-08: refazer o acerto junta de novo as parcelas ainda abertas num só título (o parcelamento é reaplicado abaixo).
        IF EXISTS (SELECT 1 FROM contas_receber WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant AND id <> v_titulo.id) THEN
            IF EXISTS (SELECT 1 FROM contas_receber WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant
                          AND (upper(coalesce(status, '')) <> 'PENDENTE' OR coalesce(valor_baixado, 0) > 0 OR coalesce(valor_pago, 0) > 0)) THEN
                RAISE EXCEPTION 'Uma parcela deste acerto já foi recebida. Estorne o recebimento no Financeiro antes de refazer o acerto.';
            END IF;
            PERFORM set_config('app.origem_titulo', '1', true);
            DELETE FROM contas_receber WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant AND id <> v_titulo.id;
            PERFORM set_config('app.origem_titulo', '', true);
        END IF;
        UPDATE contas_receber
           SET valor_total     = v_liquido,
               data_vencimento = coalesce(v_venc, data_vencimento),
               descricao       = v_descricao
         WHERE id = v_titulo.id;
        v_venc := coalesce(v_venc, v_titulo.data_vencimento);
    ELSE
        -- Romaneio concluído sem valor estimado (ou com o título apagado): o acerto cria o título.
        SELECT pa.id INTO v_cliente
          FROM parceiros pa
         WHERE pa.tenant_id = v_auth_tenant
           AND (
                 (nullif(regexp_replace(coalesce(v_rom.comprador_cnpj, ''), '\D', '', 'g'), '') IS NOT NULL
                  AND regexp_replace(coalesce(pa.cnpj_cpf, ''), '\D', '', 'g')
                      = regexp_replace(v_rom.comprador_cnpj, '\D', '', 'g'))
              OR lower(btrim(pa.nome)) = lower(btrim(coalesce(v_rom.comprador, '')))
           )
         ORDER BY pa.is_customer DESC NULLS LAST, pa.created_at
         LIMIT 1;

        SELECT c.id INTO v_categoria
          FROM categorias_sistema c
         WHERE c.tenant_id = v_auth_tenant AND c.modulo = 'financeiro'
           AND lower(c.nome) IN ('venda de animais', 'receita operacional')
         ORDER BY (lower(c.nome) = 'venda de animais') DESC
         LIMIT 1;

        v_venc := coalesce(v_venc, v_data + 30);
        INSERT INTO contas_receber (
            tenant_id, fazenda_id, cliente_id, descricao, valor_total,
            data_vencimento, status, categoria_id, romaneio_id
        ) VALUES (
            v_auth_tenant, v_rom.fazenda_id, v_cliente, v_descricao, v_liquido,
            v_venc, 'PENDENTE', v_categoria, p_id
        );
        v_titulo_novo := true;
    END IF;

    -- PCT-15: lote, emissão, documento e parcela do título (também quando o acerto criou o título).
    PERFORM public.fn_romaneio_vincula_lote(p_id);
    -- FIN-08: entrada + N parcelas (opcional).
    PERFORM public.fn_romaneio_parcelar_titulo(p_id, v_auth_tenant, p_acerto->'parcelas', v_liquido, v_data);

    -- ── Valor de venda por animal ────────────────────────────────────────────
    -- Proporcional ao peso de embarque (animal mais pesado vale mais). Venda por cabeça, ou
    -- romaneio antigo sem peso por animal, divide igualmente.
IF v_base IN ('CATEGORIA', 'ANIMAL') THEN
        -- PCT-18 (ROM-04): cada animal vale o seu bruto (categoria ou carcaça individual) + a parte dos ajustes gerais.
        UPDATE animais a
           SET valor_venda = round(c.bruto * (v_bruto + v_g_bonus - v_g_desc - v_funrural) / v_bruto, 2)
                             + coalesce(c.bon, 0) - coalesce(c.des, 0)
          FROM jsonb_to_recordset(v_calc) AS c(id uuid, bruto numeric, bon numeric, des numeric)
         WHERE a.id = c.id AND a.tenant_id = v_auth_tenant;
    ELSE
    WITH base AS (
        SELECT a.id, coalesce(ra.peso_embarque, 0) AS peso
          FROM animais a
          LEFT JOIN romaneios_animais ra ON ra.animal_id = a.id AND ra.romaneio_id = p_id
         WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final
    )
    UPDATE animais a
       SET valor_venda = CASE
               WHEN v_base <> 'CABECA' AND v_todos_peso AND v_peso_emb > 0
                    THEN round(v_liquido * b.peso / v_peso_emb, 2)
               ELSE round(v_liquido / v_vivos, 2)
           END
      FROM base b
     WHERE a.id = b.id;
    END IF;

    -- Centavos do arredondamento vão para um animal (o de maior valor): a soma fecha com o título.
    SELECT v_liquido - coalesce(sum(a.valor_venda), 0) INTO v_dif
      FROM animais a
     WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final;
    IF v_dif <> 0 THEN
        SELECT a.id INTO v_ajuste
          FROM animais a
         WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final
         ORDER BY a.valor_venda DESC, a.id
         LIMIT 1;
        UPDATE animais SET valor_venda = valor_venda + v_dif WHERE id = v_ajuste;
    END IF;

    -- PCT-18 (ROM-04): detalhe por animal, por categoria e as linhas de bonificação/desconto
    UPDATE romaneios_animais SET peso_carcaca_kg = NULL, rendimento_pct = NULL, preco_arroba = NULL, valor_bruto = NULL,
           bonificacao = NULL, desconto = NULL, classificacao = NULL
     WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant;
    IF v_base = 'CATEGORIA' THEN
        UPDATE romaneios_animais ra SET valor_bruto = c.bruto, preco_arroba = c.preco
          FROM jsonb_to_recordset(v_calc) AS c(id uuid, bruto numeric, preco numeric)
         WHERE ra.animal_id = c.id AND ra.romaneio_id = p_id AND ra.tenant_id = v_auth_tenant;
    ELSIF v_base = 'ANIMAL' THEN
        UPDATE romaneios_animais ra
           SET peso_carcaca_kg = c.kg, rendimento_pct = c.rend, preco_arroba = c.preco, valor_bruto = c.bruto,
               bonificacao = nullif(c.bon, 0), desconto = nullif(c.des, 0), classificacao = c.classif
          FROM jsonb_to_recordset(v_calc) AS c(id uuid, bruto numeric, preco numeric, kg numeric, bon numeric, des numeric, rend numeric, classif jsonb)
         WHERE ra.animal_id = c.id AND ra.romaneio_id = p_id AND ra.tenant_id = v_auth_tenant;
    END IF;
    DELETE FROM romaneio_acerto_categorias WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant;
    DELETE FROM romaneio_acerto_ajustes WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant;
    IF v_base = 'CATEGORIA' THEN
        INSERT INTO romaneio_acerto_categorias (tenant_id, romaneio_id, categoria, cabecas, peso_carcaca_kg, preco_arroba, valor)
        SELECT v_auth_tenant, p_id, btrim(c.categoria), c.cabecas, c.peso_carcaca_kg, c.preco_arroba,
               round(c.peso_carcaca_kg / 15 * c.preco_arroba, 2)
          FROM jsonb_to_recordset(p_acerto->'categorias') AS c(categoria text, cabecas int, peso_carcaca_kg numeric, preco_arroba numeric);
    END IF;
    IF v_ajustes IS NOT NULL THEN
        INSERT INTO romaneio_acerto_ajustes (tenant_id, romaneio_id, tipo, descricao, valor)
        SELECT v_auth_tenant, p_id, upper(j.tipo), btrim(j.descricao), round(j.valor, 2)
          FROM jsonb_to_recordset(v_ajustes) AS j(tipo text, descricao text, valor numeric);
    ELSE
        IF v_g_bonus > 0 THEN
            INSERT INTO romaneio_acerto_ajustes (tenant_id, romaneio_id, tipo, descricao, valor) VALUES (v_auth_tenant, p_id, 'BONIFICACAO', 'Bonificações', v_g_bonus);
        END IF;
        IF v_g_desc > 0 THEN
            INSERT INTO romaneio_acerto_ajustes (tenant_id, romaneio_id, tipo, descricao, valor) VALUES (v_auth_tenant, p_id, 'DESCONTO', 'Descontos', v_g_desc);
        END IF;
    END IF;

    -- ── Romaneio ─────────────────────────────────────────────────────────────
    UPDATE romaneios
       SET acerto_data         = v_data,
           acerto_base         = v_base,
           peso_carcaca_kg     = v_carcaca,
           peso_vivo_acerto_kg = v_peso_vivo,
           rendimento_real_pct = v_rend,
           preco_acerto        = v_preco,
           valor_bruto         = v_bruto,
           valor_bonificacoes  = v_bonus,
           valor_descontos     = v_desc,
           funrural_pct        = v_funrural_pct,
           valor_funrural      = v_funrural,
           valor_liquido       = v_liquido,
           funrural_base       = v_funrural_base,
           cabecas_abatidas    = v_cab_inf,
           divergencia_cabecas = CASE WHEN v_cab_inf IS NOT NULL AND v_cab_inf <> v_vivos THEN v_cab_inf - v_vivos END,
           divergencia_motivo  = v_motivo_div,
           acerto_vencimento   = v_venc,
           acerto_observacao   = v_obs,
           acerto_por          = auth.uid(),
           acerto_em           = now()
     WHERE id = p_id AND tenant_id = v_auth_tenant;

    RETURN jsonb_build_object(
        'valor_bruto', v_bruto,
        'valor_liquido', v_liquido,
        'valor_estimado', v_rom.valor_estimado,
        'arrobas', round(coalesce(v_arrobas, 0), 2),
        'rendimento_real_pct', v_rend,
        'animais', v_vivos,
        'vencimento', v_venc,
        'titulo_criado', v_titulo_novo,
        'base', v_base,
        'divergencia_cabecas', CASE WHEN v_cab_inf IS NOT NULL AND v_cab_inf <> v_vivos THEN v_cab_inf - v_vivos END
    );
END;
$function$;

-- conclude_romaneio
CREATE OR REPLACE FUNCTION public.conclude_romaneio(p_id uuid, p_tipo_destino text, p_tenant_id uuid, p_chegada jsonb DEFAULT NULL::jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant uuid;
    v_destino     text;
    v_data_emb    date;
    v_qtd         integer;
    novo_status   text;
    v_chegada     date;
    v_peso        numeric;
    v_obs         text;
    v_brincos     text;   -- PCT-13
    v_mortos      uuid[] := '{}';
    v_mortos_ok   integer := 0;
    -- financeiro / transferência
    v_rom         record;
    v_vivos       integer;
    v_valor       numeric;
    v_valor_cab   numeric;
    v_cliente     uuid;
    v_categoria   uuid;
BEGIN
    PERFORM set_config('tauze.mover_animal', '1', true);  -- PCT-20g: troca de lote/pasto só por aqui
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_romaneios', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para concluir romaneios.';
    END IF;

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT * INTO v_rom
    FROM romaneios
    WHERE id = p_id AND tenant_id = v_auth_tenant AND status = 'Em Trânsito'
    FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Romaneio não encontrado ou não está mais no status Em Trânsito.';
    END IF;
    v_destino  := v_rom.tipo_destino;
    v_data_emb := v_rom.data;
    v_qtd      := v_rom.animais_qtd;

    -- p_tipo_destino (vindo do navegador) é ignorado: vale o que foi gravado no embarque.
    IF v_destino IS NULL THEN
        RAISE EXCEPTION 'Este romaneio é anterior ao campo "Tipo de destino". Edite o romaneio e informe o destino (Abate, Venda ou Transferência) antes de concluir.';
    END IF;

    -- Dados da chegada (todos opcionais; sem eles vale o comportamento antigo).
    v_chegada := coalesce(nullif(p_chegada->>'data_chegada', '')::date, public.fn_hoje());
    IF v_chegada > public.fn_hoje() THEN
        RAISE EXCEPTION 'A data de chegada não pode ser futura.';
    END IF;
    IF v_data_emb IS NOT NULL AND v_chegada < v_data_emb THEN
        RAISE EXCEPTION 'A data de chegada não pode ser anterior à data do embarque (%).', to_char(v_data_emb, 'DD/MM/YYYY');
    END IF;

    v_peso := nullif(p_chegada->>'peso_chegada_kg', '')::numeric;
    IF v_peso IS NOT NULL AND (v_peso <= 0 OR v_peso > 1500 * greatest(coalesce(v_qtd, 1), 1)) THEN
        RAISE EXCEPTION 'Peso na chegada inválido: informe o peso total do lote em kg (maior que zero).';
    END IF;

    v_obs := nullif(btrim(coalesce(p_chegada->>'observacao', '')), '');
    IF v_obs IS NOT NULL AND char_length(v_obs) > 300 THEN
        RAISE EXCEPTION 'A observação da chegada deve ter no máximo 300 caracteres.';
    END IF;

    IF jsonb_typeof(p_chegada->'animais_mortos') = 'array' THEN
        SELECT coalesce(array_agg(DISTINCT e::uuid), '{}') INTO v_mortos
        FROM jsonb_array_elements_text(p_chegada->'animais_mortos') AS t(e);
    END IF;

    IF coalesce(array_length(v_mortos, 1), 0) > 0 THEN
        SELECT count(*) INTO v_mortos_ok
        FROM animais
        WHERE id = ANY (v_mortos) AND romaneio_id = p_id AND tenant_id = v_auth_tenant AND status = 'EM_TRANSITO';
        IF v_mortos_ok <> array_length(v_mortos, 1) THEN
            RAISE EXCEPTION 'Há animal informado como morto que não pertence a este romaneio (ou já foi baixado).';
        END IF;
        IF v_mortos_ok >= coalesce(v_qtd, 0) AND coalesce(v_qtd, 0) > 0 THEN
            RAISE NOTICE 'Todos os animais do romaneio foram informados como mortos.';
        END IF;
    END IF;

    novo_status := CASE v_destino
        WHEN 'TRANSFERENCIA' THEN 'TRANSFERIDO'
        WHEN 'VENDA'         THEN 'VENDIDO'
        ELSE 'ABATIDO'
    END;

    -- Transferência com destino informado: o animal continua no rebanho (ATIVO),
    -- agora na fazenda destino.
    IF v_destino = 'TRANSFERENCIA' AND v_rom.fazenda_destino_id IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM fazendas f
                        WHERE f.id = v_rom.fazenda_destino_id AND f.tenant_id = v_auth_tenant) THEN
            RAISE EXCEPTION 'Fazenda de destino inválida para este tenant.';
        END IF;
        v_brincos := public.fn_brincos_em_uso_na_fazenda(v_auth_tenant,
            ARRAY(SELECT a.id FROM animais a WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant
                   AND a.status = 'EM_TRANSITO' AND a.id <> ALL (v_mortos)), v_rom.fazenda_destino_id);
        IF v_brincos IS NOT NULL THEN
            RAISE EXCEPTION 'Já existe animal com o mesmo brinco na fazenda de destino: %. Edite o brinco em Animais antes de confirmar a chegada.', left(v_brincos, 300);
        END IF;
        novo_status := 'ATIVO';
    END IF;

    UPDATE romaneios
    SET status = 'Concluído',
        data_chegada = v_chegada,
        peso_chegada_kg = v_peso,
        mortos_qtd = v_mortos_ok,
        observacao_chegada = v_obs
    WHERE id = p_id AND tenant_id = v_auth_tenant;

    -- Histórico de movimentação (de que lote o animal saiu), antes de limpar lote/pasto.
    IF NOT (v_destino = 'TRANSFERENCIA' AND v_rom.fazenda_destino_id IS NOT NULL) THEN
        INSERT INTO historico_movimentacao_animal
            (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id, data_movimentacao,
             motivo, requer_gta, gta_confirmada, user_id, fazenda_origem_id)
        SELECT v_auth_tenant, a.fazenda_id, a.id, a.lote_id, NULL,
               (v_chegada::timestamp AT TIME ZONE 'America/Sao_Paulo'),
               'SAÍDA ' || v_destino || ' — Romaneio ' || coalesce(v_rom.codigo, left(p_id::text, 8)),
               false, false, auth.uid(), a.fazenda_id
          FROM animais a
         WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = 'EM_TRANSITO'
           AND a.lote_id IS NOT NULL;
    END IF;

    -- Primeiro os mortos; depois os demais recebem o status final do destino.
    -- Todo animal que sai ganha data e tipo de saída e deixa lote e pasto (antes o vendido seguia
    -- ocupando lote e lotação, e o morto no caminhão ficava sem data nem causa).
    IF v_mortos_ok > 0 THEN
        UPDATE animais
           SET status = 'MORTO', lote_id = NULL, pasto_id = NULL,
               baixa_data = v_chegada, baixa_tipo = 'MORTE', baixa_causa = 'Transporte',
               baixa_motivo = 'Morte no transporte — Romaneio ' || coalesce(v_rom.codigo, left(p_id::text, 8))
        WHERE id = ANY (v_mortos) AND romaneio_id = p_id AND tenant_id = v_auth_tenant AND status = 'EM_TRANSITO';
    END IF;

    IF v_destino = 'TRANSFERENCIA' AND v_rom.fazenda_destino_id IS NOT NULL THEN
        /*pct33-pesagem-chegada*/
        IF v_peso IS NOT NULL THEN
            INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao)
            SELECT v_auth_tenant, v_rom.fazenda_destino_id, b.id,
                   least(1500, greatest(5, round(v_peso * b.w / nullif(sum(b.w) OVER (), 0), 1))),
                   v_chegada, 'Pesagem de chegada — transferência'
              FROM (SELECT a.id,
                           CASE WHEN bool_or(coalesce(nullif(ra.peso_embarque, 0), nullif(a.peso_atual, 0)) IS NULL) OVER ()
                                THEN 1::numeric
                                ELSE coalesce(nullif(ra.peso_embarque, 0), nullif(a.peso_atual, 0)) END AS w
                      FROM animais a
                      LEFT JOIN romaneios_animais ra ON ra.romaneio_id = p_id AND ra.animal_id = a.id
                     WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant
                       AND a.status = 'EM_TRANSITO' AND a.id <> ALL (v_mortos)) b;
        END IF;
        UPDATE animais
        SET status = 'ATIVO',
            fazenda_id = v_rom.fazenda_destino_id,
            romaneio_id = NULL,
            lote_id = NULL,
            pasto_id = NULL
        WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant AND status = 'EM_TRANSITO';
    ELSE
        UPDATE animais
        SET status = novo_status,
            lote_id = NULL,
            pasto_id = NULL,
            baixa_data = v_chegada,
            baixa_tipo = CASE v_destino WHEN 'VENDA' THEN 'VENDA' WHEN 'ABATE' THEN 'ABATE' ELSE 'TRANSFERENCIA' END,
            baixa_motivo = CASE v_destino WHEN 'VENDA' THEN 'Venda' WHEN 'ABATE' THEN 'Abate' ELSE 'Transferência' END
                           || ' — Romaneio ' || coalesce(v_rom.codigo, left(p_id::text, 8))
        WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant AND status = 'EM_TRANSITO';
    END IF;

    -- ── Financeiro: venda/abate gera a conta a receber e o valor por animal ──
    IF v_destino IN ('ABATE', 'VENDA') AND coalesce(v_rom.valor_estimado, 0) > 0 THEN
        v_vivos := greatest(coalesce(v_qtd, 0) - v_mortos_ok, 0);
        IF v_vivos > 0 AND coalesce(v_qtd, 0) > 0 THEN
            v_valor     := round(v_rom.valor_estimado * v_vivos / v_qtd, 2);
            v_valor_cab := round(v_valor / v_vivos, 2);

            UPDATE animais
            SET valor_venda = v_valor_cab
            WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant AND status = novo_status;

            -- Cliente: parceiro do tenant pelo CNPJ ou, na falta, pelo nome do comprador.
            SELECT pa.id INTO v_cliente
            FROM parceiros pa
            WHERE pa.tenant_id = v_auth_tenant
              AND (
                    (nullif(regexp_replace(coalesce(v_rom.comprador_cnpj, ''), '\D', '', 'g'), '') IS NOT NULL
                     AND regexp_replace(coalesce(pa.cnpj_cpf, ''), '\D', '', 'g')
                         = regexp_replace(v_rom.comprador_cnpj, '\D', '', 'g'))
                 OR lower(btrim(pa.nome)) = lower(btrim(coalesce(v_rom.comprador, '')))
              )
            ORDER BY pa.is_customer DESC NULLS LAST, pa.created_at
            LIMIT 1;

            SELECT c.id INTO v_categoria
            FROM categorias_sistema c
            WHERE c.tenant_id = v_auth_tenant AND c.modulo = 'financeiro'
              AND lower(c.nome) IN ('venda de animais', 'receita operacional')
            ORDER BY (lower(c.nome) = 'venda de animais') DESC
            LIMIT 1;

            INSERT INTO contas_receber (
                tenant_id, fazenda_id, cliente_id, descricao, valor_total,
                data_vencimento, status, categoria_id, romaneio_id
            ) VALUES (
                v_auth_tenant, v_rom.fazenda_id, v_cliente,
                'Venda de animais - Romaneio ' || coalesce(v_rom.codigo, left(p_id::text, 8))
                    || ' (' || CASE v_destino WHEN 'ABATE' THEN 'abate' ELSE 'venda' END
                    || ') - ' || coalesce(nullif(btrim(v_rom.comprador), ''), 'comprador não informado')
                    || ' - ' || v_vivos || ' cab. (valor estimado; ajuste após o acerto)',
                v_valor, v_chegada + 30, 'PENDENTE', v_categoria, p_id
            )
            ON CONFLICT DO NOTHING;

            -- PCT-15: lote, emissão, documento e parcela do título (rateado se o romaneio sai de mais de um lote).
            PERFORM public.fn_romaneio_vincula_lote(p_id);
        END IF;
    END IF;
END;
$function$;

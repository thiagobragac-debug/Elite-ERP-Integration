-- Lote 3 da análise de 23/12/2026: SAN-01, SAN-02 (parte do servidor), SAN-04 e SAN-05.
--
-- SAN-01: manejo AGENDADO para vários animais perdia a lista: na hora de confirmar só dava para escolher um animal ou o
--         lote inteiro. Os ids passam a ficar em sanidade.alvo_animais e a confirmação aplica exatamente neles.
-- SAN-02: o calendário passa a agendar só os animais pendentes; a lista de pendências reconhece esse agendamento.
-- SAN-04: "1 ml/kg", "1 ml por 50 kg" e "0,2 mg/kg" eram lidas como dose FIXA por animal. Agora calculam pelo peso; texto
--         que fala em kg e não dá para ler é recusado, com exemplo.
-- SAN-05: confirmar manejo de lote usa quem estava no lote na data, e a saída de estoque leva centro de custo e lote,
--         como no lançamento direto.
DO $guarda$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.register_health_event(json, uuid, uuid)', '8c683794a69108b7ae7e1ea4a58e45af'),
    ('public.rpc_confirm_health_event(uuid, uuid, uuid)', 'c3a688038c999932336af082d7f48499'),
    ('public.fn_dose_para_estoque(text, text, numeric, text)', 'b213219bdd2631e92edaa0897ffb0bcf'),
    ('public.fn_dose_para_estoque_produto(text, text, numeric, text, uuid)', '8eb95458adcf0ee1e170f66d1ce4110f'),
    ('public.fn_sanidade_pendencias_core(uuid, integer, uuid[])', '6bbb1ced55ef0032955fc24f21f2bf56')
  ) AS x(assinatura, md5_lido) LOOP
    IF md5(pg_get_functiondef(r.assinatura::regprocedure)) <> r.md5_lido THEN
      RAISE EXCEPTION '% mudou desde a leitura; releia a definição viva e refaça a migration', r.assinatura;
    END IF;
  END LOOP;
END
$guarda$;

ALTER TABLE public.sanidade ADD COLUMN IF NOT EXISTS alvo_animais uuid[];
COMMENT ON COLUMN public.sanidade.alvo_animais IS
  'Animais escolhidos num manejo agendado para uma seleção (alvo_tipo = SELECAO). Quem recebeu de fato está em sanidade_animais.';

-- Texto da dose na forma que as conversões leem: "1 ML por 50 kg de PV" -> "1 ml/50 kg"; "2 ml/kg" -> "2 ml/1 kg";
-- "5 ml por animal" -> "5 ml". Espelhada em src/utils/dose.ts.
CREATE OR REPLACE FUNCTION public.fn_dose_normaliza(p_dose text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
DECLARE t text := btrim(lower(replace(COALESCE(p_dose, ''), ',', '.')));
BEGIN
    t := regexp_replace(t, 'kg\s*(de\s+)?(peso vivo|peso|p\.?v\.?)(?![a-z])', 'kg', 'g');
    t := regexp_replace(t, '\s*(\ma cada\M|\mpara cada\M|\mpor cada\M|\mcada\M|\mpara\M|\mpor\M|\mp/)\s*', '/', 'g');
    t := regexp_replace(t, '\s*/[\s/]*', '/', 'g');
    t := regexp_replace(t, '/(animal|animais|cabe[cç]as?|cab|cb[cç])\M.*$', '');
    t := regexp_replace(t, '/(kg|g)\M', '/1 \1');
    RETURN btrim(t);
END
$function$;

CREATE OR REPLACE FUNCTION public.fn_dose_para_estoque(p_dose text, p_unidade_estoque text, p_peso numeric DEFAULT NULL::numeric, p_produto text DEFAULT NULL::text)
 RETURNS numeric
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
DECLARE
    v_txt text := public.fn_dose_normaliza(p_dose);
    v_m text[];
    v_n numeric;
    v_tok text;
    v_ref_kg numeric;
    v_est text := public.fn_unidade_canonica(p_unidade_estoque);
    v_dose_un text;
BEGIN
    -- Dose por peso: "1ml/50kg", "1 ml por 50 kg", "0,2 ml/kg", "5ml/100g"
    v_m := regexp_match(v_txt, '([0-9]+(?:\.[0-9]+)?)\s*([a-zµ]*)\s*/\s*([0-9]+(?:\.[0-9]+)?)\s*(kg|g)\y');
    IF v_m IS NOT NULL THEN
        v_n := v_m[1]::numeric;
        v_tok := v_m[2];
        v_ref_kg := v_m[3]::numeric * CASE WHEN v_m[4] = 'g' THEN 0.001 ELSE 1 END;
        IF v_ref_kg <= 0 THEN
            RAISE EXCEPTION 'Dose "%" inválida (referência de peso zero).', p_dose;
        END IF;
        IF p_peso IS NULL OR p_peso <= 0 THEN
            RAISE EXCEPTION 'A dose "%" é por peso, mas o animal não tem peso atual registrado. Registre a pesagem antes do manejo.', p_dose;
        END IF;
        v_n := v_n * p_peso / v_ref_kg;
    ELSIF v_txt ~ '[0-9]\s*[a-zµ]+\M.*[^a-z]kg\M' THEN
        -- SAN-04: fala em kg mas não deu para ler a conta (ex.: "1 ml 50 kg"). Antes virava dose fixa: subdose no registro.
        RAISE EXCEPTION 'Não entendi a dose "%". Escreva por peso assim: 1 ml/50 kg (ou 0,2 ml/kg); dose fixa por animal assim: 5 ml.', p_dose
            USING ERRCODE = 'P0001';
    ELSE
        v_m := regexp_match(v_txt, '([0-9]+(?:\.[0-9]+)?)\s*([a-zµ]*)');
        IF v_m IS NULL THEN
            RETURN 1;                       -- sem número: 1 unidade (comportamento legado)
        END IF;
        v_n := v_m[1]::numeric;
        v_tok := v_m[2];
        IF v_n = 0 THEN
            RETURN 1;
        END IF;
    END IF;

    v_dose_un := public.fn_unidade_canonica(v_tok);

    -- Sem unidade na dose: já é a quantidade na unidade do estoque (carrinho do app).
    IF v_dose_un = '' OR v_est = '' OR v_dose_un = v_est THEN
        RETURN round(v_n, 6);
    END IF;

    IF public.fn_unidade_familia(v_dose_un) IS NOT NULL
       AND public.fn_unidade_familia(v_dose_un) = public.fn_unidade_familia(v_est) THEN
        RETURN round(v_n * public.fn_unidade_fator_base(v_dose_un) / public.fn_unidade_fator_base(v_est), 6);
    END IF;

    RAISE EXCEPTION 'A dose "%" não converte para a unidade do estoque do produto%: "%". Cadastre o produto na unidade em que a dose é aplicada (ex.: ml ou L) ou informe a dose nessa unidade.',
        p_dose,
        CASE WHEN p_produto IS NULL OR p_produto = '' THEN '' ELSE ' "' || p_produto || '"' END,
        p_unidade_estoque;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_dose_para_estoque_produto(p_dose text, p_unidade_estoque text, p_peso numeric, p_produto text, p_produto_id uuid)
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
AS $function$
DECLARE
    v_txt text := public.fn_dose_normaliza(p_dose);
    v_ref_kg numeric;
    v_m text[];
    v_n numeric;
    v_un text;
    v_pr RECORD;
    v_num_conc text;
    v_vol numeric;
    v_est text := lower(COALESCE(public.fn_unidade_canonica(p_unidade_estoque), ''));
    v_cont_un text;
    v_achou boolean := false;
BEGIN
    -- SAN-19: dose em UI/mg/µg (com concentração) ou em ml/dose (com conteúdo da embalagem) converte para o estoque.
    -- Sem os dados do produto, cai na conversão antiga (mesmo erro de antes).
    IF p_produto_id IS NOT NULL THEN
        SELECT conteudo_embalagem, unidade_conteudo, concentracao, unidade_concentracao INTO v_pr FROM produtos WHERE id = p_produto_id;
        v_achou := FOUND;
        v_m := regexp_match(v_txt, '^\s*([0-9]+(?:\.[0-9]+)?)\s*([a-zµ]+)\s*$');
        IF v_m IS NULL THEN
            -- por peso (ex.: 0,2 mg/kg): vira a quantidade deste animal e segue as mesmas conversões
            v_m := regexp_match(v_txt, '^\s*([0-9]+(?:\.[0-9]+)?)\s*([a-zµ]+)\s*/\s*([0-9]+(?:\.[0-9]+)?)\s*(kg|g)\M');
            v_ref_kg := v_m[3]::numeric * CASE WHEN v_m[4] = 'g' THEN 0.001 ELSE 1 END;
            IF v_m IS NOT NULL AND (COALESCE(v_ref_kg, 0) <= 0 OR COALESCE(p_peso, 0) <= 0) THEN
                RETURN public.fn_dose_para_estoque(p_dose, p_unidade_estoque, p_peso, p_produto);  -- lá está a mensagem certa
            END IF;
        END IF;
        IF v_m IS NOT NULL AND v_achou THEN
            v_n := v_m[1]::numeric * CASE WHEN v_ref_kg IS NULL THEN 1 ELSE p_peso / v_ref_kg END;
            v_un := lower(public.fn_unidade_canonica(v_m[2]));
            -- (a) dose na unidade da concentração (ex.: 300 UI com 200 UI/ml) -> volume em ml
            IF v_pr.concentracao IS NOT NULL AND v_pr.concentracao > 0 AND v_pr.unidade_concentracao IS NOT NULL THEN
                v_num_conc := lower(public.fn_unidade_canonica(split_part(v_pr.unidade_concentracao, '/', 1)));
                IF v_un = v_num_conc OR (v_un IN ('mcg', 'µg', 'ug') AND v_num_conc = 'mg') THEN
                    v_vol := (CASE WHEN v_un IN ('mcg', 'µg', 'ug') AND v_num_conc = 'mg' THEN v_n * 0.001 ELSE v_n END) / v_pr.concentracao;
                    -- volta por esta função: o estoque pode estar em frasco com o conteúdo em ml
                    RETURN CASE WHEN v_num_conc = 'ml' THEN public.fn_dose_para_estoque(round(v_vol, 6)::text || ' ml', p_unidade_estoque, p_peso, p_produto)
                                ELSE public.fn_dose_para_estoque_produto(round(v_vol, 6)::text || ' ml', p_unidade_estoque, p_peso, p_produto, p_produto_id) END;
                END IF;
            END IF;
            -- (b) estoque em frasco/unidade com conteúdo da embalagem: ml ou doses viram fração de embalagem
            IF v_pr.conteudo_embalagem IS NOT NULL AND v_pr.conteudo_embalagem > 0 AND v_est IN ('un', 'frasco', 'fr', 'unidade', 'dose') THEN
                v_cont_un := lower(public.fn_unidade_canonica(COALESCE(v_pr.unidade_conteudo, '')));
                IF v_un = v_cont_un AND v_un NOT IN ('un', 'frasco', 'fr') THEN
                    RETURN round(v_n / v_pr.conteudo_embalagem, 6);
                END IF;
            END IF;
        END IF;
    END IF;
    RETURN public.fn_dose_para_estoque(p_dose, p_unidade_estoque, p_peso, p_produto);
END;
$function$;

CREATE OR REPLACE FUNCTION public.register_health_event(p_payload json, p_tenant_id uuid, p_fazenda_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    item JSON;
    v_sanidade_id UUID;
    v_produto_id UUID;
    v_produto_nome TEXT;
    v_unidade TEXT;
    v_custo_medio NUMERIC;
    v_is_storable BOOLEAN;
    v_deposito_id UUID;
    v_animal RECORD;
    v_fase TEXT;
    v_dose NUMERIC;
    v_total_qty NUMERIC;
    v_status TEXT;
    v_data DATE;
    v_animal_id UUID;
    v_lote_id UUID;
    v_sel UUID[];
    v_servico NUMERIC := 0;
    v_n_alvos INT;
    v_carencia_abate INT;
    v_carencia_leite INT;
    v_prod_abate INT;
    v_prod_leite INT;
    v_deposito_req UUID;
    v_validade DATE;
    v_hoje DATE := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_cm_data NUMERIC;
    v_tem_hist BOOLEAN;
    v_retro BOOLEAN;
    v_tipo TEXT;
    v_origem TEXT;
    v_proto_id UUID;
    v_cal_id UUID;
    v_caso_id UUID;
    v_caso_novo UUID;
    v_lote_prod TEXT;
    v_lote_ok BOOLEAN;
    v_tem_lotes BOOLEAN;
    v_sem_baixa BOOLEAN;
    v_caso JSON;
    v_client UUID;
    v_ids UUID[] := ARRAY[]::UUID[];
    v_pos INT := 0;
    v_origem_id UUID;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda_id);

    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL
          AND current_setting('tauze.origem_reproducao', true) IS DISTINCT FROM '1'
          AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar manejos sanitários.';
    END IF;
    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF p_fazenda_id IS NULL THEN
        RAISE EXCEPTION 'Selecione uma fazenda para lançar o manejo sanitário (o modo "todas as fazendas" só consulta).' USING ERRCODE = 'P0001';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM fazendas WHERE id = p_fazenda_id AND tenant_id = v_auth_tenant
    ) THEN
        RAISE EXCEPTION 'Fazenda não encontrada neste tenant.';
    END IF;

    FOR item IN SELECT * FROM json_array_elements(p_payload)
    LOOP
        v_pos := v_pos + 1;
        v_status    := COALESCE(NULLIF(item->>'status', ''), 'REALIZADO');
        v_data      := (item->>'data_manejo')::DATE;
        v_animal_id := NULLIF(item->>'animal_id', '')::UUID;
        v_lote_id   := NULLIF(item->>'lote_id', '')::UUID;
        -- SAN-13: manejo de uma SELEÇÃO de animais = 1 linha em sanidade, N em sanidade_animais, 1 movimento de estoque.
        -- O item da seleção tem um client_uuid só (bloco do PCT-30 abaixo), então o reenvio não duplica linha nem estoque.
        v_sel := NULL;
        -- SAN-25: custo de serviço (honorário, exame) sem insumo de estoque; rateado igualmente entre os animais atendidos.
        v_servico := COALESCE(NULLIF(item->>'custo_servico', '')::NUMERIC, 0);
        IF v_servico < 0 THEN
            RAISE EXCEPTION 'O custo do serviço não pode ser negativo.';
        END IF;
        IF json_typeof(item->'animal_ids') = 'array' AND json_array_length(item->'animal_ids') > 0 THEN
            SELECT array_agg(DISTINCT x::UUID) INTO v_sel FROM json_array_elements_text(item->'animal_ids') x;
        END IF;

        -- PCT-30 (UX-03): reenvio da fila offline. Item com client_uuid já gravado é pulado ANTES de qualquer
        -- efeito (estoque, custo, caso clínico): reenviar o mesmo trabalho nunca baixa o frasco duas vezes.
        -- O id existente entra em v_ids para o "reforco_de" dos itens seguintes continuar apontando certo.
        v_client := NULLIF(item->>'client_uuid', '')::UUID;
        IF v_client IS NOT NULL THEN
            SELECT id INTO v_sanidade_id FROM sanidade WHERE tenant_id = v_auth_tenant AND client_uuid = v_client;
            IF v_sanidade_id IS NOT NULL THEN
                v_ids := v_ids || v_sanidade_id;
                CONTINUE;
            END IF;
        END IF;

        IF v_status NOT IN ('REALIZADO', 'PENDENTE') THEN
            RAISE EXCEPTION 'Status sanitário inválido: %. Use REALIZADO ou PENDENTE.', v_status;
        END IF;
        IF v_data IS NULL THEN
            RAISE EXCEPTION 'Informe a data do manejo sanitário.';
        END IF;
        IF v_status = 'REALIZADO' AND v_data > v_hoje THEN
            RAISE EXCEPTION 'Data futura não permitida para manejo REALIZADO (%). Use o status PENDENTE para agendar.', v_data;
        END IF;
        IF v_sel IS NOT NULL AND (v_animal_id IS NOT NULL OR v_lote_id IS NOT NULL) THEN
            RAISE EXCEPTION 'Informe apenas um alvo: animal, lote OU seleção de animais.';
        END IF;
        IF v_sel IS NOT NULL AND (SELECT count(*) FROM animais WHERE id = ANY(v_sel) AND tenant_id = v_auth_tenant
                                   AND deleted_at IS NULL AND status IN ('ATIVO', 'QUARENTENA')) <> cardinality(v_sel) THEN
            RAISE EXCEPTION 'A seleção tem animal inexistente, de outra conta ou já baixado.';
        END IF;
        IF v_animal_id IS NULL AND v_lote_id IS NULL AND v_sel IS NULL THEN
            RAISE EXCEPTION 'Informe o animal ou o lote alvo do manejo sanitário.';
        END IF;
        IF v_animal_id IS NOT NULL AND v_lote_id IS NOT NULL THEN
            RAISE EXCEPTION 'Informe apenas um alvo: animal OU lote.';
        END IF;
        IF v_animal_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM animais WHERE id = v_animal_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL
        ) THEN
            RAISE EXCEPTION 'Animal não encontrado neste tenant.';
        END IF;
        IF v_lote_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM lotes WHERE id = v_lote_id AND tenant_id = v_auth_tenant
        ) THEN
            RAISE EXCEPTION 'Lote não encontrado neste tenant.';
        END IF;

        v_produto_id := NULLIF(item->>'produto_id', '')::UUID;
        v_produto_nome := item->>'produto';

        -- PCT-21 (SAN-05): "tipo" é a NATUREZA do manejo (vacina, vermífugo...); a origem vai em coluna própria.
        v_tipo := item->>'tipo';
        v_origem := upper(COALESCE(NULLIF(btrim(item->>'origem'), ''), ''));
        IF v_origem = '' THEN
            v_origem := CASE
                WHEN COALESCE(item->>'observacao', item->>'observacoes', '') LIKE '%[PROTOCOLO:%' THEN 'PROTOCOLO_REPRODUTIVO'
                WHEN COALESCE(item->>'observacao', item->>'observacoes', '') LIKE '%[REF:%' THEN 'EVENTO_REPRODUTIVO'
                WHEN upper(COALESCE(v_tipo, '')) = 'PROTOCOLO' THEN 'PROTOCOLO_SANITARIO'
                ELSE 'MANUAL' END;
        END IF;
        IF v_origem NOT IN ('MANUAL', 'PROTOCOLO_SANITARIO', 'PROTOCOLO_REPRODUTIVO', 'EVENTO_REPRODUTIVO', 'CALENDARIO') THEN
            RAISE EXCEPTION 'Origem do manejo inválida: %.', v_origem;
        END IF;
        IF upper(COALESCE(v_tipo, '')) = 'PROTOCOLO' THEN
            v_tipo := CASE WHEN lower(COALESCE(item->>'titulo', '') || ' ' || COALESCE(item->>'produto', '')) LIKE '%vacin%'
                           THEN 'vacina' ELSE 'medicamento' END;
        END IF;
        v_proto_id := NULLIF(item->>'protocolo_sanitario_id', '')::UUID;
        IF v_proto_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM protocolo_sanitario_templates WHERE id = v_proto_id AND (is_sistema OR tenant_id = v_auth_tenant)
        ) THEN
            RAISE EXCEPTION 'Protocolo sanitário não encontrado neste tenant.';
        END IF;
        v_origem_id := NULL;
        IF COALESCE(item->>'reforco_de', '') ~ '^[0-9]+$' THEN
            v_origem_id := v_ids[(item->>'reforco_de')::INT + 1];
        END IF;
        v_cal_id := NULLIF(item->>'calendario_item_id', '')::UUID;
        IF v_cal_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM calendario_sanitario WHERE id = v_cal_id AND tenant_id = v_auth_tenant
        ) THEN
            RAISE EXCEPTION 'Item do calendário sanitário não encontrado neste tenant.';
        END IF;
        v_unidade := NULL;
        v_custo_medio := 0;
        v_is_storable := FALSE;
        v_deposito_id := NULL;
        v_prod_abate := 0;
        v_prod_leite := 0;

        IF v_produto_id IS NULL AND COALESCE(item->>'produto', '') <> '' THEN
            SELECT id INTO v_produto_id FROM produtos
            WHERE nome = (item->>'produto') AND tenant_id = v_auth_tenant AND deleted_at IS NULL
            ORDER BY created_at LIMIT 1;
        END IF;

        -- PCT-21 (SAN-04): etapa de protocolo sem produto do estoque só passa com "sem baixa de estoque" marcado e
        -- a carência de abate informada: do contrário o animal ficaria liberado para o embarque no dia seguinte.
        IF v_origem = 'PROTOCOLO_SANITARIO' AND v_produto_id IS NULL THEN
            v_sem_baixa := lower(COALESCE(item->>'sem_baixa', 'false')) IN ('true', 't', '1');
            IF NOT v_sem_baixa OR COALESCE(item->>'carencia_abate_dias', '') !~ '^[0-9]+$' THEN
                RAISE EXCEPTION 'A etapa "%" do protocolo não tem produto do estoque: escolha o produto ou marque "sem baixa de estoque" e informe a carência de abate em dias.',
                    COALESCE(NULLIF(item->>'produto', ''), item->>'titulo', '—') USING ERRCODE = 'P0001';
            END IF;
        END IF;

        IF v_produto_id IS NOT NULL THEN
            SELECT nome, custo_medio, is_storable,
                   COALESCE(NULLIF(btrim(unidade), ''), NULLIF(btrim(unidade_medida), ''), 'un'),
                   COALESCE(GREATEST(carencia_abate_dias, carencia_dias), carencia_abate_dias, carencia_dias, 0),
                   COALESCE(carencia_leite_dias, 0)
            INTO v_produto_nome, v_custo_medio, v_is_storable, v_unidade, v_prod_abate, v_prod_leite
            FROM produtos WHERE id = v_produto_id AND tenant_id = v_auth_tenant;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Produto não encontrado neste tenant.';
            END IF;
            v_custo_medio := COALESCE(v_custo_medio, 0);
        END IF;

        -- Produto do estoque sem dose: a conversão devolvia "1 unidade" e baixava 1 frasco/litro/kg
        -- POR ANIMAL (300 cabeças = 300 frascos). Só vale para manejo realizado: o agendado pode
        -- ser completado na confirmação.
        IF v_status = 'REALIZADO' AND v_produto_id IS NOT NULL
           AND COALESCE(item->>'dose', '') !~ '[0-9]' THEN
            RAISE EXCEPTION 'Informe a dose do produto "%": sem ela o sistema baixaria 1 unidade do estoque por animal.',
                COALESCE(v_produto_nome, item->>'produto', '—') USING ERRCODE = 'P0001';
        END IF;

        -- Frasco vencido não pode ser aplicado: rastreabilidade do produto (lote e validade).
        v_validade := NULLIF(item->>'validade_produto', '')::DATE;
        IF v_status = 'REALIZADO' AND v_validade IS NOT NULL AND v_validade < v_data THEN
            RAISE EXCEPTION 'Frasco vencido: a validade informada (%) é anterior à data do manejo (%).',
                to_char(v_validade, 'DD/MM/YYYY'), to_char(v_data, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
        END IF;

        /*lote6*/ -- carência da via usada, quando for maior que a geral do produto
        IF v_produto_id IS NOT NULL THEN
            SELECT GREATEST(v_prod_abate, COALESCE((carencias_via -> upper(COALESCE(item->>'via_aplicacao', '')) ->> 'abate')::int, 0))
              INTO v_prod_abate FROM produtos WHERE id = v_produto_id AND tenant_id = v_auth_tenant;
        END IF;
        v_carencia_abate := GREATEST(COALESCE(NULLIF(item->>'carencia_abate_dias', '')::INT, 0), v_prod_abate, 0);
        v_carencia_leite := GREATEST(COALESCE(NULLIF(item->>'carencia_leite_dias', '')::INT, 0), v_prod_leite, 0);

        v_deposito_req := NULLIF(item->>'deposito_id', '')::UUID;
        IF v_deposito_req IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM depositos
             WHERE id = v_deposito_req AND tenant_id = v_auth_tenant AND deleted_at IS NULL
               AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL)
        ) THEN
            RAISE EXCEPTION 'Depósito inválido para esta fazenda.';
        END IF;

        -- PCT-21 (SAN-08): caso clínico. "caso_id" continua um caso aberto do animal; "caso_novo" abre um (uma vez por
        -- chamada, mesmo com vários fármacos) na mesma transação do manejo.
        v_caso_id := NULLIF(item->>'caso_id', '')::UUID;
        v_caso := item->'caso_novo';
        IF v_caso_id IS NOT NULL OR (v_caso IS NOT NULL AND v_caso::text NOT IN ('null', '{}')) THEN
            IF v_animal_id IS NULL THEN
                RAISE EXCEPTION 'Caso clínico é por animal: escolha um animal (não um lote) para tratar um caso.';
            END IF;
        END IF;
        IF v_caso_id IS NOT NULL THEN
            IF NOT EXISTS (SELECT 1 FROM sanidade_casos WHERE id = v_caso_id AND tenant_id = v_auth_tenant
                              AND animal_id = v_animal_id AND status IN ('ABERTO', 'CRONICO')) THEN
                RAISE EXCEPTION 'O caso clínico informado não está aberto para este animal.';
            END IF;
        ELSIF v_caso IS NOT NULL AND v_caso::text NOT IN ('null', '{}') THEN
            IF v_caso_novo IS NULL THEN
                INSERT INTO sanidade_casos (tenant_id, fazenda_id, animal_id, lote_id_na_abertura, doenca_id,
                                            descricao, data_inicio, gravidade, status, created_by)
                VALUES (v_auth_tenant, p_fazenda_id, v_animal_id,
                        (SELECT lote_id FROM animais WHERE id = v_animal_id),
                        NULLIF(v_caso->>'doenca_id', '')::UUID,
                        NULLIF(btrim(COALESCE(v_caso->>'descricao', '')), ''),
                        v_data, COALESCE(NULLIF(v_caso->>'gravidade', '')::SMALLINT, 1), 'ABERTO', auth.uid())
                RETURNING id INTO v_caso_novo;
            END IF;
            v_caso_id := v_caso_novo;
        END IF;

        -- SAN-12: produto que exige responsável técnico / receituário (cadastro do produto) só é aplicado com eles informados.
        IF v_status = 'REALIZADO' AND v_produto_id IS NOT NULL THEN
            IF EXISTS (SELECT 1 FROM produtos pr WHERE pr.id = v_produto_id AND pr.exige_veterinario)
               AND COALESCE(btrim(COALESCE(NULLIF(item->>'veterinario', ''), NULLIF(item->>'tecnico_resp', ''), '')), '') = '' THEN
                RAISE EXCEPTION 'O produto "%" exige o veterinário responsável. Informe-o no manejo.', COALESCE(v_produto_nome, '—') USING ERRCODE = 'P0001';
            END IF;
            IF EXISTS (SELECT 1 FROM produtos pr WHERE pr.id = v_produto_id AND pr.exige_receituario)
               AND COALESCE(btrim(COALESCE(item->>'receituario', '')), '') = '' THEN
                RAISE EXCEPTION 'O produto "%" exige o número do receituário veterinário. Informe-o no manejo.', COALESCE(v_produto_nome, '—') USING ERRCODE = 'P0001';
            END IF;
        END IF;
        INSERT INTO sanidade (
            tenant_id, fazenda_id, lote_id, animal_id, data_manejo,
            titulo, produto, produto_id, dose,
            tipo, status, veterinario, observacao,
            via_aplicacao, local_aplicacao, aplicador, receituario,
            data_revisao, temperatura_aplicacao, custo,
            carencia_dias, carencia_abate_dias, carencia_leite_dias,
            deposito_id, lote_produto, validade_produto, created_at, updated_at,
            origem, protocolo_sanitario_id, calendario_item_id, caso_id, manejo_origem_id, client_uuid,
            alvo_tipo, alvo_qtd, alvo_animais, custo_servico, prestador_id
        ) VALUES (
            v_auth_tenant, p_fazenda_id, v_lote_id, v_animal_id, v_data,
            item->>'titulo', item->>'produto', v_produto_id, item->>'dose',
            v_tipo, v_status,
            COALESCE(NULLIF(item->>'veterinario', ''), NULLIF(item->>'tecnico_resp', '')),
            COALESCE(item->>'observacao', item->>'observacoes'),
            NULLIF(item->>'via_aplicacao', ''), NULLIF(item->>'local_aplicacao', ''),
            NULLIF(item->>'aplicador', ''), NULLIF(item->>'receituario', ''),
            NULLIF(item->>'data_revisao', '')::DATE, NULLIF(item->>'temperatura_aplicacao', ''),
            COALESCE(NULLIF(item->>'custo', '')::NUMERIC, 0),
            v_carencia_abate, v_carencia_abate, v_carencia_leite,
            v_deposito_req, NULLIF(btrim(item->>'lote_produto'), ''), v_validade, NOW(), NOW(),
            v_origem, v_proto_id, v_cal_id, v_caso_id, v_origem_id, v_client,
            CASE WHEN v_sel IS NOT NULL THEN 'SELECAO' END, cardinality(v_sel),
            -- SAN-01: agendado ainda não tem sanidade_animais (é ela que gera custo e carência): os escolhidos ficam aqui.
            CASE WHEN v_status = 'PENDENTE' THEN v_sel END,
            v_servico, NULLIF(item->>'prestador_id', '')::UUID
        ) ON CONFLICT (tenant_id, client_uuid) WHERE client_uuid IS NOT NULL DO NOTHING
        RETURNING id INTO v_sanidade_id;
        -- corrida entre dois reenvios: quem perdeu o índice único não repete os efeitos
        IF v_sanidade_id IS NULL THEN
            SELECT id INTO v_sanidade_id FROM sanidade WHERE tenant_id = v_auth_tenant AND client_uuid = v_client;
            v_ids := v_ids || v_sanidade_id;
            CONTINUE;
        END IF;
        v_ids := v_ids || v_sanidade_id;

        IF v_status <> 'REALIZADO' THEN
            -- Agendado: já valida a conversão de unidade p/ o erro aparecer no agendamento,
            -- não só quando o manejo for confirmado.
            -- (peso fictício de 1 kg: aqui só interessa se a UNIDADE converte.)
            IF v_produto_id IS NOT NULL THEN
                PERFORM public.fn_dose_para_estoque_produto(item->>'dose', v_unidade, 1, v_produto_nome, v_produto_id);
            END IF;
            CONTINUE;
        END IF;

        IF v_produto_id IS NOT NULL THEN
            v_deposito_req := NULLIF(item->>'deposito_id', '')::UUID;
            IF v_deposito_req IS NOT NULL THEN
                SELECT id INTO v_deposito_id
                FROM depositos
                WHERE id = v_deposito_req
                  AND tenant_id = v_auth_tenant
                  AND deleted_at IS NULL
                  AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL);
                IF v_deposito_id IS NULL THEN
                    RAISE EXCEPTION 'Depósito inválido para esta fazenda.';
                END IF;
            ELSE
            SELECT id INTO v_deposito_id
            FROM depositos
            WHERE tenant_id = v_auth_tenant
              AND deleted_at IS NULL
              AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL)
            ORDER BY (fazenda_id IS NOT DISTINCT FROM p_fazenda_id) DESC, created_at, id
            LIMIT 1;
            END IF;
        END IF;

        -- PCT-32 (SAN-24): produto estocável sem depósito gravaria o manejo e o custo sem nenhuma saída de estoque.
        IF v_is_storable AND v_produto_id IS NOT NULL AND v_deposito_id IS NULL THEN
            RAISE EXCEPTION 'Nenhum depósito encontrado para dar baixa de "%". Cadastre um depósito nesta fazenda ou escolha o depósito no lançamento.',
                COALESCE(v_produto_nome, '—') USING ERRCODE = 'P0001';
        END IF;

        -- Custo pelo custo médio do produto NA DATA do manejo (lançamento retroativo). Sem histórico de
        -- entradas até a data, vale o custo atual (nunca recalcula com zero).
        v_retro := FALSE;
        IF v_produto_id IS NOT NULL AND v_data < v_hoje THEN
            SELECT i.custo_medio, i.tem_historico INTO v_cm_data, v_tem_hist
              FROM public.fn_custo_medio_em_info(v_auth_tenant, v_produto_id, v_deposito_id, v_data) i;
            IF COALESCE(v_tem_hist, FALSE) AND COALESCE(v_cm_data, 0) > 0 THEN
                v_custo_medio := v_cm_data;
                v_retro := TRUE;
            END IF;
        END IF;

        -- EST-29: depósito de terceiros (boitel/parceria): o produto é do dono do gado, a saída do razão já sai a custo zero;
        -- o custo do animal acompanha o razão (zero), em vez do custo médio do cadastro. Reaproveita o caminho do custo
        -- retroativo, que grava por UPDATE (não dispara o gatilho) e pede à saída para manter o custo informado.
        IF v_produto_id IS NOT NULL AND v_deposito_id IS NOT NULL AND public.fn_deposito_de_terceiros(v_deposito_id) THEN
            v_custo_medio := 0;
            v_retro := TRUE;
        END IF;

        v_total_qty := 0;
        -- Fase do custo pela DATA do manejo, não pelo dia em que foi digitado (PCT-14): CONFINAMENTO se o lote tinha
        -- confinamento aberto naquele dia. Manejo de um animal só usa o lote em que ele está.
        v_fase := public.fn_fase_custo_em(v_auth_tenant,
                      COALESCE(v_lote_id, (SELECT a.lote_id FROM animais a WHERE a.id = COALESCE(v_animal_id, v_sel[1]) AND a.tenant_id = v_auth_tenant)),
                      v_data);
        IF v_sel IS NOT NULL THEN
        FOR v_animal IN (SELECT a.id, a.peso_atual FROM animais a WHERE a.id = ANY(v_sel) AND a.tenant_id = v_auth_tenant)
            LOOP
                v_dose := CASE WHEN v_produto_id IS NOT NULL
                               THEN public.fn_dose_para_estoque_produto(item->>'dose', v_unidade, v_animal.peso_atual, v_produto_nome, v_produto_id)
                               ELSE public.parse_dose_numeric(item->>'dose') END;
                v_total_qty := v_total_qty + v_dose;
                INSERT INTO sanidade_animais (
                    tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
                    quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao, fase
                ) VALUES (
                    v_auth_tenant, p_fazenda_id, v_sanidade_id, v_animal.id, v_produto_id,
                    v_dose, v_custo_medio, v_dose * v_custo_medio, v_data, v_fase
                );
            END LOOP;
        ELSIF v_lote_id IS NOT NULL THEN

            IF NOT EXISTS (SELECT 1 FROM public.fn_animais_do_lote_em(v_auth_tenant, v_lote_id, v_data)) THEN
            RAISE EXCEPTION 'O lote não tem animais ativos para receber o manejo sanitário.';
        END IF;
        FOR v_animal IN (SELECT c.id, c.peso_atual FROM public.fn_animais_do_lote_em(v_auth_tenant, v_lote_id, v_data) c)
            LOOP
                v_dose := CASE WHEN v_produto_id IS NOT NULL
                               THEN public.fn_dose_para_estoque_produto(item->>'dose', v_unidade, v_animal.peso_atual, v_produto_nome, v_produto_id)
                               ELSE public.parse_dose_numeric(item->>'dose') END;
                v_total_qty := v_total_qty + v_dose;
                INSERT INTO sanidade_animais (
                    tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
                    quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao, fase
                ) VALUES (
                    v_auth_tenant, p_fazenda_id, v_sanidade_id, v_animal.id, v_produto_id,
                    v_dose, v_custo_medio, v_dose * v_custo_medio, v_data, v_fase
                );
            END LOOP;
        ELSE
            SELECT peso_atual INTO v_dose FROM animais WHERE id = v_animal_id AND tenant_id = v_auth_tenant;
            v_dose := CASE WHEN v_produto_id IS NOT NULL
                           THEN public.fn_dose_para_estoque_produto(item->>'dose', v_unidade, v_dose, v_produto_nome, v_produto_id)
                           ELSE public.parse_dose_numeric(item->>'dose') END;
            v_total_qty := v_dose;
            INSERT INTO sanidade_animais (
                tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
                quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao, fase
            ) VALUES (
                v_auth_tenant, p_fazenda_id, v_sanidade_id, v_animal_id, v_produto_id,
                v_dose, v_custo_medio, v_dose * v_custo_medio, v_data, v_fase
            );
        END IF;

        -- O gatilho do INSERT em sanidade_animais grava o custo ATUAL do saldo: corrige para o custo da data
        -- (UPDATE só das colunas valor_* não dispara aquele gatilho) e pede à saída para manter o custo informado.
        IF v_retro THEN
            UPDATE sanidade_animais
               SET valor_unitario_aplicado = v_custo_medio,
                   valor_total_aplicado = COALESCE(quantidade_dose, 0) * v_custo_medio
             WHERE sanidade_id = v_sanidade_id AND tenant_id = v_auth_tenant;
            PERFORM set_config('tauze.manter_custo', '1', true);
        END IF;

        -- PCT-21 (SAN-07 / VIVO-05): o lote do frasco é o lote do ESTOQUE de onde a saída baixa, e a validade vem do
        -- razão. Produto sem lote controlado mantém o texto digitado (só rastreio no manejo).
        v_lote_prod := NULLIF(btrim(item->>'lote_produto'), '');
        v_lote_ok := FALSE;
        IF v_is_storable AND v_produto_id IS NOT NULL AND v_deposito_id IS NOT NULL THEN
            SELECT COALESCE(bool_or(s.lote IS NOT NULL), FALSE) INTO v_tem_lotes
              FROM public.fn_simula_lotes(v_auth_tenant, v_produto_id, v_deposito_id) s WHERE s.papel = 'SALDO';
            IF v_lote_prod IS NOT NULL AND v_tem_lotes THEN
                SELECT s.validade INTO v_validade
                  FROM public.fn_simula_lotes(v_auth_tenant, v_produto_id, v_deposito_id) s
                 WHERE s.papel = 'SALDO' AND s.lote = v_lote_prod LIMIT 1;
                IF NOT FOUND THEN
                    RAISE EXCEPTION 'O lote "%" não existe no estoque de "%" neste depósito. Escolha um lote da lista.',
                        v_lote_prod, COALESCE(v_produto_nome, '—') USING ERRCODE = 'P0001';
                END IF;
                v_lote_ok := TRUE;
                IF v_validade IS NOT NULL AND v_validade < v_data THEN
                    RAISE EXCEPTION 'Frasco vencido: o lote % venceu em % (manejo em %).',
                        v_lote_prod, to_char(v_validade, 'DD/MM/YYYY'), to_char(v_data, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
                END IF;
                UPDATE sanidade SET validade_produto = v_validade WHERE id = v_sanidade_id AND tenant_id = v_auth_tenant;
            END IF;
        END IF;

        -- EST-29: reserva de estoque e receituário veterinário (vale para manejo agendado e realizado).
        IF v_produto_id IS NOT NULL THEN
            UPDATE sanidade SET reserva_id = NULLIF(item->>'reserva_id', '')::uuid WHERE id = v_sanidade_id AND tenant_id = v_auth_tenant;
            PERFORM public.fn_sanidade_saida_controles(v_auth_tenant, v_sanidade_id, v_produto_id, v_deposito_id,
                CASE WHEN v_lote_ok THEN v_lote_prod END, v_total_qty, v_data);
        END IF;

        IF v_is_storable AND v_produto_id IS NOT NULL AND v_deposito_id IS NOT NULL AND v_total_qty > 0 THEN
            INSERT INTO movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, tipo,
                quantidade, custo_unitario, data_movimentacao,
                origem_destino, responsavel, lote, data_validade, centro_custo, lote_pecuario_id, animal_id
            ) VALUES (
                v_auth_tenant, p_fazenda_id, v_produto_id, v_deposito_id, 'SAIDA',
                v_total_qty, v_custo_medio, v_data,
                'Manejo Sanitário [REF:' || v_sanidade_id || ']: ' || COALESCE(item->>'titulo', item->>'produto', 'Aplicação'),
                COALESCE(NULLIF(item->>'veterinario', ''), NULLIF(item->>'tecnico_resp', ''), 'Sistema Automático'),
                CASE WHEN v_lote_ok THEN v_lote_prod END, CASE WHEN v_lote_ok THEN v_validade END,
                'bovinocultura', COALESCE(v_lote_id, (SELECT a.lote_id FROM animais a WHERE a.id = v_animal_id)), v_animal_id
            );
        END IF;

        PERFORM set_config('tauze.manter_custo', '', true);

        IF v_servico > 0 THEN
            SELECT count(*) INTO v_n_alvos FROM sanidade_animais WHERE sanidade_id = v_sanidade_id;
            IF v_n_alvos > 0 THEN
                UPDATE sanidade_animais
                   SET valor_servico = round(v_servico / v_n_alvos, 4),
                       valor_total_aplicado = COALESCE(valor_total_aplicado, 0) + round(v_servico / v_n_alvos, 4)
                 WHERE sanidade_id = v_sanidade_id;
            END IF;
        END IF;
        -- Custo TOTAL do manejo (soma dos animais atendidos); antes era o de um animal só.
        IF v_produto_id IS NOT NULL OR v_servico > 0 THEN
            UPDATE sanidade
               SET custo = COALESCE((SELECT SUM(valor_total_aplicado) FROM sanidade_animais
                                      WHERE sanidade_id = v_sanidade_id), custo)
             WHERE id = v_sanidade_id AND tenant_id = v_auth_tenant;
        END IF;
    END LOOP;
END;
$function$;

CREATE OR REPLACE FUNCTION public.rpc_confirm_health_event(p_id uuid, p_tenant_id uuid, p_fazenda_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_animal_id UUID;
    v_lote_id UUID;
    v_data_manejo DATE;
    v_produto_id UUID;
    v_dose_txt TEXT;
    v_produto_nome TEXT;
    v_unidade TEXT;
    v_dose NUMERIC;
    v_total_qty NUMERIC := 0;
    v_custo_medio NUMERIC := 0;
    v_is_storable BOOLEAN := FALSE;
    v_animal RECORD;
    p_deposito_id UUID;
    v_deposito_sel UUID;
    v_validade DATE;
    v_fase TEXT := 'RECRIA';
    v_hoje DATE := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_car_abate INT;
    v_car_leite INT;
    v_prod_abate INT := 0;
    v_prod_leite INT := 0;
    v_cm_data NUMERIC;
    v_tem_hist BOOLEAN;
    v_retro BOOLEAN := FALSE;
    v_lote_prod TEXT;
    v_lote_ok BOOLEAN := FALSE;
    v_tem_lotes BOOLEAN := FALSE;
    v_origem TEXT;
    v_obs TEXT;
    v_sel UUID[];
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda_id);

    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para confirmar manejos sanitários.';
    END IF;
    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF p_fazenda_id IS NULL THEN
        RAISE EXCEPTION 'Informe a fazenda do manejo para confirmá-lo (use a fazenda do próprio registro).' USING ERRCODE = 'P0001';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM fazendas WHERE id = p_fazenda_id AND tenant_id = v_auth_tenant
    ) THEN
        RAISE EXCEPTION 'Fazenda não encontrada neste tenant.';
    END IF;

    SELECT animal_id, lote_id, data_manejo, produto_id, dose, deposito_id, validade_produto,
           GREATEST(coalesce(carencia_abate_dias, 0), coalesce(carencia_dias, 0)),
           coalesce(carencia_leite_dias, 0), NULLIF(btrim(lote_produto), ''), origem, observacao, alvo_animais
    INTO v_animal_id, v_lote_id, v_data_manejo, v_produto_id, v_dose_txt, v_deposito_sel, v_validade,
         v_car_abate, v_car_leite, v_lote_prod, v_origem, v_obs, v_sel
    FROM sanidade
    WHERE id = p_id AND tenant_id = v_auth_tenant AND status = 'PENDENTE' AND deleted_at IS NULL;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Registro sanitário não encontrado ou não está mais PENDENTE.';
    END IF;
    -- PCT-32 (SAN-15): o fármaco do protocolo reprodutivo pertence ao protocolo; confirmar por aqui daria baixa em
    -- dobro quando a etapa fosse executada. A etapa grava o manejo realizado (executar_etapa_protocolo).
    IF v_origem = 'PROTOCOLO_REPRODUTIVO' OR COALESCE(v_obs, '') LIKE '%[PROTOCOLO:%' THEN
        RAISE EXCEPTION 'Este manejo pertence a um protocolo reprodutivo; registre a etapa pelo protocolo (Reprodução > Protocolos).'
            USING ERRCODE = 'P0001';
    END IF;
    IF v_data_manejo > v_hoje THEN
        RAISE EXCEPTION 'Não é possível confirmar como REALIZADO um manejo com data futura (%).', v_data_manejo;
    END IF;

    -- SAN-01: manejo agendado para uma SELEÇÃO aplica exatamente nos animais escolhidos (os que ainda estão no rebanho).
    -- Escolher depois um animal ou um lote na edição vale mais que a seleção guardada.
    IF v_lote_id IS NULL AND v_animal_id IS NULL THEN
        SELECT array_agg(a.id) INTO v_sel FROM animais a
         WHERE a.id = ANY (v_sel) AND a.tenant_id = v_auth_tenant AND a.deleted_at IS NULL
           AND a.status IN ('ATIVO', 'QUARENTENA');
        IF v_sel IS NULL THEN
            RAISE EXCEPTION 'Este manejo não tem nenhum animal do rebanho para receber a aplicação. Edite e escolha o animal ou o lote.'
                USING ERRCODE = 'P0001';
        END IF;
    ELSE
        v_sel := NULL;
    END IF;

    IF v_produto_id IS NOT NULL THEN
        SELECT nome, custo_medio, is_storable,
               COALESCE(NULLIF(btrim(unidade), ''), NULLIF(btrim(unidade_medida), ''), 'un'),
               GREATEST(coalesce(carencia_abate_dias, 0), coalesce(carencia_dias, 0)),
               coalesce(carencia_leite_dias, 0)
        INTO v_produto_nome, v_custo_medio, v_is_storable, v_unidade, v_prod_abate, v_prod_leite
        FROM produtos WHERE id = v_produto_id AND tenant_id = v_auth_tenant;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Produto não encontrado neste tenant.';
        END IF;
        v_custo_medio := COALESCE(v_custo_medio, 0);

        -- Mesmas travas do lançamento novo (register_health_event): sem dose a conversão devolve
        -- 1 unidade e baixaria 1 frasco por animal; frasco vencido não pode ser aplicado.
        IF coalesce(v_dose_txt, '') !~ '[0-9]' THEN
            RAISE EXCEPTION 'Informe a dose do produto antes de confirmar: sem ela o sistema baixaria 1 unidade do estoque por animal.'
                USING ERRCODE = 'P0001';
        END IF;
        IF v_validade IS NOT NULL AND v_validade < v_data_manejo THEN
            RAISE EXCEPTION 'Frasco vencido: a validade informada (%) é anterior à data do manejo (%).',
                to_char(v_validade, 'DD/MM/YYYY'), to_char(v_data_manejo, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
        END IF;
        -- Carência: vale a maior entre a da linha e a do cadastro atual do produto.
        v_car_abate := GREATEST(v_car_abate, v_prod_abate);
        v_car_leite := GREATEST(v_car_leite, v_prod_leite);

        IF v_deposito_sel IS NOT NULL THEN
            SELECT id INTO p_deposito_id
            FROM depositos
            WHERE id = v_deposito_sel AND tenant_id = v_auth_tenant AND deleted_at IS NULL;
        END IF;
        IF p_deposito_id IS NULL THEN
        SELECT id INTO p_deposito_id
        FROM depositos
        WHERE tenant_id = v_auth_tenant
          AND deleted_at IS NULL
          AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL)
        ORDER BY (fazenda_id IS NOT DISTINCT FROM p_fazenda_id) DESC, created_at, id
        LIMIT 1;
        END IF;
        -- PCT-32 (SAN-24): produto estocável sem depósito confirmaria o manejo sem saída de estoque.
        IF v_is_storable AND p_deposito_id IS NULL THEN
            RAISE EXCEPTION 'Nenhum depósito encontrado para dar baixa de "%". Cadastre um depósito nesta fazenda ou escolha o depósito no manejo.',
                COALESCE(v_produto_nome, '—') USING ERRCODE = 'P0001';
        END IF;
    END IF;

    -- SAN-12: produto que exige responsável técnico / receituário só é confirmado com eles no registro do manejo.
    IF v_produto_id IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM produtos pr WHERE pr.id = v_produto_id AND pr.exige_veterinario)
           AND NOT EXISTS (SELECT 1 FROM sanidade s WHERE s.id = p_id AND NULLIF(btrim(s.veterinario), '') IS NOT NULL) THEN
            RAISE EXCEPTION 'O produto "%" exige o veterinário responsável. Edite o manejo e informe-o antes de confirmar.', COALESCE(v_produto_nome, '—') USING ERRCODE = 'P0001';
        END IF;
        IF EXISTS (SELECT 1 FROM produtos pr WHERE pr.id = v_produto_id AND pr.exige_receituario)
           AND NOT EXISTS (SELECT 1 FROM sanidade s WHERE s.id = p_id AND NULLIF(btrim(s.receituario), '') IS NOT NULL) THEN
            RAISE EXCEPTION 'O produto "%" exige o número do receituário veterinário. Edite o manejo e informe-o antes de confirmar.', COALESCE(v_produto_nome, '—') USING ERRCODE = 'P0001';
        END IF;
    END IF;

    -- Custo pelo custo médio do produto NA DATA do manejo (confirmação de manejo agendado com data passada).
    IF v_produto_id IS NOT NULL AND v_data_manejo < v_hoje THEN
        SELECT i.custo_medio, i.tem_historico INTO v_cm_data, v_tem_hist
          FROM public.fn_custo_medio_em_info(v_auth_tenant, v_produto_id, p_deposito_id, v_data_manejo) i;
        IF COALESCE(v_tem_hist, FALSE) AND COALESCE(v_cm_data, 0) > 0 THEN
            v_custo_medio := v_cm_data;
            v_retro := TRUE;
        END IF;
    END IF;

    -- EST-29: depósito de terceiros (boitel/parceria): o produto é do dono do gado, a saída do razão já sai a custo zero;
    -- o custo do animal acompanha o razão (zero), em vez do custo médio do cadastro. Reaproveita o caminho do custo
    -- retroativo, que grava por UPDATE (não dispara o gatilho) e pede à saída para manter o custo informado.
    IF v_produto_id IS NOT NULL AND p_deposito_id IS NOT NULL AND public.fn_deposito_de_terceiros(p_deposito_id) THEN
        v_custo_medio := 0;
        v_retro := TRUE;
    END IF;

    -- A conversão roda ANTES de gravar REALIZADO: se falhar, nada é alterado.
    -- Fase do custo pela DATA do manejo, não pelo dia da confirmação (PCT-14).
    v_fase := public.fn_fase_custo_em(v_auth_tenant,
                  COALESCE(v_lote_id, (SELECT a.lote_id FROM animais a WHERE a.id = COALESCE(v_animal_id, v_sel[1]) AND a.tenant_id = v_auth_tenant)),
                  v_data_manejo);
    IF v_lote_id IS NOT NULL OR v_sel IS NOT NULL THEN
        -- SAN-05: vale quem estava no lote NA DATA do manejo, como no lançamento direto (não quem está hoje).
        IF v_lote_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.fn_animais_do_lote_em(v_auth_tenant, v_lote_id, v_data_manejo)) THEN
            RAISE EXCEPTION 'O lote não tem animais ativos para receber o manejo sanitário.';
        END IF;
        FOR v_animal IN (
            SELECT c.id, c.peso_atual FROM public.fn_animais_do_lote_em(v_auth_tenant, v_lote_id, v_data_manejo) c WHERE v_lote_id IS NOT NULL
            UNION ALL
            SELECT a.id, a.peso_atual FROM animais a WHERE v_lote_id IS NULL AND a.id = ANY (v_sel) AND a.tenant_id = v_auth_tenant)
        LOOP
            v_dose := CASE WHEN v_produto_id IS NOT NULL
                           THEN public.fn_dose_para_estoque_produto(v_dose_txt, v_unidade, v_animal.peso_atual, v_produto_nome, v_produto_id)
                           ELSE public.parse_dose_numeric(v_dose_txt) END;
            v_total_qty := v_total_qty + v_dose;
            INSERT INTO sanidade_animais (
                tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
                quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao, fase
            ) VALUES (
                v_auth_tenant, p_fazenda_id, p_id, v_animal.id, v_produto_id,
                v_dose, v_custo_medio, v_dose * v_custo_medio, v_data_manejo, v_fase
            );
        END LOOP;
    ELSIF v_animal_id IS NOT NULL THEN
        SELECT peso_atual INTO v_dose FROM animais WHERE id = v_animal_id AND tenant_id = v_auth_tenant;
        v_dose := CASE WHEN v_produto_id IS NOT NULL
                       THEN public.fn_dose_para_estoque_produto(v_dose_txt, v_unidade, v_dose, v_produto_nome, v_produto_id)
                       ELSE public.parse_dose_numeric(v_dose_txt) END;
        v_total_qty := v_dose;
        INSERT INTO sanidade_animais (
            tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
            quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao, fase
        ) VALUES (
            v_auth_tenant, p_fazenda_id, p_id, v_animal_id, v_produto_id,
            v_dose, v_custo_medio, v_dose * v_custo_medio, v_data_manejo, v_fase
        );
    END IF;

    -- O gatilho do INSERT em sanidade_animais grava o custo ATUAL do saldo: corrige para o custo da data
    -- (UPDATE só das colunas valor_* não dispara aquele gatilho).
    IF v_retro THEN
        UPDATE sanidade_animais
           SET valor_unitario_aplicado = v_custo_medio,
               valor_total_aplicado = COALESCE(quantidade_dose, 0) * v_custo_medio
         WHERE sanidade_id = p_id AND tenant_id = v_auth_tenant;
    END IF;

    -- PCT-32 SAN-25: custo de serviço do manejo pendente é rateado igualmente entre os animais atendidos ao confirmar.
    IF COALESCE((SELECT custo_servico FROM sanidade WHERE id = p_id AND tenant_id = v_auth_tenant), 0) > 0 THEN
        UPDATE sanidade_animais sa
           SET valor_servico = round(s.custo_servico / n.qtd, 4),
               valor_total_aplicado = COALESCE(sa.valor_total_aplicado, 0) - COALESCE(sa.valor_servico, 0) + round(s.custo_servico / n.qtd, 4)
          FROM sanidade s, (SELECT count(*) AS qtd FROM sanidade_animais WHERE sanidade_id = p_id AND tenant_id = v_auth_tenant) n
         WHERE sa.sanidade_id = p_id AND sa.tenant_id = v_auth_tenant AND s.id = p_id AND n.qtd > 0;
    END IF;

    UPDATE sanidade
       SET status = 'REALIZADO',
           carencia_abate_dias = CASE WHEN v_produto_id IS NOT NULL THEN v_car_abate ELSE carencia_abate_dias END,
           carencia_dias = CASE WHEN v_produto_id IS NOT NULL THEN v_car_abate ELSE carencia_dias END,
           carencia_leite_dias = CASE WHEN v_produto_id IS NOT NULL THEN v_car_leite ELSE carencia_leite_dias END,
           custo = CASE WHEN v_produto_id IS NOT NULL OR COALESCE(custo_servico, 0) > 0
                        THEN COALESCE((SELECT SUM(valor_total_aplicado) FROM sanidade_animais
                                        WHERE sanidade_id = p_id), custo)
                        ELSE custo END,
           -- o alvo final: quem de fato recebeu (animal baixado depois do agendamento sai da conta)
           alvo_tipo = CASE WHEN v_sel IS NOT NULL THEN 'SELECAO' END,
           alvo_qtd = CASE WHEN v_sel IS NOT NULL THEN cardinality(v_sel) END,
           alvo_animais = CASE WHEN v_sel IS NOT NULL THEN alvo_animais END,
           updated_at = NOW()
     WHERE id = p_id AND tenant_id = v_auth_tenant;

    IF v_retro THEN
        PERFORM set_config('tauze.manter_custo', '1', true);
    END IF;
    -- PCT-21 (SAN-07 / VIVO-05): a saída baixa o lote do frasco informado e a validade vem do estoque.
    IF v_is_storable AND v_produto_id IS NOT NULL AND p_deposito_id IS NOT NULL AND v_lote_prod IS NOT NULL THEN
        SELECT COALESCE(bool_or(s.lote IS NOT NULL), FALSE) INTO v_tem_lotes
          FROM public.fn_simula_lotes(v_auth_tenant, v_produto_id, p_deposito_id) s WHERE s.papel = 'SALDO';
        IF v_tem_lotes THEN
            SELECT s.validade INTO v_validade
              FROM public.fn_simula_lotes(v_auth_tenant, v_produto_id, p_deposito_id) s
             WHERE s.papel = 'SALDO' AND s.lote = v_lote_prod LIMIT 1;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'O lote "%" não existe no estoque de "%" neste depósito. Escolha um lote da lista.',
                    v_lote_prod, COALESCE(v_produto_nome, '—') USING ERRCODE = 'P0001';
            END IF;
            v_lote_ok := TRUE;
            IF v_validade IS NOT NULL AND v_validade < v_data_manejo THEN
                RAISE EXCEPTION 'Frasco vencido: o lote % venceu em % (manejo em %).',
                    v_lote_prod, to_char(v_validade, 'DD/MM/YYYY'), to_char(v_data_manejo, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
            END IF;
            UPDATE sanidade SET validade_produto = v_validade WHERE id = p_id AND tenant_id = v_auth_tenant;
        END IF;
    END IF;
    -- EST-29: reserva de estoque e receituário veterinário.
    IF v_produto_id IS NOT NULL THEN
        PERFORM public.fn_sanidade_saida_controles(v_auth_tenant, p_id, v_produto_id, p_deposito_id,
            CASE WHEN v_lote_ok THEN v_lote_prod END, v_total_qty, v_data_manejo);
    END IF;
    IF v_is_storable AND v_produto_id IS NOT NULL AND p_deposito_id IS NOT NULL AND v_total_qty > 0 THEN
        INSERT INTO movimentacoes_estoque (
            tenant_id, fazenda_id, produto_id, deposito_id, tipo,
            quantidade, custo_unitario, data_movimentacao,
            origem_destino, responsavel, lote, data_validade, centro_custo, lote_pecuario_id, animal_id
        ) VALUES (
            v_auth_tenant, p_fazenda_id, v_produto_id, p_deposito_id, 'SAIDA',
            v_total_qty, v_custo_medio, v_data_manejo,
            'Manejo Sanitário confirmado [REF:' || p_id || ']', 'Sistema Automático',
            CASE WHEN v_lote_ok THEN v_lote_prod END, CASE WHEN v_lote_ok THEN v_validade END,
            'bovinocultura', COALESCE(v_lote_id, (SELECT a.lote_id FROM animais a WHERE a.id = v_animal_id)), v_animal_id
        );
    END IF;
    PERFORM set_config('tauze.manter_custo', '', true);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_sanidade_pendencias_core(p_tenant uuid, p_dias_aviso integer, p_animal_ids uuid[] DEFAULT NULL::uuid[])
 RETURNS TABLE(item_id uuid, item_nome text, obrigatoria boolean, animal_id uuid, brinco text, lote_id uuid, lote_nome text, ultima_aplicacao date, vencimento date, situacao text, idade_meses integer, agendado_para date, bloqueia_embarque boolean, fazenda_id uuid)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := p_tenant;
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    p_dias_aviso := GREATEST(0, LEAST(COALESCE(p_dias_aviso, 30), 365));

    RETURN QUERY
    WITH base AS (
        SELECT c.id AS cid, c.nome, c.obrigatoria AS obrig, c.intervalo_dias, c.idade_min_meses, c.idade_max_meses,
               c.mes_campanha, c.bloqueia_embarque AS bloq,
               a.id AS aid, a.fazenda_id AS fid, a.brinco AS br, a.lote_id AS lid, l.nome AS lnome, a.data_nascimento,
               CASE WHEN a.data_nascimento IS NULL THEN NULL
                    ELSE (extract(year FROM age(v_hoje, a.data_nascimento)) * 12
                          + extract(month FROM age(v_hoje, a.data_nascimento)))::int END AS idade_m,
               (SELECT max(s.data_manejo)::date FROM sanidade s
                 WHERE s.tenant_id = v_tenant AND s.deleted_at IS NULL AND upper(s.status) = 'REALIZADO'
                   AND (s.animal_id = a.id
                        OR EXISTS (SELECT 1 FROM sanidade_animais sa WHERE sa.sanidade_id = s.id AND sa.animal_id = a.id)
                        OR (s.animal_id IS NULL AND s.lote_id IS NOT NULL AND s.lote_id = a.lote_id
                            AND NOT EXISTS (SELECT 1 FROM sanidade_animais sb WHERE sb.sanidade_id = s.id)))
                   AND (s.calendario_item_id = c.id
                        OR (c.produto_id IS NOT NULL AND s.produto_id = c.produto_id)
                        -- BOV-B-19: o vínculo (item do calendário ou produto) manda; o texto do título só vale
                        -- para manejo sem vínculo comparável.
                        OR (s.calendario_item_id IS NULL AND (c.produto_id IS NULL OR s.produto_id IS NULL)
                            AND (public.fn_sanidade_norm(s.titulo) LIKE '%' || public.fn_sanidade_norm(c.titulo_busca) || '%'
                                 OR public.fn_sanidade_norm(s.produto) LIKE '%' || public.fn_sanidade_norm(c.titulo_busca) || '%')))
               ) AS ultima,
               (SELECT min(s.data_manejo)::date FROM sanidade s
                 WHERE s.tenant_id = v_tenant AND s.deleted_at IS NULL AND upper(s.status) = 'PENDENTE'
                   AND s.calendario_item_id = c.id
                   AND (s.animal_id = a.id OR (s.animal_id IS NULL AND s.lote_id IS NOT NULL AND s.lote_id = a.lote_id)
                        OR (s.animal_id IS NULL AND s.lote_id IS NULL AND a.id = ANY (s.alvo_animais)))
               ) AS agendado
          FROM calendario_sanitario c
          JOIN animais a ON a.tenant_id = c.tenant_id AND a.deleted_at IS NULL
                        AND (CASE WHEN p_animal_ids IS NOT NULL THEN a.id = ANY (p_animal_ids)
                                  ELSE upper(COALESCE(a.status, '')) IN ('ATIVO', 'QUARENTENA') END)
          LEFT JOIN lotes l ON l.id = a.lote_id
         WHERE c.tenant_id = v_tenant AND c.ativo
           AND (c.categoria IS NULL OR public.fn_sanidade_norm(a.categoria::text) = public.fn_sanidade_norm(c.categoria))
           AND (c.sexo IS NULL OR upper(left(COALESCE(a.sexo::text, ''), 1)) = c.sexo)
    ), calc AS (
        SELECT b.*,
               (b.idade_min_meses = 0 AND b.idade_max_meses IS NULL) AS sem_faixa,
               CASE
                 WHEN b.ultima IS NULL THEN NULL
                 WHEN b.intervalo_dias IS NOT NULL THEN b.ultima + b.intervalo_dias
                 WHEN b.mes_campanha IS NOT NULL THEN (
                     SELECT (m.d)::date
                       FROM generate_series(date_trunc('month', b.ultima)::date + interval '1 month',
                                            date_trunc('month', b.ultima)::date + interval '25 months',
                                            interval '1 month') AS m(d)
                      WHERE extract(month FROM m.d)::int = ANY (b.mes_campanha)
                        AND (b.idade_max_meses IS NULL
                             OR (b.data_nascimento IS NOT NULL
                                 AND (extract(year FROM age(m.d::date, b.data_nascimento)) * 12
                                      + extract(month FROM age(m.d::date, b.data_nascimento))) <= b.idade_max_meses))
                      ORDER BY m.d LIMIT 1)
               END AS venc
          FROM base b
    ), sit AS (
        SELECT k.*,
               CASE
                 WHEN k.ultima IS NULL THEN
                      CASE WHEN k.idade_max_meses IS NOT NULL AND k.idade_m IS NOT NULL AND k.idade_m > k.idade_max_meses
                                THEN 'FORA_DO_PRAZO'
                           WHEN k.sem_faixa OR (k.idade_m IS NOT NULL AND k.idade_m >= k.idade_min_meses) THEN 'NUNCA'
                           ELSE NULL END
                 WHEN k.venc IS NULL THEN NULL                 -- dose única já feita (ou sem campanha futura na faixa)
                 WHEN k.venc < v_hoje THEN 'VENCIDA'
                 WHEN k.venc <= v_hoje + p_dias_aviso THEN 'A_VENCER'
                 ELSE NULL END AS sit
          FROM calc k
    )
    SELECT s.cid, s.nome, s.obrig, s.aid, s.br, s.lid, s.lnome, s.ultima,
           CASE WHEN s.ultima IS NULL AND s.data_nascimento IS NOT NULL
                THEN (s.data_nascimento + make_interval(months => s.idade_min_meses))::date
                ELSE s.venc END,
           s.sit, s.idade_m, s.agendado, s.bloq, s.fid
      FROM sit s
     WHERE s.sit IS NOT NULL
     ORDER BY (s.sit = 'FORA_DO_PRAZO') DESC, s.obrig DESC, s.sit, 9 NULLS LAST, s.br;
END $function$;

REVOKE ALL ON FUNCTION public.fn_dose_normaliza(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_dose_normaliza(text) TO authenticated, service_role;

-- Etapa 6 das criações: ovinos e caprinos.
-- As duas espécies nascem guardadas: nenhum cliente vê nada até o administrador abrir.
-- O adicional e o preço dele são criados no painel do administrador, nunca aqui.
-- Gado, búfalos e tropa: nada muda. Os limites de peso escritos para boi passam a ser perguntados à espécie.
-- Cenário: supabase/tests/cenario_especies_etapa6.sql
do $guarda$
declare
  r record;
begin
  for r in select * from (values
    ('public.reproducao_registrar_crias(uuid,uuid,jsonb,boolean,text)', '76bb4efd1bd45544d8da5231952d5c8c'),
    ('public.reproducao_criar_cria(uuid,uuid,jsonb,text)', '5171238f3343c12a7f6db6feffd3a507'),
    ('public.registrar_desmama(uuid,uuid,date,jsonb,uuid,boolean)', '90015bd1843aa2ab19e866d16b2bb251'),
    ('public.rpc_registrar_compra_animais(uuid,jsonb,jsonb,jsonb,jsonb)', '3e775ee1ac7c3a41a96cafebe384bac2'),
    ('public.rpc_importar_animais(uuid,uuid,jsonb)', 'de0ae241f7c6b0775471db6fc679f838'),
    ('public.rpc_importar_pesagens(uuid,uuid,jsonb,boolean)', 'eaf499f5c9eea0c9a0eefad6b3c0f1e8'),
    ('public.fn_gmd_pares(uuid,uuid[],integer,integer,date)', '62fecb7eb923485c5d856b925fc6a2ee'),
    ('public.custo_animais_resumo(uuid,uuid[],uuid,uuid)', 'c5b98d7cd894dae4df877a55c05c821f'),
    ('public.custo_animal_itens(uuid,uuid)', '7926c176f7e79ebdda4a13563063b337'),
    ('public.trg_sanidade_bloqueia_lactante()', '8357de16e1fd7e411175fd330b0788e4'),
    ('public.registrar_acerto_romaneio(uuid,uuid,jsonb)', 'cc40fb9dbfe4b9abceb8d3d75cbbceb4'),
    ('public.fn_romaneio_item_nota(uuid,numeric)', '38fa3e03e92a2fc539d0cae968c5601c'),
    ('public.registrar_nota_saida(jsonb,jsonb,jsonb)', '201dde3c357abb70257eb53b94315467'),
    ('public.trg_confinamento_especie_do_lote()', '6e28cb1e9a2dec70d155bc23bd6605f4')
  ) x(funcao, esperado) loop
    if md5(pg_get_functiondef(r.funcao::regprocedure)) <> r.esperado then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.funcao;
    end if;
  end loop;
end
$guarda$;

-- o que estava escrito no código como número de boi
alter table public.especies
  add column pesagem_min_kg numeric not null default 5 check (pesagem_min_kg > 0),
  add column desmama_peso_min_kg numeric not null default 30,
  add column desmama_peso_max_kg numeric not null default 500,
  add column desmama_ajuste_dias integer not null default 205,
  add column peso_nascer_presumido_kg numeric not null default 30,
  add constraint especies_desmama_valida check (desmama_peso_min_kg < desmama_peso_max_kg and desmama_ajuste_dias between desmama_min_dias and desmama_max_dias);
comment on column public.especies.desmama_ajuste_dias is 'Idade em que o peso de desmama é comparado. No gado, 205 dias; animais.peso_ajustado_205 guarda o ajuste na idade da espécie.';

insert into public.especies (id, nome, criacao_limite, vende_por_arroba, kg_por_arroba, rendimento_padrao_pct, rendimento_min_pct, rendimento_max_pct, gestacao_padrao_dias, gestacao_min_dias, gestacao_max_dias, cobertura_ate_parto_max_dias, intervalo_entre_partos_min_dias, parto_min_dias, toque_max_dias, peso_nascer_max_kg, desmama_min_dias, desmama_max_dias, gmd_min_kg, gmd_max_kg, peso_min_kg, peso_max_kg, cria_max_meses, jovem_max_meses, matriz_idade_meses, peso_terminado_kg, peso_terminado_femea_kg, peso_sem_pesagem_kg, idade_min_cobertura_meses, dias_min_pos_parto, pesagem_min_kg, desmama_peso_min_kg, desmama_peso_max_kg, desmama_ajuste_dias, peso_nascer_presumido_kg) values ('ovino', 'Ovinos', 'ovinos_caprinos', false, 15, 46, 35, 60, 150, 140, 160, 165, 160, 135, 155, 10, 45, 180, 0.02, 0.6, 1, 200, 6, 18, 18, 38, 34, 45, 9, 30, 0.5, 5, 70, 90, 3.5);
insert into public.especies (id, nome, criacao_limite, vende_por_arroba, kg_por_arroba, rendimento_padrao_pct, rendimento_min_pct, rendimento_max_pct, gestacao_padrao_dias, gestacao_min_dias, gestacao_max_dias, cobertura_ate_parto_max_dias, intervalo_entre_partos_min_dias, parto_min_dias, toque_max_dias, peso_nascer_max_kg, desmama_min_dias, desmama_max_dias, gmd_min_kg, gmd_max_kg, peso_min_kg, peso_max_kg, cria_max_meses, jovem_max_meses, matriz_idade_meses, peso_terminado_kg, peso_terminado_femea_kg, peso_sem_pesagem_kg, idade_min_cobertura_meses, dias_min_pos_parto, pesagem_min_kg, desmama_peso_min_kg, desmama_peso_max_kg, desmama_ajuste_dias, peso_nascer_presumido_kg) values ('caprino', 'Caprinos', 'ovinos_caprinos', false, 15, 45, 35, 60, 150, 140, 160, 165, 160, 135, 155, 8, 45, 180, 0.02, 0.5, 1, 160, 6, 18, 18, 32, 28, 40, 9, 30, 0.5, 5, 60, 90, 3);

insert into public.especies_categorias (especie_id, papel, nome, reconhece, ua_sem_pesagem) values
  ('ovino', 'cria_macho', 'Cordeiro', '^cordeir', 0.04),
  ('ovino', 'cria_femea', 'Cordeira', '^cordeir', 0.04),
  ('ovino', 'jovem_inteiro', 'Borrego', '^borreg', 0.08),
  ('ovino', 'jovem_castrado', 'Borrego', '^borreg', 0.08),
  ('ovino', 'jovem_femea', 'Borrega', '^borreg', 0.08),
  ('ovino', 'matriz', 'Ovelha', '^(ovelha|matriz)', 0.11),
  ('ovino', 'reprodutor', 'Carneiro', '^carneiro', 0.17),
  ('ovino', 'terminado', 'Ovino Gordo', '^ovino gordo', 0.1),
  ('ovino', 'magro', 'Ovino Adulto', '^ovino adulto', 0.1),
  ('ovino', 'adulto', 'Capão', '^cap[aã]o', 0.11),
  ('caprino', 'cria_macho', 'Cabrito', '^cabrit', 0.03),
  ('caprino', 'cria_femea', 'Cabrita', '^cabrit', 0.03),
  ('caprino', 'jovem_inteiro', 'Bodete', '^bodete', 0.07),
  ('caprino', 'jovem_castrado', 'Bodete', '^bodete', 0.07),
  ('caprino', 'jovem_femea', 'Marrã', '^marr[aã]', 0.07),
  ('caprino', 'matriz', 'Cabra', '^(cabra|matriz)', 0.1),
  ('caprino', 'reprodutor', 'Bode', '^bode$', 0.15),
  ('caprino', 'terminado', 'Caprino Gordo', '^caprino gordo', 0.08),
  ('caprino', 'magro', 'Caprino Adulto', '^caprino adulto', 0.09),
  ('caprino', 'adulto', 'Capão', '^cap[aã]o', 0.1);

insert into public.especies_racas (especie_id, raca, gestacao_dias) values
  ('ovino', 'Santa Inês', 150),
  ('ovino', 'Dorper', 150),
  ('ovino', 'White Dorper', 150),
  ('ovino', 'Morada Nova', 150),
  ('ovino', 'Somalis Brasileira', 150),
  ('ovino', 'Texel', 150),
  ('ovino', 'Suffolk', 150),
  ('ovino', 'Ile de France', 150),
  ('ovino', 'Hampshire Down', 150),
  ('ovino', 'Poll Dorset', 150),
  ('ovino', 'Corriedale', 150),
  ('ovino', 'Ideal', 150),
  ('ovino', 'Merino Australiano', 150),
  ('ovino', 'Crioula', 150),
  ('caprino', 'Boer', 150),
  ('caprino', 'Anglo-Nubiana', 150),
  ('caprino', 'Savana', 150),
  ('caprino', 'Kalahari', 150),
  ('caprino', 'Saanen', 150),
  ('caprino', 'Parda Alpina', 150),
  ('caprino', 'Toggenburg', 150),
  ('caprino', 'Moxotó', 150),
  ('caprino', 'Canindé', 150),
  ('caprino', 'Marota', 150),
  ('caprino', 'Repartida', 150);

-- 5 kg continua o mínimo das outras criações
alter table public.pesagens drop constraint chk_pesagens_peso_faixa;
alter table public.pesagens add constraint chk_pesagens_peso_faixa
  check (peso >= case when especie_id in ('ovino', 'caprino') then 0.5 else 5 end and peso <= 1500) not valid;

-- peso ao nascer de cordeiro e cabrito fica abaixo de 5 kg: a menor pesagem passa a ser a da criação
CREATE OR REPLACE FUNCTION public.reproducao_registrar_crias(p_evento_id uuid, p_tenant_id uuid, p_crias jsonb, p_cadastrar boolean DEFAULT true, p_touro text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_ev     RECORD;
    v_r      RECORD;
    v_c      jsonb;
    v_vivas  int := 0;
    v_mortas int := 0;
    v_peso   numeric;
    v_sexo   text;
    v_brinco text;
    v_id     uuid;
    v_lista  text;
BEGIN
    SELECT id, resultado, data_evento, (public.fn_regras_do_animal(animal_id)).peso_nascer_max_kg AS peso_max,
           (public.fn_regras_do_animal(animal_id)).pesagem_min_kg AS peso_min INTO v_ev
      FROM eventos_reprodutivos WHERE id = p_evento_id AND tenant_id = p_tenant_id;

    SELECT string_agg(brinco, ', ' ORDER BY brinco) INTO v_lista
      FROM animais WHERE parto_evento_id = p_evento_id AND tenant_id = p_tenant_id AND deleted_at IS NULL;
    IF v_lista IS NOT NULL AND v_ev.resultado IN ('Aborto', 'Natimorto') THEN
        RAISE EXCEPTION 'Este parto tem cria viva cadastrada (%). Exclua o parto e lance de novo se a cria não nasceu viva.', v_lista;
    END IF;

    -- Data do parto corrigida: nascimento e peso ao nascer acompanham.
    FOR v_r IN SELECT id, data_nascimento FROM animais
                WHERE parto_evento_id = p_evento_id AND tenant_id = p_tenant_id AND deleted_at IS NULL
                  AND data_nascimento <> v_ev.data_evento LOOP
        UPDATE animais SET data_nascimento = v_ev.data_evento WHERE id = v_r.id;
        UPDATE pesagens SET data_pesagem = v_ev.data_evento
         WHERE animal_id = v_r.id AND deleted_at IS NULL AND observacao = 'Peso ao nascer' AND data_pesagem = v_r.data_nascimento;
    END LOOP;

    IF v_ev.resultado = 'Aborto' THEN
        UPDATE eventos_reprodutivos SET crias_vivas = 0, crias_mortas = 0 WHERE id = p_evento_id;
        RETURN;
    END IF;
    IF p_crias IS NULL THEN
        IF v_ev.resultado = 'Natimorto' THEN
            UPDATE eventos_reprodutivos SET crias_vivas = 0, crias_mortas = COALESCE(NULLIF(crias_mortas, 0), 1) WHERE id = p_evento_id;
        END IF;
        RETURN;
    END IF;
    IF jsonb_array_length(p_crias) NOT BETWEEN 1 AND 4 THEN
        RAISE EXCEPTION 'Informe de 1 a 4 crias no parto.';
    END IF;

    FOR v_c IN SELECT * FROM jsonb_array_elements(p_crias) LOOP
        IF v_ev.resultado = 'Natimorto' OR NOT COALESCE((v_c->>'vivo')::boolean, true) THEN
            IF NULLIF(v_c->>'animal_id', '') IS NOT NULL THEN
                RAISE EXCEPTION 'A cria já está cadastrada como viva. Se ela morreu depois, dê baixa por morte no rebanho.';
            END IF;
            v_mortas := v_mortas + 1;
            CONTINUE;
        END IF;
        v_vivas := v_vivas + 1;
        v_peso := NULLIF(v_c->>'peso_nascimento', '')::numeric;
        IF v_peso IS NOT NULL AND (v_peso <= 0 OR v_peso > v_ev.peso_max) THEN
            RAISE EXCEPTION 'Peso ao nascer inválido (0 a % kg).', v_ev.peso_max;
        END IF;
        v_brinco := NULLIF(btrim(COALESCE(v_c->>'brinco', '')), '');
        v_sexo := CASE WHEN v_c->>'sexo' ILIKE 'F%' THEN 'F' ELSE 'M' END;

        v_id := NULL;
        SELECT id INTO v_id FROM animais
         WHERE parto_evento_id = p_evento_id AND tenant_id = p_tenant_id AND deleted_at IS NULL
           AND (id = NULLIF(v_c->>'animal_id', '')::uuid OR upper(btrim(brinco)) = upper(v_brinco))
         ORDER BY (id = NULLIF(v_c->>'animal_id', '')::uuid) DESC NULLS LAST LIMIT 1;

        IF v_id IS NOT NULL THEN
            IF v_brinco IS NOT NULL AND public.fn_brinco_ocupado(
                   p_tenant_id, (SELECT fazenda_id FROM animais WHERE id = v_id), v_brinco, v_id) THEN
                RAISE EXCEPTION 'O brinco % já está em uso por outro animal. Informe outro brinco para a cria.', v_brinco;
            END IF;
            UPDATE animais
               SET brinco = COALESCE(v_brinco, brinco),
                   sexo = v_sexo,
                   categoria = CASE WHEN categoria IN (public.fn_nome_da_categoria(especie_id, 'cria_macho'), public.fn_nome_da_categoria(especie_id, 'cria_femea'))
                                    THEN public.fn_nome_da_categoria(especie_id, CASE WHEN v_sexo = 'F' THEN 'cria_femea' ELSE 'cria_macho' END) ELSE categoria END,
                   peso_inicial = COALESCE(v_peso, peso_inicial),
                   peso_atual = CASE WHEN peso_atual IS NOT DISTINCT FROM peso_inicial THEN COALESCE(v_peso, peso_atual) ELSE peso_atual END
             WHERE id = v_id;
            IF v_peso >= v_ev.peso_min THEN
                UPDATE pesagens SET peso = v_peso
                 WHERE animal_id = v_id AND deleted_at IS NULL AND observacao = 'Peso ao nascer' AND peso IS DISTINCT FROM v_peso;
                IF NOT EXISTS (SELECT 1 FROM pesagens WHERE animal_id = v_id AND deleted_at IS NULL AND data_pesagem = v_ev.data_evento) THEN
                    INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao)
                    SELECT p_tenant_id, fazenda_id, v_id, v_peso, v_ev.data_evento, 'Peso ao nascer' FROM animais WHERE id = v_id;
                END IF;
            END IF;
        ELSIF p_cadastrar THEN
            PERFORM public.reproducao_criar_cria(p_evento_id, p_tenant_id, v_c, p_touro);
        END IF;
    END LOOP;

    UPDATE eventos_reprodutivos e
       SET crias_vivas = v_vivas, crias_mortas = v_mortas,
           id_cria = COALESCE((SELECT string_agg(a.brinco, ', ' ORDER BY a.created_at, length(a.brinco), a.brinco) FROM animais a
                                WHERE a.parto_evento_id = e.id AND a.deleted_at IS NULL), e.id_cria),
           sexo_cria = CASE WHEN p_crias->0->>'sexo' ILIKE 'F%' THEN 'Fêmea' ELSE 'Macho' END,
           peso_nascimento = COALESCE(NULLIF(p_crias->0->>'peso_nascimento', '')::numeric, e.peso_nascimento),
           numero_fetos = CASE jsonb_array_length(p_crias) WHEN 1 THEN 'Simples' WHEN 2 THEN 'Gemelar' ELSE 'Múltiplo' END
     WHERE e.id = p_evento_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.reproducao_criar_cria(p_evento_id uuid, p_tenant_id uuid, p_cria jsonb, p_touro text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_ev       RECORD;
    v_mae      RECORD;
    v_pai      RECORD;
    v_lot      RECORD;
    v_brinco   text := NULLIF(btrim(COALESCE(p_cria->>'brinco', '')), '');
    v_sexo     text := CASE WHEN p_cria->>'sexo' ILIKE 'F%' THEN 'F' ELSE 'M' END;
    v_peso     numeric := NULLIF(p_cria->>'peso_nascimento', '')::numeric;
    v_prov     boolean := false;
    v_base     text;
    v_i        int := 1;
    v_lote     uuid;
    v_ocupacao int;
    v_aviso    text;
    v_raca     text;
    v_comp     text;
    v_confirma boolean := false;
    v_id       uuid;
    v_cob      RECORD;
    v_doadora  RECORD;
    v_conc     text;
    v_raca_base text;
    v_mae_id   uuid;
BEGIN
    SELECT id, animal_id, data_evento, resultado INTO v_ev
      FROM eventos_reprodutivos WHERE id = p_evento_id AND tenant_id = p_tenant_id;
    SELECT id, brinco, raca, fazenda_id, lote_id, pasto_id, especie_id, aptidao_id, finalidade INTO v_mae
      FROM animais WHERE id = v_ev.animal_id AND tenant_id = p_tenant_id;
    IF v_mae.id IS NULL THEN
        RAISE EXCEPTION 'Matriz não encontrada para cadastrar a cria.';
    END IF;

    IF v_brinco IS NULL THEN
        -- Provisório: BZ-<mãe>-<ano>; a segunda cria do ano (gemelar) ganha -2.
        v_prov := true;
        v_base := CASE WHEN v_mae.especie_id = 'bovino' THEN 'BZ-' ELSE 'CRIA-' END || v_mae.brinco || '-' || to_char(v_ev.data_evento, 'YY');
        v_brinco := v_base;
        WHILE public.fn_brinco_ocupado(p_tenant_id, v_mae.fazenda_id, v_brinco) LOOP
            v_i := v_i + 1;
            v_brinco := v_base || '-' || v_i;
        END LOOP;
    ELSIF public.fn_brinco_ocupado(p_tenant_id, v_mae.fazenda_id, v_brinco) THEN
        RAISE EXCEPTION 'O brinco % já está em uso por outro animal. Informe outro brinco para a cria.', v_brinco;
    END IF;

    SELECT * INTO v_pai FROM public.fn_pai_da_gestacao(p_tenant_id, v_mae.id, v_ev.data_evento, p_touro);
    v_raca := v_mae.raca;
    v_conc := v_pai.tipo_concepcao;
    v_raca_base := v_mae.raca;
    v_mae_id := v_mae.id; -- PCT-31: mae_id; em TE/FIV passa a ser a doadora cadastrada (sem ela, fica a receptora)
    -- REP-11: em TE/FIV quem pariu é a RECEPTORA; a mãe genética da cria é a doadora (e a raça-base é a dela).
    SELECT e.metodo_cobertura, e.doadora_brinco INTO v_cob
      FROM eventos_reprodutivos e
     WHERE e.animal_id = v_mae.id AND e.tenant_id = p_tenant_id AND e.deleted_at IS NULL
       AND (e.status = 'completed' OR e.status IS NULL) AND e.tipo_evento IN ('IATF', 'Monta')
       AND e.data_evento <= v_ev.data_evento AND e.data_evento >= v_ev.data_evento - (public.fn_regras_do_animal(v_mae.id)).cobertura_ate_parto_max_dias
     ORDER BY e.data_evento DESC, e.created_at DESC LIMIT 1;
    IF FOUND AND v_cob.metodo_cobertura IN ('TE', 'FIV') AND NULLIF(btrim(COALESCE(v_cob.doadora_brinco, '')), '') IS NOT NULL THEN
        v_conc := v_cob.metodo_cobertura;
        SELECT a.id, a.raca INTO v_doadora FROM animais a
         WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL AND upper(btrim(a.brinco)) = upper(btrim(v_cob.doadora_brinco)) LIMIT 1;
        IF v_doadora.id IS NOT NULL THEN
            v_mae_id := v_doadora.id;
        END IF;
        IF NULLIF(btrim(COALESCE(v_doadora.raca, '')), '') IS NOT NULL THEN
            v_raca := v_doadora.raca;
            v_raca_base := v_doadora.raca;
        END IF;
    ELSIF FOUND AND v_cob.metodo_cobertura = 'IA' THEN
        v_conc := 'IA';
    END IF;
    IF NULLIF(btrim(COALESCE(v_pai.raca, '')), '') IS NOT NULL THEN
        IF NULLIF(btrim(COALESCE(v_raca, '')), '') IS NULL THEN
            v_raca := v_pai.raca; v_confirma := true;
        ELSIF lower(btrim(v_pai.raca)) <> lower(btrim(v_raca)) THEN
            v_raca := CASE WHEN v_mae.especie_id = 'bovino' THEN 'Cruzado (corte)' ELSE 'Sem raça definida' END;
            v_comp := '½ ' || btrim(v_pai.raca) || ' × ½ ' || btrim(v_raca_base);
        END IF;
    ELSIF v_pai.touro IS NOT NULL THEN
        -- Pai só com nome (sêmen) ou touro sem raça no cadastro: fica a da mãe até confirmarem.
        v_confirma := true;
    END IF;

    -- Lote da mãe: herda só se existir, aceitar o sexo da cria e tiver vaga (aviso, não bloqueio).
    v_lote := v_mae.lote_id;
    IF v_lote IS NOT NULL THEN
        SELECT capacidade, sexo_permitido, deleted_at, nome INTO v_lot
          FROM lotes WHERE id = v_lote AND tenant_id = p_tenant_id;
        IF NOT FOUND OR v_lot.deleted_at IS NOT NULL THEN
            v_lote := NULL; v_aviso := 'lote da mãe não existe mais';
        ELSIF COALESCE(upper(v_lot.sexo_permitido), 'MISTO') NOT IN ('MISTO', '')
              AND left(upper(v_lot.sexo_permitido), 1) <> v_sexo THEN
            v_lote := NULL; v_aviso := 'o lote "' || COALESCE(v_lot.nome, '?') || '" não aceita este sexo';
        ELSIF COALESCE(v_lot.capacidade, 0) > 0 THEN
            SELECT count(*) INTO v_ocupacao FROM animais
             WHERE lote_id = v_lote AND tenant_id = p_tenant_id AND deleted_at IS NULL
               AND upper(status) IN ('ATIVO', 'QUARENTENA');
            IF v_ocupacao >= v_lot.capacidade THEN
                v_lote := NULL;
                v_aviso := 'o lote "' || COALESCE(v_lot.nome, '?') || '" está lotado (' || v_ocupacao || '/' || v_lot.capacidade || ')';
            END IF;
        END IF;
    END IF;

    INSERT INTO animais (
        tenant_id, fazenda_id, brinco, sexo, raca, categoria, status, data_nascimento,
        peso_inicial, peso_atual, lote_id, pasto_id, especie_id, aptidao_id, finalidade,
        origem, mae_brinco, pai_brinco, tipo_parto, tipo_concepcao, receptora_brinco,
        parto_evento_id, brinco_provisorio, composicao_racial, raca_a_confirmar, mae_id
    ) VALUES (
        p_tenant_id, v_mae.fazenda_id, v_brinco, v_sexo, v_raca,
        public.fn_nome_da_categoria(v_mae.especie_id, CASE WHEN v_sexo = 'F' THEN 'cria_femea' ELSE 'cria_macho' END), 'ATIVO', v_ev.data_evento,
        v_peso, v_peso, v_lote, v_mae.pasto_id, v_mae.especie_id, v_mae.aptidao_id, v_mae.finalidade,
        'Nascimento na fazenda', CASE WHEN v_conc IN ('TE', 'FIV') AND v_cob.doadora_brinco IS NOT NULL THEN btrim(v_cob.doadora_brinco) ELSE v_mae.brinco END,
        v_pai.touro, v_ev.resultado, v_conc,
        CASE WHEN v_conc IN ('TE', 'FIV') AND v_cob.doadora_brinco IS NOT NULL THEN v_mae.brinco END,
        p_evento_id, v_prov, v_comp, v_confirma, v_mae_id
    ) RETURNING id INTO v_id;

    -- Peso ao nascer é a primeira pesagem: sem ela o GMD da cria começa sem ponto inicial.
    IF v_peso >= (public.fn_regras_do_animal(v_mae.id)).pesagem_min_kg THEN
        INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao)
        VALUES (p_tenant_id, v_mae.fazenda_id, v_id, v_peso, v_ev.data_evento, 'Peso ao nascer');
    END IF;

    IF v_aviso IS NOT NULL THEN
        UPDATE eventos_reprodutivos
           SET observacoes = btrim(COALESCE(observacoes, '') || ' [Aviso: cria ' || v_brinco || ' cadastrada sem lote — ' || v_aviso || '.]')
         WHERE id = p_evento_id;
    END IF;
    RETURN v_brinco;
END;
$function$;

-- desmama: faixa de peso, idade de ajuste e peso ao nascer presumido de cada criação. As colunas *_205 guardam o peso ajustado na idade da criação.
CREATE OR REPLACE FUNCTION public.registrar_desmama(p_tenant_id uuid, p_fazenda_id uuid, p_data date, p_itens jsonb, p_lote_destino_id uuid DEFAULT NULL::uuid, p_forcar boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_hoje      date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_item      jsonb;
    v_a         RECORD;
    v_lote      RECORD;
    v_peso      numeric;
    v_do_dia    numeric;
    v_nascer    numeric;
    v_estimado  boolean;
    v_idade     int;
    v_ajustado  numeric;
    v_mae       uuid;
    v_confirmar text[] := '{}';
    v_sem_mae   text[] := '{}';
    v_ids       uuid[] := '{}';
    v_r         jsonb;
    v_n         int := 0;
    v_regra     public.especies;
BEGIN
    IF auth.uid() IS NOT NULL THEN
        IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
            RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
        END IF;
        IF NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
            RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar a desmama.' USING ERRCODE = '42501';
        END IF;
        PERFORM auth_helpers.exige_fazenda(p_fazenda_id);
    END IF;
    IF p_fazenda_id IS NULL THEN
        RAISE EXCEPTION 'Escolha a fazenda antes de lançar a desmama.';
    END IF;
    IF p_data IS NULL OR p_data > v_hoje THEN
        RAISE EXCEPTION 'Informe a data da desmama (hoje ou uma data passada).';
    END IF;
    IF p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array' OR jsonb_array_length(p_itens) = 0 THEN
        RAISE EXCEPTION 'Selecione ao menos um animal.';
    END IF;
    IF jsonb_array_length(p_itens) > 1000 THEN
        RAISE EXCEPTION 'Desmame no máximo 1.000 animais por lançamento.';
    END IF;

    FOR v_item IN SELECT DISTINCT ON (e->>'animal_id') e FROM jsonb_array_elements(p_itens) e ORDER BY e->>'animal_id' LOOP
        SELECT id, brinco, sexo, status, deleted_at, data_nascimento, mae_brinco, parto_evento_id,
               peso_inicial, fazenda_id, lote_id, data_desmama
          INTO v_a
          FROM animais WHERE id = NULLIF(v_item->>'animal_id', '')::uuid AND tenant_id = p_tenant_id FOR UPDATE;
        IF v_a.id IS NULL OR v_a.deleted_at IS NOT NULL OR upper(COALESCE(v_a.status, '')) NOT IN ('ATIVO', 'QUARENTENA') THEN
            RAISE EXCEPTION 'O animal % não está mais no rebanho. Atualize a lista.', COALESCE(v_a.brinco, '?');
        END IF;
        IF v_a.fazenda_id IS DISTINCT FROM p_fazenda_id THEN
            RAISE EXCEPTION 'O animal % está em outra fazenda.', v_a.brinco;
        END IF;
        IF v_a.data_nascimento IS NULL THEN
            RAISE EXCEPTION 'O animal % está sem data de nascimento. Informe no cadastro antes de desmamar.', v_a.brinco;
        END IF;
        v_regra := public.fn_regras_do_animal(v_a.id);
        v_idade := p_data - v_a.data_nascimento;
        IF v_idade < 0 THEN
            RAISE EXCEPTION 'A desmama do animal % não pode ser antes do nascimento (%).', v_a.brinco, to_char(v_a.data_nascimento, 'DD/MM/YYYY');
        ELSIF v_idade = 0 THEN
            RAISE EXCEPTION 'O animal % nasceu em % e não pode ser desmamado no mesmo dia do nascimento. Informe uma data posterior.', v_a.brinco, to_char(v_a.data_nascimento, 'DD/MM/YYYY');
        END IF;
        IF NOT p_forcar THEN
            IF v_a.data_desmama IS NOT NULL THEN
                v_confirmar := v_confirmar || (v_a.brinco || ': já desmamado em ' || to_char(v_a.data_desmama, 'DD/MM/YYYY'))::text;
            ELSIF v_idade NOT BETWEEN v_regra.desmama_min_dias AND v_regra.desmama_max_dias THEN
                v_confirmar := v_confirmar || (v_a.brinco || ': ' || v_idade || ' dias de idade')::text;
            END IF;
        END IF;

        v_peso := NULLIF(v_item->>'peso', '')::numeric;
        IF v_peso IS NOT NULL AND v_peso NOT BETWEEN v_regra.desmama_peso_min_kg AND v_regra.desmama_peso_max_kg THEN
            RAISE EXCEPTION 'Peso de desmama inválido para o animal % (% a % kg).', v_a.brinco, trim_scale(v_regra.desmama_peso_min_kg), trim_scale(v_regra.desmama_peso_max_kg);
        END IF;
        v_do_dia := NULL;
        SELECT peso INTO v_do_dia FROM pesagens
         WHERE animal_id = v_a.id AND deleted_at IS NULL AND data_pesagem = p_data ORDER BY created_at DESC LIMIT 1;
        IF v_do_dia IS NULL AND v_peso IS NOT NULL THEN
            INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao, tipo)
            VALUES (p_tenant_id, v_a.fazenda_id, v_a.id, v_peso, p_data, 'Desmama', 'DESMAMA');
        ELSIF v_do_dia <> v_peso THEN
            -- Correção da própria desmama acerta a pesagem dela; pesagem feita à parte não é mexida.
            UPDATE pesagens SET peso = v_peso, tipo = 'DESMAMA'
             WHERE animal_id = v_a.id AND deleted_at IS NULL AND data_pesagem = p_data AND observacao = 'Desmama';
        END IF;
        v_peso := COALESCE(v_peso, v_do_dia);

        -- Peso ajustado na idade da criação (gado: 205 dias); sem peso ao nascer usa o presumido e marca como estimado.
        v_nascer := CASE WHEN v_a.peso_inicial > 0 AND v_a.peso_inicial < least(60, v_regra.peso_nascer_max_kg) AND v_a.peso_inicial < v_peso THEN v_a.peso_inicial END;
        v_estimado := v_nascer IS NULL;
        v_nascer := COALESCE(v_nascer, v_regra.peso_nascer_presumido_kg);
        v_ajustado := CASE WHEN v_peso > v_nascer THEN round((v_peso - v_nascer) / v_idade * v_regra.desmama_ajuste_dias + v_nascer, 2) END;

        UPDATE animais
           SET data_desmama = p_data, peso_desmama = v_peso, peso_ajustado_205 = v_ajustado,
               peso_ajustado_estimado = v_ajustado IS NOT NULL AND v_estimado, updated_at = now()
         WHERE id = v_a.id;

        -- Mãe: pelo parto que gerou a cria; sem ele, pelo brinco informado no cadastro.
        v_mae := NULL;
        IF v_a.parto_evento_id IS NOT NULL THEN
            SELECT animal_id INTO v_mae FROM eventos_reprodutivos WHERE id = v_a.parto_evento_id AND tenant_id = p_tenant_id;
        END IF;
        IF v_mae IS NULL AND NULLIF(btrim(COALESCE(v_a.mae_brinco, '')), '') IS NOT NULL THEN
            SELECT m.id INTO v_mae FROM animais m
             WHERE m.tenant_id = p_tenant_id AND m.brinco = v_a.mae_brinco AND m.deleted_at IS NULL
               AND upper(left(COALESCE(m.sexo::text, ''), 1)) = 'F' AND m.id <> v_a.id
             ORDER BY (m.fazenda_id IS NOT DISTINCT FROM v_a.fazenda_id) DESC, (m.status = 'ATIVO') DESC, m.created_at DESC LIMIT 1;
        END IF;
        IF v_mae IS NULL THEN
            v_sem_mae := v_sem_mae || v_a.brinco;
        ELSE
            UPDATE eventos_reprodutivos SET data_evento = p_data, peso_desmama = v_peso, id_cria = v_a.brinco
             WHERE cria_id = v_a.id AND tenant_id = p_tenant_id AND tipo_evento = 'Desmama' AND deleted_at IS NULL;
            IF NOT FOUND THEN
                INSERT INTO eventos_reprodutivos (
                    tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, status, id_cria, cria_id, sexo_cria, peso_desmama)
                SELECT p_tenant_id, COALESCE(m.fazenda_id, v_a.fazenda_id), m.id, 'Desmama', p_data, 'completed', v_a.brinco, v_a.id,
                       CASE WHEN upper(left(COALESCE(v_a.sexo::text, ''), 1)) = 'F' THEN 'Fêmea' ELSE 'Macho' END, v_peso
                  FROM animais m WHERE m.id = v_mae;
            END IF;
            PERFORM public.recalcular_fase_reprodutiva(v_mae, p_tenant_id);
        END IF;
        v_ids := v_ids || v_a.id;
        v_n := v_n + 1;
    END LOOP;

    -- Confere tudo antes de perguntar; o RAISE desfaz o que foi gravado acima.
    IF cardinality(v_confirmar) > 0 THEN
        RAISE EXCEPTION 'DESMAMA_CONFIRMAR: %', array_to_string(v_confirmar[1:15], '; ')
            || CASE WHEN cardinality(v_confirmar) > 15 THEN ' e mais ' || (cardinality(v_confirmar) - 15) ELSE '' END;
    END IF;

    -- Muda de lote pelas rotinas de movimentação (capacidade, sexo, permissão e histórico; outra fazenda só por romaneio).
    IF p_lote_destino_id IS NOT NULL THEN
        FOR v_lote IN SELECT lote_id, array_agg(id) AS ids FROM animais
                       WHERE id = ANY (v_ids) AND lote_id IS DISTINCT FROM p_lote_destino_id GROUP BY lote_id LOOP
            IF v_lote.lote_id IS NULL THEN
                v_r := public.assign_animals(v_lote.ids, p_lote_destino_id, p_data, 'Desmama', p_tenant_id, auth.uid());
            ELSE
                v_r := public.relocate_animals(v_lote.ids, v_lote.lote_id, p_lote_destino_id, p_data, 'Desmama', p_tenant_id, auth.uid());
            END IF;
            IF NOT COALESCE((v_r->>'success')::boolean, false) THEN
                RAISE EXCEPTION 'A desmama não foi gravada: %', COALESCE(v_r->>'error', 'não foi possível mover os animais de lote.');
            END IF;
            IF COALESCE((v_r->>'transferred')::int, (v_r->>'assigned')::int, 0) <> cardinality(v_lote.ids) THEN
                RAISE EXCEPTION 'A desmama não foi gravada: há animal em quarentena na seleção, que não pode mudar de lote agora.';
            END IF;
        END LOOP;
    END IF;

    RETURN jsonb_build_object('desmamados', v_n, 'sem_mae', to_jsonb(v_sem_mae));
END;
$function$;

CREATE OR REPLACE FUNCTION public.rpc_registrar_compra_animais(p_tenant_id uuid, p_lote jsonb, p_animais jsonb, p_nota jsonb DEFAULT NULL::jsonb, p_contas jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE v_nota_propria boolean := false; v_nchave text; v_ndesc numeric; v_nbruto numeric; v_ntipo text; v_devido numeric; v_soma numeric; v_soma_an numeric; v_n_vc int;
    v_lote_id     uuid;
    v_nota_id     uuid := NULL;
    v_qtd         int;
    v_nf          text;
    v_forn        uuid;
    v_n_animais   int;
    v_n_contas    int := 0;
    v_n_pes       int := 0;
    v_hoje        date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data_compra date;
    v_data_pes    date;
    v_data_ent    date;
    v_created     timestamptz;
    v_n_sem_lote  int;
    v_n_lotes     int;
    v_lote_dest   uuid := NULL;
    v_lt          public.lotes%ROWTYPE;
    v_vagas       jsonb;
    v_custo       numeric;
    v_forn_nome   text;
    v_n_exist     int;
    v_qtd_antes   int;
    v_kg_antes    numeric;
    v_n_peso      int;
    v_kg_novo     numeric;
    v_qtd_rec     int;
    v_custo_tot   numeric;
    v_nf_lote     text;
    v_forn_lote   text;
    -- PCT-25c (COM-18 item 5): retenção configurável de Funrural/SENAR
    v_cfg         record;
    v_pf          record;
    v_ret_aplica  boolean := false;
    v_ret_base    numeric := 0;
    v_ret_inss    numeric := 0;
    v_ret_senar   numeric := 0;
    v_ret_total   numeric := 0;
    v_ret_motivo  text;
    v_vend_total  numeric := 0;
    v_vend_ult    bigint;
    v_novas       jsonb := '[]'::jsonb;
    v_elem        jsonb;
    v_ord         bigint;
    v_novo        numeric;
    v_acum        numeric := 0;
    v_venc_ret    date;
    v_fazenda_ret uuid;
    -- PCT-18 (CPA-02): como o preço foi fechado e de que peso
    v_forma       text;
    v_base_peso   text;
    v_quebra_comb numeric;
    v_morte_conta text;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_compras', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar compras de animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;
    IF p_lote IS NULL OR jsonb_typeof(p_lote) <> 'object' THEN
        RAISE EXCEPTION 'Dados da compra ausentes.';
    END IF;
    IF p_animais IS NULL OR jsonb_typeof(p_animais) <> 'array' OR jsonb_array_length(p_animais) = 0 THEN
        RAISE EXCEPTION 'Informe os animais da compra.';
    END IF;
    IF p_contas IS NULL THEN
        p_contas := '[]'::jsonb;
    END IF;
    IF jsonb_typeof(p_contas) <> 'array' THEN
        RAISE EXCEPTION 'Contas a pagar em formato inválido.';
    END IF;

    v_lote_id     := coalesce(nullif(p_lote->>'id', '')::uuid, gen_random_uuid());
    v_qtd         := (p_lote->>'quantidade_cabecas')::int;
    v_nf          := nullif(btrim(p_lote->>'nota_fiscal'), '');
    v_forn        := nullif(p_lote->>'fornecedor_id', '')::uuid;
    v_data_compra := nullif(p_lote->>'data_compra', '')::date;
    v_data_pes    := nullif(p_lote->>'data_pesagem', '')::date;

    IF v_qtd IS NULL OR v_qtd < 1 THEN
        RAISE EXCEPTION 'Quantidade de cabeças inválida.';
    END IF;
    IF jsonb_array_length(p_animais) <> v_qtd THEN
        RAISE EXCEPTION 'A compra informa % cabeças, mas % animais foram enviados.', v_qtd, jsonb_array_length(p_animais);
    END IF;
    IF v_data_compra IS NULL THEN
        RAISE EXCEPTION 'Informe a data da compra.';
    END IF;
    IF v_data_compra > v_hoje THEN
        RAISE EXCEPTION 'A data da compra não pode ser futura.' USING ERRCODE = 'P0001';
    END IF;
    IF v_data_pes IS NOT NULL AND v_data_pes > v_hoje THEN
        RAISE EXCEPTION 'A data da pesagem não pode ser futura.' USING ERRCODE = 'P0001';
    END IF;

    -- Data da pesagem de entrada = data da pesagem da compra (senão a data da compra).
    -- A trigger fn_valida_data_pesagem (20261208110000) toma como ENTRADA do animal a
    -- data_compra do lote de compra: a pesagem não pode ser anterior a ela.
    -- animais.created_at também é a data da compra (a entrada nunca fica depois da pesagem).
    v_data_ent := coalesce(v_data_pes, v_data_compra);
    IF v_data_ent < v_data_compra THEN
        RAISE EXCEPTION 'A data da pesagem (%) não pode ser anterior à data da compra (%).',
            to_char(v_data_ent, 'DD/MM/YYYY'), to_char(v_data_compra, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
    END IF;
    v_created  := (v_data_compra::timestamp AT TIME ZONE 'America/Sao_Paulo');

    -- Sexo obrigatório (antes: lote fechado gravava NULL)
    IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_animais) AS a(sexo text)
                WHERE a.sexo IS NULL OR upper(btrim(a.sexo)) NOT IN ('M', 'F')) THEN
        RAISE EXCEPTION 'Informe o sexo (macho ou fêmea) de todos os animais da compra.' USING ERRCODE = 'P0001';
    END IF;

    -- Peso individual na mesma faixa do CHECK de pesagens
    IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_animais) AS a(peso_inicial numeric)
                WHERE a.peso_inicial IS NOT NULL AND (a.peso_inicial > 1500 OR a.peso_inicial <
                      coalesce((SELECT e.pesagem_min_kg FROM public.especies e WHERE e.id = coalesce(nullif(p_lote->>'especie_id', ''), v_lt.especie_id, 'bovino')), 5))) THEN
        RAISE EXCEPTION 'Peso individual fora da faixa aceita (até 1500 kg, e no mínimo 5 kg ou o menor peso da criação).' USING ERRCODE = 'P0001';
    END IF;

    -- Lote destino: um só para todos os animais; do tenant; ATIVO/PENDENTE
    SELECT count(*) FILTER (WHERE a.lote_id IS NULL),
           count(DISTINCT a.lote_id),
           (array_agg(DISTINCT a.lote_id) FILTER (WHERE a.lote_id IS NOT NULL))[1]
      INTO v_n_sem_lote, v_n_lotes, v_lote_dest
      FROM jsonb_to_recordset(p_animais) AS a(lote_id uuid);
    IF v_n_lotes > 1 OR (v_n_lotes = 1 AND v_n_sem_lote > 0) THEN
        RAISE EXCEPTION 'Todos os animais da compra devem ir para o mesmo lote de destino.' USING ERRCODE = 'P0001';
    END IF;
    IF v_lote_dest IS NOT NULL THEN
        SELECT l.* INTO v_lt
          FROM public.lotes l
         WHERE l.id = v_lote_dest AND l.tenant_id = p_tenant_id AND l.deleted_at IS NULL
         FOR UPDATE;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Lote de destino não encontrado.' USING ERRCODE = 'P0001';
        END IF;
        IF upper(coalesce(v_lt.status, 'ATIVO')) NOT IN ('ATIVO', 'PENDENTE') THEN
            RAISE EXCEPTION 'O lote de destino está % e não recebe animais. Escolha um lote Ativo ou Pendente.',
                upper(v_lt.status) USING ERRCODE = 'P0001';
        END IF;
    END IF;

    -- Limite do plano (o trigger só conta linha a linha; aqui conferimos a compra inteira)
    -- valem as vagas da criação comprada: gado cheio não impede comprar outra, nem o contrário
    v_vagas := public.fn_animais_vagas(p_tenant_id, coalesce(nullif(p_lote->>'especie_id', ''), v_lt.especie_id, 'bovino'));
    IF v_vagas->>'incluida' = 'false' THEN
        RAISE EXCEPTION 'O seu plano não inclui a criação "%". Fale com o suporte.', v_vagas->>'nome' USING ERRCODE = 'P0001';
    END IF;
    IF v_vagas ? 'vagas' AND (v_vagas->>'vagas')::int < v_qtd THEN
        RAISE EXCEPTION 'Limite de % animais do plano seria ultrapassado%: restam % vaga(s) e a compra tem % cabeças.',
            v_vagas->>'limite', CASE WHEN v_vagas->>'criacao' = 'bovinos' THEN '' ELSE ' em "' || (v_vagas->>'nome') || '"' END,
            v_vagas->>'vagas', v_qtd USING ERRCODE = 'P0001';
    END IF;

    -- NF duplicada para o mesmo fornecedor (corrida entre dois cliques/usuários)
    IF v_nf IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM public.lotes_compra l
                    WHERE l.tenant_id = p_tenant_id AND l.fornecedor_id IS NOT DISTINCT FROM v_forn
                      AND l.nota_fiscal = v_nf) THEN
            RAISE EXCEPTION 'Já existe uma compra com a NF % para este fornecedor.', v_nf USING ERRCODE = 'P0001';
        END IF;
    END IF;

    -- PCT-18 (CPA-02): forma de negociação, base do peso e quem arca com a morte no transporte.
    v_forma       := upper(coalesce(nullif(btrim(p_lote->>'forma_negociacao'), ''), 'TOTAL'));
    v_base_peso   := upper(coalesce(nullif(btrim(p_lote->>'base_peso'), ''), 'ORIGEM'));
    v_morte_conta := upper(coalesce(nullif(btrim(p_lote->>'morte_por_conta'), ''), 'COMPRADOR'));
    v_quebra_comb := nullif(p_lote->>'quebra_combinada_pct', '')::numeric;
    IF v_forma NOT IN ('ARROBA', 'KG', 'CABECA', 'TOTAL') THEN
        RAISE EXCEPTION 'Forma de negociação inválida.' USING ERRCODE = 'P0001';
    END IF;
    IF v_base_peso NOT IN ('ORIGEM', 'DESTINO', 'ORIGEM_COM_QUEBRA') THEN
        RAISE EXCEPTION 'Base do peso inválida (origem, destino ou origem com quebra).' USING ERRCODE = 'P0001';
    END IF;
    IF v_morte_conta NOT IN ('COMPRADOR', 'VENDEDOR') THEN
        RAISE EXCEPTION 'Informe se a morte no transporte é por conta do comprador ou do vendedor.' USING ERRCODE = 'P0001';
    END IF;
    IF v_base_peso <> 'ORIGEM' AND v_forma NOT IN ('ARROBA', 'KG') THEN
        RAISE EXCEPTION 'Acertar pelo peso de chegada ou com quebra combinada só vale para negociação por @ ou por kg.' USING ERRCODE = 'P0001';
    END IF;
    IF v_base_peso = 'ORIGEM_COM_QUEBRA' THEN
        IF v_quebra_comb IS NULL OR v_quebra_comb <= 0 OR v_quebra_comb > 15 THEN
            RAISE EXCEPTION 'Informe a quebra combinada (maior que 0 e até 15%%).' USING ERRCODE = 'P0001';
        END IF;
        IF coalesce(nullif(p_lote->>'peso_total_kg', '')::numeric, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o peso de origem para acertar com quebra combinada.' USING ERRCODE = 'P0001';
        END IF;
    ELSE
        v_quebra_comb := NULL;
    END IF;

    -- Nota de entrada (opcional)
    IF p_nota IS NOT NULL AND jsonb_typeof(p_nota) = 'object' THEN
        IF nullif(p_nota->>'nota_existente_id', '') IS NOT NULL THEN
            -- "NF já lançada": vincula a nota escolhida, que precisa ser deste fornecedor
            SELECT n.id INTO v_nota_id FROM public.notas_entrada n
             WHERE n.id = (p_nota->>'nota_existente_id')::uuid AND n.tenant_id = p_tenant_id
               AND n.fornecedor_id IS NOT DISTINCT FROM nullif(p_lote->>'fornecedor_id', '')::uuid;
            IF v_nota_id IS NULL THEN
                RAISE EXCEPTION 'A nota de entrada escolhida não existe ou não é deste fornecedor.' USING ERRCODE = 'P0001';
            END IF;
        ELSE
            IF EXISTS (SELECT 1 FROM public.notas_entrada n
                        WHERE n.tenant_id = p_tenant_id
                          AND n.fornecedor_id IS NOT DISTINCT FROM nullif(p_nota->>'fornecedor_id', '')::uuid
                          AND n.numero_nota = p_nota->>'numero_nota') THEN
                RAISE EXCEPTION 'A NF % deste fornecedor já foi lançada em Notas de Entrada.', p_nota->>'numero_nota'
                    USING ERRCODE = 'P0001';
            END IF;
            v_ntipo := upper(nullif(btrim(p_nota->>'tipo_documento'), ''));
            IF v_ntipo IS NOT NULL AND v_ntipo NOT IN ('NFE', 'NOTA_PRODUTOR', 'SEM_NOTA') THEN
                RAISE EXCEPTION 'Tipo de documento inválido.' USING ERRCODE = 'P0001';
            END IF;
            v_nchave := nullif(regexp_replace(coalesce(p_nota->>'chave_acesso', ''), '[^0-9]', '', 'g'), '');
            IF v_nchave IS NOT NULL AND NOT public.fn_chave_nfe_valida(v_nchave) THEN
                RAISE EXCEPTION 'A chave de acesso da NF-e é inválida (44 dígitos com dígito verificador correto).' USING ERRCODE = 'P0001';
            END IF;
            v_nbruto := coalesce(nullif(p_nota->>'valor_total', '')::numeric, nullif(p_lote->>'valor_total', '')::numeric, 0);
            v_ndesc := least(greatest(coalesce(nullif(p_lote->>'valor_desconto', '')::numeric, 0), 0), v_nbruto);
            INSERT INTO public.notas_entrada
                (tenant_id, fazenda_id, fornecedor_id, numero_nota, serie, data_emissao, data_entrada,
                 valor_liquido, valor_total, desconto, observacoes, tipo_documento, chave_xml, modelo_fiscal)
            SELECT p_tenant_id, r.fazenda_id, r.fornecedor_id, r.numero_nota, nullif(btrim(r.serie), ''), r.data_emissao,
                   coalesce(r.data_entrada, r.data_emissao), v_nbruto - v_ndesc, v_nbruto, v_ndesc, r.observacoes,
                   v_ntipo, v_nchave, CASE WHEN v_ntipo = 'NFE' THEN '55' END
              FROM jsonb_to_record(p_nota) AS r(
                    fazenda_id uuid, fornecedor_id uuid, numero_nota text, serie text, data_emissao date,
                    data_entrada date, observacoes text)
            RETURNING id INTO v_nota_id;
            v_nota_propria := true;
            INSERT INTO public.notas_entrada_itens
                (tenant_id, nota_id, descricao, quantidade, unidade, embalagem_fator, quantidade_estoque,
                 preco_unitario, desconto, valor_total, custo_unitario_estoque, is_storable)
            VALUES (p_tenant_id, v_nota_id,
                    coalesce((SELECT e.nome FROM public.especies e WHERE e.id = coalesce(nullif(p_lote->>'especie_id', ''), v_lt.especie_id)), 'Bovinos') || ' - ' || v_qtd || ' cab.' || coalesce(' ' || nullif(btrim(p_lote->>'categoria_predominante'), ''), ''),
                    v_qtd, 'CAB', 1, v_qtd, round(v_nbruto / v_qtd, 4), v_ndesc, v_nbruto - v_ndesc,
                    round((v_nbruto - v_ndesc) / v_qtd, 4), false);
        END IF;
    END IF;

    -- Lote de compra
    INSERT INTO public.lotes_compra
        (id, tenant_id, fazenda_id, fornecedor_id, data_compra, data_chegada, data_pesagem,
         nota_fiscal, gta_numero, gta_serie, gta_emissao, gta_validade, municipio_origem, uf_origem,
         nome_corretor, comissao_corretor, observacoes, quantidade_cabecas, valor_total,
         valor_desconto, peso_total_kg, peso_medio_kg, preco_arroba, total_arrobas,
         fazenda_destino_id, raca_predominante, categoria_predominante, finalidade,
         transportadora, motorista, placa_veiculo, valor_frete, frete_por_conta,
         exige_quarentena, dias_quarentena, status, integracao_financeira, forma_pagamento,
         valor_entrada, num_parcelas, intervalo_parcelas_dias, data_primeiro_vencimento,
         nota_entrada_id, forma_negociacao, preco_negociado, base_peso, quebra_combinada_pct,
         morte_por_conta, valor_original)
    SELECT v_lote_id, p_tenant_id, r.fazenda_id, r.fornecedor_id, r.data_compra, r.data_chegada, r.data_pesagem,
           v_nf, r.gta_numero, r.gta_serie, r.gta_emissao, r.gta_validade, r.municipio_origem, r.uf_origem,
           r.nome_corretor, coalesce(r.comissao_corretor, 0), r.observacoes, v_qtd, coalesce(r.valor_total, 0),
           coalesce(r.valor_desconto, 0), r.peso_total_kg, r.peso_medio_kg, r.preco_arroba, r.total_arrobas,
           r.fazenda_destino_id, r.raca_predominante, r.categoria_predominante, r.finalidade,
           r.transportadora, r.motorista, r.placa_veiculo, r.valor_frete, coalesce(r.frete_por_conta, 'CIF'),
           coalesce(r.exige_quarentena, false), coalesce(r.dias_quarentena, 14), coalesce(r.status, 'PENDENTE'),
           coalesce(r.integracao_financeira, 'new'), coalesce(r.forma_pagamento, 'prazo'),
           r.valor_entrada, coalesce(r.num_parcelas, 1), coalesce(r.intervalo_parcelas_dias, 30),
           r.data_primeiro_vencimento, v_nota_id,
           v_forma, r.preco_negociado, v_base_peso, v_quebra_comb, v_morte_conta, coalesce(r.valor_total, 0)
      FROM jsonb_to_record(p_lote) AS r(
            fazenda_id uuid, fornecedor_id uuid, data_compra date, data_chegada date, data_pesagem date,
            gta_numero text, gta_serie text, gta_emissao date, gta_validade date, municipio_origem text,
            uf_origem text, nome_corretor text, comissao_corretor numeric, observacoes text,
            valor_total numeric, valor_desconto numeric, peso_total_kg numeric, peso_medio_kg numeric,
            preco_arroba numeric, total_arrobas numeric, fazenda_destino_id uuid, raca_predominante text,
            categoria_predominante text, finalidade text, transportadora text, motorista text,
            placa_veiculo text, valor_frete numeric, frete_por_conta text, exige_quarentena boolean,
            dias_quarentena int, status text, integracao_financeira text, forma_pagamento text,
            valor_entrada numeric, num_parcelas int, intervalo_parcelas_dias int,
            data_primeiro_vencimento date, preco_negociado numeric);

    -- Animais (brinco repetido no rebanho estoura o índice único e desfaz tudo)
    INSERT INTO public.animais
        (tenant_id, lote_compra_id, fazenda_id, lote_id, raca, categoria, finalidade, valor_compra,
         origem, status, brinco, brinco_eletronico, sexo, peso_inicial, peso_atual, created_at,
         data_nascimento, data_nascimento_estimada, castrado, especie_id, aptidao_id)
    SELECT p_tenant_id, v_lote_id, a.fazenda_id, a.lote_id, a.raca, a.categoria, a.finalidade, a.valor_compra,
           coalesce(a.origem, 'COMPRA'), 
           -- V-12: quem decide é a situação da compra, não a tela
           CASE WHEN upper(coalesce(nullif(btrim(p_lote->>'status'), ''), 'PENDENTE')) IN ('PENDENTE', 'EM_TRANSITO')
                THEN 'A_CHEGAR' ELSE coalesce(a.status, 'ATIVO') END,
           btrim(a.brinco), a.brinco_eletronico,
           upper(btrim(a.sexo)), a.peso_inicial, a.peso_atual, v_created,
           -- nascimento estimado pela idade média informada na compra (nunca depois da compra)
           CASE WHEN a.data_nascimento IS NOT NULL
                 AND a.data_nascimento <= coalesce(v_data_compra, (now() AT TIME ZONE 'America/Sao_Paulo')::date)
                THEN a.data_nascimento END,
           coalesce(a.data_nascimento IS NOT NULL AND a.data_nascimento_estimada, false),
           coalesce(a.castrado, false) AND upper(btrim(a.sexo)) = 'M' /*lote1-castrado*/,
           -- a espécie da compra; sem ela, a do lote de destino
           coalesce(nullif(p_lote->>'especie_id', ''), v_lt.especie_id, 'bovino'),
           coalesce(nullif(p_lote->>'aptidao_id', ''), v_lt.aptidao_id, 'corte')
      FROM jsonb_to_recordset(p_animais) AS a(
            brinco text, brinco_eletronico text, sexo text, peso_inicial numeric, peso_atual numeric,
            fazenda_id uuid, lote_id uuid, raca text, categoria text, finalidade text,
            valor_compra numeric, status text, origem text,
            data_nascimento date, data_nascimento_estimada boolean, castrado boolean);
    GET DIAGNOSTICS v_n_animais = ROW_COUNT;

    -- Pesagem de entrada: uma por animal com peso (dá base ao GMD). Instrução separada da
    -- dos animais para os triggers de pesagens enxergarem as linhas já gravadas.
    INSERT INTO public.pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao)
    SELECT p_tenant_id, an.fazenda_id, an.id, an.peso_inicial, v_data_ent, 'Pesagem de entrada — compra'
      FROM public.animais an
     WHERE an.tenant_id = p_tenant_id AND an.lote_compra_id = v_lote_id
       AND an.deleted_at IS NULL AND an.peso_inicial IS NOT NULL AND an.peso_inicial > 0;
    GET DIAGNOSTICS v_n_pes = ROW_COUNT;

    -- Lote destino: soma custo, quantidade e peso de entrada
    IF v_lote_dest IS NOT NULL THEN
        SELECT greatest(0, coalesce(c.valor_total, 0) - coalesce(c.valor_desconto, 0))
               + CASE WHEN c.frete_por_conta = 'FOB' THEN coalesce(c.valor_frete, 0) ELSE 0 END
               + coalesce(c.comissao_corretor, 0)
          INTO v_custo
          FROM public.lotes_compra c WHERE c.id = v_lote_id;

        SELECT count(*) INTO v_n_exist
          FROM public.animais an
         WHERE an.lote_id = v_lote_dest AND an.tenant_id = p_tenant_id AND an.deleted_at IS NULL
           AND an.lote_compra_id IS DISTINCT FROM v_lote_id
           AND upper(coalesce(an.status, '')) NOT IN
               ('ABATIDO','MORTO','VENDIDO','EXCLUIDO','TRANSFERIDO','DESCARTADO','EXTRAVIADO');

        SELECT count(*) FILTER (WHERE an.peso_inicial > 0),
               coalesce(sum(an.peso_inicial) FILTER (WHERE an.peso_inicial > 0), 0)
          INTO v_n_peso, v_kg_novo
          FROM public.animais an
         WHERE an.tenant_id = p_tenant_id AND an.lote_compra_id = v_lote_id AND an.deleted_at IS NULL;

        v_qtd_antes := greatest(coalesce(v_lt.quantidade_recebida, 0), v_n_exist);
        v_kg_antes  := coalesce(v_lt.peso_entrada, 0) * v_qtd_antes;
        v_qtd_rec   := coalesce(v_lt.quantidade_recebida, 0) + v_n_animais;
        v_custo_tot := coalesce(v_lt.custo_total_aquisicao, 0) + coalesce(v_custo, 0);

        SELECT p.nome INTO v_forn_nome FROM public.parceiros p WHERE p.id = v_forn;
        v_nf_lote   := v_nf;
        v_forn_lote := v_forn_nome;

        UPDATE public.lotes l
           SET custo_total_aquisicao = v_custo_tot,
               quantidade_recebida   = v_qtd_rec,
               custo_por_cabeca      = round(v_custo_tot / nullif(v_qtd_rec, 0), 2),
               peso_entrada          = CASE
                                         WHEN v_n_peso > 0 AND (v_qtd_antes + v_n_peso) > 0
                                           THEN round((v_kg_antes + v_kg_novo) / (v_qtd_antes + v_n_peso), 2)
                                         ELSE l.peso_entrada
                                       END,
               data_inicio           = coalesce(l.data_inicio,
                                                nullif(p_lote->>'data_chegada', '')::date, v_data_compra),
               finalidade            = CASE WHEN nullif(btrim(l.finalidade), '') IS NULL
                                            THEN nullif(btrim(p_lote->>'finalidade'), '')
                                            ELSE l.finalidade END,
               nf_numero             = CASE
                                         WHEN v_nf_lote IS NULL THEN l.nf_numero
                                         WHEN nullif(btrim(l.nf_numero), '') IS NULL THEN v_nf_lote
                                         WHEN position(v_nf_lote IN l.nf_numero) > 0 THEN l.nf_numero
                                         ELSE l.nf_numero || ', ' || v_nf_lote
                                       END,
               fornecedor            = CASE
                                         WHEN v_forn_lote IS NULL THEN l.fornecedor
                                         WHEN nullif(btrim(l.fornecedor), '') IS NULL THEN v_forn_lote
                                         WHEN position(v_forn_lote IN l.fornecedor) > 0 THEN l.fornecedor
                                         ELSE l.fornecedor || ' / ' || v_forn_lote
                                       END
         WHERE l.id = v_lote_dest AND l.tenant_id = p_tenant_id;

        UPDATE public.lotes_compra
           SET lote_destino_id       = v_lote_dest,
               lote_custo_aplicado   = coalesce(v_custo, 0),
               lote_qtd_aplicada     = v_n_animais,
               lote_peso_aplicado_kg = v_kg_novo
         WHERE id = v_lote_id AND tenant_id = p_tenant_id;
    END IF;

    -- PCT-25c (COM-18 item 5): Funrural/SENAR retido do produtor rural PF. Só retém quando a empresa liga a opção em
    -- Configuração fiscal, é pessoa jurídica (adquirente sub-rogado) e o fornecedor é produtor rural PF que não
    -- foi marcado como "não retém". A base é o valor da compra menos o desconto (o que se deve ao vendedor).
    -- O usuário pode zerar a retenção desta compra informando o motivo. O servidor calcula; o valor enviado pela
    -- tela não é usado. A retenção sai das parcelas do vendedor e vira dois títulos a recolher.
    IF jsonb_array_length(p_contas) > 0 AND v_forn IS NOT NULL THEN
        SELECT c.funrural_animais_retem AS retem, c.funrural_animais_aliq_inss AS inss,
               c.funrural_animais_aliq_senar AS senar, c.funrural_animais_dia_venc AS dia, c.tipo_pessoa
          INTO v_cfg
          FROM public.tenant_config_fiscal c WHERE c.tenant_id = p_tenant_id;
        IF FOUND AND coalesce(v_cfg.retem, false) AND coalesce(v_cfg.tipo_pessoa, '') = 'PJ' THEN
            SELECT p.produtor_rural, p.tipo_pessoa, p.funrural_retem INTO v_pf
              FROM public.parceiros p WHERE p.id = v_forn AND p.tenant_id = p_tenant_id;
            IF coalesce(v_pf.produtor_rural, false) AND coalesce(v_pf.tipo_pessoa, '') = 'PF'
               AND v_pf.funrural_retem IS DISTINCT FROM false THEN
                v_ret_aplica := true;
            END IF;
        END IF;
        IF v_ret_aplica AND coalesce((p_lote->>'funrural_zerar')::boolean, false) THEN
            v_ret_motivo := btrim(coalesce(p_lote->>'funrural_motivo', ''));
            IF length(v_ret_motivo) < 5 THEN
                RAISE EXCEPTION 'FUNRURAL_MOTIVO: informe o motivo (mínimo 5 letras) para não reter o Funrural nesta compra.' USING ERRCODE = 'P0001';
            END IF;
            v_ret_aplica := false;
        ELSE
            v_ret_motivo := NULL;
        END IF;
        IF v_ret_aplica THEN
            v_ret_base := greatest(coalesce(nullif(p_lote->>'valor_total', '')::numeric, 0)
                                   - coalesce(nullif(p_lote->>'valor_desconto', '')::numeric, 0), 0);
            v_ret_inss := round(v_ret_base * v_cfg.inss / 100, 2);
            v_ret_senar := round(v_ret_base * v_cfg.senar / 100, 2);
            v_ret_total := v_ret_inss + v_ret_senar;
            IF v_ret_total > 0 THEN
                SELECT coalesce(sum(c.valor_total), 0), max(t.o) INTO v_vend_total, v_vend_ult
                  FROM jsonb_array_elements(p_contas) WITH ORDINALITY AS t(e, o),
                       LATERAL jsonb_to_record(t.e) AS c(fornecedor_id uuid, valor_total numeric, parcela_num int)
                 WHERE c.fornecedor_id = v_forn AND c.parcela_num IS NOT NULL;
                IF v_vend_total <= v_ret_total THEN
                    RAISE EXCEPTION 'FUNRURAL_VALOR: a retenção (R$ %) não cabe nas parcelas do vendedor (R$ %). Zere a retenção desta compra informando o motivo.',
                        v_ret_total, v_vend_total USING ERRCODE = 'P0001';
                END IF;
                FOR v_elem, v_ord IN SELECT t.e, t.o FROM jsonb_array_elements(p_contas) WITH ORDINALITY AS t(e, o) LOOP
                    IF nullif(v_elem->>'fornecedor_id', '')::uuid IS NOT DISTINCT FROM v_forn
                       AND nullif(v_elem->>'parcela_num', '') IS NOT NULL THEN
                        IF v_ord = v_vend_ult THEN
                            v_novo := (v_vend_total - v_ret_total) - v_acum;
                        ELSE
                            v_novo := round((v_elem->>'valor_total')::numeric * (v_vend_total - v_ret_total) / v_vend_total, 2);
                            v_acum := v_acum + v_novo;
                        END IF;
                        IF v_novo <= 0 THEN
                            RAISE EXCEPTION 'FUNRURAL_VALOR: a retenção deixaria uma parcela do vendedor sem valor. Zere a retenção desta compra informando o motivo.' USING ERRCODE = 'P0001';
                        END IF;
                        v_elem := jsonb_set(v_elem, '{valor_total}', to_jsonb(v_novo));
                    END IF;
                    v_novas := v_novas || jsonb_build_array(v_elem);
                END LOOP;
                p_contas := v_novas;
            END IF;
        END IF;
        UPDATE public.lotes_compra
           SET funrural_retido = v_ret_total, funrural_motivo_zerado = v_ret_motivo
         WHERE id = v_lote_id AND tenant_id = p_tenant_id;
    END IF;

    -- Contas a pagar (parcelas do vendedor + frete FOB), já vinculadas à compra
    -- CPA-04: o servidor confere o que o navegador calculou (parcelas e custo por animal).
    IF jsonb_array_length(p_contas) > 0 AND lower(coalesce(p_lote->>'forma_pagamento', '')) <> 'troca' THEN
        v_devido := greatest(coalesce(nullif(p_lote->>'valor_total', '')::numeric, 0)
                             - coalesce(nullif(p_lote->>'valor_desconto', '')::numeric, 0), 0)
                    + CASE WHEN upper(coalesce(p_lote->>'frete_por_conta', '')) = 'FOB'
                           THEN coalesce(nullif(p_lote->>'valor_frete', '')::numeric, 0) ELSE 0 END
                    + coalesce(nullif(p_lote->>'comissao_corretor', '')::numeric, 0);
        SELECT coalesce(sum(c.valor_total), 0) + coalesce(v_ret_total, 0) INTO v_soma
          FROM jsonb_to_recordset(p_contas) AS c(valor_total numeric);
        IF abs(v_soma - v_devido) > 0.05 THEN
            RAISE EXCEPTION 'As parcelas (R$ %) não fecham com o valor da compra (R$ %).', round(v_soma, 2), round(v_devido, 2)
                USING ERRCODE = 'P0001';
        END IF;
        SELECT coalesce(sum(a.valor_compra), 0), count(*) FILTER (WHERE a.valor_compra IS NOT NULL) INTO v_soma_an, v_n_vc
          FROM jsonb_to_recordset(p_animais) AS a(valor_compra numeric);
        IF v_n_vc = v_qtd AND abs(v_soma_an - v_devido) > 0.05 * v_qtd THEN
            RAISE EXCEPTION 'O custo por animal (soma R$ %) não fecha com o custo da compra (R$ %).', round(v_soma_an, 2), round(v_devido, 2)
                USING ERRCODE = 'P0001';
        END IF;
    END IF;
    IF jsonb_array_length(p_contas) > 0 THEN
        IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_contas) AS c(valor_total numeric, data_vencimento date)
                    WHERE c.valor_total IS NULL OR c.valor_total <= 0 OR c.data_vencimento IS NULL) THEN
            RAISE EXCEPTION 'Conta a pagar com valor ou vencimento inválido.';
        END IF;
        -- PCT-15 (INT-07/VIVO-03): o título nasce com o lote de destino, a data de emissão (= data da compra), o
        -- documento (NF), o centro de custo e, nas parcelas do vendedor, o número da parcela e o grupo (= a compra).
        INSERT INTO public.contas_pagar
            (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status, compra_id,
             categoria_id, lote_id, data_emissao, documento, centro_custo, parcela_num, parcela_total, grupo_parcelas)
        SELECT p_tenant_id, c.fazenda_id, c.fornecedor_id, c.descricao, c.valor_total, c.data_vencimento,
               'PENDENTE', v_lote_id,
               -- parcelas do vendedor, frete e comissão são custo de aquisição do gado
               public.fn_categoria_financeira(p_tenant_id, 'Compra de Animais', '#0ea5e9'),
               v_lote_dest, v_data_compra, v_nf, 'bovinocultura',
               c.parcela_num, c.parcela_total,
               CASE WHEN c.parcela_total IS NOT NULL THEN v_lote_id END
          FROM jsonb_to_recordset(p_contas) AS c(
                fazenda_id uuid, fornecedor_id uuid, descricao text, valor_total numeric, data_vencimento date,
                parcela_num int, parcela_total int);
        GET DIAGNOSTICS v_n_contas = ROW_COUNT;

        -- PCT-25c: títulos da retenção (obrigação do comprador com a Receita), no dia configurado do mês seguinte
        IF v_ret_total > 0 THEN
            v_fazenda_ret := nullif(p_lote->>'fazenda_id', '')::uuid;
            v_venc_ret := (date_trunc('month', v_data_compra) + interval '1 month'
                           + make_interval(days => least(greatest(coalesce(v_cfg.dia, 20), 1), 28) - 1))::date;
            INSERT INTO public.contas_pagar
                (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status, compra_id,
                 categoria_id, lote_id, data_emissao, documento, centro_custo)
            SELECT p_tenant_id, v_fazenda_ret, NULL, t.descricao, t.valor, v_venc_ret, 'PENDENTE', v_lote_id,
                   public.fn_categoria_financeira(p_tenant_id, 'Funrural e SENAR'),
                   v_lote_dest, v_data_compra, v_nf, 'bovinocultura'
              FROM (VALUES
                      ('Funrural INSS/RAT retido - compra de gado' || coalesce(' NF ' || v_nf, '') || ' (recolher à Receita)', v_ret_inss),
                      ('SENAR retido - compra de gado' || coalesce(' NF ' || v_nf, '') || ' (recolher)', v_ret_senar)
                   ) AS t(descricao, valor)
             WHERE t.valor > 0;
        END IF;
    END IF;

    UPDATE public.lotes_compra SET nota_entrada_propria = v_nota_propria
     WHERE id = v_lote_id AND tenant_id = p_tenant_id;

    RETURN jsonb_build_object(
        'lote_id', v_lote_id,
        'nota_entrada_id', v_nota_id,
        'animais', v_n_animais,
        'pesagens', v_n_pes,
        'contas', v_n_contas,
        'funrural_retido', v_ret_total,
        'lote_destino_atualizado', v_lote_dest IS NOT NULL
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.rpc_importar_animais(p_tenant_id uuid, p_fazenda_id uuid, p_linhas jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_hoje    date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_n       int;
    v_erros   jsonb;
    v_vagas   jsonb;
    v_imp     int := 0;
    v_id      uuid;
    v_faz     uuid;
    v_cat     text;
    v_recalc  int := 0;
    v_created timestamptz;
    v_pasto   uuid;
    v_ent     date;
    v_mov     date;
    v_sem_pasto int := 0;
    r         record;
    v_esp     text := coalesce(nullif(p_linhas->0->>'especie_id', ''), 'bovino');
    v_apt     text;
    v_matriz  int;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_animais', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para importar animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;
    IF p_fazenda_id IS NULL THEN
        RAISE EXCEPTION 'Selecione uma fazenda para importar os animais.' USING ERRCODE = 'P0001';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.fazendas f WHERE f.id = p_fazenda_id AND f.tenant_id = p_tenant_id) THEN
        RAISE EXCEPTION 'Fazenda inválida para este usuário.' USING ERRCODE = 'P0001';
    END IF;
    IF p_linhas IS NULL OR jsonb_typeof(p_linhas) <> 'array' OR jsonb_array_length(p_linhas) = 0 THEN
        RAISE EXCEPTION 'Nenhuma linha para importar.' USING ERRCODE = 'P0001';
    END IF;
    v_n := jsonb_array_length(p_linhas);
    IF v_n > 500 THEN
        RAISE EXCEPTION 'Envie no máximo 500 linhas por chamada (recebidas: %).', v_n USING ERRCODE = 'P0001';
    END IF;

    -- uma criação por envio
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_linhas) x WHERE coalesce(nullif(x->>'especie_id', ''), 'bovino') <> v_esp) THEN
        RAISE EXCEPTION 'Importe uma criação de cada vez.' USING ERRCODE = 'P0001';
    END IF;
    v_apt := coalesce(nullif(p_linhas->0->>'aptidao_id', ''), 'corte');
    SELECT CASE WHEN v_esp = 'bovino' THEN public.fn_pecuaria_parametro(p_tenant_id, 'idadeVaca', 6, 120, 36, p_fazenda_id)::int
                ELSE e.matriz_idade_meses END INTO v_matriz
      FROM public.especies e WHERE e.id = v_esp;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Criação desconhecida: %.', v_esp USING ERRCODE = 'P0001';
    END IF;

    -- ── Passo 1: valida tudo sem gravar ────────────────────────────────────────
    WITH l AS (
        SELECT x.*, count(*) OVER (PARTITION BY upper(btrim(x.brinco))) AS repetido
          FROM jsonb_to_recordset(p_linhas) AS x(
                linha int, brinco text, brinco_eletronico text, sexo text, raca text,
                data_nascimento date, peso_atual numeric, data_pesagem date, categoria text,
                lote_id uuid, pasto_id uuid, mae_brinco text, pai_brinco text, origem text,
                valor_compra numeric, observacao text, data_entrada date, castrado text,
                nome text, finalidade text, pelagem text, id_oficial text, status text)
    ), e AS (
        SELECT l.linha, l.brinco, 'Brinco obrigatório.' AS erro
          FROM l WHERE nullif(btrim(l.brinco), '') IS NULL
        UNION ALL
        SELECT l.linha, l.brinco, 'Brinco muito longo (máximo 40 caracteres).'
          FROM l WHERE length(btrim(l.brinco)) > 40
        UNION ALL
        SELECT l.linha, l.brinco, 'Brinco repetido neste lote de linhas.'
          FROM l WHERE nullif(btrim(l.brinco), '') IS NOT NULL AND l.repetido > 1
        UNION ALL
        SELECT l.linha, l.brinco, 'Já existe um animal vivo com este brinco nesta fazenda.'
          FROM l WHERE nullif(btrim(l.brinco), '') IS NOT NULL
           AND EXISTS (SELECT 1 FROM public.animais a
                        WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
                          /*pct13-brinco*/ AND a.fazenda_id IS NOT DISTINCT FROM p_fazenda_id
                          AND a.status IN ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO', 'A_CHEGAR')
                          AND upper(btrim(a.brinco)) = upper(btrim(l.brinco)))
        UNION ALL
        SELECT l.linha, l.brinco, 'Sexo inválido (use M ou F).'
          FROM l WHERE l.sexo IS NULL OR upper(btrim(l.sexo)) NOT IN ('M', 'F')
        UNION ALL
        SELECT l.linha, l.brinco, 'Raça obrigatória.'
          FROM l WHERE nullif(btrim(l.raca), '') IS NULL
        UNION ALL
        SELECT l.linha, l.brinco, 'Data de nascimento no futuro.'
          FROM l WHERE l.data_nascimento > v_hoje
        UNION ALL
        SELECT l.linha, l.brinco, 'Peso fora da faixa aceita (' || (SELECT replace(trim_scale(e.pesagem_min_kg)::text, '.', ',') FROM public.especies e WHERE e.id = v_esp) || ' a 1500 kg).'
          FROM l WHERE l.peso_atual IS NOT NULL AND (l.peso_atual < (SELECT e.pesagem_min_kg FROM public.especies e WHERE e.id = v_esp) OR l.peso_atual > 1500)
        UNION ALL
        SELECT l.linha, l.brinco, 'Data da pesagem no futuro.'
          FROM l WHERE l.data_pesagem > v_hoje
        UNION ALL
        SELECT l.linha, l.brinco, 'Data de entrada no futuro.'
          FROM l WHERE l.data_entrada > v_hoje
        UNION ALL
        SELECT l.linha, l.brinco, 'Data de entrada anterior ao nascimento.'
          FROM l WHERE l.data_entrada IS NOT NULL AND l.data_nascimento IS NOT NULL
           AND l.data_entrada < l.data_nascimento
        UNION ALL
        SELECT l.linha, l.brinco, 'Data da pesagem anterior à data de entrada.'
          FROM l WHERE l.data_entrada IS NOT NULL AND l.data_pesagem IS NOT NULL
           AND l.data_pesagem < l.data_entrada
        UNION ALL
        SELECT l.linha, l.brinco, 'Fêmea não pode ser marcada como castrada.'
          FROM l WHERE upper(btrim(coalesce(l.castrado, ''))) IN ('S', 'SIM', '1', 'TRUE')
           AND upper(btrim(coalesce(l.sexo, ''))) = 'F'
        UNION ALL
        SELECT l.linha, l.brinco, 'Data da pesagem anterior ao nascimento.'
          FROM l WHERE l.data_pesagem IS NOT NULL AND l.data_nascimento IS NOT NULL
           AND l.data_pesagem < l.data_nascimento
        UNION ALL
        SELECT l.linha, l.brinco, 'Valor de compra negativo.'
          FROM l WHERE l.valor_compra < 0
        UNION ALL
        SELECT l.linha, l.brinco, 'Brinco eletrônico (RFID) deve ter 15 dígitos.'
          FROM l WHERE nullif(btrim(l.brinco_eletronico), '') IS NOT NULL
           AND length(regexp_replace(l.brinco_eletronico, '\D', '', 'g')) <> 15
        UNION ALL
        SELECT l.linha, l.brinco, 'Brinco eletrônico (RFID) repetido neste lote de linhas.'
          FROM l WHERE length(regexp_replace(coalesce(l.brinco_eletronico, ''), '\D', '', 'g')) = 15
           AND (SELECT count(*) FROM l l2
                 WHERE regexp_replace(coalesce(l2.brinco_eletronico, ''), '\D', '', 'g')
                     = regexp_replace(l.brinco_eletronico, '\D', '', 'g')) > 1
        UNION ALL
        SELECT l.linha, l.brinco, 'Já existe um animal com este brinco eletrônico (RFID) no rebanho.'
          FROM l WHERE length(regexp_replace(coalesce(l.brinco_eletronico, ''), '\D', '', 'g')) = 15
           AND EXISTS (SELECT 1 FROM public.animais a
                        WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
                          AND regexp_replace(coalesce(a.brinco_eletronico, ''), '\D', '', 'g')
                            = regexp_replace(l.brinco_eletronico, '\D', '', 'g'))
        UNION ALL
        SELECT l.linha, l.brinco, 'Lote não encontrado, encerrado ou de outra fazenda.'
          FROM l WHERE l.lote_id IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM public.lotes lt
                            WHERE lt.id = l.lote_id AND lt.tenant_id = p_tenant_id AND lt.deleted_at IS NULL
                              AND upper(coalesce(lt.status, 'ATIVO')) IN ('ATIVO', 'PENDENTE')
                              AND (lt.fazenda_id IS NULL OR lt.fazenda_id = p_fazenda_id))
        UNION ALL
        SELECT l.linha, l.brinco, 'Status inválido (use ATIVO ou QUARENTENA).'
          FROM l WHERE nullif(btrim(l.status), '') IS NOT NULL AND upper(btrim(l.status)) NOT IN ('ATIVO', 'QUARENTENA')
        UNION ALL
        SELECT l.linha, l.brinco, 'Número oficial repetido neste lote de linhas.'
          FROM l WHERE nullif(btrim(l.id_oficial), '') IS NOT NULL
           AND (SELECT count(*) FROM l l2 WHERE btrim(l2.id_oficial) = btrim(l.id_oficial)) > 1
        UNION ALL
        SELECT l.linha, l.brinco, 'Já existe um animal com este número oficial no rebanho.'
          FROM l WHERE nullif(btrim(l.id_oficial), '') IS NOT NULL
           AND EXISTS (SELECT 1 FROM public.animais a
                        WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL AND btrim(a.id_oficial) = btrim(l.id_oficial))
        UNION ALL
        SELECT l.linha, l.brinco, 'O lote aceita apenas ' || CASE WHEN upper(lt.sexo_permitido) = 'MACHO' THEN 'machos' ELSE 'fêmeas' END || '.'
          FROM l JOIN public.lotes lt ON lt.id = l.lote_id AND lt.tenant_id = p_tenant_id
         WHERE upper(coalesce(lt.sexo_permitido, 'MISTO')) IN ('MACHO', 'FEMEA')
           AND upper(left(lt.sexo_permitido, 1)) <> upper(left(btrim(coalesce(l.sexo, '')), 1))
           AND NOT (nullif(btrim(l.mae_brinco), '') IS NOT NULL AND l.data_nascimento IS NOT NULL /*lote2-ao-pe*/
                    AND l.data_nascimento > (now() AT TIME ZONE 'America/Sao_Paulo')::date - interval '8 months')
        UNION ALL
        SELECT l.linha, l.brinco, 'Capacidade do lote excedida (' || lt.capacidade || ' cabeças).'
          FROM l JOIN public.lotes lt ON lt.id = l.lote_id AND lt.tenant_id = p_tenant_id
         WHERE coalesce(lt.capacidade, 0) > 0
           AND (SELECT count(*) FROM public.animais a
                 WHERE a.tenant_id = p_tenant_id AND a.lote_id = lt.id AND a.deleted_at IS NULL
                   AND a.status NOT IN ('ABATIDO', 'MORTO', 'VENDIDO'))
             + (SELECT count(*) FROM l l2 WHERE l2.lote_id = lt.id) > lt.capacidade
        UNION ALL
        SELECT l.linha, l.brinco, 'O lote exige número oficial ou brinco eletrônico.'
          FROM l JOIN public.lotes lt ON lt.id = l.lote_id AND lt.tenant_id = p_tenant_id
         WHERE coalesce(lt.exige_rastreabilidade, false)
           AND nullif(btrim(l.brinco_eletronico), '') IS NULL AND nullif(btrim(l.id_oficial), '') IS NULL
        UNION ALL
        SELECT l.linha, l.brinco, 'Pasto não encontrado ou de outra fazenda.'
          FROM l WHERE l.pasto_id IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM public.pastos ps
                            WHERE ps.id = l.pasto_id AND ps.tenant_id = p_tenant_id AND ps.deleted_at IS NULL
                              AND (ps.fazenda_id IS NULL OR ps.fazenda_id = p_fazenda_id))
    )
    SELECT coalesce(jsonb_agg(jsonb_build_object('linha', e.linha, 'brinco', e.brinco, 'erro', e.erro)
                              ORDER BY e.linha), '[]'::jsonb)
      INTO v_erros
      FROM e;

    IF jsonb_array_length(v_erros) > 0 THEN
        RETURN jsonb_build_object('ok', false, 'importados', 0, 'erros', v_erros);
    END IF;

    -- ── Limite do plano ────────────────────────────────────────────────────────
    v_vagas := public.fn_animais_vagas(p_tenant_id, v_esp);
    IF v_vagas->>'incluida' = 'false' THEN
        RAISE EXCEPTION 'O seu plano não inclui a criação "%". Fale com o suporte.', v_vagas->>'nome' USING ERRCODE = 'P0001';
    END IF;
    IF v_vagas ? 'vagas' AND (v_vagas->>'vagas')::int < v_n THEN
        RETURN jsonb_build_object(
            'ok', false,
            'importados', 0,
            'codigo', 'LIMITE_PLANO',
            'limite', (v_vagas->>'limite')::int,
            'usados', (v_vagas->>'usados')::int,
            'vagas', (v_vagas->>'vagas')::int,
            'erros', '[]'::jsonb
        );
    END IF;

    -- ── Passo 2: grava ─────────────────────────────────────────────────────────
    FOR r IN
        SELECT x.*
          FROM jsonb_to_recordset(p_linhas) AS x(
                linha int, brinco text, brinco_eletronico text, sexo text, raca text,
                data_nascimento date, peso_atual numeric, data_pesagem date, categoria text,
                lote_id uuid, pasto_id uuid, mae_brinco text, pai_brinco text, origem text,
                valor_compra numeric, observacao text, data_entrada date, castrado text,
                nome text, finalidade text, pelagem text, id_oficial text, status text, categoria_fixa boolean, implantacao boolean)
         ORDER BY x.linha
    LOOP
        BEGIN
            v_created := now(); /*pct20-entrada: created_at não é mais falsificado*/
            -- sem pasto na planilha o animal vai para o pasto do lote, se ele puder receber animais
            v_pasto := r.pasto_id;
            IF v_pasto IS NULL AND r.lote_id IS NOT NULL THEN
                SELECT ps.id INTO v_pasto
                  FROM public.lotes lt JOIN public.pastos ps ON ps.id = lt.pasto_id
                 WHERE lt.id = r.lote_id AND lt.tenant_id = p_tenant_id AND ps.tenant_id = p_tenant_id AND ps.deleted_at IS NULL
                   AND (ps.fazenda_id IS NULL OR ps.fazenda_id = p_fazenda_id)
                   AND ps.status IS DISTINCT FROM 'em_reforma'
                   AND coalesce(public.pasto_carencia_fim(ps.data_ultima_fertilizacao, ps.carencia_ate,
                            coalesce(ps.adubacao_carencia_dias, public.fn_carencia_adubacao_dias(ps.tenant_id))), v_hoje) <= v_hoje;
                IF v_pasto IS NULL AND EXISTS (SELECT 1 FROM public.lotes lt WHERE lt.id = r.lote_id AND lt.pasto_id IS NOT NULL) THEN
                    v_sem_pasto := v_sem_pasto + 1;
                END IF;
            END IF;

            INSERT INTO public.animais
                (tenant_id, fazenda_id, lote_id, pasto_id, brinco, brinco_eletronico, sexo, raca,
                 data_nascimento, peso_inicial, peso_atual, categoria, categoria_manual,
                 mae_brinco, pai_brinco, origem, valor_compra, observacao, status,
                 especie_id, aptidao_id, created_at, data_entrada, castrado,
                 nome, finalidade, pelagem, id_oficial, implantacao, implantacao_em)
            VALUES
                (p_tenant_id, p_fazenda_id, r.lote_id, v_pasto, btrim(r.brinco),
                 nullif(btrim(r.brinco_eletronico), ''), upper(btrim(r.sexo)), btrim(r.raca),
                 r.data_nascimento, r.peso_atual, r.peso_atual,
                 nullif(btrim(r.categoria), ''),
                 nullif(btrim(r.categoria), '') IS NOT NULL
                 AND (coalesce(r.categoria_fixa, false)
                      OR NOT public.fn_categoria_calculavel(v_esp, r.categoria)
                      OR (btrim(r.categoria) IN (SELECT ec.nome FROM public.especies_categorias ec WHERE ec.especie_id = v_esp AND ec.papel IN ('reprodutor', 'matriz'))
                          AND (r.data_nascimento IS NULL OR r.data_nascimento < (v_hoje - interval '12 months')::date))
                      OR (btrim(r.categoria) IN (SELECT ec.nome FROM public.especies_categorias ec WHERE ec.especie_id = v_esp AND ec.papel = 'jovem_femea')
                          AND r.data_nascimento < (v_hoje - make_interval(months => v_matriz))::date)),
                 nullif(btrim(r.mae_brinco), ''), nullif(btrim(r.pai_brinco), ''),
                 CASE
                   WHEN upper(coalesce(r.origem, '')) ~ '^(COMPRA|COMPRADO)' THEN 'Comprado'
                   WHEN upper(coalesce(r.origem, '')) ~ '^(NASC|CRIA)' THEN 'Nascido'
                   WHEN upper(coalesce(r.origem, '')) ~ '^DOA' THEN 'Doação'
                   ELSE 'Outro'
                 END, r.valor_compra,
                 nullif(btrim(r.observacao), ''), coalesce(nullif(upper(btrim(r.status)), ''), 'ATIVO'), v_esp, v_apt, v_created,
                 coalesce(r.data_entrada,
                          CASE WHEN upper(coalesce(r.origem, '')) LIKE 'NASC%' THEN r.data_nascimento END,
                          r.data_pesagem, v_hoje),
                 upper(btrim(coalesce(r.castrado, ''))) IN ('S', 'SIM', '1', 'TRUE'),
                 nullif(btrim(r.nome), ''), nullif(btrim(r.finalidade), ''), nullif(btrim(r.pelagem), ''),
                 nullif(btrim(r.id_oficial), ''), coalesce(r.implantacao, false), CASE WHEN r.implantacao THEN v_hoje END)
            RETURNING id, fazenda_id, categoria, data_entrada INTO v_id, v_faz, v_cat, v_ent;
            IF nullif(btrim(r.categoria), '') IS NOT NULL AND v_cat IS DISTINCT FROM btrim(r.categoria) THEN
                v_recalc := v_recalc + 1;
            END IF;

            -- Histórico de movimentação e ocupação do pasto (antes a importação não deixava rastro)
            IF r.lote_id IS NOT NULL THEN
                -- no lote desde a entrada na fazenda (ou desde a abertura do lote, se ele é mais novo que o animal)
                SELECT least(v_hoje, greatest(v_ent, lt.data_inicio)) INTO v_mov FROM public.lotes lt WHERE lt.id = r.lote_id;
                INSERT INTO public.historico_movimentacao_animal
                    (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id, data_movimentacao,
                     motivo, requer_gta, gta_confirmada, user_id, fazenda_origem_id)
                VALUES (p_tenant_id, v_faz, v_id, NULL, r.lote_id,
                        CASE WHEN coalesce(v_mov, v_hoje) >= v_hoje THEN now() ELSE (v_mov + time '12:00') AT TIME ZONE 'America/Sao_Paulo' END,
                        'Importação de rebanho',
                        false, false, auth.uid(), NULL);
            END IF;
            IF v_pasto IS NOT NULL THEN
                INSERT INTO public.pasto_movimentacoes
                    (tenant_id, fazenda_id, animal_id, pasto_origem_id, pasto_destino_id, data_entrada, motivo, user_id)
                VALUES (p_tenant_id, v_faz, v_id, NULL, v_pasto, v_hoje, 'Importação de rebanho', auth.uid());
            END IF;

            IF r.peso_atual IS NOT NULL THEN
                INSERT INTO public.pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, tipo, observacao)
                VALUES (p_tenant_id, v_faz, v_id, r.peso_atual, coalesce(r.data_pesagem, v_hoje), 'ENTRADA',
                        'Pesagem inicial — importação de rebanho');
            END IF;

            v_imp := v_imp + 1;
        EXCEPTION WHEN OTHERS THEN
            RAISE EXCEPTION 'Linha % (brinco %): %', r.linha, r.brinco, SQLERRM USING ERRCODE = 'P0001';
        END;
    END LOOP;

    RETURN jsonb_build_object('ok', true, 'importados', v_imp, 'categorias_ajustadas', v_recalc, 'sem_pasto_do_lote', v_sem_pasto, 'erros', '[]'::jsonb);
END;
$function$;

CREATE OR REPLACE FUNCTION public.rpc_importar_pesagens(p_tenant_id uuid, p_fazenda_id uuid, p_linhas jsonb, p_so_validar boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_hoje  date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_n     int;
    v_erros jsonb := '[]'::jsonb;
    v_imp   int := 0;
    v_ja    int := 0;
    v_prontas jsonb;
    r       record;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_pesagem', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para lançar pesagens.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;
    IF p_fazenda_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.fazendas f WHERE f.id = p_fazenda_id AND f.tenant_id = p_tenant_id) THEN
        RAISE EXCEPTION 'Selecione uma fazenda válida para importar as pesagens.' USING ERRCODE = 'P0001';
    END IF;
    IF p_linhas IS NULL OR jsonb_typeof(p_linhas) <> 'array' OR jsonb_array_length(p_linhas) = 0 THEN
        RAISE EXCEPTION 'Nenhuma linha para importar.' USING ERRCODE = 'P0001';
    END IF;
    v_n := jsonb_array_length(p_linhas);
    IF v_n > 1000 THEN
        RAISE EXCEPTION 'Envie no máximo 1000 linhas por chamada (recebidas: %).', v_n USING ERRCODE = 'P0001';
    END IF;

    -- Uma leitura só do rebanho da fazenda para todas as linhas. Procurar animal por animal relia o rebanho inteiro a
    -- cada linha e 60 pesagens passavam do limite de tempo.
    WITH l AS MATERIALIZED (
        SELECT x.linha, x.brinco, x.rfid, x.data_pesagem, x.peso, x.jejum,
               upper(nullif(btrim(x.brinco), '')) AS b, regexp_replace(coalesce(x.rfid, ''), '\D', '', 'g') AS chip
          FROM jsonb_to_recordset(p_linhas)
            AS x(linha int, brinco text, rfid text, data_pesagem date, peso numeric, jejum text)
    ), reb AS MATERIALIZED (
        SELECT a.id, upper(btrim(a.brinco)) AS b, regexp_replace(coalesce(a.brinco_eletronico, ''), '\D', '', 'g') AS chip,
               a.status IN ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO') AS vivo, a.created_at, e.pesagem_min_kg AS minimo
          FROM public.animais a JOIN public.especies e ON e.id = a.especie_id
         WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL AND a.fazenda_id = p_fazenda_id
    ), por_brinco AS (
        SELECT DISTINCT ON (reb.b) reb.b, reb.id, reb.minimo FROM reb WHERE reb.b IN (SELECT l.b FROM l)
         ORDER BY reb.b, reb.vivo DESC, reb.created_at DESC
    ), por_chip AS (
        SELECT DISTINCT ON (reb.chip) reb.chip, reb.id, reb.minimo FROM reb WHERE length(reb.chip) >= 15 ORDER BY reb.chip, reb.vivo DESC, reb.created_at DESC
    ), achado AS (
        SELECT l.*, CASE WHEN l.b IS NOT NULL THEN pb.id ELSE pc.id END AS animal_id,
               CASE WHEN l.b IS NOT NULL THEN pb.minimo ELSE pc.minimo END AS minimo
          FROM l LEFT JOIN por_brinco pb ON pb.b = l.b LEFT JOIN por_chip pc ON l.b IS NULL AND pc.chip = l.chip
    ), conferido AS (
        SELECT c.*, g.id AS gravada, g.peso AS peso_gravado,
               count(*) OVER (PARTITION BY c.animal_id, c.data_pesagem) AS vezes
          FROM achado c
          LEFT JOIN public.pesagens g ON g.tenant_id = p_tenant_id AND g.animal_id = c.animal_id
                                     AND g.data_pesagem = c.data_pesagem AND g.deleted_at IS NULL
    ), veredito AS (
        SELECT c.*,
               CASE WHEN c.animal_id IS NULL THEN 'Animal não encontrado nesta fazenda (informe brinco ou chip).'
                    WHEN c.peso IS NULL OR c.peso < c.minimo OR c.peso > 1500
                    THEN 'Peso fora da faixa aceita (' || replace(trim_scale(c.minimo)::text, '.', ',') || ' a 1500 kg).'
                    WHEN c.data_pesagem IS NULL OR c.data_pesagem > v_hoje THEN 'Data da pesagem ausente ou no futuro.'
                    WHEN c.vezes > 1 THEN 'Este animal aparece mais de uma vez na planilha com a mesma data.'
                    WHEN c.gravada IS NOT NULL AND c.peso_gravado IS DISTINCT FROM c.peso
                    THEN 'Este animal já tem pesagem nesta data com outro peso (' || replace(trim_scale(c.peso_gravado)::text, '.', ',') || ' kg).'
               END AS erro
          FROM conferido c
    )
    SELECT coalesce(jsonb_agg(jsonb_build_object('linha', v.linha, 'brinco', coalesce(v.brinco, v.rfid), 'erro', v.erro) ORDER BY v.linha)
                    FILTER (WHERE v.erro IS NOT NULL), '[]'::jsonb),
           coalesce(jsonb_agg(jsonb_build_object('linha', v.linha, 'brinco', coalesce(v.brinco, v.rfid), 'animal_id', v.animal_id,
                                                 'data', v.data_pesagem, 'peso', v.peso,
                                                 'jejum', upper(btrim(coalesce(v.jejum, ''))) IN ('S', 'SIM', '1', 'TRUE')) ORDER BY v.linha)
                    FILTER (WHERE v.erro IS NULL AND v.gravada IS NULL), '[]'::jsonb),
           -- a mesma pesagem já gravada: reenviar a planilha depois de uma queda não é erro
           count(*) FILTER (WHERE v.erro IS NULL AND v.gravada IS NOT NULL)
      INTO v_erros, v_prontas, v_ja
      FROM veredito v;

    IF p_so_validar THEN
        RETURN jsonb_build_object('ok', jsonb_array_length(v_erros) = 0, 'importados', 0, 'ja_existiam', v_ja, 'erros', v_erros);
    END IF;

    IF jsonb_array_length(v_erros) = 0 THEN
        FOR r IN SELECT * FROM jsonb_to_recordset(v_prontas)
              AS x(linha int, brinco text, animal_id uuid, data date, peso numeric, jejum boolean) ORDER BY x.linha
        LOOP
            BEGIN
                INSERT INTO public.pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao, em_jejum, origem)
                VALUES (p_tenant_id, p_fazenda_id, r.animal_id, r.peso, r.data, 'Pesagem histórica — importação', r.jejum, 'IMPORTACAO');
                v_imp := v_imp + 1;
            EXCEPTION
                WHEN query_canceled THEN RAISE;
                WHEN OTHERS THEN
                    v_erros := v_erros || jsonb_build_object('linha', r.linha, 'brinco', r.brinco, 'erro', SQLERRM);
            END;
        END LOOP;
    END IF;

    IF jsonb_array_length(v_erros) > 0 THEN
        -- tudo ou nada em cada chamada: o erro desfaz as linhas boas gravadas até aqui
        RAISE EXCEPTION 'IMPORTACAO_PESAGENS: %', v_erros::text USING ERRCODE = 'P0001';
    END IF;
    RETURN jsonb_build_object('ok', true, 'importados', v_imp, 'ja_existiam', v_ja, 'erros', '[]'::jsonb);
END;
$function$;

-- ganho diário impossível: 3 kg vale para animal grande; ovelha e cabra usam o máximo delas
CREATE OR REPLACE FUNCTION public.fn_gmd_pares(p_tenant uuid, p_animal_ids uuid[], p_janela_dias integer DEFAULT NULL::integer, p_min_intervalo integer DEFAULT NULL::integer, p_data_ref date DEFAULT NULL::date)
 RETURNS TABLE(animal_id uuid, ganho_kg numeric, dias integer, data_ini date, data_fim date, tipo_ini text, descartado boolean)
 LANGUAGE sql
 STABLE
AS $function$
  WITH ref AS (
    SELECT COALESCE(p_data_ref, (now() AT TIME ZONE 'America/Sao_Paulo')::date) AS hoje
  ),
  a AS (
    SELECT an.id,
           CASE WHEN e.gmd_max_kg < 1 THEN e.gmd_max_kg ELSE 3 END AS teto,
           LEAST(GREATEST(COALESCE(p_janela_dias,
                  CASE WHEN f.configuracoes #>> '{pecuaria,gmdJanelaDias}' ~ '^[0-9]+$'
                       THEN (f.configuracoes #>> '{pecuaria,gmdJanelaDias}')::int END, 120), 30), 365) AS janela,
           LEAST(GREATEST(COALESCE(p_min_intervalo,
                  CASE WHEN f.configuracoes #>> '{pecuaria,gmdIntervaloMinimoDias}' ~ '^[0-9]+$'
                       THEN (f.configuracoes #>> '{pecuaria,gmdIntervaloMinimoDias}')::int END, 21), 1), 60) AS minimo
      FROM public.animais an
      LEFT JOIN public.fazendas f ON f.id = an.fazenda_id
      LEFT JOIN public.especies e ON e.id = an.especie_id
     WHERE an.id = ANY (p_animal_ids) AND an.tenant_id = p_tenant
  ),
  p AS (
    SELECT pe.animal_id, pe.data_pesagem AS d, pe.peso, pe.created_at, pe.tipo
      FROM public.pesagens pe
     WHERE pe.tenant_id = p_tenant AND pe.animal_id = ANY (p_animal_ids)
       AND pe.deleted_at IS NULL AND pe.peso > 0
  ),
  fim AS (
    SELECT DISTINCT ON (p.animal_id) p.animal_id, p.d, p.peso, a.janela, a.minimo, a.teto
      FROM p JOIN a ON a.id = p.animal_id CROSS JOIN ref
     WHERE p.d <= ref.hoje AND p.d >= ref.hoje - a.janela
     ORDER BY p.animal_id, p.d DESC, p.created_at DESC
  ),
  ini AS (
    SELECT DISTINCT ON (f.animal_id) f.animal_id, p.d, p.peso, p.tipo, f.d AS d_fim, f.peso AS peso_fim, f.teto
      FROM fim f
      JOIN p ON p.animal_id = f.animal_id
            AND p.d <= f.d - f.minimo
            AND p.d >= f.d - f.janela
     ORDER BY f.animal_id, p.d DESC, p.created_at DESC
  )
  SELECT i.animal_id,
         (i.peso_fim - i.peso)::numeric,
         (i.d_fim - i.d)::integer,
         i.d,
         i.d_fim,
         i.tipo::text,
         abs((i.peso_fim - i.peso) / (i.d_fim - i.d)::numeric) > i.teto
    FROM ini i
   WHERE i.d_fim > i.d
$function$;

-- cria sem data de desmama: a idade em que o custo dela passa a contar é a da criação, não os 205 dias do gado
CREATE OR REPLACE FUNCTION public.custo_animais_resumo(p_tenant_id uuid, p_animal_ids uuid[] DEFAULT NULL::uuid[], p_lote_id uuid DEFAULT NULL::uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(animal_id uuid, aquisicao numeric, nutricao numeric, sanidade numeric, reproducao numeric, estoque numeric, maquinario numeric, frete numeric, despesas numeric, total numeric, status text, lote_id uuid, e_perda boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_custom_plan'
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
                    THEN COALESCE(a.data_desmama, a.data_nascimento + CASE WHEN a.especie_id IN ('ovino', 'caprino') THEN (SELECT e.desmama_ajuste_dias FROM public.especies e WHERE e.id = a.especie_id) ELSE v_desmama END) END AS fim_cria,
               -- custo de formação (parâmetro da fazenda): entra no bezerro nascido já desmamado ou vendido.
               -- É gerencial: não altera valor_compra, DRE de resultado nem LCDPR.
               CASE WHEN lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda')
                     AND (COALESCE(a.data_desmama, a.data_nascimento + CASE WHEN a.especie_id IN ('ovino', 'caprino') THEN (SELECT e.desmama_ajuste_dias FROM public.especies e WHERE e.id = a.especie_id) ELSE v_desmama END) <= public.fn_hoje()
                          OR upper(coalesce(a.status, '')) IN ('VENDIDO', 'ABATIDO'))
                     AND a.especie_id IN ('bovino', 'bubalino') AND COALESCE(a.valor_compra, 0) <= 0  -- V-11: valor de implantação digitado substitui a formação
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
                THEN COALESCE(a.data_desmama, a.data_nascimento + CASE WHEN a.especie_id IN ('ovino', 'caprino') THEN (SELECT e.desmama_ajuste_dias FROM public.especies e WHERE e.id = a.especie_id) ELSE public.fn_pecuaria_parametro(p_tenant_id, 'diasDesmama', 90, 365, 205)::int END) END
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
    SELECT COALESCE(a.data_desmama, a.data_nascimento + CASE WHEN a.especie_id IN ('ovino', 'caprino') THEN (SELECT e.desmama_ajuste_dias FROM public.especies e WHERE e.id = a.especie_id) ELSE public.fn_pecuaria_parametro(p_tenant_id, 'diasDesmama', 90, 365, 205)::int END),
           'REPRODUCAO'::text, f.valor::numeric, 'Formação do bezerro (até a desmama)'::text, NULL::text, 'animais'::text, a.id
      FROM public.animais a
     CROSS JOIN LATERAL (SELECT public.fn_pecuaria_parametro(p_tenant_id, 'custoFormacaoBezerro', 0, 1000000, 0, a.fazenda_id) AS valor) f
     WHERE a.id = p_animal_id AND a.tenant_id = p_tenant_id AND a.deleted_at IS NULL AND a.especie_id IN ('bovino', 'bubalino') AND f.valor > 0 AND COALESCE(a.valor_compra, 0) <= 0
       AND lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda')
       AND (COALESCE(a.data_desmama, a.data_nascimento + CASE WHEN a.especie_id IN ('ovino', 'caprino') THEN (SELECT e.desmama_ajuste_dias FROM public.especies e WHERE e.id = a.especie_id) ELSE public.fn_pecuaria_parametro(p_tenant_id, 'diasDesmama', 90, 365, 205)::int END) <= public.fn_hoje()
            OR upper(coalesce(a.status, '')) IN ('VENDIDO', 'ABATIDO'))
     ORDER BY 1 DESC NULLS LAST, 2;
END
$function$;

CREATE OR REPLACE FUNCTION public.trg_sanidade_bloqueia_lactante()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_brinco text;
  v_produto text;
BEGIN
  SELECT p.nome INTO v_produto FROM public.produtos p
   WHERE p.id = NEW.produto_id AND p.tenant_id = NEW.tenant_id AND p.proibido_lactacao;
  IF NOT FOUND THEN
    RETURN NEW;
  END IF;
  SELECT m.brinco INTO v_brinco
    FROM public.animais m
   WHERE m.id = NEW.animal_id AND m.tenant_id = NEW.tenant_id
     AND EXISTS (SELECT 1 FROM public.animais c
                  WHERE c.tenant_id = m.tenant_id AND c.mae_id = m.id AND c.deleted_at IS NULL
                    AND upper(c.status) IN ('ATIVO', 'QUARENTENA') AND c.data_desmama IS NULL
                    AND c.data_nascimento > coalesce(NEW.data_aplicacao::date, (now() AT TIME ZONE 'America/Sao_Paulo')::date)
                        - least(300, (SELECT e.desmama_max_dias FROM public.especies e WHERE e.id = c.especie_id)));
  IF FOUND THEN
    RAISE EXCEPTION 'O produto "%" não pode ser usado em fêmea em lactação: o animal % está com cria ao pé.', v_produto, coalesce(v_brinco, '—')
      USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END
$function$;

-- venda por quilo: além do peso vivo, o frigorífico paga cordeiro e cabrito por quilo de carcaça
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
    v_por_arroba    boolean;
    v_por_kg        boolean;   -- carcaça paga por kg: criação de abate que não usa arroba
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
    v_contrato      uuid;
    v_dif_nota      numeric;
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
    v_por_arroba := public.fn_vende_por_arroba(v_rom.especie_id);
    v_por_kg := NOT v_por_arroba AND EXISTS (SELECT 1 FROM public.especies_categorias k WHERE k.especie_id = v_rom.especie_id AND k.papel = 'terminado');
    IF (v_base IN ('CATEGORIA', 'ANIMAL') AND NOT v_por_arroba) OR (v_base = 'CARCACA' AND NOT v_por_arroba AND NOT v_por_kg) THEN
        RAISE EXCEPTION 'Estes animais não são vendidos por arroba. Faça o acerto por peso vivo, % por cabeça ou por valor fechado.',
            CASE WHEN v_por_kg THEN 'por kg de carcaça,' ELSE '' END;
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


    -- VEN-02: contrato a termo que este embarque cumpre (o preço fixado é sugerido na tela; a nota herda o contrato).
    v_contrato := CASE WHEN p_acerto ? 'contrato_id' THEN nullif(p_acerto->>'contrato_id', '')::uuid ELSE v_rom.contrato_id END;
    IF v_contrato IS NOT NULL AND v_contrato IS DISTINCT FROM v_rom.contrato_id
       AND NOT EXISTS (SELECT 1 FROM public.contratos k WHERE k.id = v_contrato AND k.tenant_id = v_auth_tenant
                          AND k.cliente_id IS NOT NULL AND k.aprovacao = 'APROVADO' AND k.status = 'active') THEN
        RAISE EXCEPTION 'O contrato escolhido não está ativo e aprovado para venda.' USING ERRCODE = 'P0001';
    END IF;

    -- ── Valor bruto conforme a forma de apuração ─────────────────────────────
    IF v_base = 'CARCACA' THEN
        IF coalesce(v_carcaca, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o peso de carcaça total do lote (kg).';
        END IF;
        IF coalesce(v_preco, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o preço % no acerto.', CASE WHEN v_por_kg THEN 'do kg de carcaça' ELSE 'da arroba' END;
        END IF;
        v_arrobas := CASE WHEN v_por_arroba THEN v_carcaca / 15 END;
        v_bruto   := round(CASE WHEN v_por_kg THEN v_carcaca ELSE v_arrobas END * v_preco, 2);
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
        v_arrobas := CASE WHEN v_por_arroba THEN v_peso_vivo / 30 END;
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
                                'observacao', nullif(btrim(coalesce(j.observacao, '')), ''),
                                'condenado_kg', nullif(greatest(j.condenado_kg, 0), 0),
                                'condenado_motivo', nullif(btrim(coalesce(j.condenado_motivo, '')), ''))) AS classif
                   FROM jsonb_to_recordset(p_acerto->'animais') AS j(animal_id uuid, peso_carcaca_kg numeric, preco_arroba numeric,
                            acabamento text, denticao text, conformacao text, observacao text, bonificacao numeric, desconto numeric,
                            condenado_kg numeric, condenado_motivo text)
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
           acerto_em           = now(),
           contrato_id         = v_contrato
     WHERE id = p_id AND tenant_id = v_auth_tenant;

    -- A nota que saiu no embarque passa a cumprir o contrato; o volume entregue vem do acerto, não das cabeças da nota.
    IF v_contrato IS NOT NULL THEN
        UPDATE public.notas_saida SET contrato_id = v_contrato
         WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant AND status IS DISTINCT FROM 'canceled' AND contrato_id IS DISTINCT FROM v_contrato;
        PERFORM public.fn_contrato_recalcular_entrega(v_contrato);
    END IF;
    IF v_rom.contrato_id IS NOT NULL AND v_rom.contrato_id IS DISTINCT FROM v_contrato THEN
        UPDATE public.notas_saida SET contrato_id = NULL
         WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant AND contrato_id = v_rom.contrato_id;
        PERFORM public.fn_contrato_recalcular_entrega(v_rom.contrato_id);
    END IF;

    -- ROM-05: nota emitida no embarque, pelo valor estimado: mostra quanto falta (ou sobra) para o acerto.
    v_dif_nota := public.fn_romaneio_nota_diferenca(p_id);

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
        'nota_diferenca', v_dif_nota,
        'divergencia_cabecas', CASE WHEN v_cab_inf IS NOT NULL AND v_cab_inf <> v_vivos THEN v_cab_inf - v_vivos END
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_romaneio_item_nota(p_romaneio_id uuid, p_valor numeric)
 RETURNS TABLE(quantidade numeric, unidade text, base_peso text, preco_unitario numeric, descricao text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
    SELECT x.q, x.u,
           CASE WHEN x.u = '@' OR (x.u = 'kg' AND r.acerto_base = 'CARCACA') THEN 'CARCACA' WHEN x.u = 'kg' THEN 'VIVO' END,
           CASE WHEN x.u IN ('@', 'kg') AND COALESCE(r.preco_acerto, 0) > 0 THEN r.preco_acerto
                ELSE round(p_valor / GREATEST(COALESCE(r.animais_qtd, 1), 1), 2) END,
           'Animais - romaneio ' || r.codigo || ': ' || COALESCE(r.animais_qtd, 0) || ' cab.'
           || CASE WHEN x.u = '@' OR (x.u = 'kg' AND r.acerto_base = 'CARCACA')
                   THEN ', ' || round(r.peso_carcaca_kg) || ' kg de carcaça'
                        || COALESCE(', rendimento ' || round(r.rendimento_real_pct, 1) || '%', '')
                   WHEN x.u = 'kg'
                   THEN ', ' || round(r.peso_vivo_acerto_kg) || ' kg vivos'
                   ELSE '' END
      FROM public.romaneios r
     CROSS JOIN LATERAL (
        SELECT CASE
                 WHEN r.acerto_base IN ('CARCACA', 'ANIMAL', 'CATEGORIA') AND COALESCE(r.peso_carcaca_kg, 0) > 0 AND public.fn_vende_por_arroba(r.especie_id) THEN round(r.peso_carcaca_kg / 15, 3)
                 WHEN r.acerto_base = 'CARCACA' AND COALESCE(r.peso_carcaca_kg, 0) > 0 THEN r.peso_carcaca_kg
                 WHEN r.acerto_base = 'PESO_VIVO' AND COALESCE(r.peso_vivo_acerto_kg, 0) > 0 THEN r.peso_vivo_acerto_kg
                 ELSE GREATEST(COALESCE(r.animais_qtd, 1), 1)::numeric END AS q,
               CASE
                 WHEN r.acerto_base IN ('CARCACA', 'ANIMAL', 'CATEGORIA') AND COALESCE(r.peso_carcaca_kg, 0) > 0 AND public.fn_vende_por_arroba(r.especie_id) THEN '@'
                 WHEN r.acerto_base = 'CARCACA' AND COALESCE(r.peso_carcaca_kg, 0) > 0 THEN 'kg'
                 WHEN r.acerto_base = 'PESO_VIVO' AND COALESCE(r.peso_vivo_acerto_kg, 0) > 0 THEN 'kg'
                 ELSE 'cab' END AS u
     ) x
     WHERE r.id = p_romaneio_id
$function$;

-- ovelha e cabra também só saem por romaneio, mas apenas para quem cria: quem vende carneiro sem criar aqui segue como hoje
CREATE OR REPLACE FUNCTION public.registrar_nota_saida(p_nota jsonb, p_itens jsonb DEFAULT '[]'::jsonb, p_titulos jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant  uuid := (p_nota->>'tenant_id')::uuid;
    v_fazenda uuid := nullif(p_nota->>'fazenda_id', '')::uuid;
    v_num     text := nullif(trim(p_nota->>'numero_nota'), '');
    v_id      uuid;
    v_origem  text;
    v_romaneio uuid := nullif(p_nota->>'romaneio_id', '')::uuid;
    v_pedido  uuid := nullif(p_nota->>'pedido_id', '')::uuid;
    v_total_titulos numeric := 0;
    v_cred    jsonb;
    v_ped_ok  boolean := false;
    v_pedido_falhou boolean := false;
    v_n       int;
    v_rom     public.romaneios%ROWTYPE;
    v_pnum    text;
    v_cat     uuid;
    v_grupo   uuid := gen_random_uuid();
    v_q       numeric;
    v_u       text;
    v_pr      numeric;
    v_base    text;
    v_desc    text;
    -- PCT-35b (VEN-09/VEN-12)
    v_chave   text := nullif(regexp_replace(coalesce(p_nota->>'chave_acesso', ''), '\D', '', 'g'), '');
    v_cfop    text := nullif(btrim(coalesce(p_nota->>'cfop', '')), '');
    v_frete   numeric := coalesce(nullif(p_nota->>'valor_frete', '')::numeric, 0);
    v_transp  uuid := nullif(p_nota->>'transportadora_id', '')::uuid;
    v_fpc     text := nullif(p_nota->>'frete_por_conta', '');
    v_comis   uuid;
    v_pct     numeric;
    v_vcom    numeric;
    v_cbase   text;
    v_cmodo   text;
    v_venc    date;
    -- ROM-05: complemento da nota emitida no embarque
    v_compl   public.notas_saida%ROWTYPE;
    v_eh_compl boolean := false;
    v_falta   numeric;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF v_tenant IS NULL OR (v_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(v_tenant)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF NOT public.fn_pode_modulo('comercial_pedidos', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar notas de saída.' USING ERRCODE = '42501';
    END IF;
    -- Sem a RLS, tudo que vem no payload precisa ser do tenant da sessão.
    IF v_fazenda IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.fazendas f WHERE f.id = v_fazenda AND f.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Fazenda inválida para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.parceiros c WHERE c.id = (p_nota->>'cliente_id')::uuid AND c.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Cliente inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF v_romaneio IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.romaneios r WHERE r.id = v_romaneio AND r.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Romaneio inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF v_romaneio IS NOT NULL THEN
        PERFORM 1 FROM public.romaneios r WHERE r.id = v_romaneio FOR UPDATE;
        SELECT * INTO v_compl FROM public.notas_saida n
         WHERE n.tenant_id = v_tenant AND n.romaneio_id = v_romaneio AND n.status IS DISTINCT FROM 'canceled'
         ORDER BY n.created_at LIMIT 1;
        v_eh_compl := FOUND;
        IF v_eh_compl THEN
            v_falta := -COALESCE(public.fn_romaneio_nota_diferenca(v_romaneio), 0);
            IF NOT EXISTS (SELECT 1 FROM public.romaneios r WHERE r.id = v_romaneio AND r.acerto_data IS NOT NULL) OR v_falta <= 0.05 THEN
                RAISE EXCEPTION 'NOTA_REPETIDA: este romaneio já tem a nota % e não há diferença a complementar.', v_compl.numero_nota USING ERRCODE = 'P0001';
            END IF;
            IF (p_nota->>'valor_total')::numeric > v_falta + 0.05 THEN
                RAISE EXCEPTION 'O complemento é de no máximo R$ % (diferença entre o acerto e as notas já emitidas).', public.fmt_brl(v_falta) USING ERRCODE = 'P0001';
            END IF;
        ELSIF EXISTS (SELECT 1 FROM public.romaneios r WHERE r.id = v_romaneio
                         AND (r.status NOT IN ('Pendente', 'Em Trânsito', 'Concluído') OR r.tipo_destino NOT IN ('VENDA', 'ABATE'))) THEN
            RAISE EXCEPTION 'Só romaneio de venda ou abate, não cancelado, tem nota de saída.' USING ERRCODE = 'P0001';
        END IF;
    END IF;
    /*lote7*/
    IF v_romaneio IS NULL AND EXISTS (
        SELECT 1 FROM jsonb_array_elements(COALESCE(p_itens, '[]'::jsonb)) i
          LEFT JOIN public.produtos pr ON pr.id = nullif(i->>'produto_id', '')::uuid AND pr.tenant_id = v_tenant
         WHERE regexp_replace(COALESCE(nullif(i->>'ncm', ''), pr.ncm, ''), '\D', '', 'g') LIKE '0102%'
            -- VEN-03: animal cadastrado sem NCM também é gado, quando sai por cabeça ou arroba
            OR (COALESCE(nullif(i->>'ncm', ''), pr.ncm, '') = ''
                AND lower(btrim(COALESCE(nullif(i->>'unidade', ''), pr.unidade, ''))) IN ('cab', 'cabeça', 'cabeca', 'cabeças', 'cabecas', '@', 'arroba', 'arrobas')
                AND lower(COALESCE(nullif(i->>'descricao', ''), pr.nome, '')) ~ '\m(bois?|vacas?|novilh[ao]s?|garrotes?|bezerr[ao]s?|touros?|bovinos?|b[uú]fal[oa]s?|bubalin[oa]s?|gado)\M')) THEN
        RAISE EXCEPTION 'Gado só pode ser vendido por romaneio de embarque: monte o romaneio e emita a nota a partir dele.' USING ERRCODE = 'P0001';
    END IF;
    IF v_romaneio IS NULL AND EXISTS (SELECT 1 FROM public.fazendas fz WHERE fz.tenant_id = v_tenant AND fz.especies && ARRAY['ovino', 'caprino'])
       AND EXISTS (
        SELECT 1 FROM jsonb_array_elements(COALESCE(p_itens, '[]'::jsonb)) i
          LEFT JOIN public.produtos pr ON pr.id = nullif(i->>'produto_id', '')::uuid AND pr.tenant_id = v_tenant
         WHERE regexp_replace(COALESCE(nullif(i->>'ncm', ''), pr.ncm, ''), '\D', '', 'g') LIKE '0104%'
            OR (COALESCE(nullif(i->>'ncm', ''), pr.ncm, '') = ''
                AND lower(btrim(COALESCE(nullif(i->>'unidade', ''), pr.unidade, ''))) IN ('cab', 'cabeça', 'cabeca', 'cabeças', 'cabecas')
                AND lower(COALESCE(nullif(i->>'descricao', ''), pr.nome, '')) ~ '\m(ovinos?|caprinos?|ovelhas?|carneiros?|cordeir[oa]s?|borreg[oa]s?|cabras?|bodes?|cabrit[oa]s?)\M')) THEN
        RAISE EXCEPTION 'Ovinos e caprinos só podem ser vendidos por romaneio de embarque: monte o romaneio e emita a nota a partir dele.' USING ERRCODE = 'P0001';
    END IF;
    IF v_pedido IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.pedidos_venda p WHERE p.id = v_pedido AND p.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Pedido inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF nullif(p_nota->>'contrato_id', '') IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM public.contratos k WHERE k.id = (p_nota->>'contrato_id')::uuid AND k.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Contrato inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF v_transp IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.parceiros t WHERE t.id = v_transp AND t.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Transportadora inválida para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF v_frete < 0 THEN RAISE EXCEPTION 'O valor do frete não pode ser negativo.' USING ERRCODE = '22023'; END IF;
    IF v_fpc IS NOT NULL AND v_fpc NOT IN ('EMITENTE', 'DESTINATARIO') THEN
        RAISE EXCEPTION 'Frete por conta de: use EMITENTE ou DESTINATARIO.' USING ERRCODE = '22023';
    END IF;
    IF v_chave IS NOT NULL THEN
        IF NOT public.fn_chave_acesso_valida(v_chave) THEN
            RAISE EXCEPTION 'CHAVE_INVALIDA: a chave de acesso deve ter 44 dígitos com dígito verificador correto.' USING ERRCODE = '22023';
        END IF;
        IF EXISTS (SELECT 1 FROM public.notas_saida x WHERE x.tenant_id = v_tenant AND x.chave_acesso = v_chave) THEN
            RAISE EXCEPTION 'CHAVE_REPETIDA: já existe uma nota com esta chave de acesso.' USING ERRCODE = '23505';
        END IF;
    END IF;
    IF v_cfop IS NOT NULL AND v_cfop !~ '^[0-9]{4}$' THEN
        RAISE EXCEPTION 'O CFOP deve ter 4 dígitos.' USING ERRCODE = '22023';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(COALESCE(p_itens, '[]'::jsonb)) i
                WHERE (nullif(i->>'produto_id', '') IS NOT NULL
                       AND NOT EXISTS (SELECT 1 FROM public.produtos pr WHERE pr.id = (i->>'produto_id')::uuid AND pr.tenant_id = v_tenant))
                   OR (nullif(i->>'deposito_id', '') IS NOT NULL
                       AND NOT EXISTS (SELECT 1 FROM public.depositos dp WHERE dp.id = (i->>'deposito_id')::uuid AND dp.tenant_id = v_tenant))) THEN
        RAISE EXCEPTION 'Produto ou depósito inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;

    PERFORM public.validar_cliente_para_venda((p_nota->>'cliente_id')::uuid);
    IF v_num IS NULL THEN
        v_num := public.proximo_numero_documento(v_tenant, 'nota_saida');
    END IF;

    IF EXISTS (SELECT 1 FROM public.notas_saida
                WHERE tenant_id = v_tenant AND cliente_id = (p_nota->>'cliente_id')::uuid
                  AND numero_nota = v_num AND coalesce(serie, '') = coalesce(p_nota->>'serie', '')
                  AND coalesce(modelo_fiscal, '') = coalesce(p_nota->>'modelo_fiscal', '')
                  AND status <> 'canceled') THEN
        RAISE EXCEPTION 'Já existe uma nota com o número %, série % e modelo % para este cliente.',
            v_num, coalesce(nullif(p_nota->>'serie', ''), 's/n'), coalesce(p_nota->>'modelo_fiscal', '');
    END IF;

    -- FIN-06: as parcelas têm de fechar com o líquido da nota (com ou sem o Funrural já descontado).
    IF jsonb_typeof(p_titulos) = 'array' AND jsonb_array_length(p_titulos) > 0 THEN
        DECLARE
            v_soma numeric;
            v_liq numeric := COALESCE(nullif(p_nota->>'valor_liquido', '')::numeric, nullif(p_nota->>'valor_total', '')::numeric, 0);
            v_fun numeric := COALESCE(nullif(p_nota->>'funrural_retido', '')::numeric, 0);
        BEGIN
            SELECT COALESCE(SUM((t->>'valor_total')::numeric), 0) INTO v_soma FROM jsonb_array_elements(p_titulos) t;
            IF abs(v_soma - v_liq) > 0.05 AND abs(v_soma - (v_liq - v_fun)) > 0.05 THEN
                RAISE EXCEPTION 'PARCELAS_DIFEREM: as parcelas somam R$ % e o líquido da nota é R$ %. Ajuste as parcelas.',
                    public.fmt_brl(v_soma), public.fmt_brl(v_liq) USING ERRCODE = '22023';
            END IF;
        END;
    END IF;

    -- Limite de crédito: só vale para o que vai a prazo (título com vencimento futuro).
    SELECT COALESCE(SUM((t->>'valor_total')::numeric) FILTER (WHERE (t->>'data_vencimento')::date > public.fn_hoje()), 0)
      INTO v_total_titulos FROM jsonb_array_elements(p_titulos) t;
    -- FIN-11: o limite de crédito vale também para a venda de gado (nota de romaneio) a prazo.
    IF v_total_titulos > 0 THEN
        v_cred := public.verificar_credito_cliente((p_nota->>'cliente_id')::uuid, v_total_titulos);
        IF (v_cred->>'excede')::boolean THEN
            RAISE EXCEPTION 'Limite de crédito excedido: limite R$ %, em aberto R$ %, parcelas a prazo desta nota R$ %. Ajuste o limite do cliente ou receba à vista.',
                public.fmt_brl((v_cred->>'limite')::numeric),
                public.fmt_brl((v_cred->>'em_aberto')::numeric),
                public.fmt_brl((v_cred->>'novo')::numeric);
        END IF;
    END IF;

    INSERT INTO public.notas_saida (
        numero_nota, serie, cliente_id, natureza_operacao, data_emissao, valor_total, transportadora,
        observacoes, status, iss_retido, irrf_retido, csll_retido, pis_retido, cofins_retido, inss_retido,
        valor_liquido, modelo_fiscal, pedido_id, romaneio_id, funrural_retido, contrato_id, tenant_id, fazenda_id,
        chave_acesso, cfop, data_autorizacao, valor_frete, transportadora_id, frete_por_conta)
    SELECT v_num, r.serie, r.cliente_id, r.natureza_operacao, COALESCE(r.data_emissao, public.fn_hoje()),
           r.valor_total, r.transportadora, r.observacoes, COALESCE(r.status, 'authorized'),
           COALESCE(r.iss_retido, 0), COALESCE(r.irrf_retido, 0), COALESCE(r.csll_retido, 0),
           COALESCE(r.pis_retido, 0), COALESCE(r.cofins_retido, 0), COALESCE(r.inss_retido, 0),
           COALESCE(r.valor_liquido, 0), COALESCE(r.modelo_fiscal, '55'), r.pedido_id, r.romaneio_id,
           COALESCE(r.funrural_retido, 0), r.contrato_id, r.tenant_id, r.fazenda_id,
           v_chave, v_cfop, r.data_autorizacao, NULLIF(v_frete, 0), v_transp, v_fpc
      FROM jsonb_populate_record(null::public.notas_saida, p_nota) r
    RETURNING id INTO v_id;

    v_origem := 'Nota Fiscal Saída ' || v_num || ' #' || left(v_id::text, 8);

    IF v_romaneio IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM public.romaneios WHERE id = v_romaneio AND nullif(trim(coalesce(gta_numero, '')), '') IS NOT NULL) THEN
            RAISE EXCEPTION 'O romaneio não tem GTA: informe o número da GTA no romaneio antes de emitir a nota.';
        END IF;
        -- O título nasceu no acerto do romaneio: a nota só se liga a ele.
        UPDATE public.contas_receber SET nota_saida_id = v_id
         WHERE tenant_id = v_tenant AND romaneio_id = v_romaneio AND NOT v_eh_compl;
        IF v_eh_compl THEN
            UPDATE public.notas_saida SET nota_complementada_id = v_compl.id WHERE id = v_id;
        END IF;

        -- PCT-26 (VEN-01): a nota do romaneio grava UM item na unidade em que o acerto foi fechado
        -- (@ de carcaça, kg vivo ou cabeça): é dele que o contrato tira o volume entregue.
        -- Fica fora do bloco BEGIN..EXCEPTION do pedido, para não sumir junto com ele.
        SELECT * INTO v_rom FROM public.romaneios WHERE id = v_romaneio;
        SELECT h.quantidade, h.unidade, h.base_peso, h.preco_unitario, h.descricao
          INTO v_q, v_u, v_base, v_pr, v_desc
          FROM public.fn_romaneio_item_nota(v_romaneio, (p_nota->>'valor_total')::numeric) h;
        IF v_eh_compl THEN
            v_desc := 'Complemento de valor da nota ' || v_compl.numero_nota || ' - ' || v_desc;
            -- O volume já contou na primeira nota; se ela saiu por cabeça (antes do acerto), o contrato conta as @ aqui.
            IF EXISTS (SELECT 1 FROM public.notas_saida_itens i JOIN public.notas_saida n2 ON n2.id = i.nota_id
                        WHERE n2.romaneio_id = v_romaneio AND n2.id <> v_id AND n2.status IS DISTINCT FROM 'canceled' AND i.unidade IN ('@', 'kg')) THEN
                v_q := 1; v_u := 'un'; v_base := NULL;
            END IF;
            v_pr := round((p_nota->>'valor_total')::numeric / v_q, 4);
        END IF;
        INSERT INTO public.notas_saida_itens (tenant_id, nota_id, produto_id, deposito_id, descricao, quantidade,
                                              unidade, base_peso, preco_unitario, desconto, despesa_adicional, total)
        VALUES (v_tenant, v_id, NULL, NULL, v_desc, v_q, v_u, v_base, v_pr, 0, 0, (p_nota->>'valor_total')::numeric);

        -- A venda de animais também ganha o pedido (entregue), para a cadeia
        -- Pedido -> Nota -> Título aparecer completa em Vendas. Se o perfil não puder criar
        -- pedidos, a nota segue sem ele.
        IF v_eh_compl THEN
            v_pedido := v_compl.pedido_id;
            UPDATE public.notas_saida SET pedido_id = v_pedido WHERE id = v_id;
        ELSIF v_pedido IS NULL THEN
            BEGIN
                v_pnum := public.proximo_numero_documento(v_tenant, 'pedido_venda');
                INSERT INTO public.pedidos_venda (numero_pedido, cliente_id, quantidade, unidade, valor_total,
                        data_pedido, status, placa_veiculo, numero_gta, observacoes, romaneio_id, tenant_id, fazenda_id)
                VALUES (v_pnum, (p_nota->>'cliente_id')::uuid, v_rom.animais_qtd, 'cab', (p_nota->>'valor_total')::numeric,
                        COALESCE(v_rom.data, public.fn_hoje()), 'delivered', v_rom.placa, v_rom.gta_numero,
                        'Gerado do romaneio ' || v_rom.codigo, v_romaneio, v_tenant, v_fazenda)
                RETURNING id INTO v_pedido;
                -- Item do pedido: o mesmo da nota (unidade em que o acerto foi fechado).
                INSERT INTO public.pedidos_venda_itens (tenant_id, pedido_id, descricao, quantidade, unidade,
                                                        preco_unitario, desconto, total)
                VALUES (v_tenant, v_pedido, v_desc, v_q, v_u, v_pr, 0, (p_nota->>'valor_total')::numeric);
                UPDATE public.notas_saida SET pedido_id = v_pedido WHERE id = v_id;
            EXCEPTION WHEN OTHERS THEN
                -- a nota segue sem o pedido (acessório), mas o motivo não se perde: log no banco e aviso na tela
                RAISE WARNING 'registrar_nota_saida: pedido do romaneio % não foi gerado: %', v_romaneio, SQLERRM;
                v_pedido_falhou := true;
                v_pedido := NULL;
            END;
        END IF;
    ELSE
        INSERT INTO public.notas_saida_itens (tenant_id, nota_id, produto_id, deposito_id, descricao, ncm,
                                              quantidade, unidade, preco_unitario, desconto, despesa_adicional, total)
        SELECT v_tenant, v_id, nullif(i->>'produto_id', '')::uuid, nullif(i->>'deposito_id', '')::uuid,
               i->>'descricao', i->>'ncm', (i->>'quantidade')::numeric, i->>'unidade',
               COALESCE((i->>'preco_unitario')::numeric, 0), COALESCE((i->>'desconto')::numeric, 0),
               COALESCE((i->>'despesa_adicional')::numeric, 0), COALESCE((i->>'total')::numeric, 0)
          FROM jsonb_array_elements(p_itens) i
         WHERE nullif(i->>'produto_id', '') IS NOT NULL AND (i->>'quantidade')::numeric > 0;

        -- Baixa de estoque (o razão recusa saldo insuficiente e aborta tudo).
        INSERT INTO public.movimentacoes_estoque (tenant_id, fazenda_id, produto_id, tipo, quantidade,
                data_movimentacao, origem_destino, responsavel, deposito_id, custo_unitario, origem)
        SELECT v_tenant, v_fazenda, (i->>'produto_id')::uuid, 'SAIDA',
               (i->>'quantidade')::numeric * COALESCE(NULLIF((i->>'embalagem_fator')::numeric, 0), 1),
               COALESCE((p_nota->>'data_emissao')::date, public.fn_hoje()), v_origem, 'Sistema',
               nullif(i->>'deposito_id', '')::uuid,
               COALESCE((i->>'preco_unitario')::numeric, 0) / COALESCE(NULLIF((i->>'embalagem_fator')::numeric, 0), 1),
               'VENDA'
          FROM jsonb_array_elements(p_itens) i
         WHERE nullif(i->>'produto_id', '') IS NOT NULL AND (i->>'quantidade')::numeric > 0
           AND COALESCE((i->>'is_storable')::boolean, false);

        -- PCT-16 (FIN-08): categoria de receita ligada à categoria do produto de maior valor; sem ela, Receita Operacional.
        SELECT COALESCE(s.categoria_financeira_id, c.categoria_financeira_id) INTO v_cat
          FROM public.notas_saida_itens i
          JOIN public.produtos pr ON pr.id = i.produto_id
          LEFT JOIN public.categorias_sistema c ON c.id = pr.categoria_id
          LEFT JOIN public.categorias_sistema s ON s.id = pr.subcategoria_id
         WHERE i.nota_id = v_id ORDER BY i.total DESC, i.id LIMIT 1;
        -- a mesma ligação serve à compra: aqui só vale se for categoria de receita
        IF v_cat IS NULL OR NOT EXISTS (SELECT 1 FROM public.categorias_sistema x
                                         WHERE x.id = v_cat AND x.tenant_id = v_tenant AND x.tipo_financeiro = 'RECEITA') THEN
            v_cat := public.fn_categoria_financeira(v_tenant, 'Receita Operacional', '#10b981');
        END IF;

        INSERT INTO public.contas_receber (tenant_id, fazenda_id, cliente_id, descricao, nota_saida_id,
                valor_total, data_vencimento, status, metodo_recebimento,
                categoria_id, data_emissao, documento, parcela_num, parcela_total, grupo_parcelas)
        SELECT v_tenant, v_fazenda, (p_nota->>'cliente_id')::uuid, 'NF Saída ' || v_num || ' - ' || COALESCE(t->>'descricao', 'Parcela'), v_id,
               (t->>'valor_total')::numeric, (t->>'data_vencimento')::date, 'PENDENTE',
               COALESCE(t->>'metodo_recebimento', 'Boleto'),
               v_cat, COALESCE(nullif(p_nota->>'data_emissao', '')::date, public.fn_hoje()),
               v_num || COALESCE('/' || nullif(btrim(p_nota->>'serie'), ''), ''), x.ord::int,
               jsonb_array_length(p_titulos), v_grupo
          FROM jsonb_array_elements(p_titulos) WITH ORDINALITY AS x(t, ord);
        GET DIAGNOSTICS v_n = ROW_COUNT;
        IF v_n <> jsonb_array_length(COALESCE(p_titulos, '[]'::jsonb)) THEN
            RAISE EXCEPTION 'Os títulos a receber da nota não foram todos gravados (%/%).', v_n, jsonb_array_length(p_titulos);
        END IF;
    END IF;

    -- PCT-35b (VEN-09): comissão do pedido e frete por conta do emitente viram contas a pagar ligadas à nota.
    IF v_pedido IS NOT NULL AND v_romaneio IS NULL THEN
        SELECT p.comissionado_id, p.comissao_percentual, p.comissao_base, p.comissao_modo
          INTO v_comis, v_pct, v_cbase, v_cmodo FROM public.pedidos_venda p WHERE p.id = v_pedido AND p.tenant_id = v_tenant;
        IF v_comis IS NOT NULL AND COALESCE(v_pct, 0) > 0 THEN
            -- FIN-13: base bruta ou líquida (sem o Funrural retido) e vencimento na emissão ou parcela a parcela.
            v_vcom := (p_nota->>'valor_total')::numeric
                      - CASE WHEN v_cbase = 'LIQUIDO' THEN coalesce(nullif(p_nota->>'funrural_retido', '')::numeric, 0) ELSE 0 END;
            SELECT min(c.data_vencimento) INTO v_venc FROM public.contas_receber c WHERE c.nota_saida_id = v_id;
            PERFORM public.fn_gerar_comissao_pagar(v_tenant, v_fazenda, v_comis, v_pct, v_vcom, v_cmodo,
                    'Comissão ' || v_pct || '% - NF Saída ' || v_num, v_num,
                    COALESCE(nullif(p_nota->>'data_emissao', '')::date, public.fn_hoje()), v_id, NULL, v_venc);
        END IF;
    END IF;
    IF v_fpc = 'EMITENTE' AND v_frete > 0 AND v_transp IS NOT NULL THEN
        SELECT min(c.data_vencimento) INTO v_venc FROM public.contas_receber c WHERE c.nota_saida_id = v_id;
        INSERT INTO public.contas_pagar (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status,
                                         categoria_id, data_emissao, documento, nota_saida_id)
        VALUES (v_tenant, v_fazenda, v_transp, 'Frete - NF Saída ' || v_num, v_frete, COALESCE(v_venc, public.fn_hoje()), 'PENDENTE',
                public.fn_categoria_financeira(v_tenant, 'Fretes sobre Vendas', '#0ea5e9'),
                COALESCE(nullif(p_nota->>'data_emissao', '')::date, public.fn_hoje()), v_num, v_id);
    END IF;

    -- Nota de um pedido: o pedido passa a entregue (se o perfil puder alterá-lo).
    IF v_pedido IS NOT NULL THEN
        -- FIN-09: o pedido só vira "entregue" quando as notas cobrem todos os itens; antes disso segue pendente
        -- (faturamento parcial). Pedido de romaneio mantém a regra antiga (uma nota fecha).
        UPDATE public.pedidos_venda SET status = 'delivered'
         WHERE id = v_pedido AND tenant_id = v_tenant AND status = 'pending'
           AND (v_romaneio IS NOT NULL OR romaneio_id IS NOT NULL OR public.fn_pedido_totalmente_faturado(v_pedido, v_tenant, NULL));
        GET DIAGNOSTICS v_n = ROW_COUNT;
        v_ped_ok := v_n > 0 OR NOT EXISTS (SELECT 1 FROM public.pedidos_venda WHERE id = v_pedido AND status = 'pending')
                    OR NOT public.fn_pedido_totalmente_faturado(v_pedido, v_tenant, NULL);
    ELSE
        v_ped_ok := true;
    END IF;

    RETURN jsonb_build_object('id', v_id, 'numero_nota', v_num, 'pedido_atualizado', v_ped_ok,
                              'pedido_romaneio_falhou', v_pedido_falhou);
END
$function$;

-- sem confinamento nesta versão: o curral novo é recusado também no banco
CREATE OR REPLACE FUNCTION public.trg_confinamento_especie_do_lote()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if new.lote_id is not null then
    select l.especie_id, l.aptidao_id into new.especie_id, new.aptidao_id
      from (select 1) u left join public.lotes l on l.id = new.lote_id;
  end if;
  if tg_op = 'INSERT' and new.especie_id in ('ovino', 'caprino') then
    raise exception 'O confinamento ainda não está disponível para ovinos e caprinos.' using errcode = 'P0001';
  end if;
  return new;
end;
$function$;

-- Controle de vermes e anemia: nota pela cor da mucosa do olho, de 1 (vermelha) a 5 (branca).
-- Embrapa: 3, 4 e 5 recebem vermífugo; 1 e 2, não. Quem repete nota alta em 6 meses é candidato a descarte.
create table public.avaliacoes_verminose (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  fazenda_id uuid not null references public.fazendas(id) on delete cascade,
  animal_id uuid not null references public.animais(id) on delete cascade,
  data_avaliacao date not null,
  nota smallint not null check (nota between 1 and 5),
  opg integer check (opg >= 0),
  observacao text,
  criado_por uuid default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint avaliacoes_verminose_uma_por_dia unique (animal_id, data_avaliacao)
);
comment on table public.avaliacoes_verminose is 'Ovinos e caprinos: nota de anemia (1 a 5) e contagem de ovos (opg) por animal e dia. Só grava por verminose_registrar.';
create index idx_avaliacoes_verminose_fazenda on public.avaliacoes_verminose (tenant_id, fazenda_id, data_avaliacao desc);
alter table public.avaliacoes_verminose enable row level security;
revoke all on table public.avaliacoes_verminose from public, anon, authenticated;
grant select on table public.avaliacoes_verminose to authenticated;
grant all on table public.avaliacoes_verminose to service_role;
create policy avaliacoes_verminose_leitura on public.avaliacoes_verminose for select to authenticated
  using (tenant_id = (select auth_helpers.get_auth_tenant()) or (select auth_helpers.is_saas_admin()));
create policy leitura_rebanho on public.avaliacoes_verminose as restrictive for select to authenticated
  using ((select public.fn_pode_ler_modulo_ou_tela('bovinocultura')));
create policy restricao_fazenda on public.avaliacoes_verminose as restrictive for all to authenticated
  using ((select auth_helpers.fazendas_do_usuario()) is null or fazenda_id = any ((select auth_helpers.fazendas_do_usuario())::uuid[]));
create policy suporte_restringe_super_admin on public.avaliacoes_verminose as restrictive for all to authenticated
  using (not (select auth_helpers.is_saas_admin()) or tenant_id = (select auth_helpers.get_auth_tenant())
         or tenant_id = any ((select auth_helpers.suporte_tenants_vigentes())::uuid[]));

-- p_itens: [{animal_id, nota, opg, observacao}]. Mesmo animal no mesmo dia: corrige. Tudo ou nada.
create function public.verminose_registrar(p_fazenda_id uuid, p_data date, p_itens jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_tenant uuid := auth_helpers.get_auth_tenant();
  v_n int;
  v_ruim text;
begin
  if auth.uid() is null or v_tenant is null or not public.fn_pode_modulo('bovinocultura_sanidade', 'write') then
    raise exception 'Acesso Negado: seu perfil não tem permissão para lançar avaliação de vermes.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.fazendas f where f.id = p_fazenda_id and f.tenant_id = v_tenant) then
    raise exception 'Escolha a fazenda antes de lançar a avaliação.' using errcode = 'P0001';
  end if;
  perform auth_helpers.exige_fazenda(p_fazenda_id);
  if p_data is null or p_data > public.fn_hoje() then
    raise exception 'Informe a data da avaliação (hoje ou uma data passada).' using errcode = 'P0001';
  end if;
  if p_itens is null or jsonb_typeof(p_itens) <> 'array' or jsonb_array_length(p_itens) not between 1 and 1000 then
    raise exception 'Informe de 1 a 1.000 animais por vez.' using errcode = 'P0001';
  end if;
  if exists (select 1 from jsonb_to_recordset(p_itens) x(nota numeric, opg numeric)
              where x.nota is null or x.nota not in (1, 2, 3, 4, 5) or x.opg < 0 or x.opg > 100000) then
    raise exception 'A nota vai de 1 a 5, e a contagem de ovos (OPG) não pode ser negativa nem passar de 100.000.' using errcode = 'P0001';
  end if;
  if (select count(*) <> count(distinct x.animal_id) from jsonb_to_recordset(p_itens) x(animal_id uuid)) then
    raise exception 'Há animal sem identificação ou repetido na lista.' using errcode = 'P0001';
  end if;
  select string_agg(coalesce(a.brinco, 'animal não encontrado'), ', ') into v_ruim
    from jsonb_to_recordset(p_itens) x(animal_id uuid)
    left join public.animais a on a.id = x.animal_id and a.tenant_id = v_tenant
   where a.id is null or a.fazenda_id is distinct from p_fazenda_id or a.deleted_at is not null
      or a.especie_id not in ('ovino', 'caprino') or upper(a.status) not in ('ATIVO', 'QUARENTENA')
      or p_data < coalesce(a.data_nascimento, p_data);
  if v_ruim is not null then
    raise exception 'Só entram ovinos e caprinos vivos desta fazenda, e depois do nascimento. Confira: %.', left(v_ruim, 200) using errcode = 'P0001';
  end if;
  insert into public.avaliacoes_verminose (tenant_id, fazenda_id, animal_id, data_avaliacao, nota, opg, observacao)
  select v_tenant, p_fazenda_id, x.animal_id, p_data, x.nota, x.opg, nullif(btrim(left(x.observacao, 300)), '')
    from jsonb_to_recordset(p_itens) x(animal_id uuid, nota int, opg int, observacao text)
  on conflict (animal_id, data_avaliacao) do update
    set nota = excluded.nota, opg = coalesce(excluded.opg, avaliacoes_verminose.opg),
        observacao = coalesce(excluded.observacao, avaliacoes_verminose.observacao), updated_at = now();
  get diagnostics v_n = row_count;
  return jsonb_build_object('gravadas', v_n,
    'tratar', (select count(*) from jsonb_to_recordset(p_itens) x(nota int) where x.nota >= 3));
end
$function$;
revoke all on function public.verminose_registrar(uuid, date, jsonb) from public, anon;
grant execute on function public.verminose_registrar(uuid, date, jsonb) to authenticated, service_role;

-- Uma linha por animal vivo: última nota, a anterior, repetições e doses em 6 meses. Quem lê é filtrado pelas regras de cada tabela.
create function public.verminose_situacao(p_fazenda_id uuid, p_especie text)
returns table (animal_id uuid, brinco text, nome text, categoria text, lote_id uuid, lote text, peso_atual numeric, situacao_reprodutiva text,
  data_avaliacao date, nota smallint, opg integer, nota_anterior smallint, notas_altas_6m integer, doses_6m integer, ultima_dose date, tratar boolean, descarte boolean)
language sql
stable
security invoker
set search_path to 'public', 'pg_temp'
as $function$
  with hoje as (select public.fn_hoje() as d),
  an as materialized (
    select a.id, a.brinco, a.nome, a.categoria, a.lote_id, a.peso_atual, a.situacao_reprodutiva
      from public.animais a
     where a.tenant_id = auth_helpers.get_auth_tenant() and a.fazenda_id = p_fazenda_id and a.especie_id = p_especie
       and p_especie in ('ovino', 'caprino') and a.deleted_at is null and upper(a.status) in ('ATIVO', 'QUARENTENA')
  ),
  av as (
    select v.animal_id, (array_agg(v.data_avaliacao order by v.data_avaliacao desc))[1] as data,
           (array_agg(v.nota order by v.data_avaliacao desc))[1] as nota,
           (array_agg(v.nota order by v.data_avaliacao desc))[2] as anterior,
           (array_agg(v.opg order by v.data_avaliacao desc))[1] as opg,
           (count(*) filter (where v.nota >= 3 and v.data_avaliacao > hoje.d - 180))::int as altas
      from public.avaliacoes_verminose v cross join hoje
     where v.animal_id in (select an.id from an)
     group by v.animal_id
  ),
  -- um dia com dois vermífugos é uma dose
  dias as (
    select sa.animal_id, sa.data_aplicacao::date as dia
      from public.sanidade_animais sa
      join public.sanidade s on s.id = sa.sanidade_id and s.deleted_at is null and lower(s.tipo) = 'vermifugo' and s.status = 'REALIZADO'
     where sa.animal_id in (select an.id from an)
    union
    -- manejo de um animal só nem sempre tem linha em sanidade_animais
    select s.animal_id, s.data_manejo::date
      from public.sanidade s
     where s.animal_id in (select an.id from an) and s.deleted_at is null and lower(s.tipo) = 'vermifugo' and s.status = 'REALIZADO'
  ),
  dose as (
    select dias.animal_id, max(dias.dia) as ultima, (count(*) filter (where dias.dia > hoje.d - 180))::int as doses
      from dias cross join hoje
     group by dias.animal_id
  )
  select an.id, an.brinco, an.nome, an.categoria, an.lote_id, l.nome, an.peso_atual, an.situacao_reprodutiva,
         av.data, av.nota, av.opg, av.anterior, coalesce(av.altas, 0), coalesce(dose.doses, 0), dose.ultima,
         coalesce(av.nota >= 3 and (dose.ultima is null or dose.ultima < av.data), false),
         coalesce(av.altas, 0) >= 3 or coalesce(dose.doses, 0) >= 8
    from an
    left join av on av.animal_id = an.id
    left join dose on dose.animal_id = an.id
    left join public.lotes l on l.id = an.lote_id
$function$;
revoke all on function public.verminose_situacao(uuid, text) from public, anon;
grant execute on function public.verminose_situacao(uuid, text) to authenticated, service_role;

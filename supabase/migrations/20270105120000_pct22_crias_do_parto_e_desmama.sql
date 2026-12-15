-- ============================================================================
-- PCT-22 / REP-05 e REP-07 — Crias do parto e desmama
-- ----------------------------------------------------------------------------
-- REP-07: parto gemelar cria um animal por cria viva; sem brinco nasce com brinco provisório; a raça
--   considera o pai (cruzado quando pai e mãe são de raças diferentes); peso ao nascer vira pesagem;
--   excluir o parto avisa quais crias continuam no rebanho. O vínculo cria -> parto passa a ser por id
--   (animais.parto_evento_id), não mais por brinco da mãe + data.
-- REP-05: registrar_desmama grava data, peso e peso ajustado a 205 dias na cria, pesa, move de lote e
--   lança a Desmama na mãe. A fase da matriz volta a "Vazia" quando a última cria é desmamada (e
--   continua "Prenha" se já houver toque positivo); natimorto não deixa a vaca em lactação.
-- Funções existentes partem da definição viva de 15/12/2026. Idempotente.
-- ============================================================================

ALTER TABLE public.animais
    ADD COLUMN IF NOT EXISTS parto_evento_id        uuid,
    ADD COLUMN IF NOT EXISTS brinco_provisorio      boolean NOT NULL DEFAULT false,
    ADD COLUMN IF NOT EXISTS composicao_racial      text,
    ADD COLUMN IF NOT EXISTS raca_a_confirmar       boolean NOT NULL DEFAULT false,
    ADD COLUMN IF NOT EXISTS data_desmama           date,
    ADD COLUMN IF NOT EXISTS peso_desmama           numeric,
    ADD COLUMN IF NOT EXISTS peso_ajustado_205      numeric,
    ADD COLUMN IF NOT EXISTS peso_ajustado_estimado boolean NOT NULL DEFAULT false;

ALTER TABLE public.eventos_reprodutivos
    ADD COLUMN IF NOT EXISTS crias_vivas  int,
    ADD COLUMN IF NOT EXISTS crias_mortas int,
    ADD COLUMN IF NOT EXISTS cria_id      uuid,
    ADD COLUMN IF NOT EXISTS peso_desmama numeric;

-- Sem chave estrangeira nestes dois vínculos de propósito: uma segunda FK entre animais e
-- eventos_reprodutivos torna ambíguo o "animais(...)" que as telas já usam (erro PGRST201).
CREATE INDEX IF NOT EXISTS idx_animais_parto_evento ON public.animais (parto_evento_id) WHERE parto_evento_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_eventos_repro_cria ON public.eventos_reprodutivos (cria_id) WHERE cria_id IS NOT NULL;

-- Trocar o brinco provisório pelo definitivo tira a marca sozinho.
CREATE OR REPLACE FUNCTION public.trg_brinco_definitivo()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
BEGIN
    IF OLD.brinco_provisorio AND NEW.brinco IS DISTINCT FROM OLD.brinco THEN
        NEW.brinco_provisorio := false;
    END IF;
    RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS trg_brinco_definitivo ON public.animais;
CREATE TRIGGER trg_brinco_definitivo BEFORE UPDATE OF brinco ON public.animais
    FOR EACH ROW EXECUTE FUNCTION public.trg_brinco_definitivo();

CREATE OR REPLACE FUNCTION public.fn_valida_data_pesagem()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_hoje     DATE := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_entrada  DATE;
    v_primeira DATE;
BEGIN
    IF NEW.data_pesagem IS NULL OR NEW.deleted_at IS NOT NULL THEN
        RETURN NEW;
    END IF;

    IF TG_OP = 'UPDATE'
       AND NEW.data_pesagem IS NOT DISTINCT FROM OLD.data_pesagem
       AND NEW.animal_id IS NOT DISTINCT FROM OLD.animal_id THEN
        RETURN NEW;
    END IF;

    IF NEW.data_pesagem > v_hoje THEN
        RAISE EXCEPTION 'Data da pesagem (%) está no futuro. Informe hoje ou uma data passada.',
            to_char(NEW.data_pesagem, 'DD/MM/YYYY');
    END IF;

    PERFORM public.fn_exige_animal_no_rebanho(NEW.animal_id, NEW.data_pesagem, 'Pesagem');

    -- Nascido na fazenda: está nela desde o nascimento, mesmo que o parto seja lançado dias depois.
    SELECT COALESCE(lc.data_compra,
                    CASE WHEN a.origem = 'Nascimento na fazenda' THEN a.data_nascimento END,
                    (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date)
      INTO v_entrada
      FROM animais a
      LEFT JOIN lotes_compra lc ON lc.id = a.lote_compra_id
     WHERE a.id = NEW.animal_id;

    SELECT MIN(p.data_pesagem)
      INTO v_primeira
      FROM pesagens p
     WHERE p.animal_id = NEW.animal_id
       AND p.deleted_at IS NULL
       AND p.id IS DISTINCT FROM NEW.id;

    IF v_primeira IS NOT NULL AND (v_entrada IS NULL OR v_primeira < v_entrada) THEN
        v_entrada := v_primeira;
    END IF;

    IF v_entrada IS NOT NULL AND NEW.data_pesagem < v_entrada THEN
        RAISE EXCEPTION 'Data da pesagem (%) é anterior à entrada do animal na fazenda (%).',
            to_char(NEW.data_pesagem, 'DD/MM/YYYY'), to_char(v_entrada, 'DD/MM/YYYY');
    END IF;

    RETURN NEW;
END;
$function$;

-- ── De qual cobertura é a gestação? (regra única, REP-20) ───────────────────
-- Concepção = data do toque − dias de gestação. Pertence à cobertura mais próxima dessa data:
-- ±10 dias para IATF, ±15 para monta. Sem dias informados vale a última cobertura antes do toque.
-- Nenhuma cobertura na tolerância = touro a campo, monta não observada (evento_id nulo).
CREATE OR REPLACE FUNCTION public.fn_cobertura_da_gestacao(
    p_tenant uuid, p_animal uuid, p_data_toque date, p_dias int, p_data_cobertura date DEFAULT NULL)
RETURNS TABLE (evento_id uuid, tipo_evento text, data_cobertura date, concepcao date, touro text, partida text, tecnico text)
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_concep date := CASE WHEN p_dias > 0 THEN p_data_toque - p_dias ELSE p_data_cobertura END;
    v_c      RECORD;
BEGIN
    SELECT e.id, e.tipo_evento AS tipo, e.data_evento AS dia, e.touro AS t, e.partida_semen AS p, e.tecnico AS k
      INTO v_c
      FROM eventos_reprodutivos e
     WHERE e.animal_id = p_animal AND e.tenant_id = p_tenant AND e.deleted_at IS NULL
       AND e.tipo_evento IN ('IATF', 'Monta') AND COALESCE(e.status, 'completed') = 'completed'
       AND e.data_evento <= p_data_toque
       AND CASE WHEN v_concep IS NOT NULL
                THEN abs(e.data_evento - v_concep) <= CASE WHEN e.tipo_evento = 'IATF' THEN 10 ELSE 15 END
                ELSE e.data_evento BETWEEN p_data_toque - 330 AND p_data_toque - 25 END
     ORDER BY CASE WHEN v_concep IS NOT NULL THEN abs(e.data_evento - v_concep) ELSE 0 END,
              e.data_evento DESC, (e.tipo_evento = 'IATF') DESC
     LIMIT 1;
    evento_id := v_c.id; tipo_evento := v_c.tipo; data_cobertura := v_c.dia;
    concepcao := COALESCE(v_concep, v_c.dia);
    touro := v_c.t; partida := v_c.p; tecnico := v_c.k;
    RETURN NEXT;
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_cobertura_da_gestacao(uuid, uuid, date, int, date) FROM PUBLIC, anon, authenticated;

-- ── Pai da gestação que terminou neste parto ────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_pai_da_gestacao(p_tenant uuid, p_mae uuid, p_data_parto date, p_touro text DEFAULT NULL)
RETURNS TABLE (touro text, raca text, cadastrado boolean, tipo_concepcao text)
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_mae    RECORD;
    v_antes  date;
    v_toque  RECORD;
    v_c      RECORD;
    v_t      RECORD;
    v_n      int;
    v_ident  text;
    v_id     uuid;
BEGIN
    SELECT a.raca, a.fazenda_id INTO v_mae FROM animais a WHERE a.id = p_mae AND a.tenant_id = p_tenant;

    SELECT max(e.data_evento) INTO v_antes FROM eventos_reprodutivos e
     WHERE e.animal_id = p_mae AND e.tenant_id = p_tenant AND e.deleted_at IS NULL
       AND e.tipo_evento = 'Parto' AND COALESCE(e.status, 'completed') = 'completed' AND e.data_evento < p_data_parto;

    SELECT e.data_evento, e.dias_gestacao, e.data_cobertura INTO v_toque FROM eventos_reprodutivos e
     WHERE e.animal_id = p_mae AND e.tenant_id = p_tenant AND e.deleted_at IS NULL
       AND e.tipo_evento = 'Palpação' AND e.resultado = 'Prenha' AND COALESCE(e.status, 'completed') = 'completed'
       AND e.data_evento < p_data_parto AND e.data_evento > COALESCE(v_antes, p_data_parto - 330)
     ORDER BY e.data_evento DESC, e.created_at DESC LIMIT 1;

    IF v_toque.data_evento IS NOT NULL THEN
        SELECT * INTO v_c FROM public.fn_cobertura_da_gestacao(
            p_tenant, p_mae, v_toque.data_evento, v_toque.dias_gestacao, v_toque.data_cobertura);
    ELSE
        -- Sem toque: conta a gestação da raça para trás a partir do parto.
        SELECT * INTO v_c FROM public.fn_cobertura_da_gestacao(
            p_tenant, p_mae, p_data_parto, public.fn_dias_gestacao(v_mae.raca, p_tenant), NULL);
    END IF;

    tipo_concepcao := CASE WHEN v_c.tipo_evento = 'IATF' THEN 'IATF' WHEN v_c.tipo_evento = 'Monta' THEN 'Monta Natural' END;
    v_ident := COALESCE(p_touro, NULLIF(btrim(COALESCE(v_c.touro, '')), ''));

    -- Touro a campo: se só um touro estava com ela na época da concepção, é o pai.
    IF v_ident IS NULL AND v_c.concepcao IS NOT NULL AND COALESCE(v_c.tipo_evento, 'Monta') = 'Monta' THEN
        SELECT count(DISTINCT COALESCE(t.animal_id::text, lower(t.identificacao))),
               (array_agg(t.animal_id))[1], min(t.identificacao)
          INTO v_n, v_id, v_ident
          FROM estacao_monta_touros t
          JOIN estacoes_monta e ON e.id = t.estacao_id AND e.deleted_at IS NULL
          JOIN estacao_monta_matrizes m ON m.estacao_id = e.id AND m.animal_id = p_mae
         WHERE t.tenant_id = p_tenant
           AND (t.lote_id IS NULL OR t.lote_id = m.lote_id_na_entrada)
           AND v_c.concepcao BETWEEN t.data_entrada - 10 AND COALESCE(t.data_saida, e.data_fim) + 10;
        IF v_n = 1 THEN
            tipo_concepcao := 'Monta Natural';
        ELSE
            v_ident := NULL; v_id := NULL;
        END IF;
    END IF;

    touro := v_ident; cadastrado := false;
    IF v_ident IS NOT NULL THEN
        SELECT a.brinco, a.raca INTO v_t
          FROM animais a
         WHERE a.tenant_id = p_tenant AND a.deleted_at IS NULL
           AND upper(left(COALESCE(a.sexo::text, ''), 1)) = 'M'
           AND (a.id = v_id OR (v_id IS NULL AND (lower(a.brinco) = lower(v_ident) OR lower(COALESCE(a.nome, '')) = lower(v_ident))))
         ORDER BY (a.fazenda_id IS NOT DISTINCT FROM v_mae.fazenda_id) DESC, (a.status = 'ATIVO') DESC, a.created_at DESC LIMIT 1;
        IF FOUND THEN
            touro := v_t.brinco; raca := v_t.raca; cadastrado := true;
        END IF;
    END IF;
    RETURN NEXT;
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_pai_da_gestacao(uuid, uuid, date, text) FROM PUBLIC, anon, authenticated;

-- Brinco é único no rebanho vivo de cada fazenda (PCT-13): mesma regra do índice ux_animais_brinco_rebanho_vivo.
CREATE OR REPLACE FUNCTION public.fn_brinco_ocupado(p_tenant uuid, p_fazenda uuid, p_brinco text, p_exceto uuid DEFAULT NULL)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
    SELECT EXISTS (
        SELECT 1 FROM animais a
         WHERE a.tenant_id = p_tenant AND a.fazenda_id IS NOT DISTINCT FROM p_fazenda AND a.deleted_at IS NULL
           AND a.status IN ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO')
           AND upper(btrim(a.brinco)) = upper(btrim(p_brinco)) AND a.id IS DISTINCT FROM p_exceto);
$function$;
REVOKE ALL ON FUNCTION public.fn_brinco_ocupado(uuid, uuid, text, uuid) FROM PUBLIC, anon, authenticated;

-- ── Cadastro de UMA cria ────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.reproducao_criar_cria(
    p_evento_id uuid, p_tenant_id uuid, p_cria jsonb, p_touro text DEFAULT NULL)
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
        v_base := 'BZ-' || v_mae.brinco || '-' || to_char(v_ev.data_evento, 'YY');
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
    IF NULLIF(btrim(COALESCE(v_pai.raca, '')), '') IS NOT NULL THEN
        IF NULLIF(btrim(COALESCE(v_mae.raca, '')), '') IS NULL THEN
            v_raca := v_pai.raca; v_confirma := true;
        ELSIF lower(btrim(v_pai.raca)) <> lower(btrim(v_mae.raca)) THEN
            v_raca := 'Cruzado (corte)';
            v_comp := '½ ' || btrim(v_pai.raca) || ' × ½ ' || btrim(v_mae.raca);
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
        origem, mae_brinco, pai_brinco, tipo_parto, tipo_concepcao,
        parto_evento_id, brinco_provisorio, composicao_racial, raca_a_confirmar
    ) VALUES (
        p_tenant_id, v_mae.fazenda_id, v_brinco, v_sexo, v_raca,
        CASE WHEN v_sexo = 'F' THEN 'Bezerra' ELSE 'Bezerro' END, 'ATIVO', v_ev.data_evento,
        v_peso, v_peso, v_lote, v_mae.pasto_id, v_mae.especie_id, v_mae.aptidao_id, v_mae.finalidade,
        'Nascimento na fazenda', v_mae.brinco, v_pai.touro, v_ev.resultado, v_pai.tipo_concepcao,
        p_evento_id, v_prov, v_comp, v_confirma
    ) RETURNING id INTO v_id;

    -- Peso ao nascer é a primeira pesagem: sem ela o GMD da cria começa sem ponto inicial.
    IF v_peso >= 5 THEN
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
REVOKE ALL ON FUNCTION public.reproducao_criar_cria(uuid, uuid, jsonb, text) FROM PUBLIC, anon, authenticated;

-- ── Crias de um parto (lançamento e edição) ─────────────────────────────────
-- p_crias: [{animal_id?, brinco, sexo, peso_nascimento, vivo}]; nulo = não mexe nas crias.
CREATE OR REPLACE FUNCTION public.reproducao_registrar_crias(
    p_evento_id uuid, p_tenant_id uuid, p_crias jsonb, p_cadastrar boolean DEFAULT true, p_touro text DEFAULT NULL)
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
    SELECT id, resultado, data_evento INTO v_ev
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
        IF v_peso IS NOT NULL AND (v_peso <= 0 OR v_peso > 90) THEN
            RAISE EXCEPTION 'Peso ao nascer inválido (0 a 90 kg).';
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
                   categoria = CASE WHEN categoria IN ('Bezerro', 'Bezerra')
                                    THEN CASE WHEN v_sexo = 'F' THEN 'Bezerra' ELSE 'Bezerro' END ELSE categoria END,
                   peso_inicial = COALESCE(v_peso, peso_inicial),
                   peso_atual = CASE WHEN peso_atual IS NOT DISTINCT FROM peso_inicial THEN COALESCE(v_peso, peso_atual) ELSE peso_atual END
             WHERE id = v_id;
            IF v_peso >= 5 THEN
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
REVOKE ALL ON FUNCTION public.reproducao_registrar_crias(uuid, uuid, jsonb, boolean, text) FROM PUBLIC, anon, authenticated;

-- ── Fase reprodutiva da matriz ──────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.recalcular_fase_reprodutiva(p_animal_id uuid, p_tenant_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_u    RECORD;
    v_fase text;
BEGIN
    SELECT id, tipo_evento, resultado, data_evento INTO v_u
      FROM eventos_reprodutivos
     WHERE animal_id = p_animal_id
       AND tenant_id = p_tenant_id
       AND deleted_at IS NULL
       AND COALESCE(status, 'completed') = 'completed'
       AND (
            (tipo_evento = 'Palpação' AND resultado IN ('Prenha', 'Vazia'))
            OR tipo_evento = 'Parto'
       )
     ORDER BY data_evento DESC, created_at DESC
     LIMIT 1;

    v_fase := CASE
        WHEN v_u.tipo_evento = 'Palpação' THEN v_u.resultado
        WHEN v_u.tipo_evento = 'Parto' AND v_u.resultado IN ('Aborto', 'Natimorto') THEN 'Vazia'
        WHEN v_u.tipo_evento = 'Parto' THEN 'Lactação'
    END;

    -- Desmama encerra a lactação, mas não mexe em quem já está prenha de novo (o toque é o último
    -- conclusivo e decide sozinho). No gemelar, só depois da última cria desmamada.
    IF v_fase = 'Lactação'
       AND EXISTS (SELECT 1 FROM eventos_reprodutivos d
                    WHERE d.animal_id = p_animal_id AND d.tenant_id = p_tenant_id AND d.deleted_at IS NULL
                      AND d.tipo_evento = 'Desmama' AND d.data_evento >= v_u.data_evento)
       AND NOT EXISTS (SELECT 1 FROM animais c
                        WHERE c.parto_evento_id = v_u.id AND c.tenant_id = p_tenant_id AND c.deleted_at IS NULL
                          AND c.data_desmama IS NULL AND upper(COALESCE(c.status, '')) IN ('ATIVO', 'QUARENTENA')) THEN
        v_fase := 'Vazia';
    END IF;

    IF v_fase IS NOT NULL THEN
        UPDATE animais SET fase_atual = v_fase
         WHERE id = p_animal_id AND tenant_id = p_tenant_id;
    ELSE
        UPDATE animais SET fase_atual = DEFAULT
         WHERE id = p_animal_id AND tenant_id = p_tenant_id
           AND fase_atual IN ('Prenha', 'Vazia', 'Lactação');
    END IF;
END;
$function$;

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

    SELECT id, brinco, sexo, status, deleted_at INTO v_animal
      FROM animais WHERE id = p_animal_id AND tenant_id = v_auth_tenant;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Acesso Negado: animal não pertence ao tenant da sessão.';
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

            IF v_deposito IS NOT NULL AND NOT EXISTS (
                SELECT 1 FROM depositos WHERE id = v_deposito AND tenant_id = v_auth_tenant
            ) THEN
                RAISE EXCEPTION 'Depósito inválido para a baixa de estoque.';
            END IF;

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
            );

            IF v_produto_db.is_storable = TRUE AND v_deposito IS NOT NULL THEN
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
            END IF;
        END LOOP;
    END IF;

    RETURN v_event_id;
END;
$function$;

DROP FUNCTION IF EXISTS public.reproducao_criar_bezerro(uuid, uuid, jsonb, date);

-- ── Desmama ─────────────────────────────────────────────────────────────────
-- p_itens: [{animal_id, peso}] (peso opcional: sem balança, registra só a data).
-- Fora de 90 a 365 dias, ou cria já desmamada (correção), só com p_forcar.
CREATE OR REPLACE FUNCTION public.registrar_desmama(
    p_tenant_id uuid, p_fazenda_id uuid, p_data date, p_itens jsonb,
    p_lote_destino_id uuid DEFAULT NULL, p_forcar boolean DEFAULT false)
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
        RAISE EXCEPTION 'Selecione ao menos um bezerro.';
    END IF;
    IF jsonb_array_length(p_itens) > 1000 THEN
        RAISE EXCEPTION 'Desmame no máximo 1.000 bezerros por lançamento.';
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
        v_idade := p_data - v_a.data_nascimento;
        IF v_idade <= 0 THEN
            RAISE EXCEPTION 'A desmama do animal % não pode ser antes do nascimento (%).', v_a.brinco, to_char(v_a.data_nascimento, 'DD/MM/YYYY');
        END IF;
        IF NOT p_forcar THEN
            IF v_a.data_desmama IS NOT NULL THEN
                v_confirmar := v_confirmar || (v_a.brinco || ': já desmamado em ' || to_char(v_a.data_desmama, 'DD/MM/YYYY'))::text;
            ELSIF v_idade NOT BETWEEN 90 AND 365 THEN
                v_confirmar := v_confirmar || (v_a.brinco || ': ' || v_idade || ' dias de idade')::text;
            END IF;
        END IF;

        v_peso := NULLIF(v_item->>'peso', '')::numeric;
        IF v_peso IS NOT NULL AND v_peso NOT BETWEEN 30 AND 500 THEN
            RAISE EXCEPTION 'Peso de desmama inválido para o animal % (30 a 500 kg).', v_a.brinco;
        END IF;
        v_do_dia := NULL;
        SELECT peso INTO v_do_dia FROM pesagens
         WHERE animal_id = v_a.id AND deleted_at IS NULL AND data_pesagem = p_data ORDER BY created_at DESC LIMIT 1;
        IF v_do_dia IS NULL AND v_peso IS NOT NULL THEN
            INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao)
            VALUES (p_tenant_id, v_a.fazenda_id, v_a.id, v_peso, p_data, 'Desmama');
        ELSIF v_do_dia <> v_peso THEN
            -- Correção da própria desmama acerta a pesagem dela; pesagem feita à parte não é mexida.
            UPDATE pesagens SET peso = v_peso
             WHERE animal_id = v_a.id AND deleted_at IS NULL AND data_pesagem = p_data AND observacao = 'Desmama';
        END IF;
        v_peso := COALESCE(v_peso, v_do_dia);

        -- Peso ajustado aos 205 dias; sem peso ao nascer usa 30 kg e marca como estimado.
        v_nascer := CASE WHEN v_a.peso_inicial > 0 AND v_a.peso_inicial < 60 AND v_a.peso_inicial < v_peso THEN v_a.peso_inicial END;
        v_estimado := v_nascer IS NULL;
        v_nascer := COALESCE(v_nascer, 30);
        v_ajustado := CASE WHEN v_peso > v_nascer THEN round((v_peso - v_nascer) / v_idade * 205 + v_nascer, 2) END;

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
                RAISE EXCEPTION 'A desmama não foi gravada: %', COALESCE(v_r->>'error', 'não foi possível mover os bezerros de lote.');
            END IF;
            IF COALESCE((v_r->>'transferred')::int, (v_r->>'assigned')::int, 0) <> cardinality(v_lote.ids) THEN
                RAISE EXCEPTION 'A desmama não foi gravada: há bezerro em quarentena na seleção, que não pode mudar de lote agora.';
            END IF;
        END LOOP;
    END IF;

    RETURN jsonb_build_object('desmamados', v_n, 'sem_mae', to_jsonb(v_sem_mae));
END;
$function$;
REVOKE ALL ON FUNCTION public.registrar_desmama(uuid, uuid, date, jsonb, uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_desmama(uuid, uuid, date, jsonb, uuid, boolean) TO authenticated, service_role;

-- ── Excluir evento: diz o que aconteceu com as crias ────────────────────────
-- O retorno passa de void para jsonb {crias_removidas, crias_mantidas}.
DROP FUNCTION IF EXISTS public.rpc_delete_reproduction_event(uuid, uuid);
CREATE FUNCTION public.rpc_delete_reproduction_event(p_event_id uuid, p_tenant_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_ev        RECORD;
    v_removidas text[] := '{}';
    v_mantidas  text[] := '{}';
    v_ids       uuid[] := '{}';
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para excluir registros de reprodução.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT animal_id, tipo_evento, cria_id INTO v_ev
      FROM eventos_reprodutivos
     WHERE id = p_event_id AND tenant_id = p_tenant_id AND deleted_at IS NULL;
    IF v_ev.animal_id IS NULL THEN
        RAISE EXCEPTION 'Evento reprodutivo não encontrado ou já excluído.';
    END IF;

    PERFORM public.reproducao_estornar_produtos(p_event_id, p_tenant_id);

    -- Crias cadastradas por este parto: saem junto só se nada mais foi lançado nelas.
    IF v_ev.tipo_evento = 'Parto' THEN
        SELECT COALESCE(array_agg(c.id) FILTER (WHERE c.limpa), '{}'),
               COALESCE(array_agg(c.brinco ORDER BY c.brinco) FILTER (WHERE c.limpa), '{}'),
               COALESCE(array_agg(c.brinco ORDER BY c.brinco) FILTER (WHERE NOT c.limpa), '{}')
          INTO v_ids, v_removidas, v_mantidas
          FROM (SELECT a.id, a.brinco,
                       (a.status = 'ATIVO' AND a.data_desmama IS NULL
                        AND a.peso_atual IS NOT DISTINCT FROM a.peso_inicial
                        AND NOT EXISTS (SELECT 1 FROM pesagens p WHERE p.animal_id = a.id AND p.deleted_at IS NULL
                                           AND p.observacao IS DISTINCT FROM 'Peso ao nascer')
                        AND NOT EXISTS (SELECT 1 FROM historico_movimentacao_animal h WHERE h.animal_id = a.id)
                        AND NOT EXISTS (SELECT 1 FROM sanidade_animais s WHERE s.animal_id = a.id)) AS limpa
                  FROM animais a
                 WHERE a.parto_evento_id = p_event_id AND a.tenant_id = p_tenant_id AND a.deleted_at IS NULL) c;

        UPDATE pesagens SET deleted_at = now() WHERE animal_id = ANY (v_ids) AND deleted_at IS NULL;
        UPDATE animais SET deleted_at = now(), status = 'EXCLUIDO' WHERE id = ANY (v_ids);
        UPDATE animais SET parto_evento_id = NULL WHERE parto_evento_id = p_event_id AND deleted_at IS NULL;
    END IF;

    -- Excluir a desmama devolve a cria ao pé da mãe (a pesagem do dia continua no histórico).
    IF v_ev.tipo_evento = 'Desmama' AND v_ev.cria_id IS NOT NULL THEN
        UPDATE animais
           SET data_desmama = NULL, peso_desmama = NULL, peso_ajustado_205 = NULL, peso_ajustado_estimado = false
         WHERE id = v_ev.cria_id AND tenant_id = p_tenant_id;
    END IF;

    UPDATE public.eventos_reprodutivos
       SET deleted_at = NOW(), status = 'CANCELADO'
     WHERE tenant_id = p_tenant_id AND id = p_event_id;

    PERFORM public.recalcular_fase_reprodutiva(v_ev.animal_id, p_tenant_id);
    RETURN jsonb_build_object('crias_removidas', to_jsonb(v_removidas), 'crias_mantidas', to_jsonb(v_mantidas));
END;
$function$;
REVOKE ALL ON FUNCTION public.rpc_delete_reproduction_event(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_delete_reproduction_event(uuid, uuid) TO authenticated, service_role;

-- ── Dados existentes ────────────────────────────────────────────────────────
-- Liga as crias já cadastradas ao parto (mesmo critério que a exclusão usava).
UPDATE public.animais c
   SET parto_evento_id = e.id
  FROM public.eventos_reprodutivos e
  JOIN public.animais m ON m.id = e.animal_id
 WHERE c.parto_evento_id IS NULL AND c.deleted_at IS NULL AND c.origem = 'Nascimento na fazenda'
   AND e.tipo_evento = 'Parto' AND e.deleted_at IS NULL AND e.tenant_id = c.tenant_id
   AND btrim(e.id_cria) = c.brinco AND c.mae_brinco = m.brinco AND c.data_nascimento = e.data_evento;

-- Matriz de natimorto que ficou como "Lactação".
DO $fase$
DECLARE r record;
BEGIN
    FOR r IN SELECT DISTINCT a.id, a.tenant_id FROM animais a JOIN eventos_reprodutivos e ON e.animal_id = a.id
              WHERE a.fase_atual = 'Lactação' AND e.tipo_evento = 'Parto' AND e.resultado = 'Natimorto' AND e.deleted_at IS NULL LOOP
        PERFORM public.recalcular_fase_reprodutiva(r.id, r.tenant_id);
    END LOOP;
END
$fase$;

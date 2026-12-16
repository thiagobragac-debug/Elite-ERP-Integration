-- PCT-18 (ROM-04 + VIVO-09): acerto do abate por categoria e por animal, bonificações/descontos nomeados,
-- divergência de cabeças e base do Funrural da venda explícita e configurável.
-- Ensaio: BEGIN/ROLLBACK com supabase/tests/cenario_pct18_acerto_abate.sql. Partiu da definição VIVA de registrar_acerto_romaneio (15/12/2026).
-- Compatível com o app antigo: as bases CARCACA/PESO_VIVO/CABECA/VALOR e o Funrural sem "funrural_base" continuam como eram.

ALTER TABLE public.tenant_config_fiscal
  ADD COLUMN IF NOT EXISTS funrural_venda_base text NOT NULL DEFAULT 'BRUTO_BONIF_DESC';
ALTER TABLE public.tenant_config_fiscal DROP CONSTRAINT IF EXISTS tenant_config_fiscal_funrural_venda_base_chk;
ALTER TABLE public.tenant_config_fiscal ADD CONSTRAINT tenant_config_fiscal_funrural_venda_base_chk
  CHECK (funrural_venda_base IN ('BRUTO', 'BRUTO_BONIF', 'BRUTO_BONIF_DESC'));
COMMENT ON COLUMN public.tenant_config_fiscal.funrural_venda_base IS 'Base do Funrural/Senar retido no acerto de venda/abate: bruto, bruto + bonificações ou bruto + bonificações − descontos (padrão provisório até o contador confirmar, D-04).';

ALTER TABLE public.romaneios_animais
  ADD COLUMN IF NOT EXISTS peso_carcaca_kg numeric,
  ADD COLUMN IF NOT EXISTS rendimento_pct numeric,
  ADD COLUMN IF NOT EXISTS preco_arroba numeric,
  ADD COLUMN IF NOT EXISTS valor_bruto numeric,
  ADD COLUMN IF NOT EXISTS bonificacao numeric,
  ADD COLUMN IF NOT EXISTS desconto numeric,
  ADD COLUMN IF NOT EXISTS classificacao jsonb;

ALTER TABLE public.romaneios
  ADD COLUMN IF NOT EXISTS funrural_base numeric,
  ADD COLUMN IF NOT EXISTS cabecas_abatidas integer,
  ADD COLUMN IF NOT EXISTS divergencia_cabecas integer,
  ADD COLUMN IF NOT EXISTS divergencia_motivo text;
ALTER TABLE public.romaneios DROP CONSTRAINT IF EXISTS romaneios_acerto_base_check;
ALTER TABLE public.romaneios ADD CONSTRAINT romaneios_acerto_base_check
  CHECK (acerto_base IS NULL OR acerto_base = ANY (ARRAY['CARCACA','PESO_VIVO','CABECA','VALOR','CATEGORIA','ANIMAL']));

CREATE TABLE IF NOT EXISTS public.romaneio_acerto_categorias (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
  romaneio_id uuid NOT NULL REFERENCES public.romaneios(id) ON DELETE CASCADE,
  categoria text NOT NULL,
  cabecas integer NOT NULL CHECK (cabecas > 0),
  peso_carcaca_kg numeric NOT NULL CHECK (peso_carcaca_kg > 0),
  preco_arroba numeric NOT NULL CHECK (preco_arroba > 0),
  valor numeric NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS public.romaneio_acerto_ajustes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
  romaneio_id uuid NOT NULL REFERENCES public.romaneios(id) ON DELETE CASCADE,
  tipo text NOT NULL CHECK (tipo IN ('BONIFICACAO', 'DESCONTO')),
  descricao text NOT NULL,
  valor numeric NOT NULL CHECK (valor > 0),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS romaneio_acerto_categorias_rom_idx ON public.romaneio_acerto_categorias (romaneio_id);
CREATE INDEX IF NOT EXISTS romaneio_acerto_ajustes_rom_idx ON public.romaneio_acerto_ajustes (romaneio_id);
ALTER TABLE public.romaneio_acerto_categorias ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.romaneio_acerto_ajustes ENABLE ROW LEVEL SECURITY;
-- Só leitura pelo cliente; a gravação é da RPC registrar_acerto_romaneio (SECURITY DEFINER).
DROP POLICY IF EXISTS romaneio_acerto_categorias_sel ON public.romaneio_acerto_categorias;
CREATE POLICY romaneio_acerto_categorias_sel ON public.romaneio_acerto_categorias FOR SELECT TO authenticated
  USING (tenant_id = auth_helpers.get_auth_tenant() OR tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[]));
DROP POLICY IF EXISTS romaneio_acerto_ajustes_sel ON public.romaneio_acerto_ajustes;
CREATE POLICY romaneio_acerto_ajustes_sel ON public.romaneio_acerto_ajustes FOR SELECT TO authenticated
  USING (tenant_id = auth_helpers.get_auth_tenant() OR tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[]));
REVOKE ALL ON public.romaneio_acerto_categorias, public.romaneio_acerto_ajustes FROM PUBLIC, anon;
GRANT SELECT ON public.romaneio_acerto_categorias, public.romaneio_acerto_ajustes TO authenticated;
GRANT ALL ON public.romaneio_acerto_categorias, public.romaneio_acerto_ajustes TO service_role;

-- Rendimento de carcaça por lote e fornecedor de origem (fecha o ciclo: qual boi magro rendeu).
CREATE OR REPLACE VIEW public.vw_rendimento_abate WITH (security_invoker = true) AS
SELECT ra.tenant_id, ra.romaneio_id, r.codigo AS romaneio_codigo, r.acerto_data, ra.animal_id, a.brinco,
       a.lote_id, l.nome AS lote_nome, a.lote_compra_id, lc.fornecedor_id, p.nome AS fornecedor_nome,
       ra.peso_embarque, ra.peso_carcaca_kg, ra.rendimento_pct, ra.preco_arroba, ra.valor_bruto
  FROM public.romaneios_animais ra
  JOIN public.romaneios r ON r.id = ra.romaneio_id
  JOIN public.animais a ON a.id = ra.animal_id
  LEFT JOIN public.lotes l ON l.id = a.lote_id
  LEFT JOIN public.lotes_compra lc ON lc.id = a.lote_compra_id
  LEFT JOIN public.parceiros p ON p.id = lc.fornecedor_id
 WHERE ra.peso_carcaca_kg IS NOT NULL AND ra.rendimento_pct IS NOT NULL;
REVOKE ALL ON public.vw_rendimento_abate FROM PUBLIC, anon;
GRANT SELECT ON public.vw_rendimento_abate TO authenticated, service_role;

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
BEGIN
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
        v_base_cfg := coalesce(v_base_cfg, 'BRUTO_BONIF_DESC');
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

REVOKE ALL ON FUNCTION public.registrar_acerto_romaneio(uuid, uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_acerto_romaneio(uuid, uuid, jsonb) TO authenticated, service_role;

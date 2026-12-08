-- Acerto de venda/abate do romaneio.
--
-- conclude_romaneio grava a conta a receber pelo VALOR ESTIMADO no embarque (peso da última
-- pesagem x rendimento padrão x preço digitado), com vencimento fixo de 30 dias, e divide esse
-- valor igualmente entre os animais. O romaneio Concluído não podia mais ser editado: o que o
-- frigorífico de fato pagou (peso de carcaça, rendimento real, bonificações, descontos de
-- condenação/contusão, Funrural retido, prazo combinado) não tinha onde ser lançado. Quem
-- corrigia o título no Financeiro deixava animais.valor_venda e o romaneio com o valor antigo, e
-- a margem por animal/lote ficava errada para sempre.
--
-- Esta migração cria a etapa "Acerto":
--   * colunas do acerto em romaneios;
--   * registrar_acerto_romaneio(p_id, p_tenant_id, p_acerto jsonb): calcula o valor no servidor,
--     atualiza (ou cria) a conta a receber e redistribui o valor de venda entre os animais
--     vendidos/abatidos na proporção do peso de embarque.
--
-- Formas de apuração (p_acerto->>'base'):
--   CARCACA    peso de carcaça total (kg) / 15 x preço da @  (acerto de frigorífico)
--   PESO_VIVO  peso vivo de balança (kg) x preço por kg       (venda no peso)
--   CABECA     preço por cabeça x animais que chegaram vivos  (bezerro, gado de reposição)
--   VALOR      valor bruto fechado
-- Em todas: líquido = bruto + bonificações - descontos - Funrural/Senar retido pelo comprador.
--
-- Regras:
--   * só romaneio Concluído, de ABATE ou VENDA (transferência não tem receita);
--   * pode ser refeito enquanto a conta a receber estiver PENDENTE; título já baixado exige
--     estornar o recebimento no Financeiro antes;
--   * rendimento real (carcaça / peso de embarque) fora de 35-70% é recusado: quase sempre é
--     peso de carcaça digitado por animal em vez do total do lote, ou em arrobas em vez de kg.
--
-- Atenção: NUNCA aplicar com "supabase db push".
-- Aplicar com: npx supabase db query --linked -f <este arquivo>

ALTER TABLE public.romaneios
    ADD COLUMN IF NOT EXISTS acerto_data          date,
    ADD COLUMN IF NOT EXISTS acerto_base          text,
    ADD COLUMN IF NOT EXISTS peso_carcaca_kg      numeric,
    ADD COLUMN IF NOT EXISTS peso_vivo_acerto_kg  numeric,
    ADD COLUMN IF NOT EXISTS rendimento_real_pct  numeric,
    ADD COLUMN IF NOT EXISTS preco_acerto         numeric,
    ADD COLUMN IF NOT EXISTS valor_bruto          numeric,
    ADD COLUMN IF NOT EXISTS valor_bonificacoes   numeric,
    ADD COLUMN IF NOT EXISTS valor_descontos      numeric,
    ADD COLUMN IF NOT EXISTS funrural_pct         numeric,
    ADD COLUMN IF NOT EXISTS valor_funrural       numeric,
    ADD COLUMN IF NOT EXISTS valor_liquido        numeric,
    ADD COLUMN IF NOT EXISTS acerto_vencimento    date,
    ADD COLUMN IF NOT EXISTS acerto_observacao    text,
    ADD COLUMN IF NOT EXISTS acerto_por           uuid,
    ADD COLUMN IF NOT EXISTS acerto_em            timestamptz;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'romaneios_acerto_base_check') THEN
        ALTER TABLE public.romaneios
            ADD CONSTRAINT romaneios_acerto_base_check
            CHECK (acerto_base IS NULL OR acerto_base IN ('CARCACA', 'PESO_VIVO', 'CABECA', 'VALOR'));
    END IF;
END $$;

COMMENT ON COLUMN public.romaneios.acerto_base IS
    'Forma de apuração do acerto: CARCACA (R$/@ de carcaça), PESO_VIVO (R$/kg), CABECA (R$/cab.) ou VALOR (valor fechado).';
COMMENT ON COLUMN public.romaneios.peso_carcaca_kg IS
    'Peso de carcaça total do lote no acerto (kg).';
COMMENT ON COLUMN public.romaneios.rendimento_real_pct IS
    'Rendimento real = peso de carcaça / peso de embarque dos animais vivos x 100.';
COMMENT ON COLUMN public.romaneios.valor_liquido IS
    'Valor a receber depois do acerto: bruto + bonificações - descontos - Funrural/Senar retido.';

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
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para lançar o acerto de romaneios.';
    END IF;

    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF v_auth_tenant IS NULL OR p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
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
    IF v_base NOT IN ('CARCACA', 'PESO_VIVO', 'CABECA', 'VALOR') THEN
        RAISE EXCEPTION 'Forma de apuração inválida. Use carcaça, peso vivo, por cabeça ou valor fechado.';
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

    -- ── Valor de venda por animal ────────────────────────────────────────────
    -- Proporcional ao peso de embarque (animal mais pesado vale mais). Venda por cabeça, ou
    -- romaneio antigo sem peso por animal, divide igualmente.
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
        'titulo_criado', v_titulo_novo
    );
END;
$function$;

COMMENT ON FUNCTION public.registrar_acerto_romaneio(uuid, uuid, jsonb) IS
    'Acerto de venda/abate do romaneio Concluído: recalcula o título a receber e o valor de venda por animal.';
